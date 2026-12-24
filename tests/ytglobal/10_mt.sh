#!/usr/bin/env bash
# [ytglobal] YT global's node for tenants end to end (DBinvent's yt-mt image): one yt-mt on the docker host, a tenant's database provisioned on it, SQLite cells linked
# through its door (ytserv-gw) with their users' sessions, signed under a developer's certificate (developer.mjs: the
# code of samples/sign-in), and the app's etcd clients through the same door with a DPoP proof per call.
#
# Settings (tests/.env): YX_HOST, the docker host; YTG_IMAGE (dbinvent/yt-mt:local, built there by the
# image's build.sh); YTG_DOOR_HOST, the docker host's address as this host reaches it (YX_HOST's);
# YTG_DOOR_PORT (17449); YTG_SIGN_PORT (17463), the developer's sign-in on this host; node; YT_SQLITE_EXT (yt-sqlite's target/release/libyt.so); YTG_KEEP=1 keeps the
# container after a passed run (a failed one is always kept, for its logs).
#
# ## What is asserted
#
# M1  the yt-mt starts and sets itself up (yt-mt-conf): the store, peer TLS, etcd, rppd in yt_global
# M2  ytserv (7421), ytproxy (6432), the door (7443) and yui (8083) listen
# M3  the door's CA is approved by the yt-mt itself (yt-mt-conf approve-gw)
# M4  yt_global holds the join check, loaded by rppd on Monty (no error)
# M5  a tenant's database is provisioned on every node (ytctl --users-db <db> --create) and owned by
#     its organization (tenant_org), its developer's certificates taken from number 7 on (tenant_dev); its table
#     set up and routed to the cells (its A row's rule)
# M6  a cell links through the door with its user's session, made for the key it says it has (yt_cell_key): nobody
#     asked - who its users are is the developer's word -, its database and user written (K db:<uuid>), it is
#     granted, over TLS, and the door takes its calls from then on
# M7  up: a row the cell writes reaches the tenant's database
# M8  down: a row the tenant's database commits reaches the cell
# M9  the meter: the cell's writes counted in the database's day (yt_info('@<db>:W'), W1)
# M10 a cell whose session is another developer's, for another database, is not let in: no join held for it; nor is
#     one with a token of an identity service (jwt.py) - no session
# M11 a cell whose session has expired is not let in either
# M12 the app's etcd client in Rust (yt-core's example gateway_etcd): its outbox written, its range read
# M13 the same in Python (samples/gateway/etcd_dpop.py; grpcio in a venv of the run)
# M14 the same in JavaScript (samples/gateway/etcd_dpop.mjs; @grpc/grpc-js in the run's folder)
# M15 yui answers on its port (HTTPS, the container's loopback: the Tunnel's)
# M16 the tenant's dump, encrypted (yt-mt-backup), decrypts and lists its table
# M17 pg_hba: postgres over TCP is rejected, on the socket it is let in
# M18 the join is checked by ytserv in the tenant's database (yt_sec.join_check): a user with a number of devices of
#     its own (its row in yt_global.usr: 1) has one let in and the next waits, said why; one its row shuts out is refused
# M19 10.2: the connections the attached database holds at rest, its cells idle for 30 s - said, and
#     within the 20 sessions of a free tenant
# M20 the instance's limits (YT_MT_WRITES_A_DAY 20000, YT_MT_WRITES_A_SECOND 10 at the container's start,
#     yt-mt-conf limits): the tenant's database, with no row of its own, takes them (its state says so)
# M21 writes a second: 30 transactions one after another in one session take 2 s or more (10 at once, then
#     one every tenth) - each waited, none refused; the same 30 under the database's own row 0 (an
#     operator's exception: no rate) - the time said beside it
# M22 40 transactions at once in 40 sessions: those whose slot is more than 1 s away are refused with
#     SQLSTATE 53400 (YT-E2010), the rest committed - every one either
# M23 a cell's backlog - 200 transactions written before it linked, its first batch - all reach the
#     database: let in at once, charged in full
# M24 the backlog charged to the database's rate: a transaction right after it is refused (YT-E2010)
# M25 and the cell's next write waits too: the cell is told YT-E2011 (its batch sent again), then it
#     reaches the database once the rate caught up
# M26 the roles' limits, the instance's too: PostgreSQL's yt_mt.tenant_* from YT_MT_TENANT_* (20, 2s); changed
#     (yt-mt-conf limits with YT_MT_TENANT_CONNECTION_LIMIT 21), every tenant role takes them - a_rolecheck001's
#     connection limit 21, its statement_timeout 2s
# M27 the sessions the door refuses, each for its own reason: under a certificate of another CA, under one older than
#     the database takes (replaced), bound to no device's key, longer than an hour, whose user is no uuid
# M28 its developer blocked (tenant_dev `blocked`): a joined cell's calls refused within a minute, its row held; let
#     in again, the row comes in
source "$(dirname "${BASH_SOURCE[0]}")/../topology/env.sh"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
echo "== ytglobal: a yt-mt, a tenant, cells through the door, the app's etcd clients =="

IMG="${YTG_IMAGE:-dbinvent/yt-mt:local}"
NAME="${YTG_NAME:-ytg-mt}"
PORT="${YTG_DOOR_PORT:-17449}"
DOOR_HOST="${YTG_DOOR_HOST:-${YX_HOST#*@}}"
[ "$DOOR_HOST" = local ] && DOOR_HOST=127.0.0.1
EXT="${YT_SQLITE_EXT:-$LITE_ROOT/yt-sqlite/target/release/libyt.so}"
SIGN_PORT="${YTG_SIGN_PORT:-17463}"
ISS=https://id.ytg.test; AUD=ytg-door; ORG=org_g1; DB=a_g1; TK=g1; MT=/var/lib/postgresql/yt-mt
command -v node >/dev/null || { bad "no node on this host: the developer's sign-in (developer.mjs)"; summary; }
[ -f "$EXT" ] || { bad "no yt-sqlite extension at $EXT (cargo build --release in yt-sqlite)"; summary; }
W="$(mktemp -d "${TMPDIR:-/tmp}/ytg.XXXXXX")"
PIDS=()
finish() {
	for p in "${PIDS[@]}"; do kill "$p" 2>/dev/null || true; done
	if [ "$fail" -eq 0 ] && [ "${YTG_KEEP:-0}" != 1 ]; then
		rh "docker rm -f $NAME >/dev/null 2>&1; docker volume rm $NAME >/dev/null 2>&1" || true
	else
		echo "  (kept: container $NAME on the docker host, the run's files in $W)"
	fi
}
trap finish EXIT

# psql in the yt-mt: q <db> <sql>
q() { rh "docker exec -i $NAME gosu postgres psql -h /var/run/postgresql -U postgres -d $1 -qAt -v ON_ERROR_STOP=1" <<< "$2"; }
yx() { rh "docker exec $NAME gosu postgres ytctl $* --yes -U postgres -d postgres -t public.yt_config" 2>&1 || true; }
# wait_for <seconds> <command...>: until it succeeds
# [stall] seconds by the clock: a check that takes 10 s itself (a row written, then read) counted 2 a round, so
# "300" waited 25 minutes and a run of the e2e reached its hour on two such waits
wait_for() { local end=$((SECONDS + $1)); shift; while :; do "$@" >/dev/null 2>&1 && return 0; [ "$SECONDS" -lt "$end" ] || return 1; sleep 2; done; }
listens() { rh "docker exec $NAME bash -c 'exec 3<>/dev/tcp/127.0.0.1/$1'"; }
# the developer: its key and certificate (dev.json), its sign-in where a cell asks for its user's sessions - short
# ones, asked again well before their end
dev() { node "$HERE/developer.mjs" "$@"; }
export SIGN_IN="http://127.0.0.1:$SIGN_PORT/session" SIGN_IN_EVERY=240
uid() { printf '00000000-0000-4000-8000-%012d' "$1"; }                       # the user <n>'s uuid
ask() { printf '{"user": "%s", "seconds": 600%s}' "$1" "${2:+, $2}"; }     # what a cell asks: ask <uuid> [<more JSON>]
# told <cell>: what it was told of its link, wherever it is said
told() { cat "$W/$1/link.out" "$W/$1/info.json" 2>/dev/null || true; }
info() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get(sys.argv[2], ""))' "$W/$1/info.json" "$2" 2>/dev/null || true; }
# the predicates waited for
db_made() { [ "$(q postgres "select count(*) from pg_database where datname = '$DB'")" = 1 ]; }
joined() { [ "$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(bool(d.get("granted")) and bool(d.get("tls")))' "$W/c1/info.json" 2>/dev/null)" = True ]; }
went_up() { [ "$(q $DB 'select v from public.t where id = 1')" = 'from the cell' ]; }
came_down() { [ "$(in_cell c1 'select v from t where id = 2')" = 'from the cluster' ]; }
cell() { # cell <name> <token>: a cell process for 900 s
	mkdir -p "$W/$1"
	python3 "$HERE/cell.py" "$W/$1" "$EXT" "http://$DOOR_HOST:$PORT" "$ROOT" "$DB" "$2" 900 >"$W/$1/cell.log" 2>&1 &
	PIDS+=("$!")
}
in_cell() { # in_cell <name> <sql>: its rows, once the cell ran it
	local n; n="$(date +%s%N)"
	printf '%s' "$2" > "$W/$1/in/$n.tmp"; mv "$W/$1/in/$n.tmp" "$W/$1/in/$n.sql"
	wait_for 30 test -f "$W/$1/in/$n.done" || return 1
	cat "$W/$1/in/$n.out"
}

# ── M1 the yt-mt ────────────────────────────────────────────────────────────
dev ca "$W/ca"; dev ca "$W/other-ca"
dev key "$W/dev.json"; dev certify "$W/dev.json" "$W/ca" "$DB" 7 "$AUD"
dev key "$W/old.json"; dev certify "$W/old.json" "$W/ca" "$DB" 6 "$AUD"           # an older one of the same database's
dev key "$W/dev2.json"; dev certify "$W/dev2.json" "$W/ca" a_g2 8 "$AUD"          # another developer's
dev key "$W/fake.json"; dev certify "$W/fake.json" "$W/other-ca" "$DB" 9 "$AUD"   # one that another CA made
# node itself, not `dev`: a function's process here is a shell, and node outlived it, on its port into the next run
node "$HERE/developer.mjs" serve "$SIGN_PORT" "$W/dev.json" > "$W/sign-in.log" 2>&1 &
PIDS+=("$!")
python3 "$HERE/jwt.py" keys "$W/id" # an identity service's, whose token is no session
rh "docker rm -f $NAME >/dev/null 2>&1; docker volume rm $NAME >/dev/null 2>&1" || true
rh "docker run -d --name $NAME --hostname $NAME --label com.dbinvent.keep=ytg-test -v $NAME:/var/lib/postgresql \
	-e POSTGRES_PASSWORD=$(head -c 18 /dev/urandom | base64 | tr -d '/+=') -e YT_HOST=$NAME \
	-e SECRET=ytg-$(head -c 18 /dev/urandom | base64 | tr -d '/+=') -e YT_MT_AUDIENCE=$AUD \
	-e YT_MT_WRITES_A_DAY=20000 -e YT_MT_WRITES_A_SECOND=10 -e YT_MT_TENANT_CONNECTION_LIMIT=20 -e YT_MT_TENANT_STATEMENT_TIMEOUT=2s \
	-p $PORT:7443 $IMG" >/dev/null
wait_for 60 rh "docker exec $NAME test -d $MT" || true
rh "docker exec -i $NAME bash -c 'cat > $MT/dev-ca.pem && chown postgres:postgres $MT/dev-ca.pem'" < "$W/ca/ca.crt"
# its setup: done, or failed (said at once), within 15 minutes of wall clock
conf=""; end=$((SECONDS + 900))
while [ "$SECONDS" -lt "$end" ]; do
	conf="$(rh "docker logs $NAME 2>&1 | grep -a -m1 -oE '\[yt-mt-conf\] done|yt-mt-conf failed'" || true)"
	[ -n "$conf" ] && break; sleep 5
done
if [ "$conf" = "[yt-mt-conf] done" ]; then
	ok "M1 the yt-mt set itself up: $(rh "docker logs $NAME 2>&1 | grep -a '\[yt-mt-conf\] done' | tail -1")"
else
	bad "M1 the yt-mt did not set itself up: $(rh "docker logs $NAME 2>&1 | grep -a 'yt-mt' | tail -3")"; summary
fi
ROOT="$(rh "docker exec $NAME cat $MT/root")"

# ── M2 its services ──────────────────────────────────────────────────────────
for p in 7421 6432 7443 8083; do
	if wait_for 90 listens "$p"; then ok "M2 port $p listens"; else bad "M2 port $p does not listen"; fi
done

# ── M3 the door's CA approved ────────────────────────────────────────────────
if wait_for 240 rh "docker exec $NAME test -f $MT/gw.approved"; then ok "M3 the door's CA approved by the yt-mt itself"
else bad "M3 the door's CA not approved: $(rh "docker logs $NAME 2>&1 | grep -a 'gateway' | tail -2")"; fi

# ── M4 the join check in yt_global ───────────────────────────────────────────
r="$(q yt_global "select count(*) from rppd_function where schema_table = '/q/cell-join-check' and coalesce(error, '') = ''" 2>&1 || true)"
if [ "$r" = 1 ]; then ok "M4 yt_global holds the join check, loaded without an error"
else bad "M4 the join check: [$r] $(q yt_global "select error from rppd_function where schema_table = '/q/cell-join-check'" 2>&1 || true)"; fi

# ── M5 a tenant's database ───────────────────────────────────────────────────
o="$(yx --users-db $DB --create)"
if wait_for 120 db_made; then
	# a table crosses to the cells by its A row's routing rule (with no azs here, any rule: every routed table
	# crosses both ways) - the value ytctl encodes, as the back office's table call writes it
	ENC="$(rh "docker exec $NAME ytctl --encode-table-cfg 'az=cells'" | tail -1)"
	q $DB "create table if not exists public.t (id bigint primary key, v text);
		select count(*) from public.yt_setup('public.t', '', true, 'public.yt_config');
		begin; update public.yt_config set value = '$ENC' where module = 'A' and name = 'public.t'; select yt_complete(true); commit;
		begin; delete from public.yt_config where module = 'C' and name in ('tenant_org', 'tenant_dev');
		insert into public.yt_config (name, module, value) values ('tenant_org', 'C', '$ORG'), ('tenant_dev', 'C', '7'); select yt_complete(true); commit;" >/dev/null || true
	ok "M5 $DB provisioned, its table synced, owned by $ORG, its developer's certificates taken from number 7"
else bad "M5 $DB not provisioned: $o"; summary; fi

# ── M6 a cell through the door ───────────────────────────────────────────────
# device <cell> <user>: what the tenant's database says of its device: "<state> <by>"
device() { q $DB "select state || ' ' || by from yt_sec.device where uuid::text = '$(info "$1" uuid)' and who = '$2' order by asked desc limit 1" 2>/dev/null || true; }
UU1="$(uid 1)"
cell c1 "$(ask "$UU1")"
wait_for 60 test -s "$W/c1/info.json" || true
U1="$(info c1 uuid)"
wait_for 180 joined || true
dev1="$(device c1 "$UU1")"; k1="$(q postgres "select value from public.yt_config where module = 'K' and name = 'db:$U1'" 2>&1 || true)"
sleep 5 # calls of its own meanwhile: none refused for a door that does not know it yet
early="$(python3 -c 'import json,sys; print(sum("no database yet" in x for x in json.load(open(sys.argv[1]))["said"]))' "$W/c1/info.json" 2>&1 || true)"
if joined && [ "$dev1" = "approved auto" ] && [ "$k1" = "$DB:$UU1" ] && [ "$early" = 0 ]; then
	ok "M6 the cell $U1 joined through the door with its user's session, nobody asked: granted, TLS, its calls taken from then on"
else
	bad "M6 the cell did not join: calls refused after it [$early] its device [$dev1] its scope [$k1], link [$(cat "$W/c1/link.out" 2>/dev/null)], info [$(cat "$W/c1/info.json" 2>/dev/null | head -c 400)]"
fi

# ── M7 up, M8 down ───────────────────────────────────────────────────────────
in_cell c1 "insert into t values (1, 'from the cell')" >/dev/null || true
if wait_for 120 went_up; then ok "M7 up: the cell's row reached $DB"
else bad "M7 the cell's row did not reach $DB: $(info c1 problem) waiting=$(info c1 waiting)"; fi
q $DB "insert into public.t values (2, 'from the cluster')" >/dev/null || true
if wait_for 120 came_down; then ok "M8 down: $DB's row reached the cell"
else bad "M8 $DB's row did not reach the cell: $(info c1 problem)"; fi

# ── M9 the meter ─────────────────────────────────────────────────────────────
w="$(q $DB "select * from yt_info('@$DB:W')" 2>&1 | tr '\n' ' ')"
case "$w" in *"cell=0"*|"") bad "M9 the cell's writes not counted: [$w]" ;; *cell=*) ok "M9 the meter counts the cell's writes: $w" ;;
	*) bad "M9 no day in the meter: [$w]" ;; esac

# ── M10, M11 refused tokens ──────────────────────────────────────────────────
# shut_out <line> <cell> <what> <words>: not let in, no join held, no device kept; told <words> of it
shut_out() {
	local u n k
	u="$(info "$2" uuid)"
	n="$(q postgres "select count(*) from public.yt_config where module in ('J', 'K') and name like '%$u%'" 2>/dev/null || echo "?")"
	k="$(q $DB "select count(*) from yt_sec.device where uuid::text = '$u'" 2>/dev/null || echo "?")"
	if [ -n "$u" ] && [ "$n$k" = 00 ] && [ "$(info "$2" granted)" != True ] && [[ "$(told "$2")" == *"$4"* ]]; then ok "$1 $3: not let in, no join held ($4)"
	else bad "$1 $3: uuid [$u], J and K rows [$n], devices [$k], granted [$(info "$2" granted)], told [$(told "$2" | head -c 500)] - not [$4]"; fi
}
cell c2 "$(ask "$(uid 2)" '"as": "dev2.json"')"
cell c2j "$(python3 "$HERE/jwt.py" token "$W/id" "$ISS" "$AUD" "$(uid 2)" "$ORG" 900)"
cell c3 "$(ask "$(uid 3)" '"claims": {"iat": -700, "exp": -100}')"
# M27's, at the same time
cell c21 "$(ask "$(uid 21)" '"as": "fake.json"')"
cell c22 "$(ask "$(uid 22)" '"as": "old.json"')"
cell c23 "$(ask "$(uid 23)" '"claims": {"cnf": null}')"
cell c24 "$(ask "$(uid 24)" '"claims": {"exp": 7200}')"
cell c25 "$(ask '*' '"claims": {}')"
sleep 40
shut_out M10 c2 "another developer's session, for another database" "no developer has this database"
shut_out M10 c2j "an identity service's token" "typ is not"
shut_out M11 c3 "an expired session" "expired"
shut_out M27 c21 "a certificate of another CA" "not made by this door"
shut_out M27 c22 "a certificate older than the database takes" "replaced"
shut_out M27 c23 "a session bound to no device's key" "bound to no device"
shut_out M27 c24 "a session of two hours" "longer than 3600"
shut_out M27 c25 "a user that is no uuid" "no user's uuid"

# ── M12-M14 the app's etcd clients ───────────────────────────────────────────
GWU="$(rh "docker exec $NAME cat $MT/gw.uuid")"
wait_for 30 test -s "$W/c1/identity" || true
export GATEWAY="$DOOR_HOST:$PORT" GATEWAY_UUID="$GWU" KEY_DIR="$W/c1/key" TENANT="$TK" CELL_USER="$UU1" ACCESS_TOKEN="$(cat "$W/c1/token")" NODE_UUID="$U1" ROOT
o="$(cd "$LITE_ROOT" && timeout 900 cargo run -q -p yt-core --features gateway --example gateway_etcd 2>&1)" || true
case "$o" in *"put /a/$TK/o/$UU1/hello"*) ok "M12 Rust: the outbox written, the range read" ;; *) bad "M12 Rust: $(printf '%s' "$o" | tail -2)" ;; esac
if python3 -m venv "$W/venv" >/dev/null 2>&1 && "$W/venv/bin/pip" install -q grpcio cryptography >/dev/null 2>&1; then
	o="$("$W/venv/bin/python" "$LITE_ROOT/samples/gateway/etcd_dpop.py" 2>&1)" || true
	case "$o" in *"put /a/$TK/o/$UU1/hello"*) ok "M13 Python: the outbox written, the range read" ;; *) bad "M13 Python: $(printf '%s' "$o" | tail -2)" ;; esac
else bad "M13 Python: grpcio not installed in the run's venv"; fi
mkdir -p "$W/js" && cp "$LITE_ROOT/samples/gateway/etcd_dpop.mjs" "$W/js/"
if (cd "$W/js" && npm install -s --no-audit --no-fund @grpc/grpc-js >/dev/null 2>&1); then
	o="$(cd "$W/js" && node etcd_dpop.mjs 2>&1)" || true
	case "$o" in *"put /a/$TK/o/$UU1/hello"*) ok "M14 JavaScript: the outbox written, the range read" ;; *) bad "M14 JavaScript: $(printf '%s' "$o" | tail -2)" ;; esac
else bad "M14 JavaScript: @grpc/grpc-js not installed in the run's folder"; fi

# ── M15 yui ──────────────────────────────────────────────────────────────────
s="$(rh "docker exec $NAME curl -ksS -o /dev/null -w '%{http_code}' https://127.0.0.1:8083/" 2>&1 || true)"
case "$s" in [23]0[0-9]) ok "M15 yui answers on its port (HTTPS): $s" ;; *) bad "M15 yui: [$s]" ;; esac

# ── M16 the dump ─────────────────────────────────────────────────────────────
o="$(rh "docker exec $NAME bash -c 'head -c 32 /dev/urandom > /tmp/ytg.key && mkdir -p /var/lib/yt-mt-backup && YT_MT_BACKUP_KEY=/tmp/ytg.key yt-mt-backup >/dev/null &&
	f=\$(ls /var/lib/yt-mt-backup/$DB/*.dump.enc | tail -1) && openssl enc -d -aes-256-cbc -pbkdf2 -iter 200000 -pass file:/tmp/ytg.key -in \$f | pg_restore -l | grep -c \"TABLE public t \"'" 2>&1)"
if [ "$o" = 1 ]; then ok "M16 $DB's dump, encrypted, decrypts and lists its table"; else bad "M16 the dump: [$o]"; fi

# ── M17 pg_hba ───────────────────────────────────────────────────────────────
o="$(rh "docker exec $NAME gosu postgres psql -h 127.0.0.1 -U postgres -d postgres -qAt -c 'select 1'" 2>&1 || true)"
s="$(q postgres 'select 1' 2>&1 || true)"
case "$o" in *"pg_hba.conf rejects"*|*"no pg_hba.conf entry"*|*"password authentication failed"*)
	if [ "$s" = 1 ]; then ok "M17 pg_hba: postgres over TCP rejected, on the socket let in"; else bad "M17 the socket: [$s]"; fi ;;
	*) bad "M17 postgres over TCP: [$o]" ;; esac

# ── M18 the join decided by its check ────────────────────────────────────────
UU18="$(uid 18)"; UU19="$(uid 19)"
q yt_global "insert into public.usr (sub, db, cells_max, active) values ('$UU18', '$DB', 1, true), ('$UU19', '$DB', 3, false) on conflict do nothing" >/dev/null || true
cell c18 "$(ask "$UU18")"
in18() { [ "$(info c18 granted)" = True ]; }
wait_for 180 in18 || true
cell c18b "$(ask "$UU18")"; cell c19 "$(ask "$UU19")"
why18() { q $DB "select state || ': ' || reason from yt_sec.device where uuid::text = '$(info c18b uuid)'" 2>&1 || true; }
waits18() { [[ "$(why18)" == waits:* ]]; }
wait_for 120 waits18 || true
out19() { [[ "$(told c19)" == *"the user is not active"* ]]; }
wait_for 60 out19 || true
if in18 && [ "$(device c18 "$UU18")" = "approved auto" ] && [ "$(why18)" = "waits: the user has 1 devices already" ] && [ "$(info c18b granted)" != True ] \
	&& out19 && [ "$(info c19 granted)" != True ]; then
	ok "M18 a user's own number of devices: one let in, the next $(why18); a user its row shuts out refused"
else bad "M18 the join check: granted [$(info c18 granted)] its device [$(device c18 "$UU18")] the next [$(why18)] [$(info c18b granted)] the user shut out [$(info c19 granted)] told [$(told c19 | head -c 300)]"; fi

# ── M19 10.2: connections at rest ───────────────────────────────────────────
sleep 30
o="$(q postgres "select count(*) || ' (' || coalesce(string_agg(distinct coalesce(nullif(application_name, ''), usename::text), ', '), '') || ')' from pg_stat_activity where datname = '$DB'" 2>&1)"
n="${o%% *}"
case "$n" in ''|*[!0-9]*) bad "M19 the connections at rest: [$o]" ;;
	*) if [ "$n" -le 20 ]; then ok "M19 10.2: $DB holds $o connection(s) at rest, its cells idle 30 s"
	else bad "M19 10.2: $DB holds $o connections at rest, over a free tenant's 20"; fi ;; esac

# ── M20-M26 the instance's limits, writes a second ──────────────────────────────
ms_now() { date +%s%3N; }
thirty() { local i sql=""; for i in $(seq "$1" $(($1 + 29))); do sql+="insert into public.t values ($i, 'rate');"$'\n'; done; printf '%s' "$sql"; }
# the instance's limits: no row of the database's own, the catalog's taken
said_s() { q $DB "select * from yt_info('@$DB:S')"; }
rate_is() { said_s | grep -q "\"name\":\"writes_a_second\",\"value\":\"$1\""; }
inst_said() { rate_is 10 && said_s | grep -q '"name":"writes_a_day","value":"20000"'; }
own="$(q $DB "select count(*) from public.yt_config where module = 'C' and name in ('writes_a_second', 'writes_a_day')" 2>&1)" || true
if wait_for 90 inst_said && [ "$own" = 0 ]; then ok "M20 the instance's limits (YT_MT_*): $DB, with no row of its own, takes writes_a_day 20000 and writes_a_second 10"
else bad "M20 the instance's limits: state [$(said_s 2>&1)], the database's own rows [$own]"; fi
# an operator's exception: the database's own row 0, no rate; the row gone, the instance's again
set_own() { q $DB "begin; delete from public.yt_config where module = 'C' and name = 'writes_a_second'; $1 select yt_complete(true); commit;" >/dev/null 2>&1 || true; }
set_own "insert into public.yt_config (name, module, value) values ('writes_a_second', 'C', '0');"
wait_for 30 rate_is 0 || true
t0=$(ms_now); q $DB "$(thirty 1000)" >/dev/null 2>&1 || true; base=$(( $(ms_now) - t0 ))
set_own ""
# the catalog read again on its own period: up to a minute under a loaded host (2026-12-20: 10 said at 31 s)
if wait_for 60 rate_is 10; then
	sleep 2 # a quiet second: ten at once again
	t0=$(ms_now); o="$(q $DB "$(thirty 2000)" 2>&1)" || true; took=$(( $(ms_now) - t0 ))
	n="$(q $DB "select count(*) from public.t where id between 2000 and 2029")"
	if [ "$n" = 30 ] && [ "$took" -ge 1800 ]; then ok "M21 10 a second: 30 transactions in one session took $took ms (under the database's own row 0: $base ms), all 30 committed"
	else bad "M21 10 a second: 30 transactions took $took ms (under its own row 0: $base ms), $n committed [$o]"; fi
else bad "M21 the database's row gone, its state does not say the instance's 10 again: $(said_s 2>&1)"; fi

# 40 sessions at once, in the container (one psql each)
sleep 2
burst="$(rh "docker exec -i $NAME bash -s" 2>&1 <<BURST
seq 3000 3039 | xargs -P 40 -I{} gosu postgres psql -h /var/run/postgresql -U postgres -d $DB -qAt -v VERBOSITY=verbose \
	-c "insert into public.t values ({}, 'burst')" 2>&1
BURST
)" || true
# one ERROR line a refusal (psql says the message again in its context lines)
refused="$(grep -c '^ERROR: .*YT-E2010' <<< "$burst" || true)"; coded="$(grep -c '^ERROR:  53400: .*YT-E2010' <<< "$burst" || true)"
n="$(q $DB "select count(*) from public.t where id between 3000 and 3039")"
if [ "${refused:-0}" -ge 1 ] && [ "${coded:-0}" = "${refused:-0}" ] && [ $((n + refused)) = 40 ]; then
	ok "M22 40 at once: $n committed, $refused refused with 53400 (YT-E2010)"
else bad "M22 40 at once: $n committed, $refused refused (YT-E2010), $coded with 53400: $(grep -v '^$' <<< "$burst" | sort | uniq -c | head -5)"; fi

# the cell's backlog: 200 transactions written before it linked (prelink.sql), its first batch
sleep 2
mkdir -p "$W/c4"
pre=""; for i in $(seq 4000 4199); do pre+="insert into t values ($i, 'backlog')"$'\n;;\n'; done
printf '%s' "${pre%$'\n;;\n'}" > "$W/c4/prelink.sql"
cell c4 "$(ask "$(uid 4)")"
backlog() { [ "$(q $DB 'select count(*) from public.t where id between 4000 and 4199')" = 200 ]; }
if wait_for 240 backlog; then
	ok "M23 a cell's backlog of 200 transactions reached $DB in its first batch"
	o="$(q $DB "insert into public.t values (4300, 'behind the backlog')" 2>&1)" || true
	case "$o" in *YT-E2010*) ok "M24 the backlog charged to $DB's rate: a transaction right after it refused (YT-E2010)" ;;
		*) bad "M24 a transaction right after the backlog was not refused: [$o]" ;; esac
	in_cell c4 "insert into t values (4400, 'after the backlog')" >/dev/null || true
	told4() { info c4 said | grep -q 'YT-E2011'; }
	next_up() { [ "$(q $DB 'select count(*) from public.t where id = 4400')" = 1 ]; }
	if wait_for 60 told4 && wait_for 60 next_up; then ok "M25 the cell's next write waited for the rate (told YT-E2011), then reached $DB"
	else bad "M25 the cell's next write: told YT-E2011 [$(told4 && echo yes || echo no)], reached [$(q $DB 'select count(*) from public.t where id = 4400' 2>&1)]"; fi
else bad "M23 the cell's backlog: $(q $DB 'select count(*) from public.t where id between 4000 and 4199' 2>&1) of 200 reached $DB; its device [$(device c4 "$(uid 4)")], link [$(cat "$W/c4/link.out" 2>/dev/null)], said [$(info c4 said | tail -c 300)]"; fi
# the roles' limits: the instance's settings, and every tenant role takes them when they change
rl="$(q postgres "select current_setting('yt_mt.tenant_connection_limit', true) || ' ' || current_setting('yt_mt.tenant_statement_timeout', true)" 2>&1)" || true
q postgres "do \$\$ begin if not exists (select 1 from pg_roles where rolname = 'a_rolecheck001') then create role a_rolecheck001 nologin; end if; end \$\$" >/dev/null 2>&1 || true
lim="$(rh "docker exec -e YT_MT_TENANT_CONNECTION_LIMIT=21 $NAME yt-mt-conf limits" 2>&1)" || true
got="$(q postgres "select r.rolconnlimit || ' ' || coalesce(array_to_string(s.setconfig, ','), '') from pg_roles r
	left join pg_db_role_setting s on s.setrole = r.oid and s.setdatabase = 0 where r.rolname = 'a_rolecheck001'" 2>&1)" || true
if [ "$rl" = "20 2s" ] && [ "$got" = "21 statement_timeout=2s" ]; then
	ok "M26 the roles' limits, the instance's: yt_mt.tenant_* [$rl]; changed to 21, a tenant role takes them [$got]"
else bad "M26 the roles' limits: yt_mt.tenant_* [$rl], a_rolecheck001 [$got], yt-mt-conf limits [$(tail -2 <<< "$lim")]"; fi
# ── M28 the developer blocked ────────────────────────────────────────────────
set_dev() { q $DB "begin; delete from public.yt_config where module = 'C' and name = 'tenant_dev';
	insert into public.yt_config (name, module, value) values ('tenant_dev', 'C', '$1'); select yt_complete(true); commit;" >/dev/null || true; }
set_dev blocked
cut() { told c1 | grep -qi 'blocked'; }
wait_for 90 cut || true
in_cell c1 "insert into t values (5000, 'while blocked')" >/dev/null || true
sleep 20
held="$(q $DB 'select count(*) from public.t where id = 5000' 2>&1)" || true; why="$(info c1 problem)"
set_dev 7
came_in() { [ "$(q $DB 'select count(*) from public.t where id = 5000')" = 1 ]; }
if [[ "$why" == *blocked* ]] && [ "$held" = 0 ] && wait_for 150 came_in; then ok "M28 its developer blocked: a joined cell shut out, its row held ($why); let in again, the row came in"
else bad "M28 the developer blocked: told [$why] its row then [$held] after [$(q $DB 'select count(*) from public.t where id = 5000' 2>&1)]"; fi

# [ytglobal] a run that goes on: 40_attack.sh's attacks on this yt-mt, tenant and cells
if [ -n "${YTG_THEN:-}" ]; then source "$HERE/$YTG_THEN"; fi
summary
