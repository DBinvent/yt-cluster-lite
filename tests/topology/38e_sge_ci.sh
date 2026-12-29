#!/usr/bin/env bash
# [sge-worker] A CI asks for the plans and the rolls (yt-pgxt sge_worker.md):
# at a commit it names, under a role of its own, and what it is refused.
#
# ## What is asserted (W1 and W2: sge_lib.sh)
#
# W23 a CI's commit on the rows: a plan and a roll of that commit while the branch moves on, every
#     node on it; a plan with none keeps the commit it resolved; not a whole commit, or a commit
#     with a folder as the source: refused
# W26 the CI's role: a bad name refused at the statement; its two functions and the checks on every
#     node, nothing on sge's own table; it adds a check, a plan and a roll, which run and finish,
#     and reads them; it cannot add a worker's row, nor read or write the history or the checks
#     itself; no longer named, its rights gone on every node
# W27 refused, not left waiting nor marked done: a roll of a version done on every node (at its
#     commit: done); another commit of the version rolling, on another node and on the origin; two
#     commits asked for at once; a row of another commit while a roll halts, and after the halted
#     roll is finished
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"
echo "== sge worker: a CI's commits, its role, and what it is refused =="
source "$(dirname "${BASH_SOURCE[0]}")/sge_lib.sh"

# the repository, as W13 (38c_sge_sources.sh) has it: a base, a branch that is not the default, one script
R="$TMP/repo"
git init -q -b main "$R"
git -C "$R" config user.email t@example.invalid; git -C "$R" config user.name t
printf 'not a script\n' > "$R/README"
# [rollout] the diff file of each version git rolls here, in every commit from the first on
for v in 41.0 95.1 96.0 99.0 100.0 102.0 103.0; do printf '%s\n' "$DIFF_OK" > "$R/rollout-$v.yaml"; done
git -C "$R" add -A; git -C "$R" commit -qm base
git -C "$R" checkout -q -b rel
printf 'alter table %s add column g1 int;\n' "$T" > "$R/V40_0__g.sql"
git -C "$R" add -A; git -C "$R" commit -qm one

echo "-- W23 a CI's commit on the rows, while the branch moves on"
fresh_nodes
printf 'alter table %s add column ci1 int;\n' "$T" > "$R/V95_0__ci.sql"
git -C "$R" add -A; git -C "$R" commit -qm ci1
c1="$(git -C "$R" rev-parse HEAD)"
printf 'alter table %s add column ci2 int;\n' "$T" > "$R/V95_1__ci.sql"
git -C "$R" add -A; git -C "$R" commit -qm ci2
c2="$(git -C "$R" rev-parse HEAD)"
for n in "${NODES[@]}"; do ship_repo "$n"; done
set_source "source_git=file://$GDIR/repo; source_git_ref=rel"
id="$(ci_row "$O" 95.1 yt:plan "$c1")"
m="$(check_wait "$O" "$id" 180)"
check "W23 the plan of the commit named, the same on every node [$(check_states "$O" "$id" | cut -c1-200)]" "yt:same" "$m"
check "W23b its row keeps that commit" "$c1" "$(q "$O" "select script_tag from $HIST where id = $id")"
check "W23c that commit's script in every node's plan, not the branch's next" "${#NODES[@]}:0" \
	"$(q "$O" "select count(*) filter (where body like '%V95_0__ci.sql%') || ':' || count(*) filter (where body like '%V95_1__ci.sql%') from ${HIST}_check where history_id = $id")"
rid="$(ci_row "$O" 95.1 yt:roll "$c1")"
left="$(wait_msg 95.1 yt:done 240 "${NODES[@]}")" && ok "W23d the roll of that commit, done on every node" || bad "W23d not done on:$left"
# its row says so once its worker lets go, and a plan is refused before that
for ((i = 0; i < 60; i += 2)); do [ "$(q "$O" "select msg from $HIST where id = $rid")" = yt:done ] && break; sleep 2; done
cols="select count(*) filter (where column_name = 'ci1') || ':' || count(*) filter (where column_name = 'ci2') from information_schema.columns where table_name = '$T'"
check "W23e that commit's script alone" "1:0" "$(q "$L" "$cols")"
d="$(differing "$cols")"; [ -z "$d" ] && ok "W23f the same on every node" || bad "W23f differs:$d"
tags="$(for n in "${NODES[@]}"; do q "$n" "select script_tag from $HIST where target = '$(node_uuid "$n")' and version = '95.1' order by id desc limit 1"; done | sort -u)"
check "W23g every node's row that commit" "$c1" "$tags"
id="$(check_row "$O" 95.1 yt:plan)"
check_wait "$O" "$id" 180 >/dev/null || true
check "W23h a plan with no commit named keeps the one it resolved: the branch's" "$c2" "$(q "$O" "select script_tag from $HIST where id = $id")"
id="$(ci_row "$O" 95.1 yt:plan main)"
m="$(check_wait "$O" "$id" 120)"
case "$m" in "yt:failed"*"not a whole commit"*) ok "W23i a branch's name: refused";; *) bad "W23i [$m]";; esac
set_source "source_dir=$DIR"
id="$(ci_row "$O" 96.0 yt:roll "$c2")"
for ((i = 0; i < 40; i += 2)); do m="$(q "$O" "select msg from $HIST where id = $id")"; [ "$m" = yt:roll ] || break; sleep 2; done
case "$m" in "yt:failed"*"not git"*) ok "W23j a commit with a folder as the source: refused";; *) bad "W23j [$m]";; esac

echo "-- W26 the CI's role"
fresh_nodes
set_source "source_git=file://$GDIR/repo; source_git_ref=rel"
for n in "${NODES[@]}"; do
	q "$n" "do \$\$ begin if not exists (select 1 from pg_roles where rolname = 'sw_ci') then create role sw_ci; end if; end \$\$" >/dev/null
done
e="$(cfg_put sge_role 'sw ci')"
[ -n "$e" ] && ok "W26 no role's name: refused at the statement" || bad "W26 'sw ci' taken"
e="$(cfg_put sge_role sw_ci)"; [ -z "$e" ] || bad "W26a sge_role: $e"
REQ="public.yt_sge_request(text, text, text, text)"
rights_on() { # rights_on <1|0>: the nodes where the role's use of the two functions and the checks is not that
	local n out=""
	for n in "${NODES[@]}"; do
		[ "$(q "$n" "select concat(has_function_privilege('sw_ci', '$REQ', 'EXECUTE')::int, has_function_privilege('sw_ci', 'public.yt_sge_rows()', 'EXECUTE')::int, has_table_privilege('sw_ci', '${HIST}_check', 'SELECT')::int)")" = "$1$1$1" ] || out="$out $n"
	done
	echo "$out"
}
for ((i = 0; i < 60; i += 2)); do left="$(rights_on 1)"; [ -z "$left" ] && break; sleep 2; done
[ -z "$left" ] && ok "W26a its functions and the checks on every node" || bad "W26a not on:$left"
d=""; for n in "${NODES[@]}"; do [ "$(q "$n" "select has_table_privilege('sw_ci', '$HIST', 'SELECT,INSERT,UPDATE,DELETE')::int")" = 0 ] || d="$d $n"; done
[ -z "$d" ] && ok "W26b nothing on sge's own table" || bad "W26b a right on the history on:$d"
ci() { qx "$1" "set role sw_ci; $2"; }
ci_wait() { # ci_wait <node> <id> <seconds>: as the role, until the row is answered -> what it says
	local i m
	for ((i = 0; i < $3; i += 2)); do
		m="$(ci "$1" "select msg from public.yt_sge_rows() where id = $2" | tail -1)"
		case "$m" in yt:plan|yt:snapshot|yt:dump|yt:roll|"") ;; *) printf '%s' "$m"; return 0;; esac
		sleep 2
	done
	printf '%s' "$m"
	return 1
}
id="$(ci "$O" "select public.yt_sge_request('yt:snapshot', '0')" | tail -1)"
case "$id" in
	''|*[!0-9]*) bad "W26c the role adds a check: [$id]";;
	*) check "W26c the role adds a check, and it runs" "yt:same" "$(ci_wait "$O" "$id" 120)"
	   check "W26d and reads its groups" "1" "$(ci "$O" "select count(*) from ${HIST}_check_groups where history_id = $id" | tail -1)";;
esac
# with the role set, sge still deploys its own table before each run: a plan and a roll
printf 'alter table %s add column ci3 int;\n' "$T" > "$R/V99_0__ci.sql"
git -C "$R" add -A; git -C "$R" commit -qm ci3
c3="$(git -C "$R" rev-parse HEAD)"
for n in "${NODES[@]}"; do ship_repo "$n"; done
id="$(ci "$O" "select public.yt_sge_request('yt:plan', '99.0', '$c3')" | tail -1)"
check "W26e its plan runs on every node [$(check_states "$O" "$id" | cut -c1-200)]" "yt:same" "$(ci_wait "$O" "$id" 180)"
id="$(ci "$O" "select public.yt_sge_request('yt:roll', '99.0', '$c3')" | tail -1)"
check "W26f its roll finishes" "yt:done" "$(ci_wait "$O" "$id" 300)"
left="$(wait_msg 99.0 yt:done 60 "${NODES[@]}")" && ok "W26g done on every node" || bad "W26g not done on:$left"
same_schema W26g
e="$(err_of "$(ci "$O" "select public.yt_sge_request('yt:done', '1')")")"
case "$e" in *"not a row a CI may add"*) ok "W26h a worker's row: refused";; *) bad "W26h [$e]";; esac
e="$(err_of "$(ci "$O" "select public.yt_sge_request('yt:roll', '')")")"
case "$e" in *"no version"*) ok "W26i no version: refused";; *) bad "W26i [$e]";; esac
for sql in "insert into $HIST (source, source_type, version, msg) values ('x', 'Y', '1', 'yt:roll')" \
	"update $HIST set msg = 'yt:done' where msg like 'yt:%'" "select count(*) from $HIST" "delete from ${HIST}_check"; do
	e="$(err_of "$(ci "$O" "$sql")")"
	case "$e" in *"permission denied"*) ok "W26j refused: $(printf '%s' "$sql" | cut -c1-50)";; *) bad "W26j taken: $sql [$e]";; esac
done
check "W26k nothing it was refused is there" "0" "$(q "$O" "select count(*) from $HIST where source = 'x'")"
e="$(cfg_put sge_role '')"; [ -z "$e" ] || bad "W26l sge_role emptied: $e"
for ((i = 0; i < 60; i += 2)); do left="$(rights_on 0)"; [ -z "$left" ] && break; sleep 2; done
[ -z "$left" ] && ok "W26l no longer named: its rights gone on every node" || bad "W26l still on:$left"
e="$(cw_retry "delete from $YX_CFG where module='C' and name = 'sge_role'")"; [ -z "$e" ] || bad "removing sge_role: $e"

echo "-- W27 refused, not left waiting nor marked done"
fresh_nodes
row_msg() { q "$1" "select msg from $HIST where id = $2"; }
row_wait() { # row_wait <node> <id> <seconds>: until the row is no longer yt:roll -> what it says
	local i m
	for ((i = 0; i < $3; i += 2)); do m="$(row_msg "$1" "$2")"; [ "$m" = yt:roll ] || break; sleep 2; done
	printf '%s' "$m"
}
row_until() { # row_until <node> <id> <prefix> <seconds>: until the row says so -> what it says
	local i m
	for ((i = 0; i < $4; i += 2)); do m="$(row_msg "$1" "$2")"; case "$m" in "$3"*) break;; esac; sleep 2; done
	printf '%s' "$m"
}
id="$(ci_row "$O" 99.0 yt:roll "$c3")"
check "W27 a version done on every node, asked again at its commit: done, nothing run" "yt:done" "$(row_until "$O" "$id" yt:done 40)"
id="$(ci_row "$O" 99.0 yt:roll "$c2")"
# by its own rows, or, a node answering late, by what the version is rolled at: refused either way
case "$(row_wait "$O" "$id" 40)" in "yt:failed"*"done on every node at $c3"*|"yt:failed"*"is rolled at $c3"*) ok "W27a at another commit: refused";; *) bad "W27a [$(row_msg "$O" "$id")]";; esac
# a slow script, and another commit of its version asked for while it rolls
printf 'select pg_sleep(20); alter table %s add column ci4 int;\n' "$T" > "$R/V100_0__slow.sql"
git -C "$R" add -A; git -C "$R" commit -qm slow
c4="$(git -C "$R" rev-parse HEAD)"
for n in "${NODES[@]}"; do ship_repo "$n"; done
first="$(ci_row "$O" 100.0 yt:roll "$c4")"
for ((i = 0; i < 60; i += 1)); do [ "$(msg_of "$O" 100.0)" = "yt:pending" ] && break; sleep 1; done
id="$(ci_row "$F" 100.0 yt:roll "$c3")"
case "$(row_wait "$F" "$id" 40)" in "yt:failed"*"in progress"*) ok "W27b another commit of the version rolling, on another node: refused";; *) bad "W27b [$(row_msg "$F" "$id")]";; esac
# on the origin, whose worker holds the roll: answered when it ends, never marked done with it
other="$(ci_row "$O" 100.0 yt:roll "$c3")"
left="$(wait_msg 100.0 yt:done 300 "${NODES[@]}")" && ok "W27c the roll it asked about goes on" || bad "W27c not done on:$left"
check "W27c the row of that roll done" "yt:done" "$(row_wait "$O" "$first" 40)"
case "$(row_wait "$O" "$other" 40)" in "yt:failed"*"is done at $c4"*) ok "W27d on the origin: refused when the roll ended, not marked done";; *) bad "W27d [$(row_msg "$O" "$other")]";; esac
# two commits of one version asked for in one statement, before the origin's own row
printf 'alter table %s add column ci5 int;\n' "$T" > "$R/V102_0__two.sql"
git -C "$R" add -A; git -C "$R" commit -qm two
c6="$(git -C "$R" rev-parse HEAD)"
for n in "${NODES[@]}"; do ship_repo "$n"; done
ids="$(q "$O" "insert into $HIST (source, source_type, version, msg, script_tag) values ('ci', 'Y', '102.0', 'yt:roll', '$c6'), ('ci', 'Y', '102.0', 'yt:roll', '$c3') returning id" | tr '\n' ' ')"
read -r x y <<< "$ids"
left="$(wait_msg 102.0 yt:done 240 "${NODES[@]}")" && ok "W27e the first rolls" || bad "W27e not done on:$left"
check "W27e its row done" "yt:done" "$(row_wait "$O" "$x" 40)"
case "$(row_wait "$O" "$y" 40)" in "yt:failed"*"is done at $c6"*) ok "W27f the second: refused, not marked done";; *) bad "W27f [$(row_msg "$O" "$y")]";; esac
# a roll halted on one node, a row of another commit written while it ran: neither halted with it
# nor done when its operator has it finished
printf 'select pg_sleep(8); create table sw_block (x int);\n' > "$R/V101_0__block.sql"
git -C "$R" add -A; git -C "$R" commit -qm block
c5="$(git -C "$R" rev-parse HEAD)"
for n in "${NODES[@]}"; do ship_repo "$n"; done
q "$G" "create table sw_block (x int)" >/dev/null
x="$(ci_row "$O" 103.0 yt:roll "$c5")"
for ((i = 0; i < 60; i += 1)); do [ "$(msg_of "$O" 103.0)" = "yt:pending" ] && break; sleep 1; done
y="$(ci_row "$O" 103.0 yt:roll "$c3")"
for ((i = 0; i < 120; i += 2)); do case "$(row_msg "$O" "$x")" in "yt:failed halted"*) break;; esac; sleep 2; done
case "$(row_msg "$O" "$x")" in "yt:failed halted"*) ok "W27g halted on the one node";; *) bad "W27g not halted: [$(row_msg "$O" "$x")]";; esac
case "$(row_wait "$O" "$y" 40)" in "yt:failed"*"is halted"*) ok "W27h the other commit's row: refused, not halted with it";; *) bad "W27h [$(row_msg "$O" "$y")]";; esac
q "$G" "drop table sw_block" >/dev/null
q "$G" "update $HIST set msg = 'yt:pending', ok = false where target = '$(node_uuid "$G")' and version = '103.0' and msg like 'yt:failed%'" >/dev/null
left="$(wait_msg 103.0 yt:done 300 "${NODES[@]}")" && ok "W27i set back by its operator, it finishes" || bad "W27i not done on:$left"
check "W27j the halted roll's row done" "yt:done" "$(row_until "$O" "$x" yt:done 60)"
case "$(row_msg "$O" "$y")" in "yt:failed"*"is halted"*) ok "W27k the other commit's row not done with it";; *) bad "W27k [$(row_msg "$O" "$y")]";; esac
for n in "${NODES[@]}"; do q "$n" "drop table if exists sw_block" >/dev/null; done
set_source "source_dir=$DIR"

sge_end
