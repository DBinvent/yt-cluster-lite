# [server-functions] what the cadence test's two parts share (92c_rppd_cadence.sh, which says how it works, and
# 92f_rppd_cadence_failover.sh; sourced after env.sh): the helpers, the clean-up on exit, then the set-up - the
# functions, the cadence rows, the feeder - up to a cluster whose master consumes what is fed.
# SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)

CAD_SYNC="${CAD_SYNC:-1}"
CAD_KEEP="${CAD_KEEP:-0}"
FEED_SEC=40          # pp message interval: well inside one '* * * * *' period
C1_SEC=180           # how long C1 watches an on-time pp
C6_STOP_SEC=30       # how long the leader container stays stopped in C6

# rppd_function ids and rppd_cron ids, explicit so they agree on every node
F_A=9201; F_B=9202; F_C=9203; F_E=9204; F_D=9205; F_W=9206; F_DL=9207
A=9211    # C1-C3: on time, then watch with retry, deadline, recovery
B=9212    # C4:    watch_min = 0
C=9213    # C6:    watch across a leader failover
D=9214    # C5:    fn on a plain table
E=9215    # C5:    cron that does not parse
Q_A=/q/cad_pp; Q_B=/q/cad_pp0; Q_C=/q/cad_pp6; Q_E=/q/cad_ppe
Q_W=/q/cad_watch; Q_DL=/q/cad_deadline
A_WATCH_MIN=2; A_RETRY=30
C_WATCH_MIN=3

VOTERS=()
for _n in "${NODES[@]}"; do is_spare_node "$_n" || VOTERS+=("$_n"); done
NV=${#VOTERS[@]}
MAJ=$(( NV / 2 + 1 ))
[ "$NV" -ge 3 ] || { bad "needs three non-spare nodes for the failover phase, has $NV"; summary; }

TMP="$(mktemp -d)"
STOPPED=""
FEED_PID=""
L=""

# ── helpers ──────────────────────────────────────────────────────────────────

qt() { # qt <node> <sql> -> the value, or "" - never fails, never hangs a poll
	printf '%s\n' "$2" | rh "docker exec -i -u postgres \
-e PGOPTIONS='-c lock_timeout=20s -c statement_timeout=30s' $1 \
psql -X -tAq -d $YX_DB 2>/dev/null" 2>/dev/null || true
}

# The leader's own yt_info('O') ends in "Leader" with no colon; a follower's says
# "Leader: <uuid>" (24_db_local.sh). A stopped node is not asked.
leader_node() {
	local n
	for n in "${NODES[@]}"; do
		[ "$n" = "$STOPPED" ] && continue
		case "$(info "$n" O cluster 2>/dev/null)" in *Leader) printf '%s' "$n"; return 0;; esac
	done
	return 0
}

rowv() { # rowv <cron-id> <sql-expr> -> evaluated on the leader's rppd_cron row
	qt "$L" "select $2 from rppd_cron where id=$1"
}
row_now() { # same, but asks who leads right now (C6, where that changes)
	local l; l="$(leader_node)"
	qt "${l:-$L}" "select $2 from rppd_cron where id=$1"
}

# SQL over cad_seen.body that cannot error on a malformed message: a cast that
# fails would turn a count into "", read as 0, and blame the wrong thing.
num() { printf "(case when jsonb_typeof(body->'%s')='number' then (body->>'%s')::numeric end)" "$1" "$1"; }
tsf() { printf "(case when body->>'%s' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}' then (body->>'%s')::timestamptz end)" "$1" "$1"; }
mw() { # mw <watch|deadline> <cron-id> [state] -> where-clause for one row's messages
	local w="q='$1' and body->>'pp'='$2'"
	[ -n "${3:-}" ] && w="$w and body->>'state'='$3'"
	printf '%s' "$w"
}

seen() { # seen <where> -> matching cad_seen rows, summed over every node that answers
	local n c t=0
	for n in "${NODES[@]}"; do
		[ "$n" = "$STOPPED" ] && continue
		c="$(qt "$n" "select count(*) from cad_seen where $1")"
		[[ "$c" =~ ^[0-9]+$ ]] && t=$((t + c))
	done
	printf '%s' "$t"
}
seen_val() { # seen_val <expr> <where> -> the expression on the first matching row found
	local n v
	for n in "${NODES[@]}"; do
		[ "$n" = "$STOPPED" ] && continue
		v="$(qt "$n" "select $1 from cad_seen where $2 order by at limit 1")"
		[ -n "$v" ] && { printf '%s' "$v"; return 0; }
	done
	return 0
}
seen_dump() { # seen_dump <where> -> the matching messages, for a failure to be readable
	local n
	for n in "${NODES[@]}"; do
		[ "$n" = "$STOPPED" ] && continue
		qt "$n" "select '     $n '||q||' '||to_char(at,'HH24:MI:SS')||' '||coalesce(body::text, raw, k)
		         from cad_seen where $1 order by at"
	done
	return 0
}

POLL_V=""; POLL_T=0
until_is() { # until_is <secs> <want> <cmd...> - every 5 s; POLL_V/POLL_T say how it went
	local secs="$1" want="$2"; shift 2
	local t0=$SECONDS
	while :; do
		POLL_V="$("$@" 2>/dev/null || true)"
		POLL_T=$((SECONDS - t0))
		[ "$POLL_V" = "$want" ] && return 0
		[ "$POLL_T" -ge "$secs" ] && return 1
		sleep 5
	done
}
until_ge() { # until_ge <secs> <min> <cmd...> - numeric
	local secs="$1" min="$2"; shift 2
	local t0=$SECONDS
	while :; do
		POLL_V="$("$@" 2>/dev/null || true)"
		POLL_T=$((SECONDS - t0))
		if [[ "$POLL_V" =~ ^[0-9]+$ ]] && [ "$POLL_V" -ge "$min" ]; then return 0; fi
		[ "$POLL_T" -ge "$secs" ] && return 1
		sleep 5
	done
}
in_range() { # in_range <value> <lo> <hi>
	[[ "$1" =~ ^-?[0-9]+$ ]] && [ "$1" -ge "$2" ] && [ "$1" -le "$3" ]
}

# ── the pp: puts from outside, through an ordinary etcd client ──────────────
#
# Through a FOLLOWER (`$TMP/via`), not the leader: C6 stops the leader, and a
# feeder pointed at it would silence the pps C6 is not about.
pp_put() { # pp_put <queue> -> 0 when the put was acknowledged
	local via; via="$(cat "$TMP/via" 2>/dev/null || true)"
	[ -n "$via" ] || return 1
	rh "docker exec $via /usr/local/bin/yxetcd $via:7421 put $1/producer/t$(date +%s%3N) tick" >/dev/null 2>&1
}
pp_put_retry() {
	local i
	for i in 1 2 3; do pp_put "$1" && return 0; sleep 2; done
	return 1
}

# The background feeder: one message to every queue listed in $TMP/feed, every
# FEED_SEC (5 s after a failed put, so a restart does not cost a whole period).
# The list is re-read each round; feed_add / feed_drop are how a phase starts or
# ends a silence. `mapfile`, not `while read <file`: in remote mode `rh` is ssh,
# which would swallow the rest of the list from stdin.
feeder() {
	set +e
	local qs qp failed
	while :; do
		failed=0
		mapfile -t qs < "$TMP/feed"
		for qp in "${qs[@]}"; do
			[ -n "$qp" ] || continue
			if pp_put "$qp"; then echo "$qp $(date +%s)" >> "$TMP/fed"; else failed=1; fi
		done
		if [ "$failed" = 1 ]; then sleep 5; else sleep "$FEED_SEC"; fi
	done
}
feed_add()  { grep -qxF "$1" "$TMP/feed" 2>/dev/null || echo "$1" >> "$TMP/feed"; return 0; }
feed_drop() { { grep -vxF "$1" "$TMP/feed" || true; } > "$TMP/feed.new"; mv "$TMP/feed.new" "$TMP/feed"; }
fed_count() { { grep -c "^$1 " "$TMP/fed" 2>/dev/null || true; } | head -1; }

pick_via() { # pick_via <not-this-node> -> a voter other than the given one
	local n
	for n in "${VOTERS[@]}"; do [ "$n" != "$1" ] && { echo "$n" > "$TMP/via"; return 0; }; done
	return 0
}

rows_dump() {
	qt "${L:-${VOTERS[0]}}" "select '     row '||id||' state='||state||' attempt='||attempt
	        ||' since='||coalesce(to_char(since,'HH24:MI:SS'),'-')
	        ||' last_seen='||coalesce(to_char(last_seen,'HH24:MI:SS'),'-')
	        ||' error='||coalesce(left(error_msg,80),'-')
	        from rppd_cron where id between $A and $E order by id"
	return 0
}

diag() {
	echo "  diagnostics:"
	rows_dump
	local n
	for n in "${NODES[@]}"; do
		[ "$n" = "$STOPPED" ] && continue
		qt "$n" "select '     $n fn '||fn_id||': '||left(error_msg,160) from rppd_function_log
		         where fn_id between $F_A and $F_DL and error_msg is not null order by id desc limit 2"
	done
	[ -n "$L" ] && rh "docker logs --since 30m $L 2>&1 | { grep -iE 'cadence|rppd_cron' || true; } | tail -8 | sed 's/^/     log: /'" 2>/dev/null || true
	return 0
}

# ── cleanup ──────────────────────────────────────────────────────────────────

MCS_ORIG="$(qt "${NODES[0]}" "select value from $YX_CFG where module='C' and name='min_cluster_size' limit 1")"
declare -A CRON_PRE=()
CLEANED=0
on_exit() {
	[ "$CLEANED" = 1 ] && return 0
	CLEANED=1
	set +e
	if [ -n "$FEED_PID" ]; then kill "$FEED_PID" 2>/dev/null; wait "$FEED_PID" 2>/dev/null; fi
	if [ -n "$STOPPED" ]; then
		rh "docker start $STOPPED >/dev/null" 2>/dev/null
		echo "  cleanup: started $STOPPED again"
		STOPPED=""
		for _ in $(seq 1 24); do [ "$(qt "${NODES[0]}" "select 1")" = 1 ] && break; sleep 5; done
	fi
	if [ "$CAD_KEEP" = 1 ]; then
		echo "  CAD_KEEP=1: rows, functions and cad_* tables left in place"
		rm -rf "$TMP"
		return 0
	fi
	local n
	for n in "${NODES[@]}"; do
		q "$n" "alter table rppd_cron disable trigger user;
		        delete from rppd_cron where id between $A and $E;
		        alter table rppd_cron enable trigger user;
		        drop trigger if exists zytsync_public_rppd_cron_trigger on rppd_cron;
		        delete from rppd_function where id between $F_A and $F_DL;
		        delete from rppd_function_log where fn_id between $F_A and $F_DL;
		        drop table if exists cad_seen;
		        drop table if exists cad_plain;
		        drop table if exists cad_probe;" >/dev/null 2>&1
		# only a table this script created goes; one that was there stays
		[ "${CRON_PRE[$n]:-1}" = "0" ] && q "$n" "drop table if exists rppd_cron;" >/dev/null 2>&1
		cfg_delete "$n" public.rppd_cron A >/dev/null 2>&1
		cfg_delete "$n" public.cad_probe A >/dev/null 2>&1
		if [ -n "$MCS_ORIG" ]; then cfg_write "$n" min_cluster_size C "$MCS_ORIG"
		else cfg_delete "$n" min_cluster_size C; fi
	done
	rm -rf "$TMP"
	# rppd keeps functions, watchers and cadence rows in memory until it restarts;
	# without this the next script inherits a master still emitting messages to
	# observers whose table is gone.
	echo "  cleanup: rows, functions and cad_* tables removed; min_cluster_size back to [${MCS_ORIG:-none}]; restarting"
	restart_all
	await_cluster
}
trap on_exit EXIT

# ── setup ────────────────────────────────────────────────────────────────────

# The client 93_etcd.sh staged. `docker restart` keeps it; a fresh 10_up does not.
have=0
for n in "${NODES[@]}"; do
	rh "docker exec $n test -x /usr/local/bin/yxetcd" >/dev/null 2>&1 && have=$((have+1))
done
if [ "$have" -lt "${#NODES[@]}" ]; then
	YXETCD_SRC="${YXETCD_SRC:-$REPO_ROOT/../etcd/target/release/examples/yxetcd}"
	[ -x "$YXETCD_SRC" ] || { bad "yxetcd is on $have of ${#NODES[@]} nodes and there is no \
binary at $YXETCD_SRC to stage (cargo build --release --example yxetcd in etcd)"; summary; }
	STAGE=/tmp/yxetcd-stage
	if [ "$YX_HOST" = "local" ]; then cp "$YXETCD_SRC" "$STAGE"
	else scp -q "$YXETCD_SRC" "$YX_HOST:$STAGE" || { bad "could not stage yxetcd on $YX_HOST"; summary; }; fi
	have=0
	for n in "${NODES[@]}"; do
		rh "docker cp $STAGE $n:/usr/local/bin/yxetcd" >/dev/null 2>&1 && have=$((have+1))
	done
fi
check "the yxetcd client is on every node" "${#NODES[@]}" "$have"

# 92_rppd.sh's tables, plus rppd_cron with the cadence columns.
RPPD_DDL="
create table if not exists rppd_config (
    id serial primary key, host varchar(64) not null unique,
    host_name varchar(64) not null unique,
    active_since timestamptz default current_timestamp,
    max_db_connections int not null default 10, master bool unique);
create table if not exists rppd_function (
    id serial primary key, code text not null, checksum varchar(64) not null,
    schema_table varchar(64) not null, topic varchar(64) not null default '',
    priority int not null default 1, queue bool not null default true,
    cleanup_logs_min int not null default 0, fn_logging bool not null default false,
    verbose_debug bool not null default false, env json, sign json);
create table if not exists rppd_function_log (
    id bigserial primary key, node_id int not null, fn_id int not null,
    trig_value json, trig_type int not null default 0,
    started_at timestamptz not null default current_timestamp,
    took_ms bigint, output text, error_msg text);
create table if not exists rppd_cron (
    id serial primary key, fn_id int not null, cron varchar(64) not null,
    column_name varchar(64) not null, column_value text,
    cadence bool not null default false, timeout_sec int,
    finished_at timestamptz, started_at timestamptz, error_msg text);
alter table rppd_cron add column if not exists watch_min int not null default 0;
alter table rppd_cron add column if not exists retry_sec int not null default 0;
alter table rppd_cron add column if not exists watch_q varchar(256);
alter table rppd_cron add column if not exists deadline_q varchar(256);
alter table rppd_cron add column if not exists state varchar(16) not null default 'ok';
alter table rppd_cron add column if not exists last_seen timestamptz;
alter table rppd_cron add column if not exists since timestamptz;
alter table rppd_cron add column if not exists attempt int not null default 0;
drop trigger if exists zytsync_public_rppd_cron_trigger on rppd_cron;
drop table if exists cad_seen;
create table cad_seen (id serial primary key, q text not null, k text, raw text,
    body jsonb, at timestamptz not null default clock_timestamp());
drop table if exists cad_plain; create table cad_plain (id bigint primary key, v text);
drop table if exists cad_probe; create table cad_probe (id bigint primary key, v text);
"

# The observers: each message's value, as JSON when it parses, so a malformed
# message is still counted (raw) rather than lost to a failed cast.
obs_code() {
	cat <<PY
import json
raw = VALUE.decode('utf-8') if isinstance(VALUE, (bytes, bytearray)) else str(VALUE)
try:
    json.loads(raw)
    body = raw
except Exception:
    body = None
cur = DB.cursor()
cur.execute("insert into cad_seen (q, k, raw, body) values (%s, %s, %s, %s::jsonb)", ("$1", str(KEY), raw, body))
DB.commit()
print("cadence observer $1:", KEY)
PY
}
# The pp consumers: trivial, but they leave a trace so "the queue reached
# rppd at all" is separable from "cadence did not track it".
pp_code() {
	cat <<PY
cur = DB.cursor()
cur.execute("insert into cad_seen (q, k) values (%s, %s)", ("pp:$1", str(KEY)))
DB.commit()
PY
}
FN_SQL="delete from rppd_function where id between $F_A and $F_DL;
insert into rppd_function (id, code, checksum, schema_table, topic, fn_logging, verbose_debug) values
 ($F_A,  \$fn\$$(pp_code A)\$fn\$, 'na', '$Q_A', '', true, true),
 ($F_B,  \$fn\$$(pp_code B)\$fn\$, 'na', '$Q_B', '', true, true),
 ($F_C,  \$fn\$$(pp_code C)\$fn\$, 'na', '$Q_C', '', true, true),
 ($F_E,  \$fn\$$(pp_code E)\$fn\$, 'na', '$Q_E', '', true, true),
 ($F_D,  \$fn\$print('cad_plain')\$fn\$, 'na', 'public.cad_plain', '', true, true),
 ($F_W,  \$fn\$$(obs_code watch)\$fn\$, 'na', '$Q_W', '', true, true),
 ($F_DL, \$fn\$$(obs_code deadline)\$fn\$, 'na', '$Q_DL', '', true, true);"

CRON_SQL="alter table rppd_cron disable trigger user;
delete from rppd_cron where id between $A and $E;
insert into rppd_cron (id, fn_id, cron, column_name, cadence, watch_min, retry_sec, watch_q, deadline_q) values
 ($A, $F_A, '* * * * *',  '', true, $A_WATCH_MIN, $A_RETRY, '$Q_W', '$Q_DL'),
 ($B, $F_B, '* * * * *',  '', true, 0, 0, '$Q_W', '$Q_DL'),
 ($C, $F_C, '* * * * *',  '', true, $C_WATCH_MIN, 0, '$Q_W', '$Q_DL'),
 ($D, $F_D, '* * * * *',  '', true, 1, 0, '$Q_W', '$Q_DL'),
 ($E, $F_E, 'not a cron', '', true, 1, 0, '$Q_W', '$Q_DL');
alter table rppd_cron enable trigger user;"

for n in "${NODES[@]}"; do
	CRON_PRE[$n]="$(qt "$n" "select (to_regclass('public.rppd_cron') is not null)::int")"
	q "$n" "$RPPD_DDL" >/dev/null
	q "$n" "$FN_SQL" >/dev/null
	cfg_write "$n" serve_rppd C true
	cfg_write "$n" min_cluster_size C "$MAJ"
done
[ "$CAD_SYNC" = 1 ] && register_table public.rppd_cron
register_table public.cad_probe
# out of band, after the sync trigger exists: identical rows on every node
for n in "${NODES[@]}"; do q "$n" "$CRON_SQL" >/dev/null; done
check "the five cadence rows are on every node" "${#NODES[@]}" \
	"$(for n in "${NODES[@]}"; do qt "$n" "select count(*) from rppd_cron where id between $A and $E and cadence"; done | grep -cx 5 || true)"
check "the seven functions are on every node" "${#NODES[@]}" \
	"$(for n in "${NODES[@]}"; do qt "$n" "select count(*) from rppd_function where id between $F_A and $F_DL"; done | grep -cx 7 || true)"
echo "  min_cluster_size -> $MAJ (majority of $NV voters; was ${MCS_ORIG:-unset}); rppd_cron sync: $CAD_SYNC"

# rppd loads functions and cron rows at startup
restart_all

# Feed A and C from the moment rppd can start. A row with no message is due
# 60-120 s after the master starts; waiting for the cluster to settle first
# could already make them late, and C1 would fail for a reason that is setup.
: > "$TMP/feed"; : > "$TMP/fed"
echo "${VOTERS[1]}" > "$TMP/via"
feed_add "$Q_A"; feed_add "$Q_C"
feeder &
FEED_PID=$!

await_cluster
L="$(leader_node)"
[ -n "$L" ] && ok "the cluster has a leader ($L) - it is the rppd master" || { bad "no leader"; summary; }
pick_via "$L"
W="$(cat "$TMP/via")"
echo "  pp messages go in through $W"
wait_writable "$L" "$W" cad_probe || bad "cluster writes never succeeded - rppd_cron cannot replicate"
check "serve_rppd is live on $L" "true" "$(info "$L" E cfg.serve_rppd)"
if until_is 60 1 qt "$L" "select count(*) from rppd_config where master"; then
	ok "exactly one rppd_config row is master"
else
	bad "rppd_config on $L has [${POLL_V:-?}] master row(s) after 60 s"
fi
if until_ge 90 1 seen "q='pp:A'"; then
	ok "the $Q_A consumer runs ($POLL_V message(s) consumed so far)"
else
	bad "nothing consumed $Q_A in 90 s ($(fed_count "$Q_A") put) - the queue never reached rppd, \
so every cadence check below is measuring an absent input"
fi
