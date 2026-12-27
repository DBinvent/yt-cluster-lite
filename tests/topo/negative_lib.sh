# topo T6: what its two halves share (t6_negative.sh, t6b_lost_target.sh; sourced after lib.sh and topo_log): the
# helpers, the clean-up on exit, the roles of west's nodes; as functions the two zones and the way back.
# SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
table_cfg
[ -n "${CFG_LOCAL:-}" ] || die "no $RUN/tables.env - run ../rmc/up.sh first"

T() { echo "$DB.public.$1"; }
cfgval() { QT=20 q "$1" -c "select value from $CFG where module = '$2' and name = '$3'" 2>/dev/null; }
arow()   { QT=20 q "$1" -c "select count(*) || '|' || coalesce(max(value), '') from $CFG where module = 'A' and name = 'public.$2'" 2>/dev/null; }
rows()   { QT=20 q "$1" -c "select count(*) from $2" 2>/dev/null; }
sum()    { QT=20 q "$1" -c "select coalesce(md5(string_agg(id || ':' || v, ',' order by id)), 'empty') from $2" 2>/dev/null; }
has_id() { [ "$(QT=20 q "$1" -c "select count(*) from $2 where id = $3" 2>/dev/null)" = 1 ]; }
all_have() { local t="$1" id="$2" n; shift 2; for n in "$@"; do has_id "$n" "$t" "$id" || return 1; done; }
local_sql() { q "$1" -c "begin" -c "set local yt.node = 'local'" -c "$2" -c "commit" >/dev/null 2>&1; }
good()   { local s; s=$(node_state "$1"); [ "$s" = Good ] || [ "$s" = Leader ]; }
# when_is <node> <id> <state> <secs>: the job reached the state (polled twice a second)
when_is() { local t=0; while [ "$t" -lt $(( $4 * 2 )) ]; do job_is "$1" "$2" "$3" && return 0; sleep 0.5; t=$((t + 1)); done; return 1; }
ended()  { case "$(job_get "$1" "$2" state)" in done|failed|refused|cancelled) return 0;; esac; return 1; }
sr()     { job_get "$1" "$2" "state || ' ' || reason"; }
# retry <node> <sql>: a cluster write, retried for half a minute (right after a
# flip a node may still be reading the new rule)
retry()  { local i; for i in $(seq 1 10); do cwrite "$1" "$2" >/dev/null && return 0; sleep 3; done; return 1; }
# table <name> [key type]: on every member, synced
table() {
    local n; for n in $(members $C); do
        q "$n" -c "create table if not exists $1 (id ${2:-bigint} primary key, v text)" \
            -c "drop trigger if exists zytsync_$1_trigger on public.$1" \
            -c "create trigger zytsync_$1_trigger after insert or update or delete on public.$1 for each row execute procedure public.yt_synchronize()" \
            >/dev/null 2>&1 || bad "table $1 on $n"
    done
}
route()   { cfg_tx $C "insert into $CFG (name, module, value) values ('public.$1', 'A', '$2')" || bad "the A row for $1"; }
unroute() { cfg_tx $C "delete from $CFG where module = 'A' and name = 'public.$1'" || bad "delete the A row of $1"; }
# the yt_job trigger on one node, as jobs_on puts it
trig_on() {
    q "$1" -c "drop trigger if exists zytsync_yt_job_trigger on $JT" \
        -c "create trigger zytsync_yt_job_trigger after insert or update or delete on $JT for each row execute procedure public.yt_synchronize()" \
        >/dev/null 2>&1
}
# is a reshape of the table open on the node (yt_info('E') reshape.N)
moving_on() {
    [ "$(QT=20 q "$1" -c "select count(*) from json_to_recordset(yt_info('E')) as x(name text, value text, module text) where name like 'reshape.%' and value like '%$2%'" 2>/dev/null)" != 0 ]
}
# seen_down <node> <peer>: <node> no longer reads <peer> as up
seen_down() {
    local l; l=$(info "$1" E "$(node_uuid "$2")")
    [ -n "$l" ] || return 1
    case "$l" in *", Good,"*|*", Leader,"*) return 1;; esac
    return 0
}
# seen_down_all <peer>: every other member reads it down - the node a job is
# asked on among them, whose write would otherwise still draw it into a party
seen_down_all() { local n; for n in $(members $C); do [ "$n" = "$1" ] || seen_down "$n" "$1" || return 1; done; }
# refused_with <secs> <node> <id> <fragment> <label>: the job ends refused, its
# reason naming <fragment>
refused_with() {
    local s r
    wait_for "$1" ended "$2" "$3"
    s=$(job_get "$2" "$3" state); r=$(job_get "$2" "$3" reason)
    if [ "$s" = refused ] && [[ "$r" == *"$4"* ]]; then ok "$5: $r"
    else bad "$5 - refused, naming [$4]: got [$s] [$r]"; fi
}
# cancelled_with <secs> <node> <id> <label>: the job ends cancelled, and says why
cancelled_with() {
    local s r
    wait_for "$1" ended "$2" "$3"
    s=$(job_get "$2" "$3" state); r=$(job_get "$2" "$3" reason)
    check "$4: cancelled" cancelled "$s"
    [ -n "$r" ] && ok "$4: ...and says why: $r" || bad "$4: ...and says why - its reason is empty"
}
# guard <node> <id> <label>: a split or combine this test expects refused must
# never reach its cut. One that takes its locks is cancelled at once - a cancel
# holds until the cut, which waits a settle first.
guard() {
    local t=0 s
    while [ "$t" -lt 180 ]; do
        s=$(job_get "$1" "$2" state)
        case "$s" in
            running|switching)
                job_cancel "$1" "$2" >/dev/null 2>&1
                bad "$3: it took its locks ($s) - cancelled at once, before its cut"
                wait_for 60 ended "$1" "$2"
                return 1;;
            done|failed|refused|cancelled) return 0;;
        esac
        sleep 0.5; t=$((t + 1))
    done
    return 0
}

# Whatever happens, nothing is left stopped, rerouted or switched off.
A2_DOWN=""; J4_DOWN=""; TRIG_OFF=""; S3_ROUTED=""
restore() {
    local n
    for n in $A2_DOWN $J4_DOWN; do docker start "$(cname "$n")" >/dev/null 2>&1; done
    [ -n "$TRIG_OFF" ] && trig_on "$TRIG_OFF"
    [ -n "$S3_ROUTED" ] && cfg_tx $C "update $CFG set value = '$CFG_LOCAL' where module = 'A' and name in ('public.rmc_ledger', 'public.rmc_probe')" >/dev/null 2>&1
    load_members $C $(members $C) >/dev/null 2>&1
    load_resume $C >/dev/null 2>&1
}
trap restore EXIT

mark
for c in "${CLUSTERS[@]}"; do jobs_on "$c"; done
L=$(leader_of $C)
[ -n "$L" ] || die "$C has no leader"
read -r X1 X2 Y _ <<< "$(for n in $(members $C); do [ "$n" = "$L" ] || echo "$n"; done | tr '\n' ' ')"
[ -n "${Y:-}" ] || die "$C needs four members, has: $(members $C)"
F=$X1   # where this test asks for its jobs: a follower, never stopped
U=$(follower upper)
RULE_C=$(enc 'az=westc'); RULE_X=$(enc 'az=westx'); RULE_Y=$(enc 'az=westy'); RULE_NO=$(enc 'az=nosuchz')
for r in "$RULE_C" "$RULE_X" "$RULE_Y" "$RULE_NO"; do [ -n "$r" ] || die "ytctl --encode-table-cfg gave nothing"; done
GHOST=$(node_uuid t6ghost)   # a valid node uuid no cluster holds
say "   leader $L; zones to come: westx $X1 $X2, westy $Y; jobs asked on $F"

# zones_xy: westx of X1 and X2, westy of Y alone; westc keeps the leader
zones_xy() {
    say "-- $(now) zone westx: $X1 $X2; zone westy: $Y; westc keeps $L"
    z1=$(job_new "$F" az_create "" "name=westx;tier=1;nodes=$(node_uuid "$X1"),$(node_uuid "$X2")")
    job_wait 60 "$F" "$z1" done "zone westx made of $X1, $X2"
    z2=$(job_new "$F" az_create "" "name=westy;tier=1;nodes=$(node_uuid "$Y")")
    job_wait 60 "$F" "$z2" done "zone westy made of $Y alone"
}

# all_back: every job ended, X2 up, the zones and tables gone, no lock held
all_back() {
    say "-- $(now) cleanup: every job of this test ended, $X2 back, the zones and tables gone"
    for id in $(QT=20 q "$(leader_of $C)" -c "select id from $JT where state in ('requested', 'approved', 'running', 'purging', 'cancel') and tabl like '$DB.public.topo_n%'" 2>/dev/null); do
        job_cancel "$F" "$id" >/dev/null 2>&1
        wait_for 60 ended "$F" "$id" && say "   ....  job $id: $(sr "$F" "$id")" || bad "job $id ends once cancelled: [$(sr "$F" "$id")]"
    done
    docker start "$(cname "$X2")" >/dev/null
    wait_for 180 good "$X2" && ok "$X2 back as $(node_state "$X2")" || bad "$X2 back within 180s: [$(node_status "$X2")]"
    J4_DOWN=""
    load_members $C $(members $C)
    cfg_tx $C "update $CFG set value = 'westc' where module = 'Z' and name in ('$(node_uuid "$X1")', '$(node_uuid "$X2")', '$(node_uuid "$Y")')" \
        || bad "re-place $X1, $X2, $Y in westc"
    for t in topo_n0 topo_n1 topo_n2 topo_n3 topo_n4 topo_n5 topo_n6 topo_n7; do
        [ "$(arow "$(leader_of $C)" "$t")" = "0|" ] || unroute "$t"
    done
    sleep 5
    d1=$(job_new "$F" az_delete "" "name=westx")
    job_wait 60 "$F" "$d1" done "zone westx deleted"
    d2=$(job_new "$F" az_delete "" "name=westy")
    job_wait 60 "$F" "$d2" done "zone westy deleted"
    for n in $(members $C); do
        q "$n" -c "drop table if exists topo_n0, topo_n1, topo_n2, topo_n3, topo_n4, topo_n5, topo_n6, topo_n7" >/dev/null 2>&1 \
            || bad "drop the test tables on $n"
    done

# ── no job left running, no lock left held ──────────────────────────────────
    for c in "${CLUSTERS[@]}"; do
        n=$(leader_of "$c")
        [ -n "$n" ] || { bad "$c has a leader to ask"; continue; }
        check "$c: no job left unfinished" "" "$(QT=20 q "$n" -c "select string_agg(id || ' ' || kind || ' ' || state, ', ') from $JT where state not in ('done', 'failed', 'refused', 'cancelled')" 2>/dev/null)"
        check "$c: no participation left held" 0 "$(QT=20 q "$n" -c "select count(*) from $JT where kind = 'participate' and state not in ('done', 'cancelled')" 2>/dev/null)"
    done
    after_step $C
}
