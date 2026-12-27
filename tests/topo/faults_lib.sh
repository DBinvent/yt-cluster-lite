# topo T5: what its two halves share (t5_faults.sh, t5b_fault_splits.sh; sourced after lib.sh and topo_log): the
# helpers, the job layer on, and as functions the zone westx they work on and the last check, T8.
# SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
RMC_WAIT=${RMC_WAIT:-120}

cfgval() { QT=20 q "$1" -c "select value from $CFG where module = '$2' and name = '$3'" 2>/dev/null; }
rows()   { QT=20 q "$1" -c "select count(*) from $2" 2>/dev/null; }
sum()    { QT=20 q "$1" -c "select coalesce(md5(string_agg(id || ':' || v, ',' order by id)), 'empty') from $2" 2>/dev/null; }
has_id() { [ "$(QT=20 q "$1" -c "select count(*) from $2 where id = $3" 2>/dev/null)" = 1 ]; }
all_have() { local t="$1" id="$2" n; shift 2; for n in "$@"; do has_id "$n" "$t" "$id" || return 1; done; }
leads()  { [ "$(node_state "$1")" = Leader ]; }
leader_among() { local n; for n in "$@"; do leads "$n" && { echo "$n"; return 0; }; done; return 1; }
named()  { [ "$(cfgval "$1" C cluster)" = "$2" ]; }
good()   { local s; s=$(node_state "$1"); [ "$s" = Good ] || [ "$s" = Leader ]; }
# when_is <node> <id> <state> <secs>: the job reached the state (polled twice a second)
when_is() { local t=0; while [ "$t" -lt $(( $4 * 2 )) ]; do job_is "$1" "$2" "$3" && return 0; sleep 0.5; t=$((t + 1)); done; return 1; }
table() { # table <name> on every member of west, synced
    local n; for n in $(members $C) $EXTRA; do
        q "$n" -c "create table if not exists $1 (id bigint primary key, v text)" \
            -c "drop trigger if exists zytsync_$1_trigger on public.$1" \
            -c "create trigger zytsync_$1_trigger after insert or update or delete on public.$1 for each row execute procedure public.yt_synchronize()" \
            >/dev/null 2>&1
    done
}
# a config write, retried: right after a leadership move the new leader may still
# be catching up, and refuses it for a moment
cfg_try() { local i; for i in 1 2 3 4 5; do cfg_tx "$@" && return 0; sleep 3; done; return 1; }

mark
for c in "${CLUSTERS[@]}"; do jobs_on "$c"; done

# zone_westx: two followers of west as a zone of their own; X1, X2 its nodes, KEEP the others, L the leader
zone_westx() {
    L=$(leader_of $C)
    read -r X1 X2 _ <<< "$(for n in $(members $C); do [ "$n" = "$L" ] || echo "$n"; done | tail -2 | tr '\n' ' ')"
    ALL=$(members $C)
    KEEP=$(for n in $ALL; do case " $X1 $X2 " in *" $n "*) ;; *) printf '%s ' "$n";; esac; done)
    EXTRA=""
    f=$(follower $C)
    say "   leader $L; zone westx: $X1 $X2; westc: $KEEP"
    z=$(job_new "$f" az_create "" "name=westx;tier=1;nodes=$(node_uuid "$X1"),$(node_uuid "$X2")")
    job_wait 60 "$f" "$z" done "zone westx made of $X1, $X2"
}

# t8 [westx]: every job finished on every cluster - and on westx, split off - and the invariants
t8() {
    say "-- $(now) T8: every job row finished with a reason, no lock held"
    for c in "${CLUSTERS[@]}" "$@"; do
        if [ "$c" = westx ]; then n=$(leader_among "$X1" "$X2"); else n=$(leader_of "$c"); fi
        [ -n "$n" ] || { bad "T8 $c has a leader to ask"; continue; }
        check "T8 $c: no job left unfinished" "" "$(QT=20 q "$n" -c "select string_agg(id || ' ' || kind || ' ' || state, ', ') from $JT where state not in ('done', 'failed', 'refused', 'cancelled')")"
        check "T8 $c: every job that did not end done says why" "" "$(QT=20 q "$n" -c "select string_agg(id || ' ' || kind, ', ') from $JT where state in ('failed', 'refused', 'cancelled') and reason = ''")"
    done
    after_step $C
}
