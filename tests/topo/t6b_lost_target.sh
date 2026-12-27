#!/usr/bin/env bash
# topo T6b: a move whose target stays down for good (yt-pgxt topo-jobs.md), on the
# west cluster of the rmc layout, under rmc's load. Not destructive: the table, the
# zones and the job it makes are gone at the end, and the cluster is as it was.
#
#   ../rmc/up.sh && ./t6b_lost_target.sh
#
# J4  a move whose target stays down for good (restarted at the end, and by the
#     EXIT trap): a round that can compare no target starts a deadline - 300 s, or
#     the job's `deadline=<s>` (0 waits forever) - and the move ends failed. Until
#     ytserv 0.20.61 it never ended (../topology/PLAN.md F13). The other border
#     cases: t6_negative.sh.
# Writes results/t6b-<time>.log; exits 0 when no check failed.
C=west
. "$(dirname "$0")/lib.sh"
topo_log t6b
for c in "${CLUSTERS[@]}"; do [ -s "$RUN/members.$c" ] || die "no $RUN/members.$c - run ../rmc/up.sh first"; done
say "== topo T6b $(now) UTC, yt-cluster $(docker exec "$(cname "$(members $C | cut -d' ' -f1)")" dpkg-query -W -f='${Version}' yt-cluster 2>/dev/null), cluster $C: $(members $C)"
. "$(dirname "$0")/negative_lib.sh"

zones_xy

# ── J4: a move whose target stays down ──────────────────────────────────────
say "-- $(now) J4: $X2 stopped for good; topo_n7 moves to westx"
table topo_n7
route topo_n7 "$RULE_C"
sleep 5
cwrite "$L" "insert into topo_n7 select g, 'r' || g from generate_series(1, 20) g" >/dev/null || bad "seed topo_n7"
load_members $C $(for n in $(members $C); do [ "$n" = "$X2" ] || echo "$n"; done)
docker stop -t 5 "$(cname "$X2")" >/dev/null && J4_DOWN=$X2
wait_for 60 seen_down_all "$X2" || bad "every member sees $X2 down within 60s"
m7=$(job_new "$F" move "$(T topo_n7)" "cfg=$RULE_X")
when_is "$F" "$m7" running 60 && ok "the move of topo_n7 runs, its target $X2 down" || bad "the move of topo_n7 runs: [$(sr "$F" "$m7")]"
say "   ....  up to 600s for job $m7 to end; $X2 stays down"
if wait_for 600 ended "$F" "$m7"; then
    s=$(job_get "$F" "$m7" state); r=$(job_get "$F" "$m7" reason)
    if [ "$s" = failed ] && [ -n "$r" ]; then ok "J4 a move whose target stays down ends failed: $r"
    else bad "J4 a move whose target stays down ends failed, with a reason: [$s] [$r]"; fi
else
    bad "J4 a move whose target stays down ends failed with a reason within 600s (no deadline - ../topology/PLAN.md F13): still [$(sr "$F" "$m7")]"
fi
check "J4 ...topo_n7 keeps its rule" "1|$RULE_C" "$(arow "$L" topo_n7)"

all_back
say ""
say "== topo T6b: $pass ok, $fail failed"
say "   log: results/$(basename "$LOG")"
[ "$fail" = 0 ] && [ "$known" = 0 ]
