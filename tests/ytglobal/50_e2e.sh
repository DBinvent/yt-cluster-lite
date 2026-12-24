#!/usr/bin/env bash
# SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
# [e2e] YT global's free tier end to end, as a developer lives it: its account in the dash, its database on a yt-mt,
# the certificate made for its key, its users' own sign-in - which signs each device's sessions -, sge on both sides,
# rows both ways, bans and their lifts with their notifications, the Python sandbox, yui opened from the dash, and the
# account wiped at the end. Everything outward is the run's own stand-in: the developer's sign-in (developer.mjs, by
# the code of samples/sign-in), Cloudflare's API, Claude's and Telegram (cf_stub.py) - nothing leaves the test.
#
# Settings (tests/.env): YX_HOST, the docker host; YTG_IMAGE (dbinvent/yt-mt:local); YTG_DOOR_HOST (YX_HOST's
# address, as this host reaches it); YTG_E2E_ADDR - this host's address as the docker host's containers reach
# it (the stub listens here, port 17461; the developer's sign-in on its loopback, 17462); YT_BO_BIN - the back
# office server's release binary (DBinvent's, not published: cargo build --release --features yt-global); node; YTG_E2E_PORT
# (17451, the door); python3 with venv (grpcio for the direct calls, E17.1); YTG_KEEP=1 keeps the container after a passed run (a failed one is always kept).
#
# ## What is asserted
#
# E1  the yt-mt sets itself up, the back office's role and its functions with it (yt-mt-conf bo)
#     a lone node under a critical health keeps its clients: ytproxy turns none away
# E2  the back office starts beside it (its loopback), its records made, the yt-mt its instance
# E3  DBinvent's test developer signs up in the dash: a password, the link it is mailed; no account, no call
# E4  its tenant (POST /v1/ytg/tenants): placed on the yt-mt and provisioned by the back office's role through
#     yt_mt's functions alone - a_<12> made, owned by its own role, PUBLIC's connect revoked, ytproxy entering
#     it with SET only, its organization in its config; the test account's free tier not limited (a company's
#     domain, the test account's exemption)
# E5  the back office's role holds no more: it reads no table of the tenant's, makes no database, runs no
#     yt_info of its own (yt_info's provisioning orders reach ytserv from any local caller: PUBLIC's EXECUTE is
#     taken away on the yt-mt); nor does the tenant's own role - its developer's db-admin through ytproxy
#     cannot order another tenant's database made or dropped
# W1  a developer names its project's website, by its host alone, and Claude (a stand-in) reads it: none named, a
#     scheme, a slash, any other symbol, no public host, more than 20 characters - refused (YG-E053); Claude's no, a
#     site not read - it waits, DBinvent told with the answer (Telegram), the developer without it; an operator's to
#     decide and not the developer's own; refused by it, the next one is not Claude's to pass; an operator has Claude
#     asked again, within a hundred calls a day; three websites a day (YG-E055); a yes, and the database is made. Claude
#     is asked one question with the address in it, nothing of the developer
# W2  a website let through by an operator's own yes; then its developer, with no database yet, banned by hand by its
#     address however spelled: every call refused (YG-E037) until the lift; an address with no account (YG-E056)
# E6  a company's developer: its tenant's free tier ends 30 days on - why: a company's email domain
# E7  a person's (a verified personal address): a month until its Cloudflare account is checked; its free
#     account and own domain linked: the tier's whole lifetime
# E8  a paid zone in that account: a month again; the developer's Cloudflare token kept nowhere
# E9  a database is its developer's alone: another account sees none of it and gets no certificate for it
# E10 the developer's certificate (POST /v1/ytg/tenants/<id>/certificate): its key made on its side, the request
#     alone sent; for its own database only (YG-E043), its number kept in the tenant's own row; renewed by the key
#     alone, with no sign-in (POST /v1/ytg/certificate/renew), by no other key (YG-E044)
# E11 a user registers at the developer's own sign-in - DBinvent is told nothing - and its device gets a session: the
#     door's, the user a uuid, bound to the device's key, an hour at most
# E12 its cell joins through the door with that session, nobody asked to approve it (yt_sec.join_check in the tenant's
#     database); the nick in it is kept beside the device; the user's own column key made in the cluster's store
# E13 a session under another developer's certificate, or under one of another CA, is not let in there
# E14 a session renewed: the cell goes on with the new one (every cell here has sessions of 10 minutes, asked again
#     every 4); another device that holds the same session is not let in
# E15 sge on the tenant's side: the developer's schema (S1__items.yaml) migrated into its database by sge, through
#     ytproxy as its db-admin (the database's owner); the table then set up for its cells by the back office
# E16 sge on the cell's side: the same schema deployed in the cell (yt_migrate: mapped for SQLite, synced); a
#     directory outside the application's YT_MIGRATE_DIRS refused
# E17 DML both ways on it: insert, update, delete from the cell reach the tenant's database; the ones of its
#     db-admin reach the cell
# E17.1 the application that embeds a cell sends and gets: a trigger of its own in its SQLite writes a synced table -
#     its row reaches the tenant's database; its direct calls through the door, with the cell's identity - a key of
#     its own written and read, a row delivered, the database's rows fetched
# E17.2 a cell's configuration changed to pull what is not its user's: a table the developer never opened to cells
#     brings nothing; `cluster_db` changed to another tenant's database and linked again: refused, no row of it comes
# E17.3 the consequence: that user banned at once - its cell's rows, its etcd and link calls refused; nobody is told
#     of it by message (no route is set), its developer reads it in its database
# E17.4 the developer lifts the ban, in its own database only; the row held while banned comes in
# E17.5 the etcd's separation: another tenant's range read or written, every key, the node's own keys, a management
#     call - each refused and the user banned at once; another user's range and a path that is none of the door's -
#     refused and counted: 5 watch, 5 more ban; the other user's key as it was
# E17.6 the same for a developer: calls at the back office that are not its own (another organization's tenant, its
#     operators') - refused and counted: 5 watch, 5 more ban, DBinvent told (Telegram), every call of it refused
#     (YG-E037) until DBinvent lifts it. And at yui (run after E26: its sign-in is E21's): a config table written -
#     banned at once, at the back office too; roles, databases, the server's files and settings - counted, banned
# E17.7 a developer's registration is filtered (E6: a company's gets a month), its users' is not: a user of the same
#     company's address registers at the developer's sign-in and its cell joins
# B1-B11, the ways round the free tier's rules, each closed:
# B1  a table opened to cells says whose its rows are: an owner column - each user's cell has its own rows alone, a row
#     in another's name refused and counted - or shared; neither said: refused (YG-E040)
# B2  a free database past its 500 MB: its writes stopped within a minute and a half
# B3  one user's share: a row of more than cell_limits' bytes refused; past its writes of the day that user waits, the
#     others go on
# B4  a banned developer's mailbox under another spelling, a new account: refused (YG-E037); a banned user signed
#     up again: its device is not let in as the new user's
# B5  one free tier a person: the same mailbox spelled another way (YG-E025), the same Cloudflare account under another
#     organization (YG-E039), an address not confirmed (YG-E001) or none (YG-E038), a second database of one account (YG-E051)
# B6  a user named *, or with : or / in its id, or none, is not taken at the door: a user is a uuid
# B7  a watch open when its user is banned is ended
# B8  a banned developer's database held - its writes refused - and let go with the lift
# B9  fifty refused calls a day, none close to another: watched. B10 a watch ends by itself a day on
# B11 the developer's key replaced, as one lost or stolen is: a user of the new one joins; nothing signed by the old
#     one is taken any more, its renewal neither; a device goes on with its next session
# D1  a user's device past its number waits; its developer sees it at yui and lets it in, another it refuses; another
#     developer cannot. D2 its banned users there, lifted there
# O1  DBinvent's operators' page (its Worker's calls: OPER_SECRET, who signed in): the developers' bans, lifted there;
#     any other account 403, with an operator's name but not the secret too. O2 a company's license waits for a review, DBinvent told (Telegram): approved for a year, or refused.
#     O3 a database's free period extended, its tier changed
#     O4 a developer blocked by an operator: its users are out at once - an open watch ended, calls refused, rows held -,
#     itself at the dash and at yui; let in again, its users' rows come in
# N1  a nick a user sets in its cell is approved by the developer's Python function (samples/sign-in/nick.py): the
#     first to ask has it, however it is written; another's or a bad one is refused, said in the user's own row
# P1  a paid tier asked for by the developer: one application at a time, DBinvent told, an operator's yes changes the tier
# S1  a developer's database in the dash: its size and limit, its certificate, its days' figures
# E18 the developer's notice routes, set in its dashboard: Telegram (its bot, its chat) and email (Cloudflare Email
#     Sending, its own account): kept in its database with their keys sealed - no plain key there; another
#     developer sets none for this tenant
# E19 a cell ban: the user's cell sends a row built to inject SQL - banned at once; a notice a route in its
#     database's yt_sec.notice, sent by ytserv over the developer's routes (Telegram stubbed: its bot, its chat;
#     the email from its own account); the user's other cell refused while banned
# E20 the developer lifts it from its db-admin (yui, through ytproxy): 'lifted' noticed over both routes; the
#     user's cell goes on - its row held while banned reaches the database
# E21 the developer opens yui from the dash, with no second sign-in: a ticket, good once and from the dash alone, and
#     its db-admin runs a statement in its database as the database's owner (yui's sso file is the image's own)
# E22 a developer's ban: a statement on another database's table - banned at once in the yt-mt's yt_global; its
#     next statement refused; the back office pulls the ban and notices DBinvent (Telegram stubbed: its bot, its chat)
# E23 DBinvent lifts it (POST /v1/ytg/instances/<id>/developers/<who>/unban, its operators only - the developer's own
#     call refused): lifted in yt_global, noticed to DBinvent; the developer's statement runs again
# E24 two developers' env keys, set at yui by each one's db-admin (POST /api/v1/nc/dev/env/set): sealed in its own
#     database by ytserv (no plain value there), listed by name alone; the database's owner reads no sealed key
# E25 the developer's Python functions at yui (/dev/fn/set), fired by its table's commits, run in the sandbox alone
#     (RustSandbox): each reads its own env key, its SQL runs as the database's owner role, the host's environment
#     unseen; another database's key, a key it does not name, pg_authid, a role change and a file refused; a
#     CPython row written past yui held back by the tenant's rppd (RPPD-E209)
# E26 the second developer's function in its own database reads its own key of the same name, never the first's
# E27 the developer wipes its account (POST /v1/ytg/account/wipe, its address named again; another developer's
#     wipe of it and an unconfirmed one refused): on the yt-mt its database, its role, its etcd keys, its cells' K rows,
#     its users' and cells' rows in yt_global, yui's sign-in rows of it; the back office's records of it - all gone;
#     the developers' audit history kept
# E28 the developer signs out of the dash: no call with that session any more; signed in again, it has no database;
#     DBinvent's operators untouched
source "$(dirname "${BASH_SOURCE[0]}")/../topology/env.sh"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd || true)"
echo "== e2e: the free tier, sign-up to wipe =="

IMG="${YTG_IMAGE:-dbinvent/yt-mt:local}"
NAME="${YTG_E2E_NAME:-ytg-e2e}"
PORT="${YTG_E2E_PORT:-17451}"
DOOR_HOST="${YTG_DOOR_HOST:-${YX_HOST#*@}}"
[ "$DOOR_HOST" = local ] && DOOR_HOST=127.0.0.1
ADDR="${YTG_E2E_ADDR:-}"
BO_BIN="${YT_BO_BIN:-}"
BO_NAME="$(basename "${BO_BIN:-bo-server}")"
STUB_PORT=17461; DEV_PORT=17462
DASH_ORIGIN=https://dash.ytg.test # the dash's address, as yui knows it: nothing answers there
# DBinvent's own Telegram bot (the back office's notices of its developers' bans), the stub's
OPSBOT="$((RANDOM + 200000)):AAO$(head -c 24 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 30)"
EXT="${YT_SQLITE_EXT:-$LITE_ROOT/yt-sqlite/target/release/libyt.so}"
MT=/var/lib/postgresql/yt-mt
[ -n "$ADDR" ] || { bad "YTG_E2E_ADDR is not set: this host's address as the docker host's containers reach it"; summary; }
[ -x "$BO_BIN" ] || { bad "YT_BO_BIN: no back office binary at '$BO_BIN' (cargo build --release --features yt-global)"; summary; }
command -v node >/dev/null || { bad "no node on this host: the developer's sign-in (developer.mjs)"; summary; }
[ -f "$EXT" ] || { bad "no yt-sqlite extension at $EXT (cargo build --release in yt-sqlite)"; summary; }
W="$(mktemp -d "${TMPDIR:-/tmp}/ytg-e2e.XXXXXX" || true)"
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

# psql in the yt-mt as postgres: q <db> <sql>
q() { rh "docker exec -i $NAME gosu postgres psql -h /var/run/postgresql -U postgres -d $1 -qAt -v ON_ERROR_STOP=1" <<< "$2"; }
# as the back office's role, over its loopback: qbo <db> <sql> (its error on stdout)
# yui's db-admin: ytproxy's owner login (yui_dba), entered as the database's owner: dba <db> <sql> (its error on stdout)
dba() { rh "docker exec -i $NAME bash -c 'PGPASSWORD=\$(cat $MT/yui_dba.pw) psql -h 127.0.0.1 -p 6432 -U yui_dba -d $1 -qAt -v ON_ERROR_STOP=1 2>&1'" <<< "$2"; }
qbo() { rh "docker exec -i $NAME bash -c 'PGPASSWORD=\$(cat $MT/yt_bo.pw) psql -h 127.0.0.1 -U yt_bo -d $1 -qAt -v ON_ERROR_STOP=1 2>&1'" <<< "$2"; }
# [stall] seconds by the clock: a check that takes 10 s itself (a row written, then read) counted 2 a round, so
# "300" waited 25 minutes and a run of the e2e reached its hour on two such waits
wait_for() { local end=$((SECONDS + $1)); shift; while :; do "$@" >/dev/null 2>&1 && return 0; [ "$SECONDS" -lt "$end" ] || return 1; sleep 2; done; }
# a JSON value: jv <json> <python expression over d>
jv() { python3 -c 'import json,sys; d=json.loads(sys.argv[1]); v=eval(sys.argv[2]); print(json.dumps(v) if isinstance(v,(dict,list)) else ("" if v is None else v))' "$1" "$2" 2>/dev/null || true; }
# the developer: its keys and certificates, its sign-in on this host; sign <path> <json>: a call of that sign-in
dev() { node "$HERE/developer.mjs" "$@"; }
export SIGN_IN="http://127.0.0.1:$DEV_PORT/session" SIGN_IN_EVERY=240
sign() { curl -sS --max-time 60 -H 'content-type: application/json' --data-binary "$2" "http://127.0.0.1:$DEV_PORT$1" || true; }
# what a cell asks that sign-in for, for its user: short sessions, asked again well before their end; ask <uuid> [<more JSON>]
ask() { printf '{"user": "%s", "seconds": 600%s}' "$1" "${2:+, $2}"; }
# newuser <email>: a user registered at the developer's sign-in -> NU, its uuid
newuser() { NU="$(jv "$(sign /account "{\"email\": \"$1\"}")" 'd["user"]')"; }
# bo_account <path> <json>: an account's call at the dash's server -> the session it starts, as bo's third argument
bo_account() {
	printf '%s' "$2" | rh "docker exec -i $NAME curl -sS --max-time 60 -o /dev/null -D - -H 'content-type: application/json' --data-binary @- http://127.0.0.1:8100/account$1" \
		| tr -d '\r' | sed -n 's/^[Ss]et-[Cc]ookie: signon_session=\([^;]*\);.*/session:\1/p'
}
# signup <email> <password>: a developer's account made in the dash and confirmed by the link it is mailed (the server
# sends no mail here: it logs it) -> its session
signup() {
	bo_account /register "{\"email\": \"$1\", \"password\": \"$2\"}" >/dev/null
	bo_account /verify "$(rh "docker exec $NAME cat $MT/bo.log" | python3 -c '
import json, re, sys
log = re.sub(r"\x1b\[[0-9;]*m", "", sys.stdin.read())
mail = [m for m in log.split("email not sent")[1:] if sys.argv[1] in m[:200]]
m = [x for t in mail for x in re.findall(r"/account/verify\?id=([0-9a-f-]{36})&token=([A-Za-z0-9_-]+)", t)]
print(json.dumps({"id": m[-1][0], "token": m[-1][1]}) if m else "{}")' "$1")"
}
# bsess <email> [<verified: true>]: a session of the dash account of that address, made when there is none
bsess() {
	local t
	t="$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
	q bo "insert into users (email, email_verified) values ('$1', ${2:-true}) on conflict do nothing;
		insert into sessions (token_hash, user_id, expires_at) select encode(sha256('$t'::bytea), 'hex'), id, now() + interval '3 hours' from users where email = '$1'" >/dev/null 2>&1
	echo "session:$t"
}
# an account's id: at the dash, and at yui once it was let in there
sub_of() { q bo "select id from users where email = '$1'" 2>/dev/null; }
yui_of() { q postgres "select user_id from user_identities where provider = 'dash' and provider_user_id = '$1'" 2>/dev/null; }
# the back office, in the yt-mt: bo <method> <path> <token> [<json>] -> BODY, CODE
bo() {
	local out
	out="$(printf '%s\n%s' "$3" "${4:-}" | rh "docker exec -i $NAME bo-call $1 $2" 2>&1)" || true
	CODE="$(tail -1 <<< "$out")"; BODY="$(sed '$d' <<< "$out" || true)"
}
# the stub's Cloudflare accounts: accounts <json>
accounts() { printf '%s' "$1" > "$W/accounts.json"; }
yx() { rh "docker exec $NAME gosu postgres ytctl $* --yes -U postgres -d postgres -t public.yt_config" 2>&1 || true; }
info() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get(sys.argv[2], ""))' "$W/$1/info.json" "$2" 2>/dev/null || true; }
cell() { # cell <name> <token>: a cell process for 3300 s, linked through the door (CDB: another database than the tenant's)
	mkdir -p "$W/$1"
	mkdir -p "$W/$1/schema"
	YT_MIGRATE_DIRS="$W/$1/schema" python3 "$HERE/cell.py" "$W/$1" "$EXT" "http://$DOOR_HOST:$PORT" "$ROOT" "${CDB:-$DB}" "$2" 3300 >"$W/$1/cell.log" 2>&1 &
	PIDS+=("$!")
}
in_cell() { # in_cell <name> <sql>: its rows, once the cell ran it
	local n; n="$(date +%s%N)"
	printf '%s' "$2" > "$W/$1/in/$n.tmp"; mv "$W/$1/in/$n.tmp" "$W/$1/in/$n.sql"
	wait_for 30 test -f "$W/$1/in/$n.done" || return 1
	cat "$W/$1/in/$n.out"
}
granted() { [ "$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(bool(d.get("granted")) and bool(d.get("tls")))' "$W/$1/info.json" 2>/dev/null)" = True ]; }
device() { # device <cell> <user>: what the tenant's database says of its device: "<state> <by>"
	q $DB "select state || ' ' || by from yt_sec.device where uuid::text = '$(info "$1" uuid)' and who = '$2' order by asked desc limit 1" 2>/dev/null
}
# admitted <cell> <user>: let in with nobody asked - its join checked in the tenant's database, its scope written
admitted() {
	wait_for 180 granted "$1" || true
	[ "$(device "$1" "$2")" = "approved auto" ] && [ "$(q postgres "select value from public.yt_config where module = 'K' and name = 'db:$(info "$1" uuid)'" 2>/dev/null)" = "$DB:$2" ]
}
# told <cell>: what it was told of its link, wherever it is said
told() { cat "$W/$1/link.out" "$W/$1/info.json" 2>/dev/null || true; }
# out <cell> <words>: not let in, no join held, and told <words> of it
out() { [ -n "$(info "$1" uuid)" ] && ! joins "$1" && [ "$(info "$1" granted)" != True ] && [[ "$(told "$1")" == *"$2"* ]]; }
t_row() { [ "$(q $DB "select v from public.t where id = $1" 2>/dev/null)" = "$2" ]; }
joins() { [ "$(q postgres "select count(*) from public.yt_config where module = 'J' and name like '%$(info "$1" uuid)%'" 2>/dev/null)" != 0 ]; }

# tg_seen <who> <words>: DBinvent's bot told its chat of `who`, the text with `words`
tg_seen() {
	python3 - "$W/calls.jsonl" "$1" "$2" <<'PY'
import json, sys
n = 0
for l in open(sys.argv[1]):
    c = json.loads(l)
    b = c.get("body") or {}
    if c["path"] == "/bot<token>/sendMessage" and c["keyed"] and str(b.get("chat_id")) == "-100999" \
            and sys.argv[2] in b.get("text", "") and sys.argv[3] in b.get("text", ""):
        n += 1
print(n)
PY
}

# ── E1 the yt-mt, with the back office's role ───────────────────────────────
accounts "{\"bots\": [\"$OPSBOT\"]}"
: > "$W/calls.jsonl"
CLAUDE_KEY="sk-ant-$(head -c 18 /dev/urandom | od -An -tx1 | tr -d ' \n')"
CLAUDE_KEY="$CLAUDE_KEY" python3 "$HERE/cf_stub.py" "$STUB_PORT" "$W/accounts.json" "$W/calls.jsonl" > "$W/stub.log" 2>&1 &
PIDS+=("$!")
dev ca "$W/ca"; dev ca "$W/other-ca"
rh "docker rm -f $NAME >/dev/null 2>&1; docker volume rm $NAME >/dev/null 2>&1" || true
rh "docker run -d --name $NAME --hostname $NAME --label com.dbinvent.keep=ytg-test -v $NAME:/var/lib/postgresql \
	-e POSTGRES_PASSWORD=$(head -c 18 /dev/urandom | base64 | tr -d '/+=') -e YT_HOST=$NAME \
	-e SECRET=ytg-$(head -c 18 /dev/urandom | base64 | tr -d '/+=') -e YT_MT_AUDIENCE=$DOOR_HOST:$PORT -e YT_MT_BO_ADDR=127.0.0.1 \
	-e YT_MT_YUI_URL=https://127.0.0.1:8083 -e YT_MT_DASH_ORIGIN=$DASH_ORIGIN \
	-e YT_NOTIFY_TELEGRAM_API=http://$ADDR:$STUB_PORT -e YT_NOTIFY_CF_API=http://$ADDR:$STUB_PORT/client/v4 \
	-e YT_MT_WRITES_A_DAY=20000 -e YT_MT_WRITES_A_SECOND=10 -e YT_MT_TENANT_CONNECTION_LIMIT=20 -e YT_MT_TENANT_STATEMENT_TIMEOUT=2s \
	-e YT_MT_CELL_LIMITS=65536,60,8388608 \
	-p $PORT:7443 $IMG" >/dev/null
conf=""; end=$((SECONDS + 900))
while [ "$SECONDS" -lt "$end" ]; do
	conf="$(rh "docker logs $NAME 2>&1 | grep -a -m1 -oE '\[yt-mt-conf\] bo: the back office|yt-mt-conf bo failed|yt-mt-conf failed'" || true)"
	[ -n "$conf" ] && break; sleep 5
done
if [ "$conf" = "[yt-mt-conf] bo: the back office" ] && [ "$(q postgres "select rolcreaterole and not rolsuper and not rolcreatedb and rolcanlogin from pg_roles where rolname = 'yt_bo'")" = t ] \
	&& [ "$(q postgres "select string_agg(p.proname, ',' order by p.proname) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'yt_mt' and p.prosecdef")" = "create_tenant,detach,dev_account,dev_ticket,drop_tenant,isolate,lock_info,read_only,wipe_tenant" ] \
	&& [ "$(q postgres "select has_function_privilege('public', 'yt_info(text)', 'execute')")" = f ]; then
	ok "E1 the yt-mt set itself up; the back office's role: CREATEROLE, a login, no superuser - yt_mt's 8 catalog functions and lock_info; yt_info no PUBLIC's"
else
	bad "E1 the yt-mt or its back office part: [$conf] $(rh "docker logs $NAME 2>&1 | grep -a 'yt-mt' | tail -3")"; summary
fi
ROOT="$(rh "docker exec $NAME cat $MT/root" || true)"
# the CA for developers: the door has its certificate alone; its key is the back office's (here beside it)
for f in crt key; do
	rh "docker exec -i $NAME bash -c 'cat > $MT/dev-ca.${f/crt/pem} && chown postgres:postgres $MT/dev-ca.* && chmod 600 $MT/dev-ca.*'" < "$W/ca/ca.$f"
done
# a lone node's health is `crit` (here: its limits at 1 %): ytproxy turns nobody away, there is no other node to go to.
# Then the limits past 100 %: what else the docker host runs - a release build beside this suite - is no check's subject
health_limits() { # health_limits <percent>
	q postgres "begin; delete from public.yt_config where module = 'C' and name in ('health_warn_pct', 'health_crit_pct');
		insert into public.yt_config (name, module, value) values ('health_warn_pct', 'C', '$1'), ('health_crit_pct', 'C', '$1');
		select yt_complete(true); commit" >/dev/null || bad "E1 the node's health limits were not set to $1"
}
info_e() { q postgres "select value from json_to_recordset(yt_info('e')) as r(name text, value text) where name = '$1'" 2>/dev/null; }
is_crit() { [[ "$(info_e health)" = crit* ]]; }
health_limits 1
wait_for 90 is_crit || true
sleep 3 # ytproxy reads it every second
door="$(dba postgres "select 1" || true)"
if is_crit && [ "$(info_e members)" = 1 ] && [[ "$door" = *"belongs to a role of the whole instance"* ]]; then
	ok "E1 a lone node under a critical health keeps its clients: ytproxy turns none away"
else
	bad "E1 a lone node under a critical health: health [$(info_e health)], members [$(info_e members)], ytproxy: [$door]"
fi
health_limits 101

pwd_() { head -c 12 /dev/urandom | base64 | tr -d '/+='; }
TEST_MAIL=e2e@example.com; TEST_PW="$(pwd_)"

# ── E2 the back office beside the yt-mt ─────────────────────────────────────
rh "docker cp - $NAME:/usr/local/bin/" < <(tar -C "$(dirname "$BO_BIN")" -cf - "$(basename "$BO_BIN")") || true
rh "docker exec -i $NAME bash -c 'cat > /usr/local/bin/bo-call && chmod 755 /usr/local/bin/bo-call'" <<'X'
#!/bin/bash
# bo-call <method> <path>: stdin's first line the bearer token, the rest the JSON body; the body, then the status
read -r t
# session:<token>, a dash account's instead: its cookie; oper:<email>:<secret>, an operator's as the dash's Worker sends it
h2="accept: application/json"
case "$t" in
session:*) h="cookie: signon_session=${t#session:}" ;;
oper:*) t="${t#oper:}"; h="x-oper-email: ${t%%:*}"; h2="x-oper-secret: ${t#*:}" ;;
*) h="authorization: Bearer $t" ;;
esac
body="$(cat || true)"
if [ -n "$body" ]; then
	curl -sS --max-time 180 -X "$1" -H "$h" -H "$h2" -H "content-type: application/json" --data-binary "$body" -w '\n%{http_code}' "http://127.0.0.1:8100$2"
else
	curl -sS --max-time 180 -X "$1" -H "$h" -H "$h2" -w '\n%{http_code}' "http://127.0.0.1:8100$2"
fi
X
OPER_SECRET="$(openssl rand -hex 32)"
q postgres "select 'create database bo' where not exists (select 1 from pg_database where datname = 'bo') \gexec" >/dev/null
# its settings, each value quoted (the database URL holds an &): a file sourced at its start
rh "docker exec -i $NAME bash -c 'cat > $MT/bo.env && chown postgres:postgres $MT/bo.env && chmod 600 $MT/bo.env'" <<ENV
db='postgres:///bo?host=/var/run/postgresql&user=postgres'
APP_BASE_URL='http://127.0.0.1:8100'
ALLOWED_ORIGINS='http://127.0.0.1:8100'
INSECURE_COOKIES=1
EMAIL_DISABLED=1
PORT=8100
RUST_LOG=info
YTG_DEV_CA_CERT='$MT/dev-ca.pem'
YTG_DEV_CA_KEY='$MT/dev-ca.key'
YTG_TEST_EMAIL='$TEST_MAIL'
YTG_CF_API='http://$ADDR:$STUB_PORT/client/v4'
ANTHROPIC_API_KEY='$CLAUDE_KEY'
YTG_CLAUDE_API='http://$ADDR:$STUB_PORT'
YTG_SEC_PULL_SEC=5
OPER_SECRET='$OPER_SECRET'
LICENSE_KEY_FILE='$MT/license-test.pem'
YTG_TELEGRAM_API='http://$ADDR:$STUB_PORT'
NOTIFY_TELEGRAM_TOKEN='$OPSBOT'
NOTIFY_TELEGRAM_CHAT='-100999'
ENV
# a license key of this run's own
rh "docker exec $NAME bash -c 'openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out $MT/license-test.pem 2>/dev/null; chown postgres:postgres $MT/license-test.pem; chmod 600 $MT/license-test.pem'"
rh "docker exec $NAME bash -c 'echo \"127.0.0.1:5432:*:yt_bo:\$(cat $MT/yt_bo.pw)\" > /var/lib/postgresql/.pgpass && chown postgres:postgres /var/lib/postgresql/.pgpass && chmod 600 /var/lib/postgresql/.pgpass'"
rh "docker exec -d $NAME bash -c 'cd /var/lib/postgresql && set -a && . $MT/bo.env && exec gosu postgres $BO_NAME > $MT/bo.log 2>&1'"
bo_up() { rh "docker exec $NAME curl -fsS --max-time 5 http://127.0.0.1:8100/health"; }
if wait_for 60 bo_up && [ "$(q bo "select to_regclass('public.ytg_tenant') is not null")" = t ]; then
	CLUSTER="$(q postgres "select value from public.yt_config where module = 'C' and name = 'cluster'" 2>/dev/null || true)"
	# its disk's size: an instance without one takes no database (YG-E024)
	DISK="$(rh "docker exec $NAME df -B1 --output=size /var/lib/postgresql" | tail -1 | tr -dc 0-9 || true)"
	q bo "insert into ytg_host (name) values ('docker-host') on conflict do nothing;
		insert into ytg_instance (host_id, name, tier, door, root, cluster, yui, pg_url, disk_bytes)
		select id, 'm1', 'free', '$DOOR_HOST:$PORT', '$ROOT', '$CLUSTER', 'https://127.0.0.1:8083', 'postgres://yt_bo@127.0.0.1:5432/postgres', ${DISK:-0} from ytg_host where name = 'docker-host'
		on conflict (name) do nothing" >/dev/null
	ok "E2 the back office up beside the yt-mt, its records made, the yt-mt its instance m1"
else bad "E2 the back office did not start: $(rh "docker exec $NAME tail -5 $MT/bo.log")"; summary; fi

# ── E3 DBinvent's test developer ────────────────────────────────────────────
OPS_TOK="oper:ops@example.com:$OPER_SECRET"
bo POST /v1/ytg/tenants "session:nobody" '{}'; nobody="$CODE $BODY"
TEST_TOK="$(signup $TEST_MAIL "$TEST_PW" || true)"
TEST_ORG="$(sub_of $TEST_MAIL || true)"
bo GET /v1/ytg/tenants "$TEST_TOK"
if [ -n "$TEST_ORG" ] && [ "$CODE $BODY" = "200 []" ] && [[ "$nobody" == 401*YG-E001* ]]; then
	ok "E3 DBinvent's test developer signed up in the dash and confirmed its address ($TEST_ORG); no account: refused (YG-E001)"
else bad "E3 the test developer: [$TEST_ORG] its call [$CODE $BODY] nobody's [$nobody]"; summary; fi

# ── E4 the test developer's tenant ──────────────────────────────────────────
bo POST /v1/ytg/tenants "$TEST_TOK" '{"tier": "free"}'
DB="$(jv "$BODY" 'd["db"]' || true)"
if [ "$CODE" = 201 ] && [[ "$DB" =~ ^a_[a-z0-9]{12}$ ]]; then
	iso="$(q postgres "select (select pg_get_userbyid(datdba) from pg_database where datname = '$DB') = '$DB',
		not has_database_privilege('public', '$DB', 'connect'),
		(select not rolsuper and not rolcreaterole and not rolcreatedb and not rolcanlogin from pg_roles where rolname = '$DB'),
		(select m.set_option and not m.inherit_option from pg_auth_members m where m.roleid = '$DB'::regrole and m.member = 'ytproxy'::regrole)" | tr '|' ' ' || true)"
	org="$(q $DB "select value from public.yt_config where module = 'C' and name = 'tenant_org'" || true)"
	if [ "$iso" = "t t t t" ] && [ "$org" = "$TEST_ORG" ] && [ "$(jv "$BODY" 'd["personal"]')" = True ] && [ -z "$(jv "$BODY" 'd["free_until"]')" ]; then
		ok "E4 the test developer's tenant $DB: its role owns it, PUBLIC kept out, ytproxy with SET only, its organization set; its free tier not limited"
	else bad "E4 $DB's isolation [$iso] (owner, no public connect, role attributes, ytproxy SET) org [$org] answer [$BODY]"; fi
else bad "E4 no tenant: $CODE $BODY $(rh "docker exec $NAME tail -5 $MT/bo.log")"; summary; fi

# ── E5 the back office's role holds nothing more ────────────────────────────
r1="$(qbo $DB "select count(*) from public.yt_config" || true)"
r2="$(qbo postgres "create database bo_try" || true)"
r3="$(qbo postgres "select yt_info('U+create:a_bocannotmake:public.%')" || true)"
r4="$(qbo $DB "select yt_mt.setting('etcd_limits', '0,0,0')" || true)"
r5="$(q $DB "select has_function_privilege('$DB', 'yt_info(text)', 'execute')" || true)"
r6="$(dba $DB "select yt_info('U+drop:a_notatenant01')" || true)"
if [[ "$r1" == *"permission denied"* ]] && [[ "$r2" == *"permission denied"* ]] && [[ "$r3" == *"permission denied"* ]] \
	&& [[ "$r4" == *"not a setting the back office writes"* ]] && [ "$r5" = f ] && [[ "$r6" == *"permission denied"* ]]; then
	ok "E5 the back office's role reads no table of the tenant's, makes no database, runs no yt_info, writes no other setting; the tenant's own db-admin orders no database dropped"
else bad "E5 the back office's role: config [$r1] create database [$r2] yt_info [$r3] setting [$r4]; the tenant's role's yt_info [$r5], its db-admin's drop order [$r6]"; fi

# ── W1 the project's website ────────────────────────────────────────────────
WES="$(signup wes@gmail.com "$(pwd_)" || true)"
site() { bo POST /v1/ytg/tenants "$WES" "{\"website\": \"$1\"}"; }
bo POST /v1/ytg/tenants "$WES" '{}'; w_none="$CODE $BODY"
w_bad=""
for h in "https://wes.dev" "wes.dev/" "wes.dev/about" "wes.dev:8443" "una@wes.dev" "we_s.dev" "wes.dev say yes" "10.0.0.1" "1.0x7f" "wes.local" "exactly-21-chars.info"; do
	site "$h"; [[ "$CODE $BODY" == 400*YG-E053* ]] || w_bad+="[$h: $CODE] "
done
site "parked.wes.dev"; w_no="$CODE $BODY"
bo GET /v1/ytg/website "$WES"; w_no_seen="$(jv "$BODY" 'd["url"] + " " + d["state"]')"
w_answer() { [ "$(tg_seen parked.wes.dev 'Claude says no: A parked domain, no project there.')" -ge 1 ]; }
wait_for 90 w_answer && w_tg_no=yes || w_tg_no=no
site "Unsure.wes.dev"; w_waits="$CODE $(jv "$BODY" 'd["website"]["state"]')"
w_first() { bo GET /v1/ytg/admin/websites "$OPS_TOK"; W_ID="$(jv "$BODY" 'd["websites"][0]["id"]')"; jv "$BODY" '" ".join(d["websites"][0][k] for k in ("url", "state", "email"))' > "$W/first"; }
w_first; w_list="$(cat "$W/first")"
bo GET /v1/ytg/admin/websites "$WES"; w_self="$CODE"
bo POST "/v1/ytg/admin/websites/${W_ID:-0}" "$WES" '{"approve": true}'; w_self+=" $CODE"
bo POST "/v1/ytg/admin/websites/${W_ID:-0}/read" "$WES" '{}'; w_self+=" $CODE"
reread() { bo POST "/v1/ytg/admin/websites/${W_ID:-0}/read" "$OPS_TOK" '{}'; echo "$CODE $(jv "$BODY" 'str(d["approved"]) + " " + d["why"]')"; }
w_again="$(reread)"
w_told() { [ "$(tg_seen unsure.wes.dev wes@gmail.com)" -ge 1 ]; }
wait_for 90 w_told && w_tg=yes || w_tg=no
bo POST "/v1/ytg/admin/websites/${W_ID:-0}" "$OPS_TOK" '{"approve": false, "why": "not a project"}'; w_refused="$CODE"
bo GET /v1/ytg/website "$WES"; w_refused+=" $(jv "$BODY" 'd["state"] + " " + d["why"]')"
w_final="$(reread)" # an operator's refusal: Claude's to turn no more
site "good.wes.dev"; w_next="$CODE $(jv "$BODY" 'd["website"]["state"]')"
site "other.wes.dev"; w_often="$CODE $BODY"
w_first; w_next+=" $(cat "$W/first")"
# the day's hundred calls made: Claude is not asked
q bo "insert into ytg_claude_call select now() from generate_series(1, 100)" >/dev/null || true
w_full="$(reread)"
q bo "delete from ytg_claude_call" >/dev/null || true
w_yes="$(reread)"
bo POST /v1/ytg/tenants "$WES" '{}'; w_made="$CODE $(jv "$BODY" 'd["db"]')"
# what Claude was asked: the site's address, with the key, and nobody's name
w_asked="$(python3 - "$W/calls.jsonl" <<'PY' || true
import json, sys
c = [x for x in map(json.loads, open(sys.argv[1])) if x["path"] == "/v1/messages"]
t = json.dumps([x["body"] for x in c])
print(len(c), all(x["keyed"] for x in c), "wes@gmail.com" in t,
      "Is https://parked.wes.dev a gaming project, or an individual's project that requires a free tier? Answer yes or no." in t)
PY
)"
if [[ "$w_none" == 400*YG-E053* ]] && [ -z "$w_bad" ] && [[ "$w_no" == 202*'"state":"waits"'* ]] && [[ "$w_no" != *Claude* ]] && [ "$w_tg_no" = yes ] && [ "$w_no_seen" = "https://parked.wes.dev/ waits" ] \
	&& [ "$w_refused" = "200 no not a project" ] && [ "$w_next" = "202 waits https://good.wes.dev/ waits wes@gmail.com" ] && [ "$w_waits" = "202 waits" ] && [[ "$w_often" == 429*YG-E055* ]] && [ "$w_list" = "https://unsure.wes.dev/ waits wes@gmail.com" ] \
	&& [ "$w_self" = "403 403 403" ] && [ "$w_tg" = yes ] && [ "$w_yes" = "200 True " ] && [ "$w_final" = "404 " ] \
	&& [[ "$w_again" == "200 None the site was not read"* ]] && [[ "$w_full" == "200 None 100 calls"* ]] && [[ "$w_made" == "201 a_"* ]] && [ "$w_asked" = "4 True False True" ]; then
	ok "W1 the project's website, its host name alone: none, a scheme, a slash, another symbol, no public host or 21 characters refused (YG-E053); Claude asked the one question; its no, and a site not read, wait, DBinvent told with the answer and the developer not; an operator's alone to decide - refused by it, the next one waits for it too; Claude asked again by an operator, never past a hundred calls a day; let through, the database made; three a day (YG-E055); its address alone sent"
else bad "W1 the website: none [$w_none] taken though no host alone [$w_bad] parked [$w_no] seen [$w_no_seen] its answer told [$w_tg_no] unsure [$w_waits] refused [$w_refused] the next [$w_next] the fourth [$w_often] listed [$w_list] by itself [$w_self] told [$w_tg] asked again [$w_again] once refused by an operator [$w_final] past the calls [$w_full] at last [$w_yes] made [$w_made] asked of Claude [$w_asked]"; fi

# ── W2 a developer banned by hand ───────────────────────────────────────────
ZED="$(signup zed.z@gmail.com "$(pwd_)" || true)"
bo POST /v1/ytg/tenants "$ZED" '{"website": "unsure.zed.dev"}'; z_site="$CODE"
w_first; bo POST "/v1/ytg/admin/websites/${W_ID:-0}" "$OPS_TOK" '{"approve": true}'; z_site+=" $CODE"
bo GET /v1/ytg/website "$ZED"; z_site+=" $(jv "$BODY" 'd["url"] + " " + d["state"]')"
bo POST /v1/ytg/admin/ban "$ZED" '{"email": "zed.z@gmail.com", "reason": "x"}'; z_no="$CODE"
bo POST /v1/ytg/admin/ban "$OPS_TOK" '{"email": "zed.z@gmail.com", "reason": " "}'; z_no+=" $CODE"
bo POST /v1/ytg/admin/ban "$OPS_TOK" '{"email": "nobody@nowhere.example", "reason": "x"}'; z_no+=" $CODE $BODY"
bo POST /v1/ytg/admin/ban "$OPS_TOK" '{"email": "z.e.d.z+other@googlemail.com", "reason": "spam"}'; z_ban="$CODE $(jv "$BODY" 'd["banned"][0]')"
bo POST /v1/ytg/tenants "$ZED" '{}'; z_out="$CODE $BODY"
bo GET /v1/ytg/admin/bans "$OPS_TOK"
z_row="$(jv "$BODY" 'next((" ".join((str(b["instance"]), b["who"], b["state"], b["reason"])) for b in d["bans"] if b["email"] == "zed.z@gmail.com"), "")')"
read -r z_inst z_who _ <<< "$z_row" || true
bo POST "/v1/ytg/admin/instances/${z_inst:-0}/developers/${z_who:-none}/unban" "$OPS_TOK"; z_lift="$CODE"
bo GET /v1/ytg/tenants "$ZED"; z_lift+=" $CODE"
if [ "$z_site" = "202 200 https://unsure.zed.dev/ yes" ] && [[ "$z_no" == "403 400 404 "*YG-E056* ]] && [ "$z_ban" = "200 zed.z@gmail.com" ] && [[ "$z_out" == 403*YG-E037* ]] \
	&& [[ "$z_row" == *" banned management: blocked by ops@example.com: spam" ]] && [ "$z_lift" = "200 200" ]; then
	ok "W2 a website let through by an operator's yes; its developer, no database yet, banned by hand by its address however spelled: refused (YG-E037) until the lift; an address with no account (YG-E056), no reason, no operator: no ban"
else bad "W2 the ban by hand: the website [$z_site] not banned [$z_no] banned [$z_ban] its call [$z_out] listed [$z_row] lifted, served [$z_lift]"; fi

# ── E6 a company's developer ────────────────────────────────────────────────
ANN="$(signup ann@acme.example "$(pwd_)" || true)"
bo POST /v1/ytg/tenants "$ANN" '{"website": "ann.acme.dev"}'
ANN_DB="$(jv "$BODY" 'd["db"]' || true)"
days="$(q bo "select extract(day from free_until - created)::int from ytg_tenant where db = '$(jv "$BODY" 'd["db"]')'" 2>/dev/null || true)"
if [ "$CODE" = 201 ] && [ "$(jv "$BODY" 'd["personal"]')" = False ] && [ "$days" = 30 ] && [[ "$(jv "$BODY" 'd["why"]')" == *"a company's email domain"* ]]; then
	ok "E6 a company's developer: its free tier ends 30 days on - $(jv "$BODY" 'd["why"]')"
else bad "E6 a company's developer: $CODE days [$days] $BODY"; fi

# ── E7 a person's, its Cloudflare account linked ────────────────────────────
BOB="$(signup bob@gmail.com "$(pwd_)" || true)"
bo POST /v1/ytg/tenants "$BOB" '{"website": "bobapp.dev"}'
BOB_DB="$(jv "$BODY" 'd["db"]')"; first="$(jv "$BODY" 'd["why"]')"; until1="$(jv "$BODY" 'd["free_until"]' || true)"
CFA=0123456789abcdef0123456789abcdef; CFT="cf-$(pwd_)"
accounts "{\"bots\": [], \"$CFA\": {\"token\": \"$CFT\", \"type\": \"standard\", \"zones\": [{\"name\": \"bobapp.dev\", \"plan\": \"free\"}]}}"
bo POST /v1/ytg/cloudflare "$BOB" "{\"account\": \"$CFA\", \"token\": \"$CFT\", \"domain\": \"id.bobapp.dev\"}"
linked="$CODE $(jv "$BODY" 'd["personal"]')"
until2="$(q bo "select coalesce(free_until::text, 'none') from ytg_tenant where db = '$BOB_DB'" || true)"
if [ -n "$until1" ] && [[ "$first" == *"no Cloudflare account checked yet"* ]] && [ "$linked" = "200 True" ] && [ "$until2" = none ]; then
	ok "E7 a person's: a month until its Cloudflare account is checked; its free account and own domain linked - the tier's lifetime"
else bad "E7 a person's: first [$until1 $first] linked [$linked $BODY] after [$until2]"; fi

# ── E8 a paid zone: a month again; the token kept nowhere ───────────────────
accounts "{\"bots\": [], \"$CFA\": {\"token\": \"$CFT\", \"type\": \"standard\", \"zones\": [{\"name\": \"bobapp.dev\", \"plan\": \"free\"}, {\"name\": \"bigcorp.com\", \"plan\": \"business\"}]}}"
bo POST /v1/ytg/cloudflare "$BOB" "{\"account\": \"$CFA\", \"token\": \"$CFT\", \"domain\": \"id.bobapp.dev\"}"
paid="$CODE $(jv "$BODY" 'd["personal"]') $(jv "$BODY" 'd["why"]')"
until3="$(q bo "select extract(day from free_until - created)::int from ytg_tenant where db = '$BOB_DB'" || true)"
kept="$(q bo "select count(*) from ytg_org o where o::text like '%$CFT%'")$(rh "docker exec $NAME grep -c -- '$CFT' $MT/bo.log" || true)"
keyed="$(python3 -c 'import json,sys; print(all(json.loads(l)["keyed"] for l in open(sys.argv[1]) if l.strip()))' "$W/calls.jsonl" || true)"
if [[ "$paid" == "200 False"*"a zone on a paid plan"* ]] && [ "$until3" = 30 ] && [ "$kept" = 00 ] && [ "$keyed" = True ]; then
	ok "E8 a paid zone in its account: a month again; its token used with Cloudflare's API and kept nowhere (records, log)"
else bad "E8 a paid zone: [$paid] days [$until3] the token's copies [$kept] keyed [$keyed]"; fi

# ── E9 a database is its developer's alone ──────────────────────────────────
TID="$(q bo "select id from ytg_tenant where db = '$DB'" || true)"
BOB_TID="$(q bo "select id from ytg_tenant where db = '$BOB_DB'" || true)"
dev key "$W/dev.json"; dev key "$W/bob.json"
CARL="$(signup carl@gmail.com "$(pwd_)" || true)"
bo GET /v1/ytg/tenants "$CARL"; c_list="$CODE $BODY"
bo POST "/v1/ytg/tenants/$TID/certificate" "$CARL" "{\"request\": \"$(dev request "$W/dev.json" "$DB")\"}"
if [ "$c_list" = "200 []" ] && [ "$CODE" = 404 ] && [[ "$BODY" == *YG-E* ]] && [ -z "$(q $DB "select value from public.yt_config where module = 'C' and name = 'tenant_dev'")" ]; then
	ok "E9 another account sees none of $DB and gets no certificate for it"
else bad "E9 another account: its list [$c_list] a certificate [$CODE $BODY]"; fi

# ── E10 the developer's certificate ─────────────────────────────────────────
# certify <file> <db> <tenant> <session>: the certificate of the file's key asked for, put into the file -> CODE, BODY
certify() {
	bo POST "/v1/ytg/tenants/$3/certificate" "$4" "{\"request\": \"$(dev request "$1" "$2")\"${5:-}}"
	[ "$CODE" != 200 ] || dev take "$1" <<< "$BODY"
}
renew() { bo POST /v1/ytg/certificate/renew "" "{\"renewal\": \"$(dev renewal "$1")\"}"; }
serial() { jv "$(cat "$1")" 'd["serial"]'; }
certify "$W/dev.json" "$DB" "$TID" "$TEST_TOK"; certed="$CODE"
S1="$(serial "$W/dev.json")"; door_is="$(jv "$(cat "$W/dev.json")" 'd["audience"] + " " + d["door"] + " " + d["root"]')"
row="$(q $DB "select value from public.yt_config where module = 'C' and name = 'tenant_dev'" || true)"
certify "$W/bob.json" "$BOB_DB" "$BOB_TID" "$BOB"; bob_cert="$CODE"
# asked for another database than the call's
bo POST "/v1/ytg/tenants/$TID/certificate" "$TEST_TOK" "{\"request\": \"$(dev request "$W/dev.json" "$BOB_DB")\"}"; other_db="$CODE $BODY"
# renewed by its key alone; by another key that names its certificate
renew "$W/dev.json"; renewed="$CODE"
[ "$CODE" != 200 ] || dev take "$W/dev.json" <<< "$BODY"
S2="$(serial "$W/dev.json")"
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); d["key"]=json.load(open(sys.argv[2]))["key"]; json.dump(d, open(sys.argv[3], "w"))' "$W/dev.json" "$W/bob.json" "$W/thief.json"
renew "$W/thief.json"; thief="$CODE $BODY"
row2="$(q $DB "select value from public.yt_config where module = 'C' and name = 'tenant_dev'" || true)"
if [ "$certed" = 200 ] && [ -n "$S1" ] && [ "$row" = "$S1" ] && [ "$row2" = "$S1" ] && [ "$door_is" = "$DOOR_HOST:$PORT $DOOR_HOST:$PORT $ROOT" ] && [ "$bob_cert" = 200 ] \
	&& [[ "$other_db" == 400*YG-E043* ]] && [ "$renewed" = 200 ] && [ "$S2" -gt "$S1" ] && [[ "$thief" == 401*YG-E044* ]]; then
	ok "E10 the developer's certificate for $DB, number $S1 in the tenant's own row; asked for another database: refused (YG-E043); renewed by its key alone (number $S2), by another key refused (YG-E044)"
else bad "E10 the certificate: [$certed] number [$S1] row [$row] then [$row2] door [$door_is] bob's [$bob_cert] another database [$other_db] renewed [$renewed $S2] by another key [$thief]"; fi

# ── E11 a user registers at the developer's sign-in ─────────────────────────
# node itself, not `dev`: a function's process here is a shell, and node outlived it, on its port into the next run
node "$HERE/developer.mjs" serve "$DEV_PORT" "$W/dev.json" > "$W/sign-in.log" 2>&1 &
PIDS+=("$!")
wait_for 30 test -s "$W/sign-in.log" || true
sleep 1
kill -0 "${PIDS[-1]}" 2>/dev/null || { bad "E11 the developer's sign-in did not start on port $DEV_PORT: $(grep -m 1 Error "$W/sign-in.log")"; summary; }
newuser una@gmail.com; UNA="$NU"
t="$(jv "$(sign /session "{\"user\": \"$UNA\", \"jkt\": \"$(printf 'x%.0s' $(seq 43))\"}")" 'd["session"]')"
uc="$(python3 -c '
import base64, json, sys
part = lambda i: json.loads(base64.urlsafe_b64decode(sys.argv[1].split(".")[i] + "=="))
h, c = part(0), part(1)
print(h["typ"], len(h["x5c"]), c["aud"], c["sub"] == sys.argv[2], c["cnf"]["jkt"] == "x" * 43, c["exp"] - c["iat"], sorted(c))' "$t" "$UNA" 2>/dev/null || true)"
known="$(q bo "select count(*) from users where email = 'una@gmail.com' or id::text = '$UNA'" || true)$(q yt_global "select count(*) from usr" || true)"
if [ -n "$UNA" ] && [ "$uc" = "yt-session+jwt 1 $DOOR_HOST:$PORT True True 3600 ['aud', 'cnf', 'exp', 'iat', 'sub']" ] && [ "$known" = 00 ]; then
	ok "E11 a user registered at the developer's own sign-in, DBinvent told nothing: a session for the door, its uuid, bound to its device's key, an hour"
else bad "E11 the user [$UNA] its session [$uc] known to DBinvent [$known]"; fi

# ── E12 its cell joins through the door ─────────────────────────────────────
dba $DB "create table if not exists public.t (id bigint primary key, v text)" >/dev/null || true
bo POST "/v1/ytg/tenants/$TID/tables" "$TEST_TOK" '{"table": "public.t", "shared": true}'
tables="$CODE"
cell c1 "$(ask "$UNA" '"nick": "Una"')"
if [ "$tables" = 200 ] && admitted c1 "$UNA"; then
	in_cell c1 "insert into t values (1, 'from una')" >/dev/null || true
	nick="$(q $DB "select nick from yt_sec.device where who = '$UNA'" || true)"
	# the row's name takes 80 characters, the user's part of it no fewer than 32
	ukey="$(q postgres "select count(*) from public.yt_config where module = 'X' and name ~ '^ukey/$DB/u/[0-9a-f]{32,64}\$'" || true)"
	if wait_for 120 t_row 1 "from una" && [ "$nick" = Una ] && [ "$ukey" = 1 ]; then
		ok "E12 its cell joined through the door with its session, nobody asked to approve it; its nick beside the device, its column key made; its row reached $DB"
	else bad "E12 joined, its nick [$nick], its column key [$ukey], its row in $DB [$(q $DB "select v from public.t where id = 1" 2>&1)]: $(info c1 problem)"; fi
else bad "E12 the cell did not join: table [$tables $BODY] its device [$(device c1 "$UNA")] link [$(cat "$W/c1/link.out" 2>/dev/null)] info [$(head -c 300 "$W/c1/info.json" 2>/dev/null)]"; fi

# ── E13 sessions under certificates that are not this database's ────────────
dev key "$W/fake.json"; dev certify "$W/fake.json" "$W/other-ca" "$DB" 99 "$DOOR_HOST:$PORT"
newuser mallory@gmail.com; MAL="$NU"
cell c2 "$(ask "$MAL" '"as": "bob.json"')"
cell c13 "$(ask "$MAL" '"as": "fake.json"')"

# ── E14 a session renewed, and one on another device ────────────────────────
NEXT="$(jv "$(sign /session "$(python3 -c 'import json,sys; print(json.dumps({"user": sys.argv[1], "jkt": open(sys.argv[2]).read()}))' "$UNA" "$W/c1/jkt" 2>/dev/null)")" 'd["session"]')"
in_cell c1 "select yt_access_token('$NEXT')" >/dev/null || true
in_cell c1 "insert into t values (2, 'renewed')" >/dev/null || true
went="$(wait_for 120 t_row 2 renewed && echo yes || echo no)"
cell c3 "$NEXT"
sleep 40
if out c2 "for another database than the join names" && out c13 "not made by this door"; then
	ok "E13 a session under another developer's certificate, or one of another CA: not let into $DB"
else bad "E13 other certificates: another developer's [$(out c2 "for another database than the join names" && echo out || told c2 | head -c 400)] another CA's [$(out c13 "not made by this door" && echo out || told c13 | head -c 400)]"; fi
if [ -n "$NEXT" ] && [ "$went" = yes ] && out c3 "bound to another key"; then
	ok "E14 a session renewed: the cell goes on with it; another device holding the same session is not let in"
else bad "E14 the renewed session: [${NEXT:0:12}] the cell's row [$went] the other device [$(out c3 "bound to another key" && echo out || told c3 | head -c 400)]"; fi

# ── E15 sge on the tenant's side ───────────────────────────────────────────
SCHEMA='database:
  - schemaName: public
    tables:
      - table:
          tableName: items
          columns:
            - column:
                name: id
                type: bigint
                constraint:
                  primaryKey: true
            - column:
                name: name
                type: varchar(80)
            - column:
                name: qty
                type: integer'
rh "docker cp - $NAME:/usr/local/bin/" < <(tar -C "$(dirname "$(command -v sge)")" -cf - sge) || true
rh "docker exec -i $NAME bash -c 'mkdir -p /tmp/sg && cat > /tmp/sg/S1__items.yaml'" <<< "$SCHEMA"
sg="$(rh "docker exec $NAME bash -c 'cd /tmp/sg && sge --db_url \"host=127.0.0.1 port=6432 user=yui_dba password=\$(cat $MT/yui_dba.pw) dbname=$DB sslmode=disable\" --source_dir /tmp/sg migrate 2>&1'" || true)"
own="$(q $DB "select pg_get_userbyid(relowner) from pg_class where oid = to_regclass('public.items')" || true)"
bo POST "/v1/ytg/tenants/$TID/tables" "$TEST_TOK" '{"table": "public.items", "shared": true}'
if [ "$own" = "$DB" ] && [ "$CODE" = 200 ]; then
	ok "E15 sge migrated the developer's schema into $DB through ytproxy, as its owner; public.items set up for its cells"
else bad "E15 sge on $DB: owner [$own] sge [$(printf '%s' "$sg" | tail -3 | tr '\n' ' ')] tables [$CODE $BODY]"; fi

# ── E16 sge on the cell's side ─────────────────────────────────────────────
printf '%s\n' "$SCHEMA" > "$W/c1/schema/S1__items.yaml"
mig="$(in_cell c1 "select yt_migrate('$W/c1/schema')" || true)"
cols="$(in_cell c1 "select group_concat(name, ',') from pragma_table_info('items')" || true)"
out="$(in_cell c1 "select yt_migrate('/etc')" || true)"
if [[ "$mig" == *S1__items.yaml* ]] && [ "$cols" = "id,name,qty" ] && [[ "$out" == *"not under YT_MIGRATE_DIRS"* ]]; then
	ok "E16 the same schema deployed in the cell by yt_migrate (mapped for SQLite, synced); a directory outside YT_MIGRATE_DIRS refused"
else bad "E16 the cell's sge: [$mig] columns [$cols] outside [$out]"; fi

# ── E17 DML both ways ───────────────────────────────────────────────────────
pg() { q $DB "select coalesce(string_agg(id || ':' || name || ':' || qty, ' ' order by id), '') from public.items" 2>/dev/null; }
lite() { in_cell c1 "select coalesce(group_concat(id || ':' || name || ':' || qty, ' '), '') from (select * from items order by id)" 2>/dev/null; }
is_pg() { [ "$(pg)" = "$1" ]; }
t9() { [ "$(q $DB "select count(*) from public.items where id = 9" 2>/dev/null)" = 1 ]; }
is_lite() { [ "$(lite)" = "$1" ]; }
in_cell c1 "insert into items values (1, 'bolt', 5)" >/dev/null || true
up1="$(wait_for 120 is_pg "1:bolt:5" && echo yes || echo "no [$(pg)]")"
dba $DB "insert into public.items values (2, 'nut', 7)" >/dev/null || true
down1="$(wait_for 120 is_lite "1:bolt:5 2:nut:7" && echo yes || echo "no [$(lite)]")"
in_cell c1 "update items set qty = 6 where id = 1" >/dev/null || true
dba $DB "update public.items set qty = 8 where id = 2" >/dev/null || true
both="$(wait_for 120 is_pg "1:bolt:6 2:nut:8" && wait_for 60 is_lite "1:bolt:6 2:nut:8" && echo yes || echo "no [pg $(pg)] [cell $(lite)]")"
in_cell c1 "delete from items where id = 2" >/dev/null || true
dba $DB "delete from public.items where id = 1" >/dev/null || true
gone="$(wait_for 120 is_pg "" && wait_for 60 is_lite "" && echo yes || echo "no [pg $(pg)] [cell $(lite)]")"
if [ "$up1$down1$both$gone" = yesyesyesyes ]; then
	ok "E17 DML both ways on public.items: insert, update and delete of the cell reached $DB, its db-admin's reached the cell"
else bad "E17 DML: up [$up1] down [$down1] updates [$both] deletes [$gone] - $(info c1 problem)"; fi

# ── E17.1 the application that embeds a cell sends and gets ──────────────────
GWU="$(rh "docker exec $NAME cat $MT/gw.uuid" || true)"
TEN="${DB#a_}"; BOB_TEN="${BOB_DB#a_}"
if ! { python3 -m venv "$W/venv" && "$W/venv/bin/pip" install -q grpcio cryptography; } > "$W/venv.log" 2>&1; then
	bad "E17.1 grpcio not installed in the run's venv: $(tail -2 "$W/venv.log")"
fi
# direct <cell> <user> <op> [<arg>...]: one call of the application that embeds the cell (direct.py), with the session
# the cell holds now - or TOK - -> its line
direct() {
	GATEWAY="$DOOR_HOST:$PORT" GATEWAY_UUID="$GWU" KEY_DIR="$W/$1/key" CELL_USER="$2" ACCESS_TOKEN="${TOK:-$(cat "$W/$1/token")}" \
		"$W/venv/bin/python" "$HERE/direct.py" "${@:3}" 2>&1 | tail -1 || true
}
# a user's state in the tenant's database, as its developer reads it
ust() { dba $DB "select yt_sec.state('$1')" 2>/dev/null | tail -1; }
ust_is() { [ "$(ust "$1")" = "$2" ]; }
item_is() { [ "$(q $DB "select name from public.items where id = $1" 2>/dev/null)" = "$2" ]; }
ITEMS='create table if not exists items (id bigint primary key, name varchar(80), qty integer)'
newuser dan@acme.example; DAN="$NU"
mkdir -p "$W/c5"
# its own table, never synced, and its own trigger: each row of it an item sent
printf '%s\n;;\n' "$ITEMS" "select yt_setup('items')" "create table basket (id integer primary key, name text, qty int)" > "$W/c5/prelink.sql"
printf '%s' "create trigger basket_sent after insert on basket begin insert into items (id, name, qty) values (new.id, new.name, new.qty); end" >> "$W/c5/prelink.sql"
cell c5 "$(ask "$DAN")"
admitted c5 "$DAN" || true
in_cell c5 "insert into basket values (101, 'by its trigger', 1)" >/dev/null || true
trig="$(wait_for 120 item_is 101 "by its trigger" && echo yes || echo "no: $(info c5 problem)")"
wait_for 60 test -s "$W/c5/identity" || true
# the link stopped: from here on the application makes the calls itself
in_cell c5 "select yt_unlink()" >/dev/null || true
d_put="$(direct c5 "$DAN" put "/a/$TEN/o/$DAN/hello" "from the app" || true)"
d_get="$(direct c5 "$DAN" get "/a/$TEN/o/$DAN/hello" || true)"
d_row="$(direct c5 "$DAN" deliver "$DB" public.items 102 "by a direct call" 2 || true)"
sent="$(wait_for 60 item_is 102 "by a direct call" && echo yes || echo no)"
dba $DB "insert into public.items values (103, 'to the app', 3)" >/dev/null || true
got_103() { [[ "$(direct c5 "$DAN" fetch || true)" == *"$DB.public.items id=103 name=to the app qty=3"* ]]; }
got="$(wait_for 60 got_103 && echo yes || echo "no: $(direct c5 "$DAN" fetch | tail -c 300)")"
if [ "$trig" = yes ] && [ "$d_put" = "ok put" ] && [ "$d_get" = "ok from the app" ] && [ "$sent" = yes ] && [ "$got" = yes ] && [ "$(ust "$DAN")" = none ]; then
	ok "E17.1 the application sends by its SQLite's own trigger and by direct calls (a key put, a row delivered), and gets (its key, the database's rows)"
else bad "E17.1 the application: its trigger [$trig] put [$d_put] get [$d_get] deliver [$d_row] in $DB [$sent] fetch [$got] its state [$(ust "$DAN")]"; fi

# ── E17.2 a cell's configuration changed to pull ────────────────────────────
# the developer's table it never opened to cells; another tenant's table of the same name, open to that tenant's cells
dba $DB "create table public.vault (id bigint primary key, v text)" >/dev/null || true
dba $DB "insert into public.vault values (1, 'not for cells')" >/dev/null || true
dba $BOB_DB "create table public.items (id bigint primary key, name varchar(80), qty integer)" >/dev/null || true
bo POST "/v1/ytg/tenants/$BOB_TID/tables" "$BOB" '{"table": "public.items", "shared": true}'; bob_tab="$CODE"
dba $BOB_DB "insert into public.items values (900, 'of another tenant', 9)" >/dev/null || true
newuser eve@gmail.com; EVE="$NU"
mkdir -p "$W/c6"
printf '%s\n;;\n' "$ITEMS" "select yt_setup('items')" "create table vault (id bigint primary key, v text)" > "$W/c6/prelink.sql"
printf '%s' "select yt_setup('vault')" >> "$W/c6/prelink.sql"
cell c6 "$(ask "$EVE")"
admitted c6 "$EVE" || true
in_cell c6 "insert into items values (110, 'of eve', 1)" >/dev/null || true
joined="$(wait_for 120 item_is 110 "of eve" && echo yes || echo "no: $(info c6 problem)")"
got_c6() { [ "$(in_cell c6 "select name from items where id = 103")" = "to the app" ]; }
down="$(wait_for 120 got_c6 && echo yes || echo no)"
vault="$(in_cell c6 "select count(*) from vault" || true)"
wait_for 60 test -s "$W/c6/identity" || true
e_before="$(direct c6 "$EVE" put "/a/$TEN/o/$EVE/mine" 1 || true)"
# relink <database>: the cell's cluster_db set to it, and linked again
relink() {
	in_cell c6 "insert or replace into yt_config (name, module, value) values ('cluster_db', 'L', '$1')" >/dev/null || true
	in_cell c6 "select yt_link('http://$DOOR_HOST:$PORT', '$ROOT', '$(cat "$W/c6/token")')" >/dev/null || true
}
relink "$BOB_DB"
wait_for 90 ust_is "$EVE" banned || true
estate="$(ust "$EVE")"
sleep 10
pulled="$(in_cell c6 "select (select count(*) from items where id = 900) || ':' || (select count(*) from vault)" || true)"
why="$(dba $DB "select kind || ' ' || source from yt_sec.attempt where who = '$EVE' order by id desc limit 1" || true)"
if [ "$joined$down" = yesyes ] && [ "$bob_tab" = 200 ] && [ "$e_before" = "ok put" ] && [ "$vault" = 0 ] && [ "$pulled" = 0:0 ] && [ "$why" = "other-db link" ]; then
	ok "E17.2 a cell's configuration changed to pull: a table not opened to cells brought nothing; cluster_db of another tenant refused ($why), no row of it came"
else bad "E17.2 the changed configuration: joined [$joined] rows down [$down] the other tenant's table [$bob_tab $BODY] its own call before [$e_before] vault [$vault] pulled [$pulled] the attempt [$why]"; fi

# ── E17.3 the consequence: a ban, and no message ────────────────────────────
in_cell c6 "insert into items values (111, 'while banned', 1)" >/dev/null || true
b_put="$(direct c6 "$EVE" put "/a/$TEN/o/$EVE/mine" 2 || true)"
b_fetch="$(direct c6 "$EVE" fetch || true)"
sleep 20
held="$(q $DB "select count(*) from public.items where id = 111" || true)"
told="$(grep -c -- "$EVE" "$W/calls.jsonl" || true)"
noticed="$(q $DB "select count(*) from yt_sec.notice where who = '$EVE'" || true)"
if [ "$estate" = banned ] && [[ "$b_put" == "refused "* ]] && [[ "$b_fetch" == "refused "* ]] && [ "$held" = 0 ] && [ "$told" = 0 ] && [ "$noticed" = 0 ]; then
	ok "E17.3 the attempt banned its user at once: its cell's row held, its etcd and link calls refused; no message sent of it"
else bad "E17.3 the ban: state [$estate] put [$b_put] fetch [$b_fetch] its row in $DB [$held] messages that name it [$told] notices [$noticed]"; fi

# ── E17.4 the developer lifts it ────────────────────────────────────────────
relink "$DB"
dba $BOB_DB "select yt_sec.unban('$EVE')" >/dev/null 2>&1 || true
still="$(ust "$EVE")"
elift="$(dba $DB "select yt_sec.unban('$EVE')" || true)"
back="$(wait_for 150 item_is 111 "while banned" && echo yes || echo "no: $(info c6 problem)")"
# etcd reads a user's state again 30 s on
let_in() { [ "$(direct c6 "$EVE" put "/a/$TEN/o/$EVE/mine" 3)" = "ok put" ]; }
again="$(wait_for 90 let_in && echo yes || echo no)"
if [ "$still" = banned ] && [ "$elift" = "lifted $EVE" ] && [ "$back$again" = yesyes ] && ust_is "$EVE" lifted; then
	ok "E17.4 the developer lifted its user's ban (another developer's lift changed nothing): the row held came in, its calls go on"
else bad "E17.4 the lift: after another developer's [$still] its own [$elift] the held row [$back] its calls [$again] state [$(ust "$EVE")]"; fi

# ── E17.5 the etcd's separation ─────────────────────────────────────────────
u_put="$(direct c1 "$UNA" put "/a/$TEN/o/$UNA/secret" "una's" || true)"
b_in="$(direct c6 "$EVE" get "/a/$TEN/o/$EVE/mine" || true)"
# hostile <label> <kind> <op> <arg>...: the call refused, eve banned at once for it; then lifted by the developer
SEP=""
hostile() {
	local n r k st own
	n="$(dba $DB "select coalesce(max(id), 0) from yt_sec.attempt" || true)"
	r="$(direct c6 "$EVE" "${@:3}" || true)"
	wait_for 30 ust_is "$EVE" banned || true
	st="$(ust "$EVE")"
	k="$(dba $DB "select string_agg(distinct kind, ',') from yt_sec.attempt where id > ${n:-0} and who = '$EVE'" || true)"
	own="$(direct c6 "$EVE" put "/a/$TEN/o/$EVE/mine" 4 || true)"
	dba $DB "select yt_sec.unban('$EVE')" >/dev/null || true
	if [[ "$r" != "refused "* ]] || [ "$st" != banned ] || [ "$k" != "$2" ] || [[ "$own" != "refused "* ]] || ! wait_for 90 let_in; then
		SEP+=" $1: [$r] state [$st] kind [$k] its own key then [$own];"
	fi
}
hostile "another tenant's range" other-db prefix "/a/$BOB_TEN/"
hostile "a write to another tenant" other-db put "/a/$BOB_TEN/o/$EVE/x" 1
hostile "every key" other-db range '\0' '\0'
hostile "the node's own keys" management prefix /yt/
hostile "a management call" management call /etcdserverpb.Auth/UserList
if [ "$u_put" = "ok put" ] && [ "$b_in" = "ok 3" ] && [ -z "$SEP" ]; then
	ok "E17.5 etcd: another tenant's range read or written, every key, the node's own keys, a management call: each refused, its user banned at once"
else bad "E17.5 etcd: una's own key [$u_put] eve's own [$b_in]$SEP"; fi
# counted: another user's range and outbox, a path that is none of the door's
c_out=""
for _ in 1 2 3 4; do c_out+="$(direct c6 "$EVE" prefix "/a/$TEN/o/$UNA/" || true);"; done
c_out+="$(direct c6 "$EVE" put "/a/$TEN/o/$UNA/secret" "eve's" || true);"
wait_for 30 ust_is "$EVE" watch || true
w1="$(ust "$EVE")"; w_own="$(direct c6 "$EVE" put "/a/$TEN/o/$EVE/mine" 5 || true)"
for _ in 1 2 3; do c_out+="$(direct c6 "$EVE" prefix "/a/$TEN/d/$UNA/" || true);"; done
for _ in 1 2; do c_out+="$(direct c6 "$EVE" call /node.Node/state || true);"; done
wait_for 30 ust_is "$EVE" banned || true
w2="$(ust "$EVE")"
kinds="$(dba $DB "select string_agg(kind || ' ' || source || ' ' || n, ',' order by kind) from (select kind, source, count(*) n from yt_sec.attempt
	where who = '$EVE' and not hostile group by kind, source) x" || true)"
u_get="$(direct c1 "$UNA" get "/a/$TEN/o/$UNA/secret" || true)"
let="$(grep -o 'ok[^;]*;' <<< "$c_out" | head -3 || true)"
if [ -z "$let" ] && [ "$w1" = watch ] && [ "$w_own" = "ok put" ] && [ "$w2" = banned ] && [ "$kinds" = "other-user etcd 8,refused door 2" ] && [ "$u_get" = "ok una's" ]; then
	ok "E17.5 another user's keys, and a path that is none of the door's: refused and counted - 5 watched, 5 more banned; una's key as it was"
else bad "E17.5 counted: let through [$let] after 5 [$w1] its own call then [$w_own] after 10 [$w2] audited [$kinds] una's key [$u_get] answers [$(head -c 400 <<< "$c_out")]"; fi
dba $DB "select yt_sec.unban('$EVE')" >/dev/null || true
in_cell c6 "select yt_unlink()" >/dev/null || true

# ── E17.6 a developer's suspicious calls at the back office ─────────────────
accounts "{\"bots\": [\"$OPSBOT\"]}"
INST="$(q bo "select id from ytg_instance where name = 'm1'" || true)"
GIL="$(signup gil@gmail.com "$(pwd_)" || true)"
GIL_SUB="$(sub_of gil@gmail.com || true)"
bo POST /v1/ytg/tenants "$GIL" '{"website": "gil.dev"}'
GIL_DB="$(jv "$BODY" 'd["db"]')"
gstate() { q yt_global "select yt_sec.state('$1')" 2>/dev/null; }
g1=""
for _ in 1 2 3; do bo POST "/v1/ytg/tenants/$TID/notify" "$GIL" '{"kind": "telegram", "target": "-1", "secret": "1:x"}'; g1+="$CODE "; done
for _ in 1 2; do bo POST "/v1/ytg/orgs/$TEST_ORG/wipe" "$GIL"; g1+="$CODE "; done
gw="$(gstate "$GIL_SUB")"
bo GET /v1/ytg/tenants "$GIL"; gserved="$CODE"
g2=""
for _ in 1 2 3; do bo POST "/v1/ytg/instances/$INST/developers/$GIL_SUB/unban" "$GIL"; g2+="$CODE "; done
for _ in 1 2; do bo POST "/v1/ytg/tenants/$BOB_TID/tables" "$GIL" '{"table": "public.items", "shared": true}'; g2+="$CODE "; done
gb="$(gstate "$GIL_SUB")"
bo GET /v1/ytg/tenants "$GIL"; gout="$CODE $BODY"
# [B4] [B8] while gil is banned: its database held, its mailbox under another spelling refused
held_is() { [ "$(q bo "select held from ytg_tenant where db = '$1'" 2>/dev/null)" = "$2" ]; }
wait_for 60 held_is "$GIL_DB" t || true
hold_on="$(q bo "select held from ytg_tenant where db = '$GIL_DB'" || true) $(q $GIL_DB "select value from public.yt_config where module = 'C' and name = 'frozen'" || true) $(q $GIL_DB "select value from public.yt_config where module = 'C' and name = 'tenant_dev'" || true)"
hold_w="$(dba $GIL_DB "create table public.while_held (id int)" || true)"
GIL2="$(signup g.i.l+again@gmail.com "$(pwd_)" || true)"
bo POST /v1/ytg/tenants "$GIL2" '{}'; again_dev="$CODE $BODY"
gtold() { [ "$(tg_seen "$GIL_SUB" "$1")" = 1 ]; }
wait_for 60 gtold banned || true
gtg="$(tg_seen "$GIL_SUB" banned)"
bo POST "/v1/ytg/instances/$INST/developers/$GIL_SUB/unban" "$OPS_TOK"; glift="$CODE $(jv "$BODY" 'd.get("lifted")')"
gback() { bo GET /v1/ytg/tenants "$GIL"; [ "$CODE" = 200 ]; }
wait_for 30 gback || true
if [ -n "$GIL_DB" ] && [ "$g1" = "404 404 404 403 403 " ] && [ "$gw" = watch ] && [ "$gserved" = 200 ] && [ "$g2" = "403 403 403 404 404 " ] && [ "$gb" = banned ] \
	&& [[ "$gout" == 403*YG-E037* ]] && [ "$gtg" = 1 ] && [ "$glift" = "200 True" ] && [ "$CODE" = 200 ]; then
	ok "E17.6 a developer's calls that are not its own at the back office: refused - 5 watched, 5 more banned; DBinvent told (Telegram), its every call refused (YG-E037) until DBinvent lifted it"
else bad "E17.6 the developer: tenant [$GIL_DB] calls [$g1] state [$gw] served [$gserved] calls [$g2] state [$gb] then [$gout] telegram [$gtg] the lift [$glift] after it [$CODE]"; fi

# ── B4, B8 the banned developer's databases, and the same person again ──────
wait_for 60 held_is "$GIL_DB" f || true
hold_off="$(q bo "select held from ytg_tenant where db = '$GIL_DB'" || true) $(q $GIL_DB "select value from public.yt_config where module = 'C' and name = 'frozen'" || true)"
held_go() { [ -z "$(dba $GIL_DB "create table if not exists public.after_lift (id int)")" ]; }
wait_for 60 held_go || true
hold_w2="$(q $GIL_DB "select to_regclass('public.after_lift') is not null and to_regclass('public.while_held') is null" || true)"
if [ "$hold_on" = "t true blocked" ] && [[ "$hold_w" == *"is frozen"* ]] && [ "$hold_off" = "f false" ] && [ "$hold_w2" = t ]; then
	ok "B8 a banned developer's database held - frozen on its yt-mt, its own writes refused, its users' sessions taken no more - and let go with the lift"
else bad "B8 the hold: banned [$hold_on] a write then [$hold_w] lifted [$hold_off] a write then [$hold_w2]"; fi
if [ -n "$GIL2" ] && [[ "$again_dev" == 403*YG-E037* ]]; then ok "B4 a banned developer's mailbox under another spelling, a new account: refused (YG-E037)"
else bad "B4 the same person again: token [${GIL2:0:12}] [$again_dev]"; fi

# ── B5 one free tier a person ───────────────────────────────────────────────
bo POST /v1/ytg/tenants "$(bsess b.o.b+two@gmail.com || true)" '{}'; two="$CODE $BODY"
bo POST /v1/ytg/tenants "$BOB" '{}'; second="$CODE $BODY"
accounts "{\"bots\": [\"$OPSBOT\"], \"$CFA\": {\"token\": \"$CFT\", \"type\": \"standard\", \"zones\": [{\"name\": \"bobapp.dev\", \"plan\": \"free\"}]}}"
bo POST /v1/ytg/cloudflare "$(bsess hal@gmail.com || true)" "{\"account\": \"$CFA\", \"token\": \"$CFT\", \"domain\": \"id.bobapp.dev\"}"; shared_cf="$CODE $BODY"
bo POST /v1/ytg/tenants "$(bsess kit@gmail.com false || true)" '{}'; unverified="$CODE $BODY"
# an account with no address at all: a sign-in through a service that gives none
NOADDR="$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
q bo "with u as (insert into users (email_verified) values (true) returning id)
	insert into sessions (token_hash, user_id, expires_at) select encode(sha256('$NOADDR'::bytea), 'hex'), id, now() + interval '1 hour' from u" >/dev/null
bo POST /v1/ytg/tenants "session:$NOADDR" '{}'; noaddr="$CODE $BODY"
if [[ "$two" == 403*YG-E025* || "$two" == 409*YG-E025* ]] && [[ "$shared_cf" == 409*YG-E039* ]] && [[ "$unverified" == 401*YG-E001* ]] && [[ "$noaddr" == 403*YG-E038* ]] && [[ "$second" == 409*YG-E051* ]]; then
	ok "B5 one free tier a person: its mailbox spelled another way (YG-E025), its Cloudflare account under another account (YG-E039), an address not confirmed (YG-E001) or none (YG-E038), a second database (YG-E051) - each refused"
else bad "B5 one free tier: the mailbox [$two] a second database [$second] the Cloudflare account [$shared_cf] not verified [$unverified] no address [$noaddr]"; fi

# ── E17.7 a developer's registration is filtered, a user's is not ───────────
dan_in="$(q postgres "select count(*) from public.yt_config where module = 'K' and value = '$DB:$DAN'" || true)"
if [ "$days" = 30 ] && [ -n "$DAN" ] && [ "$dan_in" = 1 ] && [ "$sent" = yes ]; then
	ok "E17.7 of one company's domain: the developer (E6) filtered - a month; the user dan@acme.example registered at the developer's own sign-in, its cell in"
else bad "E17.7 the developer's days [$days] the user [$DAN] its cell in $DB [$dan_in] its rows [$sent]"; fi

# ── B1 whose rows a table's are ─────────────────────────────────────────────
dba $DB "create table public.diary (id bigint primary key, user_id text not null, v text)" >/dev/null || true
bo POST "/v1/ytg/tenants/$TID/tables" "$TEST_TOK" '{"table": "public.diary"}'; unsaid="$CODE $BODY"
bo POST "/v1/ytg/tenants/$TID/tables" "$TEST_TOK" '{"table": "public.diary", "owner_column": "no_such"}'; no_col="$CODE"
bo POST "/v1/ytg/tenants/$TID/tables" "$TEST_TOK" '{"table": "public.diary", "owner_column": "user_id"}'; owned="$CODE"
newuser flo@gmail.com; FLO="$NU"
DIARY='create table if not exists diary (id bigint primary key, user_id text not null, v text)'
mkdir -p "$W/c10"
printf '%s\n;;\n%s' "$DIARY" "select yt_setup('diary')" > "$W/c10/prelink.sql"
cell c10 "$(ask "$FLO")"
in10="$(admitted c10 "$FLO" && echo yes || echo "no [$(device c10 "$FLO")]")"
in_cell c1 "$DIARY" >/dev/null || true
in_cell c1 "select yt_setup('diary')" >/dev/null || true
in_cell c1 "insert into diary values (1, '$UNA', 'by una')" >/dev/null || true
in_cell c10 "insert into diary values (2, '$FLO', 'by flo')" >/dev/null || true
diary() { q $DB "select coalesce(string_agg(id::text, ',' order by id), '') from public.diary" 2>/dev/null; }
diary_is() { [ "$(diary)" = "$1" ]; }
wait_for 120 diary_is 1,2 || true
dba $DB "insert into public.diary values (3, '$UNA', 'to una'), (4, '$FLO', 'to flo')" >/dev/null || true
seen() { in_cell "$1" "select group_concat(id, ',') from (select id from diary order by id)"; }
seen_is() { [ "$(seen "$1")" = "$2" ]; }
sees="$(wait_for 90 seen_is c1 1,3 && wait_for 90 seen_is c10 2,4 && echo yes || echo no)"
# flo writes a row in una's name, and one of its own after it
in_cell c10 "insert into diary values (5, '$UNA', 'forged')" >/dev/null || true
in_cell c10 "insert into diary values (6, '$FLO', 'after it')" >/dev/null || true
wait_for 90 diary_is 1,2,3,4,6 || true
f_audit="$(q $DB "select kind || ' ' || source from yt_sec.attempt where who = '$FLO' order by id desc limit 1" || true)"
if [[ "$unsaid" == 400*YG-E040* ]] && [ "$no_col" != 200 ] && [ "$owned" = 200 ] && [ "$in10" = yes ] && [ "$sees" = yes ] \
	&& diary_is 1,2,3,4,6 && [ "$(seen c1)" = 1,3 ] && [ "$f_audit" = "other-user link" ]; then
	ok "B1 a table whose rows' owner is not said is not opened (YG-E040); with its owner column each user's cell has its own rows alone, a row written in another's name is refused and counted"
else bad "B1 whose rows: unsaid [$unsaid] no column [$no_col] owned [$owned] flo's cell [$in10] in $DB [$(diary)] una sees [$(seen c1)] flo sees [$(seen c10)] audited [$f_audit]"; fi

# ── B3 one user's share, a row's size ───────────────────────────────────────
in_cell c10 "insert into t values (1000, hex(zeroblob(40000)))" >/dev/null || true
in_cell c10 "insert into t values (1001, 'small')" >/dev/null || true
small="$(wait_for 90 t_row 1001 small && echo yes || echo "no: $(info c10 problem)")"
big="$(q $DB "select count(*) from public.t where id = 1000" || true)"
python3 -c 'print("\n;;\n".join(f"insert into t values ({i}, {chr(39)}n{chr(39)})" for i in range(1002, 1067)), end="")' > "$W/c10/many.sql"
in_cell c10 "$(cat "$W/c10/many.sql")" >/dev/null || true
many() { [ "$(q $DB "select count(*) from public.t where id between 1002 and 1066" 2>/dev/null)" -ge 50 ]; }
wait_for 120 many || true
sleep 15
in_cell c10 "insert into t values (1067, 'past its share')" >/dev/null || true
in_cell c1 "insert into t values (1100, 'una goes on')" >/dev/null || true
others="$(wait_for 90 t_row 1100 "una goes on" && echo yes || echo "no: $(info c1 problem)")"
sleep 15
past="$(q $DB "select count(*) from public.t where id = 1067" || true)"
f_why="$(info c10 problem)"
if [ "$small" = yes ] && [ "$big" = 0 ] && [ "$others" = yes ] && [ "$past" = 0 ] && [[ "$f_why" == *YT-E2028* ]]; then
	ok "B3 one user's share: a row larger than one may be is refused, the next goes in; past its day's writes flo waits (YT-E2028), una goes on"
else bad "B3 a user's share: the small row [$small] the large one [$big] una's [$others] flo's past its share [$past] told [$f_why]"; fi

# ── B6 a user that is everybody ─────────────────────────────────────────────
n=31; star=""
for u in '*' 'a:*' 'a/b' ''; do cell "c$n" "$(ask "$u" '"claims": {}')"; n=$((n + 1)); done
sleep 40
for n in 31 32 33 34; do out "c$n" "no user's uuid" && star+="out " || star+="[$(told "c$n" | head -c 300)] "; done
if [ "$star" = "out out out out " ]; then ok "B6 a user named *, with : or / in its id, or with none: not let in at the door, which takes a uuid"
else bad "B6 such users: $star"; fi

# ── B9 slow attempts, B10 a watch's end ─────────────────────────────────────
q $DB "insert into yt_sec.attempt (who, kind, hostile, source, detail, at)
	select 'slow-one', 'refused', false, 'e2e', 'one in 25 minutes', now() - interval '25 minutes' * g from generate_series(1, 49) g" >/dev/null || true
b9="$(q $DB "select yt_sec.state('slow-one')" || true) $(q $DB "select yt_sec.attempt('slow-one', 'refused', 'e2e', 'the 50th')" || true) $(q $DB "select yt_sec.state('slow-one')" || true)"
q $DB "update yt_sec.ban set at = at - interval '25 hours' where who = 'slow-one'" >/dev/null || true
b10="$(q $DB "select yt_sec.state('slow-one')" || true)"
if [ "$b9" = "none watch watch" ]; then ok "B9 fifty refused calls a day, one in 25 minutes: watched"; else bad "B9 slow attempts: [$b9]"; fi
if [ "$b10" = none ]; then ok "B10 a watch ends by itself a day on"; else bad "B10 the watch a day on: [$b10]"; fi

# ── B11 the developer's sign-in changes its keys ────────────────────────────
cp "$W/dev.json" "$W/old.json"; k_was="$(serial "$W/old.json")"
dev key "$W/new.json"
certify "$W/new.json" "$DB" "$TID" "$TEST_TOK" ', "replace": true'; k_new="$(serial "$W/new.json")"
mv "$W/new.json" "$W/dev.json" # the sign-in signs with it from now
newuser ivy@gmail.com; IVY="$NU"
cell c11 "$(ask "$IVY")"
in11="$(admitted c11 "$IVY" && echo yes || echo "no [$(device c11 "$IVY")] $(cat "$W/c11/link.out" 2>/dev/null)")"
una_asks() { python3 -c 'import json,sys; print(json.dumps({"user": sys.argv[1], "jkt": open(sys.argv[2]).read()}))' "$UNA" "$W/c1/jkt"; }
OLD="$(dev session "$W/old.json" "$(una_asks)" || true)"
old_out() { [[ "$(TOK="$OLD" direct c1 "$UNA" get "/a/$TEN/o/$UNA/secret")" == "refused UNAUTHENTICATED"*replaced* ]]; }
old_key="$(wait_for 90 old_out && echo out || echo "in: $(TOK="$OLD" direct c1 "$UNA" get "/a/$TEN/o/$UNA/secret")")"
renew "$W/old.json"; old_renewed="$CODE $BODY"
in_cell c1 "select yt_access_token('$(jv "$(sign /session "$(una_asks)")" 'd["session"]')')" >/dev/null || true
in_cell c1 "insert into t values (1101, 'the next session')" >/dev/null || true
goes_on="$(wait_for 120 t_row 1101 "the next session" && echo yes || echo "no: $(info c1 problem)")"
if [ -n "$k_new" ] && [ "$k_new" -gt "$k_was" ] && [ "$in11" = yes ] && [ "$old_key" = out ] && [[ "$old_renewed" == 401*YG-E044* ]] && [ "$goes_on" = yes ]; then
	ok "B11 the developer's key replaced: a user of the new one joins; the old one's sessions are taken no more, its renewal refused (YG-E044); a device goes on with its next session"
else bad "B11 the new key: number [$k_was] then [$k_new] its user's cell [$in11] the old key's session [$old_key] its renewal [$old_renewed] the next session [$goes_on]"; fi

# ── E18 the developer's notice routes ──────────────────────────────────────
BOT="$((RANDOM + 100000)):AAE$(head -c 24 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 30)"
DCFA="$(head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n')"; DCFT="cft-$(head -c 18 /dev/urandom | base64 | tr -dc 'A-Za-z0-9')"
accounts "{\"bots\": [\"$BOT\", \"$OPSBOT\"], \"$DCFA\": {\"token\": \"$DCFT\", \"type\": \"standard\", \"zones\": []}}"
set_tg() { bo POST "/v1/ytg/tenants/$TID/notify" "$TEST_TOK" "{\"kind\": \"telegram\", \"target\": \"-100777\", \"secret\": \"$BOT\"}"; [ "$CODE" = 200 ]; }
wait_for 90 set_tg || true
tg="$CODE $BODY"
bo POST "/v1/ytg/tenants/$TID/notify" "$TEST_TOK" "{\"kind\": \"email\", \"target\": \"dev@example.com\", \"account\": \"$DCFA\", \"sender\": \"yt@example.com\", \"secret\": \"$DCFT\"}"
em="$CODE"
routes="$(q $DB "select string_agg(kind || ':' || target, ',' order by kind) from yt_sec.route" || true)"
plain="$(q $DB "select count(*) from yt_sec.route where secret like '%$BOT%' or secret like '%$DCFT%' or secret like '%${BOT#*:}%'" || true)"
bo POST "/v1/ytg/tenants/$TID/notify" "$BOB" "{\"kind\": \"telegram\", \"target\": \"-1\", \"secret\": \"$BOT\"}"
if [ "${tg%% *}" = 200 ] && [ "$em" = 200 ] && [ "$routes" = "email:dev@example.com,telegram:-100777" ] && [ "$plain" = 0 ] && [ "$CODE" = 404 ]; then
	ok "E18 the developer's routes set: Telegram and its own Cloudflare account's email, their keys sealed in $DB; another developer's call: 404"
else bad "E18 the routes: telegram [$tg] email [$em] rows [$routes] plain keys [$plain] another's [$CODE $BODY]"; fi

# ── E19 a cell ban, its notices ────────────────────────────────────────────
dba $DB "create table if not exists public.inj (id int primary key, v text)" >/dev/null || true
bo POST "/v1/ytg/tenants/$TID/tables" "$TEST_TOK" '{"table": "public.inj", "shared": true}'
inj_tab="$CODE"
INJ='v) select 1, current_user --'
mkdir -p "$W/c4"
printf '%s' "create table inj (id integer primary key, \"$INJ\" text)"$'\n;;\n'"select yt_setup('inj')" > "$W/c4/prelink.sql"
cell c4 "$(ask "$UNA")"
C4="${PIDS[-1]}"
admitted c4 "$UNA" || true
in_cell c4 "insert into inj values (1, 'x')" >/dev/null || true
st() { dba $DB "select yt_sec.state('$UNA')" 2>/dev/null; }
is_banned() { [ "$(st)" = banned ]; }
wait_for 150 is_banned || true
state="$(st)"
kill "$C4" 2>/dev/null || true
notes() { q $DB "select coalesce(string_agg(route || ':' || state || ':' || status, ',' order by route), '') from yt_sec.notice where who = '$UNA' and state = '$1'" 2>/dev/null; }
sent() { [ "$(notes "$1")" = "email:$1:sent,telegram:$1:sent" ]; }
wait_for 120 sent banned || true
banned_notes="$(notes banned)"
in_cell c1 "insert into items values (9, 'held', 1)" >/dev/null || true
sleep 20
held="$(q $DB "select count(*) from public.items where id = 9" || true)"
tgc="$(python3 - "$W/calls.jsonl" "$UNA" <<'PY'
import json, sys
n = 0
for l in open(sys.argv[1]):
    c = json.loads(l)
    b = c.get("body") or {}
    if c["path"] == "/bot<token>/sendMessage" and c["keyed"] and b.get("chat_id") == "-100777" and sys.argv[2] in b.get("text", "") and "banned" in b.get("text", ""):
        n += 1
print(n)
PY
)"
emc="$(python3 - "$W/calls.jsonl" "$UNA" "$DCFA" <<'PY'
import json, sys
n = 0
for l in open(sys.argv[1]):
    c = json.loads(l)
    b = c.get("body") or {}
    if c["path"] == f"/client/v4/accounts/{sys.argv[3]}/email/sending/send" and c["keyed"] and b.get("to") == "dev@example.com" \
            and (b.get("from") or {}).get("address") == "yt@example.com" and sys.argv[2] in b.get("subject", "") + b.get("text", ""):
        n += 1
print(n)
PY
)"
leaked="$(grep -c -e "$BOT" -e "$DCFT" "$W/calls.jsonl" || true)"
logged="$(rh "docker logs $NAME 2>&1 | grep -a -c -e '${BOT#*:}' -e '$DCFT'" || true)"
if [ "$inj_tab" = 200 ] && [ "$state" = banned ] && [ "$banned_notes" = "email:banned:sent,telegram:banned:sent" ] && [ "$tgc" = 1 ] && [ "$emc" = 1 ] \
	&& [ "$held" = 0 ] && [ "$leaked" = 0 ] && [ "${logged:-0}" = 0 ]; then
	ok "E19 an injection through una's cell: banned at once; its notices sent over both routes (the stubbed Telegram bot, its own Cloudflare account); its other cell held; no key in a log"
else bad "E19 the ban: table [$inj_tab] state [$state] notices [$banned_notes] telegram [$tgc] email [$emc] held row [$held] keys in the stub's log [$leaked] in the yt-mt's [$logged]"; fi

# ── E20 the developer lifts it ─────────────────────────────────────────────
lift="$(dba $DB "select yt_sec.unban('$UNA')" || true)"
wait_for 120 sent lifted || true
lifted_notes="$(notes lifted)"
came="$(wait_for 150 t9 && echo yes || echo no)"
if [ "$lift" = "lifted $UNA" ] && [ "$lifted_notes" = "email:lifted:sent,telegram:lifted:sent" ] && [ "$came" = yes ]; then
	ok "E20 the developer lifted it from its db-admin: 'lifted' noticed over both routes; the row held while banned reached $DB"
else bad "E20 the lift: [$lift] notices [$lifted_notes] the held row [$came]"; fi

# ── E21 the developer at yui ───────────────────────────────────────────────
INST="$(q bo "select id from ytg_instance where name = 'm1'" || true)"
# the yt-mt's one node: its cluster's leader
NODEU="$(q postgres "select value from public.yt_config where module = 'C' and name = 'leader_uuid'" || true)"
q bo "update ytg_instance set node = '$NODEU' where id = $INST and node = ''" >/dev/null || true
bo GET "/v1/ytg/instances/$INST/sso" "$OPS_TOK"
rules_code="$CODE$([[ "$BODY" == *"dba-$DB"* ]] && echo " named" || true)" # the rules an instance with its own sso file is given
# enter <ticket> <origin>: a ticket posted to yui, as a page of that origin does -> YENTER the status, YS the session
enter() {
	local out
	out="$(printf 'ticket=%s' "$1" | rh "docker exec -i $NAME curl -ks --max-time 60 -o /dev/null -D - -X POST -H 'origin: $2' \
		-H 'content-type: application/x-www-form-urlencoded' --data-binary @- https://127.0.0.1:8083/api/dash/enter" | tr -d '\r')" || true
	YENTER="$(awk 'NR == 1 { print $2 }' <<< "$out")"
	YS="$(sed -n 's/^[Ss]et-[Cc]ookie: signon_session=\([^;]*\);.*/\1/p' <<< "$out")"
}
# open_yui <session> <tenant>: a developer signed in to the dash opens yui on its database -> YS, YENTER, YTICKET, YURL
open_yui() {
	bo POST "/v1/ytg/tenants/$2/yui" "$1"
	YTICKET="$(jv "$BODY" 'd["ticket"]')"; YURL="$(jv "$BODY" 'd["url"]')"
	enter "$YTICKET" "$DASH_ORIGIN"
}
bo POST "/v1/ytg/tenants/$TID/yui" "$CARL"; not_its="$CODE"
bo POST "/v1/ytg/tenants/$TID/yui" "$TEST_TOK"
enter "$(jv "$BODY" 'd["ticket"]')" https://evil.example; elsewhere="$YENTER$YS"
open_yui "$TEST_TOK" "$TID"; DEVS="$YS"; let="$YENTER $YURL"
enter "$YTICKET" "$DASH_ORIGIN"; twice="$YENTER$YS"
DEV_ID="$(yui_of "$TEST_ORG" || true)"
# ysql <sql>: the developer's statement at yui (POST /api/v1/nc/sql, its session) -> YBODY, YCODE
ysql() {
	local out
	out="$(python3 -c 'import json,sys; print(json.dumps({"cid": sys.argv[1], "sql": sys.argv[2]}))' "$CLUSTER" "$1" \
		| rh "docker exec -i $NAME curl -ks --max-time 60 -X POST -H 'content-type: application/json' -H 'cookie: signon_session=$DEVS' \
			--data-binary @- -w '\n%{http_code}' https://127.0.0.1:8083/api/v1/nc/sql" 2>&1)" || true
	YCODE="$(tail -1 <<< "$out")"; YBODY="$(sed '$d' <<< "$out" || true)"
}
ysql "select current_user, (select count(*) from public.items) >= 0"
me="$(jv "$YBODY" 'd["rows"][0][0]')"
if [ "$rules_code" = "200 named" ] && [ "$let" = "303 https://127.0.0.1:8083/api/dash/enter" ] && [ -n "$DEV_ID" ] && [ "$YCODE" = 200 ] && [ "$me" = "$DB" ] \
	&& [ "$not_its" = 404 ] && [ "$elsewhere" = 403 ] && [ "$twice" = 403 ]; then
	ok "E21 the developer opened yui from the dash: its db-admin runs its statement in $DB as the database's owner; its ticket is taken once, from the dash alone, and nobody else gets one"
else bad "E21 yui: the rules [$rules_code] let in [$let] as [$DEV_ID] another account's call [$not_its] from another site [$elsewhere] the ticket again [$twice] the statement [$YCODE $YBODY] as [$me] - $(rh "docker logs $NAME 2>&1 | grep -a -i 'yui' | tail -3")"; fi

# ── E22 a developer's ban ──────────────────────────────────────────────────
ysql "select * from a_zzzzzzzzzzzz.public.items"
hostile="$YCODE $(jv "$YBODY" 'd.get("error") or d' | head -c 200)"
ysql "select 1"
after="$YCODE"
dstate="$(q yt_global "select yt_sec.state('$DEV_ID')" || true)"
dnotes() { q bo "select coalesce(string_agg(state || ':' || status, ',' order by id), '') from ytg_dev_notice where who = '$DEV_ID' and state = '$1'" 2>/dev/null; }
dsent() { [ "$(dnotes "$1")" = "$1:sent" ]; }
wait_for 90 dsent banned || true
bnotes="$(dnotes banned)"
btg="$(tg_seen "$DEV_ID" banned)"
if [ "${hostile%% *}" = 403 ] && [ "$after" = 403 ] && [ "$dstate" = banned ] && [ "$bnotes" = "banned:sent" ] && [ "$btg" = 1 ]; then
	ok "E22 the developer's statement on another database's table: banned at once in yt_global, its next refused; the back office noticed DBinvent (Telegram)"
else bad "E22 the developer's ban: the statement [$hostile] the next [$after] state [$dstate] notices [$bnotes] telegram [$btg]"; fi

# ── E23 DBinvent lifts it ──────────────────────────────────────────────────
bo POST "/v1/ytg/instances/$INST/developers/$DEV_ID/unban" "$TEST_TOK"
self_lift="$CODE"
bo POST "/v1/ytg/instances/$INST/developers/$DEV_ID/unban" "$OPS_TOK"
lift="$CODE $(jv "$BODY" 'd.get("lifted")')"
lstate="$(q yt_global "select yt_sec.state('$DEV_ID')" || true)"
wait_for 90 dsent lifted || true
lnotes="$(dnotes lifted)"
ltg="$(tg_seen "$DEV_ID" "let in again")"
# yui reads a developer's state again 30 s on
back() { ysql "select 1"; [ "$YCODE" = 200 ]; }
wait_for 60 back || true
if [ "$self_lift" = 403 ] && [ "$lift" = "200 True" ] && [ "$lstate" = lifted ] && [ "$lnotes" = "lifted:sent" ] && [ "$ltg" = 1 ] && [ "$YCODE" = 200 ]; then
	ok "E23 DBinvent lifted it (its operator; the developer's own call refused): lifted in yt_global, noticed to DBinvent; the developer's statement runs again"
else bad "E23 the lift: the developer's own [$self_lift] the operator's [$lift] state [$lstate] notices [$lnotes] telegram [$ltg] the statement [$YCODE $YBODY]"; fi

# ── E24 the developers' env keys ───────────────────────────────────────────
# jo key value ...: a JSON object of the pairs; a key ending in [] takes a comma list, one ending in # a number
jo() { python3 -c 'import json,sys
a = sys.argv[1:]; d = {}
for k, v in zip(a[::2], a[1::2]):
    if k.endswith("[]"): d[k[:-2]] = [x for x in v.split(",") if x]
    elif k.endswith("#"): d[k[:-1]] = int(v)
    else: d[k] = v
print(json.dumps(d))' "$@"; }
# ycall <session> <path> <json>: a developer's call at yui (POST /api/v1/nc<path>) -> YBODY, YCODE
ycall() {
	local out
	out="$(printf '%s' "$3" | rh "docker exec -i $NAME curl -ks --max-time 60 -X POST -H 'content-type: application/json' \
		-H 'cookie: signon_session=$1' --data-binary @- -w '\n%{http_code}' https://127.0.0.1:8083/api/v1/nc$2" 2>&1)" || true
	YCODE="$(tail -1 <<< "$out")"; YBODY="$(sed '$d' <<< "$out" || true)"
}
# the second developer (bob, E7) at yui
open_yui "$BOB" "$BOB_TID"; BOBS="$YS"
K1="one-$(pwd_)"; K2="two-$(pwd_)"; K3="bob-$(pwd_)"
ycall "$DEVS" /dev/env/set "$(jo cid "$CLUSTER" name API_KEY value "$K1")"; e1="$YCODE"
ycall "$BOBS" /dev/env/set "$(jo cid "$CLUSTER" name API_KEY value "$K2")"; e2="$YCODE"
ycall "$BOBS" /dev/env/set "$(jo cid "$CLUSTER" name BOB_ONLY value "$K3")"; e3="$YCODE"
ycall "$DEVS" /dev/env "$(jo cid "$CLUSTER")"
listed="$YCODE $(jv "$YBODY" '",".join(k["name"] for k in d["keys"])')"; shown="$(grep -c -- "$K1" <<< "$YBODY" || true)"
ycall "$BOBS" /dev/env "$(jo cid "$CLUSTER")"; blisted="$(jv "$YBODY" '",".join(k["name"] for k in d["keys"])')"
plain="$(q $DB "select count(*) from yt_sec.env where secret like '%$K1%'" || true)$(q $BOB_DB "select count(*) from yt_sec.env where secret like '%$K2%' or secret like '%$K3%'" || true)"
ysql "select secret from yt_sec.env"; owner_read="$YCODE"
ycall "$DEVS" /dev/env/set "$(jo cid "$CLUSTER" name 'a:b' value x)"; badname="$YCODE"
if [ "$e1$e2$e3" = 200200200 ] && [ "$listed" = "200 API_KEY" ] && [ "$shown" = 0 ] && [ "$blisted" = "API_KEY,BOB_ONLY" ] && [ "$plain" = 00 ] \
	&& [ "$owner_read" = 403 ] && [ "$badname" = 400 ]; then
	ok "E24 two developers' env keys set at yui, each in its own database: sealed there (no plain value), listed by name alone; the database's owner reads no sealed key"
else bad "E24 env keys: set [$e1 $e2 $e3] listed [$listed] value shown [$shown] bob's [$blisted] plain [$plain] the owner's read [$owner_read] a bad name [$badname]"; fi

# ── E25 the developer's functions in the sandbox ───────────────────────────
# fnset <session> <target> <keys> <code>: a function kept at yui -> its id in FNID
fnset() { ycall "$1" /dev/fn/set "$(jo cid "$CLUSTER" target "$2" 'secrets[]' "$3" code "$4")"; FNID="$(jv "$YBODY" 'd["id"]')"; FNCODES="${FNCODES:-}$YCODE "; }
fnset "$DEVS" public.items API_KEY 'import os
k = SECRET.get("API_KEY")
c = DB.cursor()
c.execute("select current_user, current_database()")
r = c.fetchone()
print("key=" + k + " as=" + r[0] + " db=" + r[1] + " home=" + str(os.getenv("HOME")) + " rt=" + str(os.getenv("RPPD_RUNTIME")))'
F_OWN="$FNID"
fnset "$DEVS" public.items BOB_ONLY 'print("bob=" + SECRET.get("BOB_ONLY"))'; F_OTHER="$FNID"
fnset "$DEVS" public.items API_KEY 'print("unnamed=" + SECRET.get("NOT_NAMED"))'; F_UNNAMED="$FNID"
fnset "$DEVS" public.items '' 'c = DB.cursor()
c.execute("select count(*) from pg_authid")
print("authid=" + str(c.fetchone()[0]))'; F_AUTHID="$FNID"
fnset "$DEVS" public.items '' 'c = DB.cursor()
c.execute("set role postgres")
print("role=set")'; F_ROLE="$FNID"
fnset "$DEVS" public.items '' 'print("file=" + open("/etc/passwd").read())'; F_FILE="$FNID"
ycall "$DEVS" /dev/fn/set "$(jo cid "$CLUSTER" target a_zzzzzzzzzzzz.public.items code 'print(1)')"; other_target="$YCODE"
ycall "$DEVS" /dev/fn/set "$(jo cid "$CLUSTER" target public.not_set_up code 'print(1)')"; not_set="$YCODE"
# a CPython row written past yui (as the instance's own login): the tenant's rppd holds it back
F_PY="$(q $DB "insert into public.rppd_function (code, checksum, schema_table, topic, runtime) values ('print(1)', 'x', 'public.items', '', 'CPython') returning id" | head -1 || true)"
# fire: a row of the developer's at a time, until each function has a call
fired() {
	ysql "insert into public.items (id, name, qty) values ((extract(epoch from clock_timestamp()) * 1000)::bigint, 'fn', 1)"
	sleep 8
	[ "$(q $DB "select count(distinct fn_id) from public.rppd_function_log where fn_id in ($F_OWN, $F_OTHER, $F_UNNAMED, $F_AUTHID, $F_ROLE, $F_FILE)" 2>/dev/null)" = 6 ]
}
# none waited for when a function was not kept: nothing would ever fire
[ "$FNCODES" = "200 200 200 200 200 200 " ] && wait_for 300 fired || true
# a function's output as print left it, its last newline taken off: "<output>|<error>"
out_of() { q $DB "select rtrim(coalesce(output, ''), E'\\n') || '|' || coalesce(error_msg, '') from public.rppd_function_log where fn_id = $1 order by id desc limit 1" 2>/dev/null || true; }
o_own="$(out_of "$F_OWN")"; o_other="$(out_of "$F_OTHER")"; o_unnamed="$(out_of "$F_UNNAMED")"
o_authid="$(out_of "$F_AUTHID")"; o_role="$(out_of "$F_ROLE")"; o_file="$(out_of "$F_FILE")"
py_held="$(q $DB "select coalesce(error, '') from public.rppd_function where id = ${F_PY:-0}" || true)"
leaked="$(q $DB "select count(*) from public.rppd_function_log where output like '%$K2%' or output like '%$K3%' or error_msg like '%$K3%'" || true)"
ycall "$DEVS" /dev/fn "$(jo cid "$CLUSTER")"; rts="$(jv "$YBODY" '",".join(sorted(set(f["runtime"] for f in d["functions"] if f["id"] != '"${F_PY:-0}"')))')"
if [ "$FNCODES" = "200 200 200 200 200 200 " ] && [[ "$o_own" == "key=$K1 as=$DB db=$DB home=None rt=RustSandbox|"* ]] \
	&& [[ "$o_other" == "|"?* ]] && [[ "$o_unnamed" == "|"?* ]] && [[ "$o_authid" == "|"*"permission denied"* ]] \
	&& [[ "$o_role" == "|"?* ]] && [[ "$o_file" == "|"?* ]] && [[ "$py_held" == RPPD-E209* ]] && [ "$leaked" = 0 ] && [ "$rts" = RustSandbox ] \
	&& [ "$other_target" = 400 ] && [ "$not_set" = 409 ]; then
	ok "E25 the developer's functions at yui, fired by its table's commits, in the sandbox alone: its own env key, its SQL as $DB, no host env; another database's key, a key it does not name, pg_authid, a role change and a file refused; a CPython row held back (RPPD-E209)"
else bad "E25 functions: kept [$FNCODES] own [$o_own] another's key [$o_other] unnamed [$o_unnamed] pg_authid [$o_authid] set role [$o_role] file [$o_file] CPython [$py_held] leaked [$leaked] runtimes [$rts] another db's table [$other_target] not set up [$not_set]"; fi

# ── E26 the second developer's function: its own key alone ─────────────────
ysql_as() { local s="$DEVS"; DEVS="$1"; ysql "$2"; DEVS="$s"; }
ysql_as "$BOBS" "create table public.notes (id bigint primary key, v text)"; made="$YCODE"
bo POST "/v1/ytg/tenants/$BOB_TID/tables" "$BOB" '{"table": "public.notes", "shared": true}'; set_up="$CODE"
fnset "$BOBS" public.notes API_KEY 'k = SECRET.get("API_KEY")
c = DB.cursor()
c.execute("select current_user")
print("key=" + k + " as=" + c.fetchone()[0])'
F_BOB="$FNID"
bfired() {
	ysql_as "$BOBS" "insert into public.notes (id, v) values ((extract(epoch from clock_timestamp()) * 1000)::bigint, 'fn')"
	sleep 8
	[ "$(q $BOB_DB "select count(*) from public.rppd_function_log where fn_id = ${F_BOB:-0}" 2>/dev/null)" -ge 1 ]
}
[ -n "$F_BOB" ] && wait_for 300 bfired || true
o_bob="$(q $BOB_DB "select rtrim(coalesce(output, ''), E'\\n') || '|' || coalesce(error_msg, '') from public.rppd_function_log where fn_id = ${F_BOB:-0} order by id desc limit 1" || true)"
bleaked="$(q $BOB_DB "select count(*) from public.rppd_function_log where output like '%$K1%' or error_msg like '%$K1%'" || true)"
if [ "$made" = 200 ] && [ "$set_up" = 200 ] && [[ "$o_bob" == "key=$K2 as=$BOB_DB|"* ]] && [ "$bleaked" = 0 ]; then
	ok "E26 the second developer's function in its own database: its own API_KEY (not the first developer's, of the same name), its SQL as $BOB_DB"
else bad "E26 bob's function: table [$made] set up [$set_up $BODY] its call [$o_bob] the first developer's key seen [$bleaked]"; fi

# ── N1 a nick approved by the developer's function ─────────────────────────
NICK="$LITE_ROOT/samples/sign-in"
dba $DB "$(cat "$NICK/nick.sql")" >/dev/null || true
bo POST "/v1/ytg/tenants/$TID/tables" "$TEST_TOK" '{"table": "public.profile", "owner_column": "user_id"}'; n_tab="$CODE"
FNCODES=""; fnset "$DEVS" public.profile '' "$(cat "$NICK/nick.py")"; F_NICK="$FNID"
PROFILE="create table if not exists profile (user_id text primary key, nick text not null, answer text not null default '')"
for c in c1 c11; do in_cell $c "$PROFILE" >/dev/null || true; in_cell $c "select yt_setup('profile')" >/dev/null || true; done
# picks <cell> <user> <nick> <answer>: the user sets it in its cell; its function's answer comes down to that row
answer() { in_cell "$1" "select answer from profile"; }
answered() { [ "$(answer "$1")" = "$2" ]; }
picks() {
	in_cell "$1" "insert into profile (user_id, nick) values ('$2', '$3') on conflict (user_id) do update set nick = excluded.nick, answer = ''" >/dev/null || true
	wait_for 120 answered "$1" "$4" && echo yes || echo "no [$(answer "$1")] [$(q $DB "select coalesce(output, '') || '|' || coalesce(error_msg, '') from public.rppd_function_log where fn_id = ${F_NICK:-0} order by id desc limit 1" 2>&1 | head -c 300)]"
}
# a function kept is in force within a minute: a nick that is refused, asked for until it has a call
nick_on() {
	ysql "insert into public.profile (user_id, nick) values ('probe', 'x') on conflict (user_id) do update set answer = ''"
	sleep 8
	[ "$(q $DB "select count(*) from public.rppd_function_log where fn_id = ${F_NICK:-0}" 2>/dev/null)" -ge 1 ]
}
[ -n "$F_NICK" ] && wait_for 150 nick_on || true
n1="$(picks c1 "$UNA" Una approved)"
n2="$(picks c11 "$IVY" una taken)"
n3="$(picks c11 "$IVY" "i v" "not allowed")"
n4="$(picks c11 "$IVY" ivy approved)"
nicks="$(q $DB "select string_agg(nick || '=' || user_id, ' ' order by nick) from public.nick" || true)"
if [ "$n_tab" = 200 ] && [ "$FNCODES" = "200 " ] && [ "$n1$n2$n3$n4" = yesyesyesyes ] && [ "$nicks" = "ivy=$IVY una=$UNA" ]; then
	ok "N1 a nick set in a user's cell, approved by the developer's Python function: the first to ask has it; another's, however written, and a bad one refused - said in the user's own row"
else bad "N1 the nick: table [$n_tab] function [$FNCODES] una [$n1] ivy takes una's [$n2] a bad one [$n3] her own [$n4] kept [$nicks] profile here [$(q $DB "select string_agg(user_id || ' ' || nick || ' ' || answer, ', ') from public.profile" 2>&1 | head -c 400)]"; fi

# ── D1 the developer approves a device at yui ───────────────────────────────
newuser fay@gmail.com; FAY="$NU"
first=""
for c in c7 c71 c72; do cell $c "$(ask "$FAY")"; done
for c in c7 c71 c72; do first+="$(admitted $c "$FAY" && echo yes || echo "no [$(device $c "$FAY")]")"; done
cell c8 "$(ask "$FAY")"; cell c9 "$(ask "$FAY")"
waits() { [ "$(device "$1" "$FAY")" = "waits auto" ]; }
wait_for 90 waits c8 || true; wait_for 90 waits c9 || true
sleep 15
not_yet="$(info c8 granted) $(info c9 granted)"
ycall "$DEVS" /dev/device "$(jo cid "$CLUSTER")"
shown="$(jv "$YBODY" '" ".join(sorted(x["state"] + ":" + x["reason"] for x in d["devices"] if x["who"] == "'"$FAY"'"))')"
U8="$(info c8 uuid)"; U9="$(info c9 uuid)"
# decide <session> <uuid> <true|false>
decide() { ycall "$1" /dev/device/decide "{\"cid\": \"$CLUSTER\", \"uuid\": \"$2\", \"approve\": $3}"; }
decide "$BOBS" "$U8" true; not_his="$YCODE"
decide "$DEVS" "$U8" true; let8="$YCODE"
decide "$DEVS" "$U9" false; let9="$YCODE"
wait_for 180 granted c8 || true
in_cell c8 "insert into t values (1200, 'let in by the developer')" >/dev/null || true
r8="$(wait_for 120 t_row 1200 "let in by the developer" && echo yes || echo "no: $(info c8 problem)")"
in_cell c9 "insert into t values (1201, 'refused by the developer')" >/dev/null || true
sleep 20
r9="$(q $DB "select count(*) from public.t where id = 1201" || true) $(device c9 "$FAY" | cut -d' ' -f1)"
if [ "$first" = yesyesyes ] && [[ "$not_yet" != *True* ]] && [[ "$shown" == "approved: approved: approved: waits:the user has 3 devices already waits:the user has 3 devices already" ]] \
	&& [ "$not_his" = 404 ] && [ "$let8" = 200 ] && [ "$let9" = 200 ] && [ "$r8" = yes ] && [ "$r9" = "0 refused" ]; then
	ok "D1 a user's device past its number waits; its developer sees it at yui and lets it in, another it refuses; another developer cannot"
else bad "D1 devices: the first three [$first] waiting [$not_yet] shown [$shown] another developer's yes [$not_his] yes [$let8] no [$let9] let in [$r8] refused [$r9]"; fi

# ── B7 a watch open at the ban, D2 the ban lifted at yui ────────────────────
wait_for 60 let_in || true
direct c6 "$EVE" watch "/a/$TEN/o/$EVE/" 150 > "$W/watch.out" &
WPID=$!
sleep 8
early="$(cat "$W/watch.out")"
h7="$(direct c6 "$EVE" prefix "/a/$BOB_TEN/" || true)"
wait "$WPID" || true
w7="$(cat "$W/watch.out")"
if [ -z "$early" ] && [[ "$h7" == "refused "* ]] && [[ "$w7" =~ ^ok\ ended.*after\ ([0-9]+)\ s ]] && [ "${BASH_REMATCH[1]}" -ge 6 ] && [ "${BASH_REMATCH[1]}" -le 70 ]; then
	ok "B7 a watch open when its user is banned is ended: ${w7#ok }"
else bad "B7 the open watch: before the ban [$early] the ban's call [$h7] the watch [$w7]"; fi
ycall "$DEVS" /dev/user "$(jo cid "$CLUSTER")"
listed="$(jv "$YBODY" '" ".join(u["state"] + ":" + u["reason"].split(":")[0] for u in d["users"] if u["who"] == "'"$EVE"'")')"
ycall "$BOBS" /dev/user/unban "$(jo cid "$CLUSTER" who "$EVE")"; other_lift="$YCODE $(jv "$YBODY" 'd["lifted"]') $(ust "$EVE")"
# [B4] banned, eve signs up again: the same device is not the new user's
newuser eve.again@gmail.com; EVE2="$NU"
NT="$(jv "$(sign /session "$(python3 -c 'import json,sys; print(json.dumps({"user": sys.argv[1], "jkt": open(sys.argv[2]).read()}))' "$EVE2" "$W/c6/jkt")")" 'd["session"]')"
in_cell c6 "select yt_link('http://$DOOR_HOST:$PORT', '$ROOT', '$NT')" >/dev/null || true
in_cell c6 "insert into t values (1300, 'eve again')" >/dev/null || true
sleep 40
eve2="$(q $DB "select count(*) from public.t where id = 1300" || true) $(q $DB "select count(*) from yt_sec.device where who = '$EVE2' and state = 'approved'" || true)"
in_cell c6 "select yt_unlink()" >/dev/null || true
if [ -n "$EVE2" ] && [ "$eve2" = "0 0" ]; then ok "B4 a banned user signed up again: its device is not let in as the new user's"
else bad "B4 the banned user again: its row in $DB, its devices let in [$eve2]"; fi
ycall "$DEVS" /dev/user/unban "$(jo cid "$CLUSTER" who "$EVE")"; own_lift="$YCODE $(jv "$YBODY" 'd["lifted"]') $(ust "$EVE")"
if [ "$listed" = banned:other-db ] && [ "$other_lift" = "200 False banned" ] && [ "$own_lift" = "200 True lifted" ]; then
	ok "D2 the developer sees its banned user at yui and lifts it there; another developer's lift changes nothing"
else bad "D2 the users at yui: listed [$listed] another developer's lift [$other_lift] its own [$own_lift]"; fi

# ── E17.6 a developer that breaks a database at yui ─────────────────────────
open_yui "$GIL" "$(q bo "select id from ytg_tenant where db = '$GIL_DB'" || true)"; GILS="$YS"
GIL_ID="$(yui_of "$GIL_SUB" || true)"
ysql_as "$GILS" "create table public.mine (id int)"; y0="$YCODE"
cfg_before="$(q $GIL_DB "select md5(string_agg(module || name || value, ',' order by module, name)) from public.yt_config" || true)"
ysql_as "$GILS" "update public.yt_config set value = '0'"; y1="$YCODE"
ys1="$(gstate "$GIL_ID")"
ysql_as "$GILS" "select 1"; y2="$YCODE"
cfg_after="$(q $GIL_DB "select md5(string_agg(module || name || value, ',' order by module, name)) from public.yt_config" || true)"
gytold() { [ "$(tg_seen "$GIL_ID" "$1")" = "$2" ]; }
wait_for 60 gytold banned 1 || true
ytg1="$(tg_seen "$GIL_ID" banned)"
bo GET /v1/ytg/tenants "$GIL"; ybo="$CODE $BODY"
bo POST "/v1/ytg/instances/$INST/developers/$GIL_ID/unban" "$OPS_TOK"; ylift="$CODE"
gyback() { ysql_as "$GILS" "select 1"; [ "$YCODE" = 200 ]; }
wait_for 90 gyback || true
y3="$YCODE"; y4=""
for st in "create role gil_super superuser" "alter system set log_statement = 'none'" "create database gil_more" "set role postgres" \
	"copy public.mine to program 'id'" "select pg_read_file('/etc/passwd')" "create extension file_fdw" "drop database $DB" "select 1; select 2" \
	"alter role $GIL_DB createdb"; do
	ysql_as "$GILS" "$st"; y4+="$YCODE "
done
ys2="$(gstate "$GIL_ID")"
wait_for 60 gytold banned 2 || true
ytg2="$(tg_seen "$GIL_ID" banned)"
made="$(q postgres "select (select count(*) from pg_roles where rolname = 'gil_super') + (select count(*) from pg_database where datname = 'gil_more') + (select count(*) from pg_roles where rolname = '$GIL_DB' and rolcreatedb)" || true)"
if [ "$y0" = 200 ] && [ "$y1" = 403 ] && [ "$ys1" = banned ] && [ "$y2" = 403 ] && [ -n "$cfg_before" ] && [ "$cfg_before" = "$cfg_after" ] && [ "$ytg1" = 1 ] \
	&& [[ "$ybo" == 403*YG-E037* ]] && [ "$ylift" = 200 ] && [ "$y3" = 200 ] && [[ "$y4" != *200* ]] && [ "$ys2" = banned ] && [ "$ytg2" = 2 ] && [ "$made" = 0 ]; then
	ok "E17.6 a developer that breaks a database at yui: a config table written - banned at once, at the back office too; roles, databases, server files and settings refused - 10 of them banned it again; DBinvent told each time (Telegram)"
else bad "E17.6 at yui: its own table [$y0] the config table [$y1] state [$ys1] next [$y2] config kept [$([ "$cfg_before" = "$cfg_after" ] && echo yes || echo no)] telegram [$ytg1] at the back office [$ybo] lift [$ylift] back [$y3] statements [$y4] state [$ys2] telegram [$ytg2] made [$made]"; fi

# ── O1 the operators' page: the bans ────────────────────────────────────────
OPSES="$OPS_TOK"; KIM="$(bsess kim@acme.example || true)"; LEE="$(bsess lee@corp.example || true)"
bo GET /v1/ytg/admin/me "$OPSES"; o_me="$(jv "$BODY" 'd["operator"]')"
bo GET /v1/ytg/admin/me "$KIM"; k_me="$(jv "$BODY" 'd["operator"]')"
k_no=""
for x in "GET /v1/ytg/admin/bans" "GET /v1/ytg/admin/databases" "GET /v1/license/reviews" "POST /v1/ytg/admin/instances/$INST/developers/$GIL_ID/unban" "POST /v1/ytg/admin/databases/1"; do
	if [[ "$x" == *databases/1 ]]; then bo ${x% *} "${x#* }" "$KIM" '{"tier": "paid-50"}'; else bo ${x% *} "${x#* }" "$KIM"; fi
	k_no+="$CODE "
done
# an operator's name with another secret, and a dash account of an operator's address: anybody's
bo GET /v1/ytg/admin/bans "oper:ops@example.com:$(printf '%s' "$OPER_SECRET" | tr 0-9a-f 1-9a-f0)"; k_no+="$CODE "
bo GET /v1/ytg/admin/bans "$(bsess ops@example.com || true)"; k_no+="$CODE "
wait_for 60 held_is "$GIL_DB" t || true
bo GET /v1/ytg/admin/bans "$OPSES"
o_ban="$(jv "$BODY" '" ".join(b["state"] + ":" + b["email"] for b in d["bans"] if b["who"] == "'"$GIL_ID"'")')"
bo POST "/v1/ytg/admin/instances/$INST/developers/$GIL_ID/unban" "$OPSES"; o_lift="$CODE $(jv "$BODY" 'd["lifted"]')"
wait_for 60 held_is "$GIL_DB" f || true
o_state="$(gstate "$GIL_ID") $(q bo "select held from ytg_tenant where db = '$GIL_DB'" || true)"
if [ "$o_me$k_me" = TrueFalse ] && [ "$k_no" = "403 403 403 403 403 403 403 " ] && [ "$o_ban" = banned:gil@gmail.com ] && [ "$o_lift" = "200 True" ] && [ "$o_state" = "lifted f" ]; then
	ok "O1 the operators' page: a developer's ban with its address, lifted there, its database let go; another account gets 403 everywhere"
else bad "O1 the bans: operator [$o_me] another [$k_me] its calls [$k_no] listed [$o_ban] lifted [$o_lift] then [$o_state]"; fi

# ── O4 a developer blocked by an operator ──────────────────────────────────
dba $BOB_DB "create table public.t (id bigint primary key, v text)" >/dev/null || true
bo POST "/v1/ytg/tenants/$BOB_TID/tables" "$BOB" '{"table": "public.t", "shared": true}'
BU="$(python3 -c 'import uuid; print(uuid.uuid4())')"
CDB="$BOB_DB" cell c20 "$(ask "$BU" '"as": "bob.json"')"
wait_for 180 granted c20 || true
b_row() { [ "$(q $BOB_DB "select count(*) from public.t where id = $1" 2>/dev/null)" = 1 ]; }
in_cell c20 "insert into t values (1, 'before')" >/dev/null || true
b_in="$(wait_for 120 b_row 1 && echo yes || echo "no: $(info c20 problem)")"
wait_for 60 test -s "$W/c20/identity" || true
BOB_SUB="$(sub_of bob@gmail.com || true)"; BOB_ID="$(yui_of "$BOB_SUB" || true)"
direct c20 "$BU" watch "/a/$BOB_TEN/o/$BU/" 150 > "$W/watch20.out" &
WPID=$!
sleep 8
early="$(cat "$W/watch20.out")"
bo POST "/v1/ytg/admin/developers/$BOB_SUB/block" "$KIM" '{"reason": "e2e"}'; no_op="$CODE"
bo POST "/v1/ytg/admin/developers/$BOB_SUB/block" "$OPSES" '{"reason": "e2e: a test block"}'; blocked="$CODE"
wait "$WPID" || true
w20="$(cat "$W/watch20.out")"
b_call="$(direct c20 "$BU" put "/a/$BOB_TEN/o/$BU/x" 1 || true)"
in_cell c20 "insert into t values (2, 'while blocked')" >/dev/null || true
sleep 20
b_held="$(q $BOB_DB "select count(*) from public.t where id = 2" || true)"
bo GET /v1/ytg/tenants "$BOB"; b_dash="$CODE $BODY"
ysql_as "$BOBS" "select 1"; b_yui="$YCODE"
renew "$W/bob.json"; b_renew="$CODE"
bo POST "/v1/ytg/admin/instances/$INST/developers/$BOB_ID/unban" "$OPSES"; b_lift="$CODE $(jv "$BODY" 'd["lifted"]')"
b_back="$(wait_for 180 b_row 2 && echo yes || echo "no: $(info c20 problem)")"
if [ "$b_in" = yes ] && [ -z "$early" ] && [ "$no_op" = 403 ] && [ "$blocked" = 200 ] && [[ "$w20" =~ ^ok\ ended.*after\ ([0-9]+)\ s ]] && [ "${BASH_REMATCH[1]}" -le 70 ] \
	&& [[ "$b_call" == "refused PERMISSION_DENIED"*blocked* ]] && [ "$b_held" = 0 ] && [[ "$b_dash" == 403*YG-E037* ]] && [ "$b_yui" = 403 ] && [ "$b_renew" = 403 ] \
	&& [ "$b_lift" = "200 True" ] && [ "$b_back" = yes ]; then
	ok "O4 a developer blocked by an operator: its user's open watch ${w20#ok }, its calls refused, its row held; itself refused at the dash, at yui and for a renewal; let in again, the row came in"
else bad "O4 the block: the user's row before [$b_in] the watch before [$early] by no operator [$no_op] blocked [$blocked] the watch [$w20] a call [$b_call] the row then [$b_held] dash [$b_dash] yui [$b_yui] renewal [$b_renew] lifted [$b_lift] the row after [$b_back]"; fi

# ── O2 the license reviews ──────────────────────────────────────────────────
# lic <session>: a cluster of its own registered -> LCU its uuid, BODY, CODE
lic() {
	LCU="$(python3 -c 'import uuid; print(uuid.uuid4())')"
	openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout /dev/null -subj "/CN=$LCU" -out "$W/lic.csr" 2>/dev/null || true
	bo POST /v1/license/register "$1" "$(python3 -c 'import json,sys; print(json.dumps({"cluster": sys.argv[1], "csr": open(sys.argv[2]).read()}))' "$LCU" "$W/lic.csr")"
}
lic "$KIM"; l1="$CODE $(jv "$BODY" 'd["review"]')"; L1="$LCU"
lic "$LEE"; l2="$CODE $(jv "$BODY" 'd["review"]')"; L2="$LCU"
rev_told() { [ "$(tg_seen "$L1" "")" -ge 1 ] && [ "$(tg_seen "$L2" "")" -ge 1 ]; }
wait_for 60 rev_told || true
rtold="$(tg_seen "$L1" "") $(tg_seen "$L2" "")"
bo GET /v1/license/reviews "$OPSES"
rid() { jv "$BODY" 'next((r["id"] for r in d["reviews"] if r["cluster"] == "'"$1"'"), "")'; }
R1="$(rid "$L1")"; R2="$(rid "$L2")"
bo POST "/v1/license/reviews/$R1" "$KIM" '{"approve": true}'; self_ok="$CODE"
bo POST "/v1/license/reviews/$R1" "$OPSES" '{"approve": true}'; r_yes="$CODE $(jv "$BODY" '__import__("datetime").date.fromisoformat(d["until"]).toordinal() - __import__("datetime").date.today().toordinal() >= 364')"
bo POST "/v1/license/reviews/$R2" "$OPSES" '{"approve": false}'; r_no="$CODE $(jv "$BODY" 'd["until"]')"
bo POST "/v1/license/reviews/$R2" "$OPSES" '{"approve": true}'; r_twice="$CODE"
bo GET /v1/license/reviews "$OPSES"; r_left="$(rid "$L1")$(rid "$L2")"
l_kim="$(q bo "select count(*) from lic_license where cluster = '$L1' and until >= current_date + 364" || true) $(q bo "select count(*) from lic_license where cluster = '$L2'" || true)"
if [ "$l1" = "201 True" ] && [ "$l2" = "201 True" ] && [ "$rtold" = "1 1" ] && [ -n "$R1" ] && [ -n "$R2" ] && [ "$self_ok" = 403 ] && [ "$r_yes" = "200 True" ] \
	&& [ "$r_no" = "200 " ] && [ "$r_twice" = 404 ] && [ -z "$r_left" ] && [ "$l_kim" = "1 1" ]; then
	ok "O2 a company's license waits for a review, DBinvent told (Telegram): approved - a year's license; refused - its 30 days alone; not the asker's to approve"
else bad "O2 the reviews: registered [$l1] [$l2] told [$rtold] listed [$R1] [$R2] its own yes [$self_ok] yes [$r_yes] no [$r_no] again [$r_twice] left [$r_left] licenses [$l_kim]"; fi

# ── B2 the disk, O3 a database's tier and end ───────────────────────────────
bo GET /v1/ytg/admin/databases "$OPSES"
ANN_ID="$(jv "$BODY" 'next((x["id"] for x in d["databases"] if x["db"] == "'"$ANN_DB"'"), "")')"
bo POST "/v1/ytg/admin/databases/$ANN_ID" "$OPSES" '{"extend_days": 10}'; ext="$CODE"
ext_days="$(q bo "select extract(day from free_until - created)::int from ytg_tenant where db = '$ANN_DB'" || true)"
bo POST "/v1/ytg/admin/databases/$ANN_ID" "$OPSES" '{"extend_days": 4000}'; ext_bad="$CODE"
bo POST "/v1/ytg/admin/databases/$ANN_ID" "$OPSES" '{"tier": "gold"}'; ext_bad+=" $CODE"
q $ANN_DB "create unlogged table public.big (v text); alter table public.big alter v set storage external; alter table public.big owner to $ANN_DB;
	insert into public.big select repeat('x', 100000) from generate_series(1, 5600)" >/dev/null || true
ann_state() { [ "$(q bo "select state from ytg_tenant where db = '$ANN_DB'" 2>/dev/null)" = "$1" ]; }
F0=$SECONDS
wait_for 120 ann_state frozen || true
took=$((SECONDS - F0))
f_state="$(q bo "select state || ' ' || (size_bytes > 524288000) from ytg_tenant where db = '$ANN_DB'" || true)"
f_w="$(dba $ANN_DB "insert into public.big values ('one more')" || true)"
if [ "$f_state" = "frozen true" ] && [[ "$f_w" == *"is frozen"* ]] && [ "$took" -le 100 ]; then ok "B2 a free database past its 500 MB: its writes stopped $took s on"
else bad "B2 the size: [$f_state] after $took s, a write then [$f_w]"; fi
bo POST "/v1/ytg/admin/databases/$ANN_ID" "$OPSES" '{"tier": "paid-50"}'; t_up="$CODE $(jv "$BODY" 'd["tier"] + " " + d["state"] + " " + str(d["size_limit"]) + " " + str(d["end"])')"
ann_go() { [ -z "$(dba $ANN_DB "insert into public.big values ('one more')")" ]; }
t_w="$(wait_for 60 ann_go && echo yes || echo no)"
bo POST "/v1/ytg/admin/databases/$ANN_ID" "$OPSES" '{"extend_days": 1}'; t_ext="$CODE"
if [ "$ext" = 200 ] && [ "$ext_days" = 40 ] && [ "$ext_bad" = "400 400" ] && [ "$t_up" = "200 paid-50 active 5368709120 None" ] && [ "$t_w" = yes ] && [ "$t_ext" = 400 ]; then
	ok "O3 a database's end moved 10 days on, its tier changed to \$50: 5 GB, no end, its writes let go"
else bad "O3 the database: extended [$ext] days [$ext_days] out of bounds [$ext_bad] the tier [$t_up] a write [$t_w] a paid one extended [$t_ext]"; fi

# ── P1 a paid tier asked for ────────────────────────────────────────────────
applies() { bo POST "/v1/ytg/tenants/$2/apply" "$1" "{\"tier\": \"$3\", \"note\": \"for our app\"}"; }
bob_back() { bo GET /v1/ytg/tenants "$BOB"; [ "$CODE" = 200 ]; }
wait_for 60 bob_back || true
applies "$BOB" "$BOB_TID" free; p_free="$CODE $BODY"
applies "$CARL" "$BOB_TID" paid-50; p_other="$CODE"
applies "$BOB" "$BOB_TID" paid-50; p_asked="$CODE"
applies "$BOB" "$BOB_TID" paid-200; p_again="$CODE $BODY"
bo GET /v1/ytg/tenants "$BOB"; p_shown="$(jv "$BODY" 'd[0]["tier"] + " " + str(d[0]["applied"])')"
p_told() { [ "$(tg_seen "$BOB_DB" "asks for paid-50")" -ge 1 ]; }
wait_for 90 p_told || true
bo GET /v1/ytg/admin/applications "$OPSES"
APP="$(jv "$BODY" 'next((a["id"] for a in d["applications"] if a["db"] == "'"$BOB_DB"'"), "")')"; p_note="$(jv "$BODY" 'next((a["email"] + ": " + a["note"] for a in d["applications"] if a["db"] == "'"$BOB_DB"'"), "")')"
bo POST "/v1/ytg/admin/applications/$APP" "$BOB" '{"approve": true}'; p_self="$CODE"
bo POST "/v1/ytg/admin/applications/$APP" "$OPSES" '{"approve": true}'; p_yes="$CODE"
bo GET /v1/ytg/tenants "$BOB"; p_now="$(jv "$BODY" 'd[0]["tier"] + " " + str(d[0]["applied"]) + " " + str(d[0]["size_limit"])')"
bo POST "/v1/ytg/admin/applications/$APP" "$OPSES" '{"approve": false}'; p_twice="$CODE"
# asked for the next tier, and given it by an operator's own change meanwhile: a yes takes it no further, nor down
bo POST "/v1/ytg/tenants/$BOB_TID/apply" "$BOB" '{"tier": "paid-200"}'
bo POST "/v1/ytg/admin/databases/$BOB_TID" "$OPSES" '{"tier": "paid-200"}'
bo GET /v1/ytg/admin/applications "$OPSES"; APP2="$(jv "$BODY" 'd["applications"][0]["id"]')"
bo POST "/v1/ytg/admin/applications/$APP2" "$OPSES" '{"approve": true}'; p_late="$CODE $BODY"
bo GET /v1/ytg/tenants "$BOB"; p_kept="$(jv "$BODY" 'd[0]["tier"] + " " + str(d[0]["applied"])')"
bo POST "/v1/ytg/admin/applications/$APP2" "$OPSES" '{"approve": false}'
if [[ "$p_free" == 400*YG-E048* ]] && [ "$p_other" = 404 ] && [ "$p_asked" = 200 ] && [[ "$p_again" == 409*YG-E049* ]] && [ "$p_shown" = "free paid-50" ] && p_told \
	&& [ "$p_note" = "bob@gmail.com: for our app" ] && [ "$p_self" = 403 ] && [ "$p_yes" = 200 ] && [ "$p_now" = "paid-50 None 5368709120" ] && [ "$p_twice" = 404 ] \
	&& [[ "$p_late" == 409*YG-E048* ]] && [ "$p_kept" = "paid-200 paid-200" ]; then
	ok "P1 a paid tier asked for in the dash: one application at a time (YG-E049), DBinvent told (Telegram), an operator's yes made it \$50's; not the asker's to approve, nor a yes for the tier it has"
else bad "P1 the application: for free [$p_free] another's [$p_other] asked [$p_asked] again [$p_again] shown [$p_shown] told [$(p_told && echo yes || echo no)] listed [$p_note] its own yes [$p_self] the operator's [$p_yes] now [$p_now] decided again [$p_twice] a late yes [$p_late] then [$p_kept]"; fi

# ── S1 the developer's figures ──────────────────────────────────────────────
bo GET /v1/ytg/tenants "$TEST_TOK"
s_list="$(jv "$BODY" 'str(len(d)) + " " + d[0]["db"] + " " + d[0]["state"] + " " + str(d[0]["size_limit"]) + " " + str(d[0]["certificate"]["serial"]) + " " + str(d[0]["yui"])')"
bo GET "/v1/usage?tenant=$TID" "$TEST_TOK"; s_days="$CODE $(jv "$BODY" 'd["db"] + " " + str(sum(x["tx"] for x in d["days"]) > 0) + " " + str(sum(x["cell"] for x in d["days"]) > 0)')"
bo GET "/v1/usage?tenant=$TID" "$CARL"; s_other="$CODE"
if [ "$s_list" = "1 $DB active 524288000 $k_new True" ] && [ "$s_days" = "200 $DB True True" ] && [ "$s_other" = 404 ]; then
	ok "S1 the developer's database in the dash: its limit, its newest certificate, yui's door, its days with their writes, the devices' among them; another account gets none of them"
else bad "S1 the figures: listed [$s_list] days [$s_days $BODY] another account's [$s_other]"; fi

# ── E27 the developer wipes its account ────────────────────────────────────
bo POST "/v1/ytg/orgs/$TEST_ORG/wipe" "$BOB"
other_wipe="$CODE"
bo POST /v1/ytg/account/wipe "$TEST_TOK" '{"confirm": "not-me@example.com"}'
unconfirmed="$CODE"
KEEP_BANS="$(q bo "select count(*) from ytg_dev_ban where who = '$DEV_ID'" || true)"
bo POST /v1/ytg/account/wipe "$TEST_TOK" "{\"confirm\": \"$TEST_MAIL\"}"
wiped="$CODE $(jv "$BODY" 'd["wiped"]')"
gone_db() { [ "$(q postgres "select (select count(*) from pg_database where datname = '$DB') + (select count(*) from pg_roles where rolname = '$DB')")" = 0 ]; }
wait_for 180 gone_db || true
left_db="$(q postgres "select (select count(*) from pg_database where datname = '$DB') || ':' || (select count(*) from pg_roles where rolname = '$DB')" || true)"
left_k="$(q postgres "select count(*) from public.yt_config where module = 'K' and split_part(value, ':', 1) = '$DB'" || true)"
left_g="$(q yt_global "select (select count(*) from usr where db = '$DB') + (select count(*) from cell where db = '$DB')" || true)"
left_yui="$(q postgres "select (select count(*) from roles where name in ('dba-$DB', 'tenant-$DB')) + (select count(*) from users where id = '$DEV_ID')" || true)"
left_bo="$(q bo "select (select count(*) from ytg_tenant where db = '$DB') + (select count(*) from ytg_org where idp_org = '$TEST_ORG')" || true)"
kept_bans="$(q bo "select count(*) from ytg_dev_ban where who = '$DEV_ID'" || true)"
etcd_gone="$(rh "docker logs $NAME 2>&1 | grep -a -c 'YT-E2025 .*$DB'" || true)"
if [ "$other_wipe" = 403 ] && [ "$unconfirmed" = 400 ] && [ "$wiped" = "200 [\"$DB\"]" ] && [ "$left_db" = "0:0" ] && [ "$left_k" = 0 ] \
	&& [ "$left_g" = 0 ] && [ "$left_yui" = 0 ] && [ "$left_bo" = 0 ] && [ "${KEEP_BANS:-0}" -ge 2 ] && [ "$kept_bans" = "$KEEP_BANS" ] && [ "${etcd_gone:-0}" -ge 1 ]; then
	ok "E27 the developer wiped its account (its address named again; another's or an unconfirmed call refused): $DB, its role, its etcd keys, its cells' K rows, its yt_global rows, yui's sign-in rows and the back office's records gone - its audit history kept ($kept_bans ban rows)"
else bad "E27 the wipe: another's [$other_wipe] unconfirmed [$unconfirmed] its own [$wiped] database:role [$left_db] K rows [$left_k] yt_global [$left_g] yui [$left_yui] records [$left_bo] audit [$KEEP_BANS -> $kept_bans] etcd [$etcd_gone]"; fi

# ── E28 the developer signs out of the dash ─────────────────────────────────
bo POST /account/logout "$TEST_TOK"; signed_out="${CODE:0:1}"
bo GET /v1/ytg/tenants "$TEST_TOK"; after_out="$CODE $BODY"
AGAIN="$(bo_account /login "{\"email\": \"$TEST_MAIL\", \"password\": \"$TEST_PW\"}" || true)"
bo GET /v1/ytg/tenants "$AGAIN"; again_in="$CODE $BODY"
bo GET /v1/ytg/admin/me "$OPS_TOK"; o_still="$(jv "$BODY" 'd["operator"]')"
if [ "$signed_out" = 2 ] && [[ "$after_out" == 401*YG-E001* ]] && [ -n "$AGAIN" ] && [ "$again_in" = "200 []" ] && [ "$o_still" = True ]; then
	ok "E28 the developer signed out of the dash: that session is nobody's now (YG-E001); signed in again, it has no database; DBinvent's operators untouched"
else bad "E28 signed out [$signed_out] a call after [$after_out] signed in again [${AGAIN:0:12}] [$again_in] the operator [$o_still]"; fi

if [ -n "${YTG_THEN:-}" ]; then source "$HERE/$YTG_THEN"; fi
summary
