#!/usr/bin/env bash
# SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
#
# yt-lite end to end: lite nodes of each kind linked to a real YT Cluster - three nodes of the
# published image dbinvent/yt (e2e/compose.yml), ytserv in each - the way an operator links
# them, and rows crossing both ways. GitHub Actions runs it (.github/workflows/e2e.yml) with the
# binaries built for line coverage. By hand, from the repository's root:
#
#   make -C ytpgc PG_CONFIG=...                     the extension, for the lite node's PostgreSQL
#   cargo build -p yt-core -p yt-turso-load         yt-lite and the Turso application
#   cargo build --manifest-path yt-sqlite/Cargo.toml --target-dir target
#   YT_LITE_EXT_SO=$PWD/ytpgc/yt_cluster....so PG_BIN=/usr/lib/postgresql/16/bin e2e/run.sh
#
# It needs Docker, and the cluster's node names in /etc/hosts at their fixed addresses
# (172.29.121.11 yt1, .12 yt2, .13 yt3), so this host reaches them as the nodes reach each other:
# written with sudo where it asks no password (CI), else put there once by hand - the run never
# prompts. E2E_KEEP=1 leaves the cluster up.
#
# E2E_SMOKE=1 stops after L4: the cluster, TLS, a lite node approved, rows down and up - a quick run.
#
# ## What is asserted
#
# C1 the cluster elects a leader on its first start
# C2 the secret store and TLS come on as an operator turns them on: genesis on the leader,
#    every node approved and holding its certificate, TLS between members required; the
#    cluster's CA, the root a lite node pins, printed by `ytctl --skv-status`
# L1 yt-lite beside a PostgreSQL with the extension: the cluster holds its CA for approval and
#    refuses it until then, yt-lite saying the line to run; an approval naming another key is
#    refused; approved, its CA is countersigned, its calls are TLS, it is told the az `top`
#    and is in no roster
# L2 a plaintext Link call to a cluster node is refused: TLS lets a lite node in
# L3 down: a row of a routed table reaches yt-lite; one of a table with no az rule does not;
#    one of a routed table it does not have is skipped there and counted
# L4 up: a row yt-lite commits reaches every node; its row of a table with no az rule is not
#    taken
# L5 a restart of yt-lite keeps its CA: rows cross again, no approval asked again
# L6 the cluster's leader stops: another is elected, rows cross both ways through the nodes
#    left; the stopped node comes back and catches up what was written while it was away
# L7 a table syncs by its A row: with none nothing comes down; with one, the next row does
# S1 SQLite: the yt-sqlite extension loaded into a SQLite file, linked by yt_link and approved:
#    a row comes down, one goes up
# T1 Turso: yt-turso-load, an application on Turso with the lite node inside it, approved, runs
#    its load; stopped, its tables are the cluster's, row for row
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
LITE_BIN="${YT_LITE_BIN:-$ROOT/target/debug/yt-lite}"
TURSO_BIN="${YT_TURSO_LOAD_BIN:-$ROOT/target/debug/yt-turso-load}"
SQLITE_EXT="${YT_SQLITE_EXT:-$ROOT/target/debug/libyt.so}"
EXT_SO="${YT_LITE_EXT_SO:?YT_LITE_EXT_SO: the extension built for the PostgreSQL of PG_BIN, make -C ytpgc}"
PG_BIN="${PG_BIN:-$(pg_config --bindir)}"
PY="${E2E_PYTHON:-python3}"
WORK="${E2E_WORK:-$(mktemp -d /tmp/yt-e2e.XXXXXX)}"
SOCK=/tmp/ytl-e2e   # a socket's path has room for 107 bytes: short
PORT=5499
CFG=public.yt_config
NODES=(yt1 yt2 yt3)
# [license] the suites' test license (tests/license.sh: GitHub's secret YT_TEST_LICENSE): no limits
. "$ROOT/tests/license.sh"
LIC_SQL="$(license_sql "$CFG")"
LUUID=dddddddd-dddd-4ddd-8ddd-dddddddddddd
TUUID=eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee
ACCOUNTS=20
TX=30
mkdir -p "$WORK"

PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); echo "  ok   $*"; }
bad() { FAIL=$((FAIL + 1)); echo "  FAIL $*"; }
check() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: expected [$2], got [$3]"; fi; }
# COMPOSE: the compose command, `docker compose` when unset (a standalone docker-compose binary
# where the Docker CLI has no compose plugin)
dc() { ${COMPOSE:-docker compose} -f "$HERE/compose.yml" -p yte2e "$@"; }

LPID=""; SPID=""; TPID=""
stop_pid() { # stop_pid <pid>: SIGTERM, a clean exit - an instrumented binary writes its counts then
	[ -n "$1" ] || return 0
	kill -TERM "$1" 2>/dev/null || return 0
	for _ in $(seq 1 100); do kill -0 "$1" 2>/dev/null || return 0; sleep 0.1; done
	kill -KILL "$1" 2>/dev/null || true
}
finish() {
	stop_pid "$LPID"; stop_pid "$SPID"; stop_pid "$TPID"
	"$PG_BIN/pg_ctl" -D "$WORK/pg" -m fast stop >/dev/null 2>&1 || true
	if [ "$FAIL" -gt 0 ] || [ "${E2E_LOGS:-}" = 1 ]; then
		for n in "${NODES[@]}"; do echo "── docker logs $n (tail)"; docker logs --tail 40 "$n" 2>&1; done
		for f in "$WORK"/*.log; do [ -f "$f" ] && { echo "── $f (tail)"; tail -40 "$f"; }; done
	fi
	[ "${E2E_KEEP:-}" = 1 ] || dc down -v >/dev/null 2>&1 || true
}
trap finish EXIT
# a run stopped (a time limit's TERM, Ctrl-C) cleans up as one that ends: the cluster taken down
trap 'exit 143' TERM
trap 'exit 130' INT
summary() {
	echo "== e2e: $PASS passed, $FAIL failed"
	[ "$FAIL" = 0 ]
	exit $?
}

# ── the cluster's nodes ─────────────────────────────────────────────────────
q() { # q <node> <sql>: psql on the node, database postgres
	printf '%s\n' "$2" | docker exec -i -u postgres -e PGOPTIONS='-c lock_timeout=30s' "$1" psql -tAq -d postgres 2>/dev/null
}
qe() { # qe <node> <sql>: q, with psql's errors in the output
	printf '%s\n' "$2" | docker exec -i -u postgres -e PGOPTIONS='-c lock_timeout=30s' "$1" psql -tAq -d postgres 2>&1
}
json_get() { # the value of the row named $1 in yt_info's JSON on stdin
	"$PY" -c '
import json, sys
try: rows = json.load(sys.stdin)
except Exception: sys.exit(0)
for r in rows:
    if r.get("name") == sys.argv[1]: print(r.get("value", "")); break' "$1"
}
info() { # info <node> <letters> [name]
	local j; j="$(q "$1" "select yt_info('$2')")"
	if [ -z "${3:-}" ]; then printf '%s' "$j"; else printf '%s' "$j" | json_get "$3"; fi
}
secret_of() { echo "yt-lite-e2e-$1"; }   # compose.yml's SECRET of each node
yx() { # ytctl on a node, with its app key, as its operator runs it - 240 s at most: a call the node
	# never answers (a genesis on a starved host) fails, and the loop around it asks again; killed 10 s
	# after: docker passes the TERM on to ytctl, which a call stuck in it ignores. One over 30 s is
	# written to yx-slow.log (its seconds, the node, the arguments)
	local n="$1" t0=$SECONDS out; shift
	out="$(timeout -k 10 240 docker exec -i -u postgres -e SECRET="$(secret_of "$n")" "$n" ytctl -U postgres -d postgres -t "$CFG" "$@" 2>&1)"
	[ $((SECONDS - t0)) -gt 30 ] && echo "$((SECONDS - t0)) s  $n  $*" >> "$WORK/yx-slow.log"
	printf '%s\n' "$out"
}
leader() { # the node that says it leads; none: empty
	local n
	for n in "${@:-${NODES[@]}}"; do case "$(info "$n" O cluster 2>/dev/null)" in *Leader) echo "$n"; return 0 ;; esac; done
}
await_leader() { # await_leader [nodes...]: L set to the leader, status 1 after 4 minutes without one
	for _ in $(seq 1 80); do L="$(leader "$@")"; [ -n "$L" ] && return 0; sleep 3; done
	return 1
}
cfg_push() { # cfg_push <name> <module> <value>: a config row written on the leader, for every node
	q "$L" "begin; delete from $CFG where module='$2' and name='$1';
	        insert into $CFG (name,module,value) values ('$1','$2','$3'); select yt_complete(true); commit;" >/dev/null
}
wrote() { # wrote <node> <what> <sql>: a cluster write, its errors said as a failed check
	local o; o="$(qe "$1" "$3")"
	case "$o" in *ERROR*|*FATAL*) bad "$2: $(printf '%s\n' "$o" | grep -m1 -E 'ERROR|FATAL')" ;; esac
}
row_on() { # row_on <value> <id> <nodes...>: how many of the nodes hold t_lite's row id with that value
	local v="$1" id="$2" c=0 n; shift 2
	for n in "$@"; do [ "$(q "$n" "select v from t_lite where id=$id")" = "$v" ] && c=$((c + 1)); done
	echo "$c"
}
until_true() { # until_true <seconds> <command...>
	local t="$1" i; shift
	for ((i = 0; i < t; i += 2)); do "$@" && return 0; sleep 2; done
	"$@"
}

echo "== yt-lite e2e: the cluster above from ${YT_IMAGE:-dbinvent/yt:1.21}, work in $WORK"
# a cluster a stopped run left behind is taken down first: every run starts from fresh nodes
dc down -v >/dev/null 2>&1 || true
dc up -d --quiet-pull || { bad "docker compose up"; summary; }

# ── C1 the first start ──────────────────────────────────────────────────────
for n in "${NODES[@]}"; do
	for _ in $(seq 1 120); do [ "$(q "$n" "select count(*) from $CFG where module='C' and name='cluster'")" = 1 ] && break; sleep 2; done
done
await_leader && ok "C1 the cluster elected $L on its first start" || { bad "C1 no leader in 4 minutes"; summary; }
# this host reaches the nodes by their names, as they reach each other: their certificates and
# the addresses the cluster gives out name them so - each at its fixed address (compose.yml), in
# /etc/hosts. Where sudo asks no password (a CI runner) the lines are written here; elsewhere this
# fails, never prompting: the lines go in once, by hand (the message says them)
want=""; for i in 1 2 3; do want+="172.29.121.1$i yt$i"$'\n'; done
hosts_ok() { local i; for i in 1 2 3; do [ "$(getent hosts "yt$i" | awk '{print $1; exit}')" = "172.29.121.1$i" ] || return 1; done; }
if ! hosts_ok; then
	if sudo -n true 2>/dev/null; then
		sudo -n sed -i -E '/[[:space:]]yt[123]$/d' /etc/hosts && printf '%s' "$want" | sudo -n tee -a /etc/hosts >/dev/null
	fi
	hosts_ok || { bad "C1 this host does not reach the nodes by name: /etc/hosts needs, once (as root, any older yt1..yt3 lines out): $(tr '\n' ';' <<< "$want")"; summary; }
fi
HOSTS="http://yt1:7421,http://yt2:7421,http://yt3:7421"

# The az `top`, the tables, the routing - written on every node with the config table's
# trigger off, then the documented synchronized restart: a table's A row and the az are read
# when ytserv starts. Its WAL goes with the restart, as yt-cluster-lite/tests' restart_all does: no
# write has crossed yet, and a node restarted on an old WAL re-issues sub-term 1 under it.
CFG_AZ="$(docker exec yt1 ytctl --encode-table-cfg "az=top" 2>/dev/null | tail -1)"
[ -n "$CFG_AZ" ] || { bad "ytctl --encode-table-cfg az=top printed nothing"; summary; }
reg() { # reg <schema.table> <A value>: the capture triggers and the A row, as yt_setup puts them
	local t="${1//./_}"
	echo "create trigger zytsync_${t}_trigger after insert or update or delete on $1 for each row execute procedure yt_synchronize();
	      create trigger zytsynct_${t} after truncate on $1 for each statement execute procedure yt_synchronize();
	      delete from $CFG where module='A' and name='$1'; insert into $CFG (name,module,value) values ('$1','A','$2');"
}
for n in "${NODES[@]}"; do
	z=""; for p in "${NODES[@]}"; do z+="insert into $CFG (name,module,value) values ('$(docker exec yt1 yt-node uuid "$p")','Z','top');"; done
	o="$(qe "$n" "begin;
		alter table $CFG disable trigger user;
		create table t_lite (id bigint primary key, v text);
		create table t_other (id bigint primary key, v text);
		create table t_plain (id bigint primary key, v text);
		create table t_nosync (id bigint primary key, v text);
		create schema s_a;
		create table s_a.accounts (aid int primary key, abalance int not null default 0, filler text not null);
		create table s_a.history (hid bigint primary key, aid int not null, delta int not null, mtime timestamptz not null);
		insert into s_a.accounts select i, 0, md5(i::text || 's_a') from generate_series(1, $ACCOUNTS) i;
		$(reg public.t_lite "$CFG_AZ") $(reg public.t_other "$CFG_AZ") $(reg public.t_nosync "$CFG_AZ") $(reg public.t_plain "")
		$(reg s_a.accounts "$CFG_AZ") $(reg s_a.history "$CFG_AZ")
		delete from $CFG where module='C' and name in ('az','fs_sync');
		insert into $CFG (name,module,value) values ('az','C','top'), ('fs_sync','C','false');
		$LIC_SQL
		delete from $CFG where module='Z';
		$z insert into $CFG (name,module,value) values ('top.tier','Z','0');
		alter table $CFG enable trigger user;
		commit;")"
	case "$o" in *ERROR*|*FATAL*) bad "C1 the tables and the az on $n: $(printf '%s\n' "$o" | grep -m1 -E 'ERROR|FATAL')" ;; esac
done
# every ytserv stopped (the pid the image keeps), its WAL and position row gone inside the 5 s
# the image waits before it starts ytserv again: all three come back together, as a cold start
# needs
for n in "${NODES[@]}"; do
	docker exec "$n" sh -c "kill \$(cat /run/ytserv.pid); sleep 1
		find /var/lib/postgresql/yt-cluster -mindepth 1 -maxdepth 1 ! -name setup.done -exec rm -rf {} +
		psql -U postgres -d postgres -qAt -c \"begin; alter table $CFG disable trigger user;
			delete from $CFG where module='C' and name='least'; alter table $CFG enable trigger user; commit;\"" >/dev/null 2>&1 &
done
wait
sleep 8
await_leader && ok "C1 after the synchronized restart $L leads, the az and the tables read" \
	|| { bad "C1 no leader after the synchronized restart"; summary; }

# ── C2 the secret store and TLS ─────────────────────────────────────────────
mk_of() { info "$1" J mk; }
cfg_push skv C true
cfg_push skv_secrets C true
for _ in $(seq 1 30); do
	seen=""; for n in "${NODES[@]}"; do case "$(mk_of "$n")" in "none - "*|v*) ;; *) seen+=" $n" ;; esac; done
	[ -z "$seen" ] && break; sleep 2
done
g=""
for _ in $(seq 1 20); do
	g="$(yx "$L" --skv-genesis)"
	case "$g" in *"master key v1 made"*|*"already at master key v1"*) break ;; esac
	sleep 3
done
case "$g" in *"master key v1 made"*|*"already at master key v1"*) ok "C2 genesis on the leader $L: master key v1" ;;
	*) bad "C2 genesis on $L: $(echo "$g" | tail -1)"; summary ;; esac
all_hold() { local n; for n in "${NODES[@]}"; do case "$(mk_of "$n")" in "v1 held"*) ;; *) return 1 ;; esac; done; }
for ((i = 0; i < 240; i += 4)); do
	all_hold && break
	now="$(q "$L" "select extract(epoch from now())::bigint")"
	while read -r u val; do
		[ -n "$u" ] || continue
		exp="$(printf '%s' "$val" | cut -d: -f3)"
		# a challenge with under 30 s left is waited out: it rotates at its expiry
		[ -n "$exp" ] && [ -n "$now" ] && [ $((exp - now)) -ge 30 ] || continue
		yx "$L" --skv-approve "$u" --yes >/dev/null
	done <<< "$(q "$L" "select name || ' ' || value from $CFG where module='J' and value like 'pending:%'")"
	sleep 4
done
all_hold && ok "C2 every node approved: all hold master key v1" || { bad "C2 not every node holds v1"; summary; }
cfg_push peer_tls C true
all_tls() { local n; for n in "${NODES[@]}"; do case "$(info "$n" J peer_tls)" in *"certificates v1"*) ;; *) return 1 ;; esac; done; }
until_true 120 all_tls && ok "C2 every node holds its certificate of v1" || bad "C2 not every node holds its certificate"
until_true 120 eval '[[ "$(info "$L" X peer_tls)" == "TLS between members required:"* ]]' \
	&& ok "C2 the cluster requires TLS between members" || bad "C2 TLS not required: $(info "$L" X peer_tls)"
CAV="$(q "$L" "select yt_info('X')" | "$PY" -c '
import json, sys
try: rows = json.load(sys.stdin)
except Exception: sys.exit(0)
v = [int(r["name"][4:]) for r in rows if r.get("name", "").startswith("@ca/") and r["name"][4:].isdigit()]
print(max(v) if v else "")')"
ROOT_CA="$(info "$L" X "@ca/$CAV")"
case "$ROOT_CA" in SHA256:*) ;; *) bad "C2 the leader holds no CA (@ca/$CAV: [$ROOT_CA])"; summary ;; esac
case "$(yx "$L" --skv-status)" in *"ca v$CAV = $ROOT_CA"*) ok "C2 ytctl --skv-status prints the cluster's CA v$CAV: $ROOT_CA" ;;
	*) bad "C2 --skv-status does not print ca v$CAV = $ROOT_CA" ;; esac

# ── the lite node: yt-lite beside a PostgreSQL of this host ─────────────────
lq() { "$PG_BIN/psql" -h "$SOCK" -p "$PORT" -U postgres -d appdb -tAq -c "$1" 2>/dev/null; }
lqe() { "$PG_BIN/psql" -h "$SOCK" -p "$PORT" -U postgres -d appdb -tAq -c "$1" 2>&1; }
lt() { lq "select yt_info('I')" | json_get "$1"; }
lwrote() { local o; o="$(lqe "$2")"; case "$o" in *ERROR*|*FATAL*) bad "$1: $(printf '%s\n' "$o" | grep -m1 -E 'ERROR|FATAL')" ;; esac; }
pend() { q "$L" "select count(*) from $CFG where module='J' and name='$1' and value like 'pending:%'"; }
approve() { # approve <uuid> <fingerprint> <what>: on the leader, as the operator does
	local o; o="$(yx "$L" --skv-approve "$1" --fingerprint "$2" --yes)"
	case "$o" in *"Approved - "*) ok "$3: approved on the leader" ;; *) bad "$3: the approval failed: $(echo "$o" | tail -2 | tr '\n' ' ')" ;; esac
}
start_lite() { # start_lite <log>
	"$LITE_BIN" --db "postgresql://postgres@localhost/appdb?host=$SOCK&port=$PORT" --uuid "$LUUID" >"$1" 2>&1 &
	LPID=$!
}

mkdir -p "$SOCK"
"$PG_BIN/initdb" -A trust -U postgres -E UTF8 --no-locale -D "$WORK/pg" >"$WORK/initdb.log" 2>&1 || { bad "initdb"; summary; }
cat > "$WORK/pg/postgresql.auto.conf" <<EOF
port = $PORT
listen_addresses = ''
unix_socket_directories = '$SOCK'
shared_preload_libraries = '$EXT_SO'
max_prepared_transactions = 20
fsync = off
yt.node = '$LUUID'
EOF
"$PG_BIN/pg_ctl" -w -t 60 -D "$WORK/pg" -l "$WORK/pg.log" start >/dev/null || { bad "the lite node's PostgreSQL did not start"; summary; }
"$PG_BIN/psql" -h "$SOCK" -p "$PORT" -U postgres -d postgres -qAt -c "create database appdb" >/dev/null
# the extension's script, as CREATE EXTENSION runs it, its C functions bound to the library
# built here (yt-core tests/fixture does the same)
EXT_SQL="$(ls "$ROOT"/ytpgc/yt_cluster--*.sql | grep -vE 'yt_cluster--[0-9.]+--' | head -1)"   # not an update script
sed -e '/^\\echo/d' -e '/pg_extension_config_dump/d' -e "s|MODULE_PATHNAME|$EXT_SO|g" -e 's|@extschema@|public|g' "$EXT_SQL" \
	| "$PG_BIN/psql" -h "$SOCK" -p "$PORT" -U postgres -d appdb -qAt -v ON_ERROR_STOP=1 >"$WORK/ext.log" 2>&1 \
	|| { bad "the extension's script in appdb: $(tail -2 "$WORK/ext.log")"; summary; }
lq "insert into $CFG (name,module,value) values ('upper','L','$HOSTS'), ('upper_root','L','$ROOT_CA'),
	('cluster_db','L','postgres'), ('key_dir','L','$WORK/key-lite'), ('lang','L','en')" >/dev/null
start_lite "$WORK/yt-lite-1.log"
until_true 120 eval '[ -n "$(lt ca_fingerprint)" ]'
FP="$(lt ca_fingerprint)"
[ -n "$FP" ] || { bad "L1 yt-lite did not come up: $(tail -5 "$WORK/yt-lite-1.log" | tr '\n' ' ')"; summary; }
lq "create table t_lite (id bigint primary key, v text); select yt_setup('public.t_lite');
    create table t_plain (id bigint primary key, v text); select yt_setup('public.t_plain');
    create table t_nosync (id bigint primary key, v text);" >/dev/null
check "L1 yt_setup put its trigger on t_lite" "1" \
	"$(lq "select count(*) from pg_trigger where tgrelid='public.t_lite'::regclass and tgname like 'zytsync%' and tgname not like 'zytsynct%'")"

# ── L1 approved, countersigned, TLS ─────────────────────────────────────────
until_true 90 eval '[ "$(pend "$LUUID")" -ge 1 ] 2>/dev/null'
check "L1 the leader holds yt-lite's CA for approval" "1" "$(pend "$LUUID")"
until_true 30 grep -aq "awaits approval" "$WORK/yt-lite-1.log"
case "$(grep -a 'awaits approval' "$WORK/yt-lite-1.log" | tail -1)" in *"--skv-approve $LUUID --fingerprint $FP"*)
		ok "L1 yt-lite is refused until approved, and says the line to run" ;;
	*) bad "L1 yt-lite logged no refusal naming --skv-approve $LUUID --fingerprint $FP" ;; esac
other="$(info "$L" X @ca/1)"
[ -n "$other" ] && [ "$other" != "$FP" ] || other="SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
# the pending J row rotates as its challenge expires (yt-lite asks again every 10 s): an answer that
# it expired, or that none is pending yet, is asked again - for 30 s
for _ in $(seq 1 10); do
	ans="$(yx "$L" --skv-approve "$LUUID" --fingerprint "$other" --yes)"
	case "$ans" in *"challenge expired"*|*"No pending join"*) sleep 3 ;; *) break ;; esac
done
case "$ans" in
	*"The pending J row of $LUUID names the key $FP, not $other - not approved"*) ok "L1 an approval naming another key is refused" ;;
	*) bad "L1 an approval naming another key was not refused as it should be: $(tail -2 <<< "$ans" | tr '\n' ' ')" ;; esac
check "L1 ...and approved nothing (no K ca:$LUUID)" "0" "$(q "$L" "select count(*) from $CFG where module='K' and name='ca:$LUUID'")"
approve "$LUUID" "$FP" "L1 yt-lite's CA"
until_true 120 eval '[[ "$(lt link_tls)" == *"calls are TLS"* ]]' \
	&& ok "L1 yt-lite's CA is countersigned: $(lt link_tls)" || bad "L1 not countersigned: $(lt link_tls)"
check "L1 the leader recorded the approval (K ca:$LUUID)" "$FP" "$(q "$L" "select value from $CFG where module='K' and name='ca:$LUUID'")"
until_true 60 eval '[[ "$(lt az)" == "top - "* ]]' && ok "L1 yt-lite is told the az it shares: $(lt az)" || bad "L1 yt_info az: [$(lt az)]"
roster=0; for n in "${NODES[@]}"; do r="$(q "$n" "select count(*) from $CFG where module='N' and name='$LUUID'")"; roster=$((roster + ${r:-0})); done
check "L1 ...and it is in no roster" "0" "$roster"

# ── L2 plaintext refused ────────────────────────────────────────────────────
UR=""; for n in "${NODES[@]}"; do [ "$n" = "$L" ] || { UR="$n"; break; }; done
if "$PY" -c 'import grpc' 2>/dev/null; then
	o="$("$PY" - "$UR" <<'EOF' 2>&1
import grpc, sys
f = grpc.insecure_channel(sys.argv[1] + ':7421').unary_unary('/link.Link/fetch',
    request_serializer=lambda x: x, response_deserializer=lambda x: x)
try:
    f(b'', timeout=10); print('OK')
except grpc.RpcError as e:
    print(e.code().name, (e.details() or '')[:200])
EOF
)"
	case "$o" in PERMISSION_DENIED*peer_tls*) ok "L2 a plaintext Link fetch to $UR is refused" ;; *) bad "L2 a plaintext fetch to $UR: $o" ;; esac
else
	bad "L2 no grpc module for $PY (pip install grpcio; E2E_PYTHON names the interpreter)"
fi

# ── L3 down ─────────────────────────────────────────────────────────────────
lite_row() { lq "select v from t_lite where id=$1"; }
wrote "$L" "L3 the cluster's write to t_plain" "begin; insert into t_plain values (1,'cluster-only'); select yt_complete(true); commit;"
wrote "$L" "L3 the cluster's write to t_other" "begin; insert into t_other values (1,'not-there'); select yt_complete(true); commit;"
wrote "$L" "L3 the cluster's write to t_lite" "begin; insert into t_lite values (1,'from-top'); select yt_complete(true); commit;"
until_true 90 eval '[ "$(lite_row 1)" = from-top ]'
check "L3 a row the cluster committed reached yt-lite" "from-top" "$(lite_row 1)"
check "L3 a row of a table with no az rule did not cross" "0" "$(lq "select count(*) from t_plain")"
nh="$(lt rows_not_held_here)"; ns="$(lt rows_not_synced_here)"
check "L3 a row of a routed table yt-lite does not have was skipped, and counted" "1" "$(( ${nh:-0} + ${ns:-0} ))"
check "L3 ...and is no error" "" "$(lt apply_error)"

# ── L4 up ───────────────────────────────────────────────────────────────────
lwrote "L4 yt-lite's write" "begin; insert into t_lite values (2,'from-lite'); select yt_complete(true); commit;"
until_true 90 eval '[ "$(row_on from-lite 2 "${NODES[@]}")" = 3 ]'
check "L4 a row yt-lite committed reached every node" "3" "$(row_on from-lite 2 "${NODES[@]}")"
until_true 30 eval '[ "$(lt outbox)" = 0 ]'
check "L4 ...and left its outbox" "0" "$(lt outbox)"
lwrote "L4 yt-lite's write to t_plain" "begin; insert into t_plain values (9,'lite-only'); select yt_complete(true); commit;"
lwrote "L4 yt-lite's next write" "begin; insert into t_lite values (5,'after-plain'); select yt_complete(true); commit;"
until_true 90 eval '[ "$(row_on after-plain 5 "${NODES[@]}")" = 3 ]'
check "L4 yt-lite's next row arrived (the one before it was passed)" "3" "$(row_on after-plain 5 "${NODES[@]}")"
plain=0; for n in "${NODES[@]}"; do r="$(q "$n" "select count(*) from t_plain where id=9")"; plain=$((plain + ${r:-0})); done
check "L4 its row of a table with no az rule was taken on no node" "0" "$plain"

# E2E_SMOKE=1: C1 to L4 alone - the cluster up, its secret store and TLS, a lite node approved, a
# row down and one up: the publish pre-test's quick run (yt-test-e2e.sh's smoke step)
if [ "${E2E_SMOKE:-}" = 1 ]; then echo "== smoke: C1 to L4 (E2E_SMOKE=1)"; summary; fi

# ── L5 a restart keeps the CA ───────────────────────────────────────────────
stop_pid "$LPID"; LPID=""
start_lite "$WORK/yt-lite-2.log"
until_true 60 eval '[ -n "$(lt ca_fingerprint)" ]'
check "L5 yt-lite restarted with the same CA" "$FP" "$(lt ca_fingerprint)"
wrote "$L" "L5 the cluster's write" "begin; insert into t_lite values (3,'after-restart'); select yt_complete(true); commit;"
lwrote "L5 yt-lite's write" "begin; insert into t_lite values (4,'up-after-restart'); select yt_complete(true); commit;"
until_true 90 eval '[ "$(lite_row 3)" = after-restart ] && [ "$(row_on up-after-restart 4 "${NODES[@]}")" = 3 ]'
check "L5 after the restart a row comes down" "after-restart" "$(lite_row 3)"
check "L5 ...and one goes up" "3" "$(row_on up-after-restart 4 "${NODES[@]}")"
check "L5 ...with no approval asked again" "0" "$(pend "$LUUID")"
check "L5 ...and no refusal since the restart" "0" "$(grep -ac 'awaits approval' "$WORK/yt-lite-2.log")"

# ── L6 the leader stops ─────────────────────────────────────────────────────
OLD="$L"; LEFT=(); for n in "${NODES[@]}"; do [ "$n" = "$OLD" ] || LEFT+=("$n"); done
dc stop "$OLD" >/dev/null 2>&1
await_leader "${LEFT[@]}" && ok "L6 the leader $OLD stopped: $L leads" || { bad "L6 no leader among ${LEFT[*]}"; summary; }
wrote "$L" "L6 the new leader's write" "begin; insert into t_lite values (6,'leader-down'); select yt_complete(true); commit;"
lwrote "L6 yt-lite's write" "begin; insert into t_lite values (7,'up-leader-down'); select yt_complete(true); commit;"
until_true 120 eval '[ "$(lite_row 6)" = leader-down ] && [ "$(row_on up-leader-down 7 "${LEFT[@]}")" = 2 ]'
check "L6 a row comes down through the nodes left" "leader-down" "$(lite_row 6)"
check "L6 ...and one goes up to both" "2" "$(row_on up-leader-down 7 "${LEFT[@]}")"
dc start "$OLD" >/dev/null 2>&1
until_true 180 eval '[ "$(row_on leader-down 6 "$OLD")" = 1 ] && [ "$(row_on up-leader-down 7 "$OLD")" = 1 ]'
check "L6 $OLD came back and caught up the cluster's row" "1" "$(row_on leader-down 6 "$OLD")"
check "L6 ...and yt-lite's" "1" "$(row_on up-leader-down 7 "$OLD")"
await_leader || true

# ── L7 a table syncs by its A row ───────────────────────────────────────────
check "L7 t_nosync is on yt-lite with no A row" "0" "$(lq "select count(*) from $CFG where module='A' and name='public.t_nosync'")"
ns0="$(lt rows_not_synced_here)"
wrote "$L" "L7 the cluster's write to t_nosync" "begin; insert into t_nosync values (1,'no A row there'); select yt_complete(true); commit;"
wrote "$L" "L7 the cluster's next write to t_lite" "begin; insert into t_lite values (91,'after nosync'); select yt_complete(true); commit;"
until_true 90 eval '[ "$(lite_row 91)" = "after nosync" ]'
check "L7 the row after it came down" "after nosync" "$(lite_row 91)"
check "L7 ...and t_nosync took nothing" "0" "$(lq "select count(*) from t_nosync")"
[ "$(lt rows_not_synced_here)" -gt "${ns0:-0}" ] 2>/dev/null && ok "L7 ...counted: rows_not_synced_here $(lt rows_not_synced_here)" \
	|| bad "L7 rows_not_synced_here did not grow: [$ns0] -> [$(lt rows_not_synced_here)]"
lq "begin; alter table $CFG disable trigger user; insert into $CFG (name,module,value) values ('public.t_nosync','A','');
    alter table $CFG enable trigger user; commit;" >/dev/null
sleep 3   # yt-lite reads the A rows again after 2 s
wrote "$L" "L7 the cluster's write to t_nosync, its A row there" "begin; insert into t_nosync values (2,'A row there'); select yt_complete(true); commit;"
until_true 90 eval '[ "$(lq "select v from t_nosync where id=2")" = "A row there" ]'
check "L7 with its A row, the next row came down" "A row there" "$(lq "select v from t_nosync where id=2")"
stop_pid "$LPID"; LPID=""

# ── S1 SQLite ───────────────────────────────────────────────────────────────
# the extension links a database file inside the process that loaded it: a Python driver
# (e2e/sqlite_leaf.py) holds it, and this script talks to it by files in its directory
if [ -f "$SQLITE_EXT" ]; then
	SD="$WORK/sqlite"; mkdir -p "$SD"
	"$PY" "$HERE/sqlite_leaf.py" "$SQLITE_EXT" "$SD" "$HOSTS" "$ROOT_CA" >"$WORK/sqlite.log" 2>&1 &
	SPID=$!
	until_true 60 test -s "$SD/linked"
	read -r SUUID SFP < "$SD/linked" 2>/dev/null || true
	if [ -n "${SFP:-}" ]; then
		until_true 60 eval '[ "$(pend "$SUUID")" -ge 1 ] 2>/dev/null'
		approve "$SUUID" "$SFP" "S1 the SQLite file's CA"
		until_true 120 test -f "$SD/tls" && ok "S1 the SQLite file's link is TLS" || bad "S1 the link did not turn TLS: $(cat "$SD/status" 2>/dev/null)"
		wrote "$L" "S1 the cluster's write" "begin; insert into t_lite values (21,'to-sqlite'); select yt_complete(true); commit;"
		until_true 90 test -f "$SD/down" && ok "S1 a row the cluster committed reached the SQLite file" || bad "S1 nothing came down: $(cat "$SD/status" 2>/dev/null)"
		until_true 90 eval '[ "$(row_on from-sqlite 22 "${NODES[@]}")" = 3 ]'
		check "S1 a row the SQLite file committed reached every node" "3" "$(row_on from-sqlite 22 "${NODES[@]}")"
	else
		bad "S1 the SQLite file did not link: $(tail -3 "$WORK/sqlite.log" | tr '\n' ' ')"
	fi
	touch "$SD/stop"; for _ in $(seq 1 50); do kill -0 "$SPID" 2>/dev/null || break; sleep 0.2; done
	stop_pid "$SPID"; SPID=""
else
	bad "S1 no yt-sqlite extension at $SQLITE_EXT (YT_SQLITE_EXT)"
fi

# ── T1 Turso ────────────────────────────────────────────────────────────────
TD="$WORK/turso"; mkdir -p "$TD/w"
"$TURSO_BIN" init --db "$TD/postgres.db" --rows 0 --accounts "$ACCOUNTS" --schemas s_a >"$WORK/turso-init.log" 2>&1 \
	|| { bad "T1 yt-turso-load init: $(tail -2 "$WORK/turso-init.log")"; summary; }
"$TURSO_BIN" run --db "$TD/postgres.db" --dir "$TD/w" --uuid "$TUUID" --upper "$HOSTS" --root "$ROOT_CA" \
	--cluster-db postgres --schema s_a --tx "$TX" --key-dir "$TD/key" >"$WORK/turso.log" 2>&1 &
TPID=$!
tst() { sed -n "s/^$1=//p" "$TD/w/status" 2>/dev/null | head -1; }
until_true 60 eval '[ -n "$(tst fingerprint)" ]'
until_true 60 eval '[ "$(pend "$TUUID")" -ge 1 ] 2>/dev/null'
approve "$TUUID" "$(tst fingerprint)" "T1 the Turso application's CA"
until_true 120 eval '[ "$(tst tls)" = true ]' && ok "T1 its link is TLS" || bad "T1 the link did not turn TLS: $(tr '\n' ' ' < "$TD/w/status" 2>/dev/null)"
touch "$TD/w/go"
until_true 180 eval '[ "$(tst load)" = "done $TX" ]'
check "T1 the application ran its load" "done $TX" "$(tst load)"
touch "$TD/w/stop"
until_true 180 test -f "$TD/w/dumped" || bad "T1 it did not stop and dump: $(tr '\n' ' ' < "$TD/w/status" 2>/dev/null)"
for _ in $(seq 1 50); do kill -0 "$TPID" 2>/dev/null || break; sleep 0.2; done
stop_pid "$TPID"; TPID=""
for t in s_a.accounts s_a.history; do
	want="$(md5sum < "$TD/w/dump/$t.tsv" 2>/dev/null | cut -d' ' -f1)"
	key=aid; [ "$t" = s_a.history ] && key=hid
	for n in "${NODES[@]}"; do
		until_true 60 eval '[ "$(q "$n" "set timezone = UTC; copy (select * from $t order by $key) to stdout" | md5sum | cut -d" " -f1)" = "$want" ]'
		got="$(q "$n" "set timezone = UTC; copy (select * from $t order by $key) to stdout" | md5sum | cut -d' ' -f1)"
		check "T1 $t on $n is the application's, row for row" "$want" "$got"
	done
done
summary
