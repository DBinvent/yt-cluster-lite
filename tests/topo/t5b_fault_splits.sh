#!/usr/bin/env bash
# topo T5b: splits and a combine under faults (yt-pgxt topo-jobs.md, phase 5), on
# the rmc layout under rmc's load. Destructive like T4: on a fresh layout.
#
#   ../rmc/up.sh && ./t5b_fault_splits.sh
#
# A split loses a node of the zone during its cut, the cluster it made loses its
# leader during the combine back, and a second split loses the leader of the
# cluster it splits during its cut. Each job resumes and ends as it would have:
# J5; at the end every job row on every cluster, the split off one too, is finished
# with a reason and no lock is left held: T8. Moves and group jobs: t5_faults.sh.
# Writes results/t5b-<time>.log; exits 0 when no check failed.
C=west
. "$(dirname "$0")/lib.sh"
topo_log t5b
for c in "${CLUSTERS[@]}"; do [ -s "$RUN/members.$c" ] || die "no $RUN/members.$c - run ../rmc/up.sh first"; done
say "== topo T5b $(now) UTC, yt-cluster $(docker exec "$(cname "$(members $C | cut -d' ' -f1)")" dpkg-query -W -f='${Version}' yt-cluster 2>/dev/null), cluster $C: $(members $C)"
. "$(dirname "$0")/faults_lib.sh"

zone_westx

# ── a split loses a node of its zone during the cut ─────────────────────────
say "-- $(now) J5: westx splits off; $X2 restarts during the cut"
L=$(leader_of $C)
case " $X1 $X2 " in *" $L "*) shift_leader $C "$(echo $KEEP | cut -d' ' -f1)" quiet; L=$(leader_of $C); sleep 5;; esac
table topo_s1; table topo_s2
cfg_try $C "insert into $CFG (name, module, value) values ('public.topo_s1', 'A', '$(enc 'az=westx')')" || bad "the A row for topo_s1"
cfg_try $C "insert into $CFG (name, module, value) values ('public.topo_s2', 'A', '$(enc 'az=westc,westx')')" || bad "the A row for topo_s2"
cfg_try $C "update $CFG set value = '$(enc 'az=westc; no_up; no_down')' where module = 'A' and name in ('public.rmc_ledger', 'public.rmc_probe')" \
    || bad "route the ledger to westc"
load_members $C $KEEP; echo "$KEEP" > "$RUN/members.$C"
sleep 5
# retried like the seed above: right after a leadership move, or under the load
retry() { local i; for i in $(seq 1 10); do cwrite "$1" "$2" >/dev/null && return 0; sleep 3; done; return 1; }
retry "$X1" "insert into topo_s1 select g, 's1-' || g from generate_series(1, 20) g" || bad "seed topo_s1"
retry "$L" "insert into topo_s2 select g, 's2-' || g from generate_series(1, 20) g" || bad "seed topo_s2"
wait_for 30 all_have topo_s1 20 "$X1" "$X2" || bad "topo_s1 seeded"
wait_for 30 all_have topo_s2 20 $ALL || bad "topo_s2 seeded"
f=$(follower $C)
s=$(job_new "$f" split "" "az=westx;level=LOWER")
when_is "$f" "$s" running 60 && ok "the split cuts" || bad "the split cuts: [$(job_get "$f" "$s" "state||' '||reason")]"
docker restart -t 5 "$(cname "$X2")" >/dev/null
job_wait 300 "$f" "$s" done "J5 the split that lost a node of its zone during the cut done"
XU=$(job_get "$f" "$s" reason | sed -n 's/.*is cluster \([0-9a-f-]*\) now.*/\1/p')
for n in $X1 $X2; do check "J5 $n names westx's cluster" "$XU" "$(cfgval "$n" C cluster)"; done
# the config a switch installed is the new cluster's alone: what west still sent
# before the restart - its link rows, deleting the leaving nodes' N rows - landed
# in it, and westx came up with no roster (the nightly of 2026-10-18)
for n in $X1 $X2; do
    check "J5 $n holds its own N row in westx" 1 "$(QT=20 q "$n" -c "select count(*) from $CFG where module = 'N' and name = '$(node_uuid "$n")'")"
    check "J5 $n's catalogue does not name westx itself" "" "$(cfgval "$n" Z westx.level)"
done
wait_for 120 leader_among "$X1" "$X2" && XL=$(leader_among "$X1" "$X2") || XL=""
[ -n "$XL" ] && ok "J5 westx elects $XL" || bad "J5 westx elects a leader"
cwrite "$L" "insert into topo_s2 values (21, 'down')" >/dev/null || bad "write topo_s2 in west"
wait_for 90 all_have topo_s2 21 "$X1" "$X2" && ok "J5 the relay carries down" || bad "the relay carries down"

# ── the cluster it made loses its leader during the combine back ────────────
say "-- $(now) J5: westx combines back; its leader $XL restarts during the cut"
WUUID=$(cfgval "$L" C cluster)
XF=$X1; [ "$XL" = "$X1" ] && XF=$X2
k=$(job_new "$XF" combine "" "into=westc")
when_is "$XF" "$k" running 60 && ok "the combine cuts" || bad "the combine cuts: [$(job_get "$XF" "$k" "state||' '||reason")]"
docker restart -t 5 "$(cname "$XL")" >/dev/null
wait_for 300 named "$X1" "$WUUID" && wait_for 60 named "$X2" "$WUUID" \
    && ok "J5 the combine that lost its leader moved both nodes to west" || bad "J5 both name west: $X1=$(cfgval "$X1" C cluster) $X2=$(cfgval "$X2" C cluster)"
wait_for 180 good "$X1" && wait_for 60 good "$X2" && ok "J5 both are members of west again" \
    || bad "J5 both members of west: $X1=$(node_state "$X1") $X2=$(node_state "$X2")"
# ...in west's own view, not only their own: Good or Leader above is either cluster's
# (the nightly of 2026-10-18 read it OK while $X2 still led westx)
counted() { case "$(info "$L" E "$(node_uuid "$1")")" in *Good*) return 0;; esac; return 1; }
wait_for 60 counted "$X1" && wait_for 30 counted "$X2" && ok "J5 $L (west) counts both Good" \
    || bad "J5 $L (west) counts both Good: $X1=[$(info "$L" E "$(node_uuid "$X1")")] $X2=[$(info "$L" E "$(node_uuid "$X2")")]"
S2=$(sum "$L" topo_s2)
for n in $X1 $X2; do check "J5 topo_s2 the same on $n" "$S2" "$(sum "$n" topo_s2)"; done

# ── a second split loses west's leader during its cut ───────────────────────
mark   # the writers' and leaders' baseline for this last step
say "-- $(now) J5: westx splits off again; west's leader stops during the cut"
L=$(leader_of $C)
case " $X1 $X2 " in *" $L "*) shift_leader $C "$(echo $KEEP | cut -d' ' -f1)" quiet; L=$(leader_of $C);; esac
f=$(follower $C); case " $X1 $X2 " in *" $f "*) f=$(echo $KEEP | tr ' ' '\n' | grep -vx "$L" | head -1);; esac
s2=$(job_new "$f" split "" "az=westx;level=LOWER")
when_is "$f" "$s2" running 60 && ok "the second split cuts" || bad "the second split cuts: [$(job_get "$f" "$s2" "state||' '||reason")]"
# stopped for a minute and started here rather than by fail_leader: the leader
# elected meanwhile may be a node of the zone - which then switches itself last -
# and fail_leader looks for one among the nodes that stay. And with the zone gone,
# west is its leader and one node: no quorum until the leader is back, so the
# split ends once it is (the cut and the switch happen meanwhile)
say "-- $(now) stop west's leader $L for 60s"
docker stop -t 5 "$(cname "$L")" >/dev/null
sleep 60
docker start "$(cname "$L")" >/dev/null
wait_for 120 good "$L" && ok "$L back as $(node_state "$L")" || bad "$L back within 120s: [$(node_status "$L")]"
job_wait 300 "$f" "$s2" done "J5 the split that lost west's leader during its cut done"
XU2=$(job_get "$f" "$s2" reason | sed -n 's/.*is cluster \([0-9a-f-]*\) now.*/\1/p')
for n in $X1 $X2; do check "J5 $n names the new westx" "$XU2" "$(cfgval "$n" C cluster)"; done
wait_for 120 leader_among "$X1" "$X2" && ok "J5 the new westx elects $(leader_among "$X1" "$X2")" || bad "J5 the new westx elects a leader"

t8 westx
say ""
say "== topo T5b: $pass ok, $fail failed"
say "   log: results/$(basename "$LOG")"
[ "$fail" = 0 ]
