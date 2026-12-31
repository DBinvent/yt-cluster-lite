# [sge-worker] what the parts of the sge worker's test share (38_sge_worker.sh, 38c_sge_sources.sh,
# 38d_sge_checks.sh, 38e_sge_ci.sh; sourced after env.sh): the helpers, then the start each part needs:
#
# W1 module M set through the sync path: the table and its trigger on every node
# W2 a bad row of module M is refused at the statement, and is not applied
#
# A part ends with sge_end.
# SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)

DIR=/tmp/sge_w
ZDIR=/tmp/sge_wz
GDIR=/tmp/sge_wg
HIST=public.sge_history
T=sw_t
LOAD=sw_load
TMP="$(mktemp -d)"
trap 'touch "$TMP/stop"; rm -rf "$TMP"' EXIT

VOTERS=()
for _n in "${NODES[@]}"; do is_spare_node "$_n" || VOTERS+=("$_n"); done

leader() {
	local n
	for n in "${NODES[@]}"; do case "$(info "$n" O cluster)" in *Leader) echo "$n"; return;; esac; done
}
qx() { # qx <node> <sql> -> psql's output WITH its errors
	printf '%s\n' "$2" | rh "docker exec -i -u postgres -e PGOPTIONS='-c lock_timeout=30s -c statement_timeout=60s' $1 \
psql -X -tAq -v ON_ERROR_STOP=1 -d $YX_DB 2>&1" 2>&1 || true
}
# docker's too: a statement sent to a node that is down or paused is no acknowledged write
err_of() { printf '%s\n' "$1" | { grep -m1 -E 'ERROR:|FATAL:|PANIC:|psql: error|server closed the connection|Error response from daemon|is not running|is paused' || true; }; }
cw() { err_of "$(qx "$1" "begin; $2; select yt_complete(true); commit;")"; }
# [W10] a write of the nemesis writer: "ok" when psql said no error AND ended with 0, "unknown"
# when it said none but did not end with 0 - a docker exec killed with its container ends 137
# with nothing said, and was counted acknowledged, though no client was told it committed
# (nightly 2026-11-18, W10d's one lost write); else the error
cw_ack() {
	local out rc
	out="$(printf '%s\n' "begin; $2; select yt_complete(true); commit;" | rh "docker exec -i -u postgres \
-e PGOPTIONS='-c lock_timeout=30s -c statement_timeout=60s' $1 psql -X -tAq -v ON_ERROR_STOP=1 -d $YX_DB 2>&1" 2>&1)"; rc=$?
	out="$(err_of "$out")"
	if [ -n "$out" ]; then printf '%s' "$out"; elif [ "$rc" = 0 ]; then printf 'ok'; else printf 'unknown rc=%s' "$rc"; fi
}
# cw_retry: cw to the leader. A 40001 "behind on this node - catching up, retry" is the node asking for
# the retry a driver makes: made here too, for up to 30 s; any other answer is the caller's to check
cw_retry() { # cw_retry <statements> -> "" or the error
	local e i
	for ((i = 0; i < 15; i++)); do
		e="$(cw "$L" "$1")"
		case "$e" in *"catching up, retry"*) sleep 2 ;; *) break ;; esac
	done
	printf '%s' "$e"
}
cfg_put() { # cfg_put <name> <value>: through the sync path -> "" or the error
	cw_retry "delete from $YX_CFG where module='C' and name='$1'; insert into $YX_CFG (name,module,value) values ('$1','C','$2')"
}
# sge_put "name=value; ...": module M's rows, a row each, through the sync path -> "" or the error
sge_put() {
	local values="" kv k v old="$IFS"
	IFS=';'
	for kv in $1; do
		k="${kv%%=*}"; k="${k// /}"; v="${kv#*=}"
		values="${values:+$values,}('$k','M','$v')"
	done
	IFS="$old"
	cw_retry "delete from $YX_CFG where module='M'; insert into $YX_CFG (name,module,value) values $values"
}
script() { # script <file> <sql>: on every node, stopped ones too when they are back
	local n
	for n in "${NODES[@]}"; do
		printf '%s\n' "$2" | rh "docker exec -i $n sh -c 'mkdir -p $DIR && cat > $DIR/$1 && chmod -R a+rX $DIR'" 2>/dev/null
	done
}
told_another() { # told_another <version> <node>: a node but this one has its row: the roll is out of the origin's hands
	local i n
	for ((i = 0; i < 60; i += 1)); do
		for n in "${NODES[@]}"; do
			[ "$n" = "$2" ] && continue
			[ -n "$(msg_of "$n" "$1")" ] && return 0
		done
		sleep 1
	done
	return 1
}
# [rollout] each roll judged by its own diff file (rollout-<version>.yaml, backward compatible),
# not a trial: the fixture's min_cluster_size lets no follower pause for one (38b_rollout.sh tests
# the trial and the verdicts). Written in the origin's folder - only where there is one: a node
# without it is what W12 tests -, in each archive (mkzip), in the repository's first commit (W13)
DIFF_OK="compatible: true"
roll() {
	rh "docker exec -i $1 sh -c 'test -d $DIR && cat > $DIR/rollout-$2.yaml && chmod a+r $DIR/rollout-$2.yaml'" <<< "$DIFF_OK" 2>/dev/null || true
	q "$1" "insert into $HIST (source, source_type, version, msg) values ('${3:-roll}', 'Y', '$2', 'yt:roll')" >/dev/null
}
msg_of() { q "$1" "select msg from $HIST where target = '$(node_uuid "$1")' and version = '$2' order by id desc limit 1"; }
when_of() { q "$1" "select extract(epoch from executed_on) from $HIST where target = '$(node_uuid "$1")' and version = '$2' order by id desc limit 1"; }
op_msg() { q "$1" "select msg from $HIST where coalesce(target,'') = '' and version = '$2' and msg like 'yt:%' limit 1"; }
op_wait() { # op_wait <node> <version> <prefix>: until the operator's row says so
	local i
	for ((i = 0; i < 40; i += 2)); do case "$(op_msg "$1" "$2")" in "$3"*) return 0;; esac; sleep 2; done
	return 1
}
wait_msg() { # wait_msg <version> <message> <seconds> <node...>: until each says so; the ones that do not
	local v="$1" m="$2" t="$3" i n left; shift 3
	for ((i = 0; i < t; i += 2)); do
		left=""
		for n in "$@"; do case "$(msg_of "$n" "$v")" in "$m"*) ;; *) left="$left $n";; esac; done
		[ -z "$left" ] && return 0
		sleep 2
	done
	echo "$left"
	return 1
}
differing() { # differing <sql>: the nodes whose answer differs from the first's
	local n a first="" out=""
	for n in "${NODES[@]}"; do
		a="$(q "$n" "$1")"
		[ -n "$first" ] || first="$a"
		[ "$a" = "$first" ] || out="$out $n=$a"
	done
	echo "$out"
}
same_schema() {
	local d
	d="$(differing "select string_agg(column_name || ':' || data_type, ',' order by ordinal_position) from information_schema.columns where table_name = '$T'")"
	[ -z "$d" ] && ok "$1: the same schema on every node" || bad "$1: the schema differs:$d"
}
# drop what an earlier run left
clean() {
	local n
	for n in "${NODES[@]}"; do
		q "$n" "drop view if exists ${HIST}_check_groups; drop table if exists sw_cnt; drop function if exists sw_fn()" >/dev/null 2>&1
		q "$n" "drop function if exists public.yt_sge_request(text, text, text, text); drop function if exists public.yt_sge_rows(); drop function if exists public.yt_sge_file(text)" >/dev/null 2>&1
		q "$n" "drop table if exists $HIST, ${HIST}_check, ${HIST}_file, $T, $LOAD, sw_block, sw_only_one, sw_handed; drop function if exists public.yt_sge_roll() cascade" >/dev/null 2>&1
		q "$n" "do \$\$ begin if exists (select 1 from pg_roles where rolname = 'sw_ci') then drop owned by sw_ci; drop role sw_ci; end if; end \$\$" >/dev/null 2>&1
		rh "docker exec $n rm -rf $DIR $ZDIR $GDIR" 2>/dev/null
	done
}
rm_scripts() { local n; for n in "${NODES[@]}"; do rh "docker exec $n rm -f $DIR/$1" 2>/dev/null; done; }

# the helpers for sources the nodes do not share
mkzip() { # mkzip <file> <name>=<sql> ...: with each script's version's diff file ([rollout] above)
	python3 -I - "$DIFF_OK" "$@" <<'PY'
import re, sys, zipfile
with zipfile.ZipFile(sys.argv[2], 'w', zipfile.ZIP_DEFLATED) as z:
    for a in sys.argv[3:]:
        n, s = a.split('=', 1)
        z.writestr(n, s)
        m = re.match(r'V(\d+)_(\d+)__', n)
        if m:
            z.writestr(f"rollout-{m.group(1)}.{m.group(2)}.yaml", sys.argv[1] + "\n")
PY
}
put_file() { # put_file <node> <local file> <path on the node>
	rh "docker exec -i $1 sh -c 'mkdir -p $(dirname "$3") && cat > $3 && chmod -R a+rX $(dirname "$3")'" < "$2"
}
set_source() { # set_source "name=value; ...": through the sync path, and every node has them
	local e i n left want sql="select coalesce(string_agg(name || '=' || value, ';' order by name), '') from $YX_CFG where module='M'"
	e="$(sge_put "$1")"; [ -z "$e" ] || bad "module M $1: $e"
	want="$(q "$L" "$sql")"
	for ((i = 0; i < 40; i += 2)); do
		left=""
		for n in "${NODES[@]}"; do [ "$(q "$n" "$sql")" = "$want" ] || left=1; done
		# and their rows are read at most every 2 s
		[ -z "$left" ] && { sleep 3; return 0; }
		sleep 2
	done
	bad "module M did not reach every node"
}
row_note() { q "$1" "select coalesce(script_tag,'') || ' ' || coalesce(checksum,'') || ' ' || size from $HIST where target = '$(node_uuid "$1")' and version = '$2' order by id desc limit 1"; }
each_row_says() { # each_row_says <version> <text> -> the nodes whose row says otherwise
	local n out=""
	for n in "${NODES[@]}"; do [ "$(row_note "$n" "$1")" = "$2" ] || out="$out $n=[$(row_note "$n" "$1")]"; done
	echo "$out"
}
fresh_nodes() {
	await_cluster; L="$(leader)"
	FOLLOWERS=(); for n in "${VOTERS[@]}"; do [ "$n" = "$L" ] || FOLLOWERS+=("$n"); done
	O="${FOLLOWERS[0]}"; F="${FOLLOWERS[1]}"; G="${FOLLOWERS[2]}"; H="${FOLLOWERS[3]}"
}
ship_repo() { # ship_repo <node>: its own copy of the repository
	tar -C "$TMP" -cf "$TMP/repo.tar" repo
	# beside it, then moved in: a node whose turn it is must not find it half there
	rh "docker exec -i $1 sh -c 'rm -rf $GDIR.new $GDIR.old && mkdir -p $GDIR.new && tar -C $GDIR.new -xf - && chmod -R a+rX $GDIR.new && git config --system --add safe.directory \"*\" && { [ ! -e $GDIR ] || mv $GDIR $GDIR.old; } && mv $GDIR.new $GDIR'" < "$TMP/repo.tar"
}
check_row() { # check_row <node> <version> <yt:plan|yt:snapshot>: the operator's row -> its id
	q "$1" "insert into $HIST (source, source_type, version, msg) values ('check', 'Y', '$2', '$3') returning id"
}
check_wait() { # check_wait <node> <id> <seconds>: until the row is answered -> what it says
	local i m
	for ((i = 0; i < $3; i += 2)); do
		m="$(q "$1" "select msg from $HIST where id = $2")"
		case "$m" in yt:plan|yt:snapshot|yt:dump|"") ;; *) printf '%s' "$m"; return 0;; esac
		sleep 2
	done
	printf '%s' "$m"
	return 1
}
check_states() { # what each node's answer was, for a failure's message
	q "$1" "select node || ' ' || state from ${HIST}_check where history_id = $2 order by node" | tr '\n' ';'
}
ci_row() { # ci_row <node> <version> <msg> <script_tag>: a CI's row -> its id
	q "$1" "insert into $HIST (source, source_type, version, msg, script_tag) values ('ci', 'Y', '$2', '$3', '$4') returning id"
}
sge_end() { # module M's rows and what the part made gone, then its count
	e="$(cw_retry "delete from $YX_CFG where module='M' or (module='C' and name = 'sge_all_at_once')")"
	[ -z "$e" ] || bad "removing module M: $e"
	clean
	summary
}

await_cluster
L="$(leader)"
[ -n "$L" ] || { bad "no leader"; summary; }
clean
script "placeholder.txt" "not a script"
for n in "${NODES[@]}"; do q "$n" "create table if not exists $T (id int primary key, v text)" >/dev/null; done

# a follower to start from, and followers to do things to: never the leader
FOLLOWERS=()
for n in "${VOTERS[@]}"; do [ "$n" = "$L" ] || FOLLOWERS+=("$n"); done
O="${FOLLOWERS[0]}"; F="${FOLLOWERS[1]}"; G="${FOLLOWERS[2]}"; H="${FOLLOWERS[3]}"
echo "  leader $L, origin $O, others $F $G $H"

echo "-- W2 a bad setting is refused"
e="$(sge_put 'db_host=elsewhere')"
case "$e" in *"not set here"*) ok "W2 db_host in module M refused";; *) bad "W2 db_host in module M: [$e]";; esac
e="$(cfg_put sge_config 'source_dir=/x')"
case "$e" in *"module M"*) ok "W2d the old C row refused, saying where it went";; *) bad "W2d [$e]";; esac
e="$(sge_put 'no_such_setting=1')"
case "$e" in *"no setting of sge"*) ok "W2b an unknown setting refused";; *) bad "W2b an unknown setting: [$e]";; esac
check "W2c nothing applied" "off" "$(info "$L" E sge)"

echo "-- W1 the table and its trigger"
e="$(sge_put "source_dir=$DIR")"
[ -z "$e" ] || bad "W1 module M: $e"
left=""
for ((i = 0; i < 90; i += 3)); do
	left=""
	for n in "${NODES[@]}"; do
		[ "$(q "$n" "select count(*) from pg_trigger where tgname = 'yt_sge_roll' and tgrelid = to_regclass('$HIST')")" = "1" ] || left="$left $n"
	done
	[ -z "$left" ] && break
	sleep 3
done
[ -z "$left" ] && ok "W1 the history table and its trigger on every node" || bad "W1 not on:$left"
check "W1b the worker says so" "idle" "$(info "$L" E sge)"
