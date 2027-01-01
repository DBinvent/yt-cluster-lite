#!/usr/bin/env bash
# [return-check] A node that was away checks by itself what the cluster committed meanwhile
# (ytserv/recovery.md, "After a return or a start"). Nothing is asked of it here: no T2, no recon.
#
# One node's ytserv is killed. While it is away the cluster goes through two elections, with writes
# in the term before them, in the one between them and in the one after - so a whole term comes and
# goes that the node saw nothing of, which it once took for held and lacked for good. Then it starts
# again, and once it has pulled the rows three of them are changed on it alone, OUT OF BAND, with the
# sync trigger off - what a write lost or half applied on the way in, or an aborted one kept, leaves:
#
#   id 23  deleted   - a row it lacks             -> inserted from the majority
#   id 24  changed   - another value              -> the majority's value
#   id 22  inserted  - deleted by the cluster while it was away, a row it alone holds -> deleted
#
# ## What is asserted
#
# R1 the rows of the term that came and went reached the node, and those of the terms around it
# R2 the three differences are gone, the node says it compared and repaired them, unasked
# R3 every row is the same on it and on n1, and a write after it all reaches it
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"
echo "== return check: a node back after being away checks what it missed, by itself =="

T=public.rc_t
DIG="select md5(string_agg(id || ':' || v, ',' order by id)) from rc_t where id > 0"
for n in "${NODES[@]}"; do
	q "$n" "drop table if exists rc_t; create table rc_t (id bigint primary key, v text);" >/dev/null
done
register_table "$T" ""
restart_all
await_cluster
wait_writable n1 n2 rc_t -1000 "{}" || { bad "cluster never became writable"; summary; }

term() { q "$1" "select value from $YX_CFG where module = 'C' and name = 'term'"; }
leader() { # the leader as the nodes but <node> see it: its own yt_info('O') ends in "Leader"
	local n
	for n in "${NODES[@]}"; do
		[ "$n" = "${1:-}" ] && continue
		case "$(info "$n" O cluster)" in *Leader) printf '%s' "$n"; return ;; esac
	done
}
w() { # w <statement> <witness sql> <what it reads>: a cluster write from n1, tried until n2 shows it
	local i out=""
	for i in $(seq 1 24); do
		out="$(qe n1 "begin; $1; select yt_complete(true); commit;")" || true
		[ "$(q n2 "$2")" = "$3" ] && return 0
		sleep 5
	done
	echo "  not written: $1 - $(printf '%s\n' "$out" | grep -m1 ERROR)"
	return 1
}
put() { w "insert into rc_t values ($1, '$2') on conflict (id) do update set v = excluded.v" "select v from rc_t where id = $1" "$2"; }
witness() { # witness <restarted>: a member that stays up through the election, to read its term
	local n
	for n in "${NODES[@]}"; do
		[ "$n" != "$1" ] && [ "$n" != "$X" ] && ! is_spare_node "$n" && { printf '%s' "$n"; return; }
	done
}
elect() { # the leader's container restarted: the others elect in a new term, and it comes back
	# the term as a member that voted in the election reads it: the restarted leader joins the new
	# term without a vote of its own, and its yt_config term row keeps the old one (repair of
	# 2026-12-31: n1 led, was restarted and read "16 -> 16" under the new leader n4)
	local l v was i
	l="$(leader "$X")"
	[ -n "$l" ] || { bad "no leader to restart"; return 1; }
	v="$(witness "$l")"; was="$(term "$v")"
	rh "docker restart $l >/dev/null"
	node_ready "$l" || true
	for i in $(seq 1 30); do
		[ -n "$(leader "$X")" ] && [ "$(term "$v")" != "$was" ] && [ -n "$(term "$v")" ] && break
		sleep 5
	done
	echo "  $l, the leader, restarted: term $was -> $(term "$v") on $v, leader $(leader "$X")"
	[ "$(term "$v")" != "$was" ]
}

for i in $(seq 1 10); do put "$i" "seed-$i" || { bad "seed row $i"; summary; }; done
L="$(leader)"
X=""; for n in n5 n4 n3; do [ "$n" != "$L" ] && ! is_spare_node "$n" && { X="$n"; break; }; done
for _ in $(seq 1 24); do [ "$(q "$X" "select count(*) from rc_t where id > 0")" = 10 ] && break; sleep 5; done
check "the seed reached $X" "10" "$(q "$X" "select count(*) from rc_t where id > 0")"
sleep 8   # where it stands is in its file at most 5 s late

rh "docker exec $X pkill -9 -f yt-cluster/ytserv >/dev/null 2>&1; true"
echo "  $X's ytserv killed; leader $L, term $(term n1)"
put 21 before && put 22 kept-by-none || bad "writes in the term $X saw the start of"
elect || bad "the first election gave no new term"
put 23 between && put 24 between && put 3 new-3 || bad "writes in the term between"
elect || bad "the second election gave no new term"
put 25 after || bad "write in the term after"
w "delete from rc_t where id = 22" "select count(*) from rc_t where id = 22" 0 || bad "delete in the term after"
check "$X, away, has none of them" "0" "$(q "$X" "select count(*) from rc_t where id > 20")"

rh "docker restart $X >/dev/null"
node_ready "$X" || bad "$X did not come back"
for _ in $(seq 1 180); do
	[ "$(q "$X" "select count(*) from rc_t where id in (21, 23, 24, 25) or v = 'new-3'")" = 5 ] && break
	sleep 1
done
# a row the pull just wrote is compared once its writes have settled: the check stands open here
was="$(info "$X" Y recovery.return)"
trg="$(q "$X" "select tgname from pg_trigger where tgrelid = 'rc_t'::regclass and not tgisinternal and (tgtype & 1) = 1 limit 1")"
out="$(qe "$X" "begin; alter table rc_t disable trigger $trg;
	create temp table rc_had on commit drop as select count(*) c from rc_t where id in (21, 23, 24, 25);
	delete from rc_t where id = 23;
	update rc_t set v = 'LOST' where id = 24;
	insert into rc_t values (22, 'ALONE') on conflict (id) do update set v = excluded.v;
	alter table rc_t enable trigger $trg;
	select 'had ' || c from rc_had; commit;")" || true
check "R1 $X pulled the rows of the term that came and went, and of those around it" "had 4" "$(printf '%s\n' "$out" | grep -m1 '^had ')"
case "$out" in *ERROR*) bad "$X changed out of band: $(printf '%s\n' "$out" | grep -m1 ERROR)" ;; esac
echo "  $X, before the change: $was"
case "$was" in "checking "*) ok "$X was checking by itself when its rows were changed" ;; *) bad "$X was checking by itself when its rows were changed - got [$was]" ;; esac

last=""
for _ in $(seq 1 72); do
	last="$(info "$X" Y recovery.return)"
	case "$last" in "what was committed after"*) break ;; esac
	sleep 5
done
echo "  $X: $last"
rep="$(printf '%s' "$last" | sed -n 's/.* \([0-9]*\) repaired.*/\1/p')"
[ "${rep:-0}" -ge 3 ] && ok "R2 $X repaired $rep row(s), unasked" || bad "R2 $X repaired its three rows, unasked - got [$last]"
check "R2 id 23, which $X lost, is back" "between" "$(q "$X" "select v from rc_t where id = 23")"
check "R2 id 24 holds the majority's value" "between" "$(q "$X" "select v from rc_t where id = 24")"
check "R2 id 22, which $X alone held, is gone" "0" "$(q "$X" "select count(*) from rc_t where id = 22")"
check_same "R3 $X is identical to n1" n1 "$X" "$DIG" 14 rc_t
check "R3 n2 was not touched" "between" "$(q n2 "select v from rc_t where id = 24")"
put 26 last || bad "R3 a write after it all"
for _ in $(seq 1 12); do [ "$(q "$X" "select v from rc_t where id = 26")" = last ] && break; sleep 5; done
check "R3 a write after it all reaches $X" "last" "$(q "$X" "select v from rc_t where id = 26")"

summary
