#!/usr/bin/env bash
# [sge-worker] A schema migration rolled across the running cluster by its worker
# (yt-pgxt sge_worker.md, ytserv state/sge_worker.rs): an operator's row in sge_history on any
# node, the cluster worker moving node by node, each node's local worker running sge on its
# own database. The middle of this file does to a roll what Jepsen's nemeses do to a
# transaction: nodes killed, paused and cut off while it runs, and writes going on beside it.
#
# ## What is asserted (W1 and W2: sge_lib.sh)
#
# W3 a roll from a follower: the origin first, the leader last; every node's schema the
#    same; the operator's row done; a hand-written yt:pending starts nothing
# W4 a failure halts it: the node says why, the leader is not reached, and a second
#    roll is refused; set back by the operator, it finishes
# W5 the origin dies mid-roll: the leader takes it over, and it finishes on the others;
#    back, the origin's own part is done and its row closed
# W6 a node away: the others go on after a short wait; the roll is not finished until it
#    is back and has it too
# W7 the leader as the origin: it starts on the leader
# W8 all at once: together, not in turn; a failure stops none of the others, and is said;
#    set back, it finishes
# W9 all at once by table: a roll naming its table goes together, another still in turn
# W10 the nemeses, during one roll with writes going on: a node killed, one paused, one
#     cut off the network, two down together. Every node ends on the same schema, every
#     acknowledged write is on every node, and no row is on some nodes only
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"
echo "== sge worker: migrations rolled across the cluster, nodes dropping =="
source "$(dirname "${BASH_SOURCE[0]}")/sge_lib.sh"

echo "-- W3 a roll from a follower"
script "V1_0__a.sql" "alter table $T add column a int;"
roll "$O" 1.0
left="$(wait_msg 1.0 yt:done 120 "${NODES[@]}")" && ok "W3 every node has it" || bad "W3 not done on:$left"
same_schema W3
check "W3b the column" "1" "$(q "$L" "select count(*) from information_schema.columns where table_name = '$T' and column_name = 'a'")"
to="$(when_of "$O" 1.0)"; tl="$(when_of "$L" 1.0)"
first=1; last=1
for n in "${NODES[@]}"; do
	tn="$(when_of "$n" 1.0)"
	[ "$n" = "$O" ] || python3 -c "import sys; sys.exit(0 if $to <= $tn else 1)" || first=0
	[ "$n" = "$L" ] || python3 -c "import sys; sys.exit(0 if $tn <= $tl else 1)" || last=0
done
check "W3c the origin first" "1" "$first"
check "W3d the leader last" "1" "$last"
for ((i = 0; i < 30; i += 2)); do [ "$(q "$O" "select msg from $HIST where msg like 'yt:%' and coalesce(target,'') = '' and version = '1.0' limit 1")" = "yt:done" ] && break; sleep 2; done
check "W3e the operator's row is done" "yt:done" "$(q "$O" "select msg from $HIST where coalesce(target,'') = '' and version = '1.0' and msg like 'yt:%' limit 1")"
check "W3f the worker is idle again" "idle" "$(info "$O" E sge)"
q "$F" "insert into $HIST (source, target, source_type, version, msg) values ('roll', 'nobody', 'Y', '0.1', 'yt:pending')" >/dev/null
sleep 8
check "W3g a row for no node of the cluster starts nothing" "0" "$(q "$F" "select count(*) from $HIST where target = '$(node_uuid "$F")' and version = '0.1'")"
q "$F" "delete from $HIST where target = 'nobody'" >/dev/null

echo "-- W4 a failure halts the roll"
q "$G" "create table sw_block (x int)" >/dev/null    # the script creates it: fails on this node alone
script "V2_0__block.sql" "create table sw_block (x int);"
roll "$O" 2.0
left="$(wait_msg 2.0 yt:failed 120 "$G")" && ok "W4 $G says it failed: $(msg_of "$G" 2.0 | cut -c1-70)" || bad "W4 $G did not fail:$left"
sleep 6
check "W4b the leader is not reached" "" "$(msg_of "$L" 2.0)"
script "V3_0__c.sql" "alter table $T add column c int;"
roll "$F" 3.0
for ((i = 0; i < 30; i += 2)); do case "$(q "$F" "select msg from $HIST where coalesce(target,'') = '' and version = '3.0' and msg like 'yt:%' limit 1")" in yt:failed*) break;; esac; sleep 2; done
case "$(q "$F" "select msg from $HIST where coalesce(target,'') = '' and version = '3.0' and msg like 'yt:%' limit 1")" in
	yt:failed*) ok "W4c a second roll is refused while one is halted";;
	*) bad "W4c a second roll started while one is halted";;
esac
q "$F" "delete from $HIST where coalesce(target,'') = '' and version = '3.0'" >/dev/null
case "$(q "$O" "select msg from $HIST where coalesce(target,'') = '' and version = '2.0' and msg like 'yt:%' limit 1")" in
	"yt:failed halted"*) ok "W4e the operator's row says halted";;
	*) bad "W4e the operator's row does not say halted";;
esac
rh "docker stop -t 2 $G >/dev/null" 2>/dev/null; echo "  $G stopped, its failed row with it"
sleep 45
check "W4f the failed node down: the leader still not reached" "" "$(msg_of "$L" 2.0)"
case "$(q "$L" "select msg from $HIST where coalesce(target,'') = '' and version = '2.0' and msg like 'yt:%' limit 1")" in
	"yt:failed halted"*) ok "W4g the leader knows it is halted";;
	*) bad "W4g the leader does not say halted";;
esac
rh "docker start $G >/dev/null" 2>/dev/null
node_ready "$G"
q "$G" "drop table sw_block" >/dev/null
q "$G" "update $HIST set msg = 'yt:pending', ok = false where target = '$(node_uuid "$G")' and version = '2.0'" >/dev/null
left="$(wait_msg 2.0 yt:done 150 "${NODES[@]}")" && ok "W4d set back by the operator, it finishes" || bad "W4d not done on:$left"
op_wait "$O" 2.0 yt:done && ok "W4h the roll's end said on its row" || bad "W4h the operator's row: [$(op_msg "$O" 2.0)]"
same_schema W4
for n in "${NODES[@]}"; do q "$n" "drop table if exists sw_block" >/dev/null; done
rm_scripts "V2_0__block.sql"; rm_scripts "V3_0__c.sql"

echo "-- W5 the worker's node dies mid-roll"
script "V4_0__slow.sql" "select pg_sleep(10); alter table $T add column d int;"
roll "$O" 4.0
wait_msg 4.0 yt:done 60 "$O" >/dev/null || bad "W5 the origin did not finish its part"
told_another 4.0 "$O" || bad "W5 no other node told"
rh "docker kill $O >/dev/null" 2>/dev/null
echo "  $O killed"
others=(); for n in "${NODES[@]}"; do [ "$n" = "$O" ] || others+=("$n"); done
left="$(wait_msg 4.0 yt:done 240 "${others[@]}")" && ok "W5 the leader took it over: done on the others" || bad "W5 not done on:$left"
rh "docker start $O >/dev/null" 2>/dev/null
node_ready "$O"
left="$(wait_msg 4.0 yt:done 120 "$O")" && ok "W5b back, its part stands" || bad "W5b $O:$left"
for ((i = 0; i < 90; i += 3)); do [ "$(q "$O" "select msg from $HIST where coalesce(target,'') = '' and version = '4.0' and msg like 'yt:%' limit 1")" = "yt:done" ] && break; sleep 3; done
check "W5c its row closed" "yt:done" "$(q "$O" "select msg from $HIST where coalesce(target,'') = '' and version = '4.0' and msg like 'yt:%' limit 1")"
same_schema W5
await_cluster; L="$(leader)"

echo "-- W6 a node away"
FOLLOWERS=(); for n in "${VOTERS[@]}"; do [ "$n" = "$L" ] || FOLLOWERS+=("$n"); done
O="${FOLLOWERS[0]}"; F="${FOLLOWERS[1]}"; G="${FOLLOWERS[2]}"; H="${FOLLOWERS[3]}"
script "V5_0__e.sql" "alter table $T add column e int;"
rh "docker stop -t 2 $G >/dev/null" 2>/dev/null
echo "  $G stopped"
roll "$O" 5.0
others=(); for n in "${NODES[@]}"; do [ "$n" = "$G" ] || others+=("$n"); done
left="$(wait_msg 5.0 yt:done 240 "${others[@]}")" && ok "W6 the others go on" || bad "W6 not done on:$left"
check "W6b not finished while it is away" "yt:roll" "$(q "$O" "select msg from $HIST where coalesce(target,'') = '' and version = '5.0' and msg like 'yt:%' limit 1")"
rh "docker start $G >/dev/null" 2>/dev/null
node_ready "$G"
left="$(wait_msg 5.0 yt:done 180 "$G")" && ok "W6c back, it gets it too" || bad "W6c $G:$left"
for ((i = 0; i < 60; i += 3)); do [ "$(q "$O" "select msg from $HIST where coalesce(target,'') = '' and version = '5.0' and msg like 'yt:%' limit 1")" = "yt:done" ] && break; sleep 3; done
check "W6d then it is finished" "yt:done" "$(q "$O" "select msg from $HIST where coalesce(target,'') = '' and version = '5.0' and msg like 'yt:%' limit 1")"
same_schema W6
await_cluster; L="$(leader)"

echo "-- W7 the leader as the origin"
script "V6_0__f.sql" "alter table $T add column f int;"
roll "$L" 6.0
left="$(wait_msg 6.0 yt:done 180 "${NODES[@]}")" && ok "W7 every node has it" || bad "W7 not done on:$left"
tl="$(when_of "$L" 6.0)"; first=1
for n in "${NODES[@]}"; do
	[ "$n" = "$L" ] && continue
	python3 -c "import sys; sys.exit(0 if $tl <= $(when_of "$n" 6.0) else 1)" || first=0
done
check "W7b it starts on the leader" "1" "$first"

echo "-- W8 all at once"
e="$(cfg_put sge_all_at_once '*')"; [ -z "$e" ] || bad "W8 sge_all_at_once: $e"
for ((i = 0; i < 30; i += 2)); do [ "$(info "$O" E cfg.sge_all_at_once)" = "*" ] && [ "$(info "$H" E cfg.sge_all_at_once)" = "*" ] && break; sleep 2; done
script "V7_0__g.sql" "select pg_sleep(6); alter table $T add column g int;"
roll "$O" 7.0
left="$(wait_msg 7.0 yt:done 120 "${NODES[@]}")" && ok "W8 every node has it" || bad "W8 not done on:$left"
op_wait "$O" 7.0 yt:done || bad "W8 the operator's row: [$(op_msg "$O" 7.0)]"
times="$(for n in "${NODES[@]}"; do when_of "$n" 7.0; done)"
spread="$(printf '%s\n' "$times" | python3 -c "import sys; t=[float(x) for x in sys.stdin if x.strip()]; print(int(max(t)-min(t)))")" || spread=99
[ "${spread:-99}" -lt 12 ] && ok "W8b together: within ${spread}s, each sleeping 6s" || bad "W8b in turn: ${spread}s apart"
q "$G" "create table sw_block (x int)" >/dev/null
script "V8_0__block.sql" "create table sw_block (x int);"
roll "$O" 8.0
left="$(wait_msg 8.0 yt:failed 120 "$G")" && ok "W8c $G failed" || bad "W8c $G:$left"
others=(); for n in "${NODES[@]}"; do [ "$n" = "$G" ] || others+=("$n"); done
left="$(wait_msg 8.0 yt:done 120 "${others[@]}")" && ok "W8d the others finish" || bad "W8d not done on:$left"
q "$G" "drop table sw_block" >/dev/null
q "$G" "update $HIST set msg = 'yt:pending', ok = false where target = '$(node_uuid "$G")' and version = '8.0'" >/dev/null
left="$(wait_msg 8.0 yt:done 120 "$G")" && ok "W8e set back, it finishes" || bad "W8e $G:$left"
op_wait "$O" 8.0 yt:done && ok "W8f the roll's end said on its row" || bad "W8f the operator's row: [$(op_msg "$O" 8.0)]"
case "$(info "$O" E sge)" in "halted"*) bad "W8g its origin still says: $(info "$O" E sge)";; *) ok "W8g its origin no longer says halted";; esac
for n in "${NODES[@]}"; do q "$n" "drop table if exists sw_block" >/dev/null; done
rm_scripts "V8_0__block.sql"

echo "-- W9 all at once by table"
e="$(cfg_put sge_all_at_once 'public.sw_named')"; [ -z "$e" ] || bad "W9 sge_all_at_once: $e"
for ((i = 0; i < 30; i += 2)); do [ "$(info "$O" E cfg.sge_all_at_once)" = "public.sw_named" ] && [ "$(info "$H" E cfg.sge_all_at_once)" = "public.sw_named" ] && break; sleep 2; done
script "V9_0__s.sql" "select pg_sleep(4);"
roll "$O" 9.0 public.sw_named
left="$(wait_msg 9.0 yt:done 120 "${NODES[@]}")" && ok "W9 named: every node has it" || bad "W9 not done on:$left [$(op_msg "$O" 9.0)]"
op_wait "$O" 9.0 yt:done || bad "W9 the operator's row: [$(op_msg "$O" 9.0)]"
spread="$(for n in "${NODES[@]}"; do when_of "$n" 9.0; done | python3 -c "import sys; t=[float(x) for x in sys.stdin if x.strip()]; print(int(max(t)-min(t)))")" || spread=99
[ "${spread:-99}" -lt 8 ] && ok "W9b the named table together: ${spread}s" || bad "W9b ${spread}s apart"
script "V10_0__s.sql" "select pg_sleep(3);"
roll "$O" 10.0
left="$(wait_msg 10.0 yt:done 180 "${NODES[@]}")" && ok "W9c unnamed: every node has it" || bad "W9c not done on:$left"
spread="$(for n in "${NODES[@]}"; do when_of "$n" 10.0; done | python3 -c "import sys; t=[float(x) for x in sys.stdin if x.strip()]; print(int(max(t)-min(t)))")" || spread=99
[ "${spread:-0}" -ge 9 ] && ok "W9d the others in turn: ${spread}s" || bad "W9d only ${spread}s apart, in turn"
e="$(cw_retry "delete from $YX_CFG where module='C' and name='sge_all_at_once'")"; [ -z "$e" ] || bad "W9 removing sge_all_at_once: $e"

echo "-- W10 the nemeses: nodes dropping during a roll, writes going on"
await_cluster; L="$(leader)"
FOLLOWERS=(); for n in "${VOTERS[@]}"; do [ "$n" = "$L" ] || FOLLOWERS+=("$n"); done
O="${FOLLOWERS[0]}"; F="${FOLLOWERS[1]}"; G="${FOLLOWERS[2]}"; H="${FOLLOWERS[3]}"
for n in "${NODES[@]}"; do q "$n" "create table if not exists $LOAD (id int primary key, v text)" >/dev/null; done
register_table "public.$LOAD"
restart_all >/dev/null 2>&1 || true
await_cluster; L="$(leader)"
FOLLOWERS=(); for n in "${VOTERS[@]}"; do [ "$n" = "$L" ] || FOLLOWERS+=("$n"); done
O="${FOLLOWERS[0]}"; F="${FOLLOWERS[1]}"; G="${FOLLOWERS[2]}"; H="${FOLLOWERS[3]}"
# the writer: each row acknowledged goes in the file, on a voter that happens to be up
(
	id=0
	while [ ! -e "$TMP/stop" ]; do
		id=$((id + 1))
		n="${VOTERS[$((id % ${#VOTERS[@]}))]}"
		r="$(cw_ack "$n" "insert into $LOAD (id, v) values ($id, 'w$id')")"
		case "$r" in
			ok) echo "$id $n $(date +%T)" >> "$TMP/acked" ;;
			unknown*) echo "$id $n $(date +%T) $r" >> "$TMP/unknown" ;;
		esac
		sleep 0.3
	done
) &
WRITER=$!
script "V11_0__n.sql" "select pg_sleep(8); alter table $T add column n int;"
roll "$O" 11.0
sleep 4
# killed: its ytserv and PostgreSQL gone at once
rh "docker kill $F >/dev/null" 2>/dev/null; echo "  nemesis: $F killed"
sleep 12
rh "docker start $F >/dev/null" 2>/dev/null; echo "  nemesis: $F back"
# paused: everything on it stopped, the socket still open
rh "docker pause $G >/dev/null" 2>/dev/null; echo "  nemesis: $G paused"
sleep 12
rh "docker unpause $G >/dev/null" 2>/dev/null; echo "  nemesis: $G resumed"
# cut off the network
node_down "$H"
sleep 12
node_up "$H"
# two down together
rh "docker kill $F >/dev/null" 2>/dev/null; rh "docker stop -t 1 $H >/dev/null" 2>/dev/null; echo "  nemesis: $F and $H down together"
sleep 15
rh "docker start $F >/dev/null" 2>/dev/null; rh "docker start $H >/dev/null" 2>/dev/null; echo "  nemesis: both back"
node_ready "$F"; node_ready "$H"
left="$(wait_msg 11.0 yt:done 400 "${NODES[@]}")" && ok "W10 every node has it" || bad "W10 not done on:$left"
same_schema W10
touch "$TMP/stop"; wait "$WRITER" 2>/dev/null
acked="$(wc -l < "$TMP/acked" 2>/dev/null || echo 0)"
[ "${acked:-0}" -gt 10 ] && ok "W10b writes went on during it: $acked acknowledged" || bad "W10b only ${acked:-0} writes acknowledged"
await_cluster
# recon brings a node that was away up to the others
digest="select count(*) || ':' || coalesce(md5(string_agg(id::text, ',' order by id)), '') from $LOAD"
d="x"
for ((i = 0; i < 240; i += 5)); do d="$(differing "$digest")"; [ -z "$d" ] && break; sleep 5; done
[ -z "$d" ] && ok "W10c every node holds the same rows" || bad "W10c the rows differ:$d"
have="$(q "$L" "select id from $LOAD")"
lost_ids="$(sort -n "$TMP/acked" 2>/dev/null | while read -r a rest; do printf '%s\n' "$have" | grep -qx "$a" || echo "$a $rest"; done)"
lost="$(printf '%s' "$lost_ids" | grep -c . || true)"
# [W10] which write, sent to which node, when - and the writes no client was told about
[ -z "$lost_ids" ] || echo "  lost (id node time): $(printf '%s\n' "$lost_ids" | paste -sd';' -)"
[ ! -s "$TMP/unknown" ] || echo "  outcome unknown, not counted: $(wc -l < "$TMP/unknown") - $(cut -d' ' -f1-3 "$TMP/unknown" | paste -sd',' -)"
check "W10d no acknowledged write lost" "0" "$lost"

sge_end
