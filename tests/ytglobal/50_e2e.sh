#!/usr/bin/env bash
# SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
# [e2e] YT global's free tier end to end, as a developer lives it: its account in the dash, its database on a yt-mt,
# the certificate made for its key, its users' own sign-in - which signs each device's sessions -, sge on both sides,
# rows both ways, bans and their lifts with their notifications, the Python sandbox, yui opened from the dash, and the
# account wiped at the end. Everything outward is the run's own stand-in: the developer's sign-in (developer.mjs, by
# the code of samples/sign-in), Cloudflare's API, Claude's, Telegram and DNS (cf_stub.py) - nothing leaves the test.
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
#     asked again, within a hundred calls a day; three websites a day (YG-E055); a yes, and the database is made with
#     no other call, the developer's one (YG-E051). Claude is asked one question with the address in it, nothing of the
#     developer
# W2  a developer whose website waits, with no database yet, banned by hand by its address however spelled: every call
#     refused (YG-E037) until the lift; an address with no account (YG-E056); then its website let through by an
#     operator's own yes: its database made at once, called by the website's host
# W3  a website is one account's: another account's that passed is refused, with `www.` too (YG-E057); one that was
#     refused may be named again
# W4  a website let through while no yt-mt takes a database: the operator is told why there is none, the developer that
#     it is approved; the database is made by itself once one does, and its developer is told by mail, once
# W5  an account with a paid YT Cluster license, under whichever address, has no free tier: its waiting website is not
#     let through, the operator told why, and it names no other (YG-E026)
# E6  a company's developer (the local model, a stand-in, says whose an email domain is, asked with the domain alone and
#     once): its website is refused at once, Claude not asked, and another one too; it asks for a review, and DBinvent is
#     told; let in by an operator, its tenant's free tier ends 30 days on - why: a company's email domain
# E6b a small provider's mailbox is a person's: free eligible, its website read by Claude; no answer of the local
#     model's: the website waits, DBinvent told, Claude not asked
# E7  a person's project (a verified personal address, a website of an individual's): free eligible, the whole 180 days
# E8  one that looks ready to pay by its website: a month; one on a Business or Enterprise plan of Cloudflare's, as public
#     DNS shows it: never free by itself, an operator's to let in; no account and no token of the developer's is asked for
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
# B5  one free tier a person: the same mailbox spelled another way (YG-E025), the same website under another
#     account (YG-E057), an address not confirmed (YG-E001) or none (YG-E038), a second database of one account (YG-E051)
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
# G1-G6, the developer's own path from an app it has to its users' devices, with nothing but the dash and yui:
# G1  the dash opens yui on its schema page; the CREATE TABLEs of the app's SQLite read there, checked, applied: its
#     tables made in its database, its own; MySQL's and PostgreSQL's read too; a table of the server's own refused
# G2  whose rows each holds, said there: each user's own, read only on devices, on the server only; the schema file for
#     the app has those that come to devices alone; yui's cluster page: the node, the database, its tables
# G3  the app (samples/app, as agent.md says it) on a SQLite file with rows of before: they go up as its user's, none
#     lost; the server's rows of the read-only table come down, none of the app's go up
# G4  the user's second device has the user's rows, another user's device none of them
# G5  an update of the app with a table more: the server's rows of before come to a device that had joined already
# G6  a table opened in the dash: made when it is not there - an id, the user, a text, the time -, once; one with no
#     such column (YG-E059), one not there and not to be made (YG-E014), refused; back on the server only
# G7  a developer's forms at yui: made, published, a row put in by one; over another database, the product's objects,
#     the configuration, etcd or with a query of its own: refused at the save and at the opening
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
# E29 (after E26) the developer's keys in etcd at yui (/dev/kv/...): its own range, another developer's key of the same name
#     apart, a key out of the range refused; a function on its queue /q/<name> called by a message sent at yui, which
#     another developer's yui cannot send
# E30 (after E29) a key of its own for each database (ytserv's state/subkey.rs): another's sealed value opens nothing; a
#     function's /my_queues/<name> is its own database's queue, another developer's queue and keys refused
# E31 (after D1) a user's own secrets (yt_secret_put, yt_secret in its cells): on each of its devices, no other user's;
#     sealed in the store's rows and in etcd's copy; gone with the wipe (E27)
# F1-F14 (before E27) the developer's secrets (SKV), its functions' calls, keys, queues and forms: functions.sh, which 47_functions.sh runs alone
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
STUB_PORT="${YTG_STUB_PORT:-17461}"; DEV_PORT="${YTG_DEV_PORT:-17462}"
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
	local rc=$?
	for p in "${PIDS[@]}"; do kill "$p" 2>/dev/null || true; done
	if [ "$rc" -eq 0 ] && [ "$fail" -eq 0 ] && [ "${YTG_KEEP:-0}" != 1 ]; then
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
# certify <file> <db> <tenant> <session>: the certificate of the file's key asked for, put into the file -> CODE, BODY
certify() {
	bo POST "/v1/ytg/tenants/$3/certificate" "$4" "{\"request\": \"$(dev request "$1" "$2")\"${5:-}}"
	[ "$CODE" != 200 ] || dev take "$1" <<< "$BODY"
}
# enter <ticket> <origin> [<page>]: a ticket posted to yui, as a page of that origin does -> YENTER the status, YS the
# session, YLOC the page it lands on
enter() {
	local out
	out="$(printf 'ticket=%s%s' "$1" "${3:+&page=$3}" | rh "docker exec -i $NAME curl -ks --max-time 60 -o /dev/null -D - -X POST -H 'origin: $2' \
		-H 'content-type: application/x-www-form-urlencoded' --data-binary @- https://127.0.0.1:8083/api/dash/enter" | tr -d '\r')" || true
	YENTER="$(awk 'NR == 1 { print $2 }' <<< "$out")"
	YLOC="$(sed -n 's/^[Ll]ocation: //p' <<< "$out")"
	YS="$(sed -n 's/^[Ss]et-[Cc]ookie: signon_session=\([^;]*\);.*/\1/p' <<< "$out")"
}
# open_yui <session> <tenant> [<page>]: a developer signed in to the dash opens yui on its database -> YS, YENTER,
# YTICKET, YURL, YLOC
open_yui() {
	bo POST "/v1/ytg/tenants/$2/yui" "$1"
	YTICKET="$(jv "$BODY" 'd["ticket"]')"; YURL="$(jv "$BODY" 'd["url"]')"
	enter "$YTICKET" "$DASH_ORIGIN" "${3:-}"
}
# ysql <sql>: the developer's statement at yui (POST /api/v1/nc/sql, its session) -> YBODY, YCODE
ysql() {
	local out
	out="$(python3 -c 'import json,sys; print(json.dumps({"cid": sys.argv[1], "sql": sys.argv[2]}))' "$CLUSTER" "$1" \
		| rh "docker exec -i $NAME curl -ks --max-time 60 -X POST -H 'content-type: application/json' -H 'cookie: signon_session=$DEVS' \
			--data-binary @- -w '\n%{http_code}' https://127.0.0.1:8083/api/v1/nc/sql" 2>&1)" || true
	YCODE="$(tail -1 <<< "$out")"; YBODY="$(sed '$d' <<< "$out" || true)"
}
# jo key value ...: a JSON object of the pairs; a key ending in [] takes a comma list, one ending in # a number
jo() { python3 -c 'import json,sys
a = sys.argv[1:]; d = {}
for k, v in zip(a[::2], a[1::2]):
    if k.endswith("[]"): d[k[:-2]] = [x for x in v.split(",") if x]
    elif k.endswith("#"): d[k[:-1]] = int(v)
    else: d[k] = v
print(json.dumps(d))' "$@"; }
# ycall <session> <path> <json>: a developer's call at yui (POST /api/v1/nc<path>; YM its method, YP its root, when they
# are others) -> YBODY, YCODE
ycall() {
	local out
	out="$(printf '%s' "$3" | rh "docker exec -i $NAME curl -ks --max-time 60 -X ${YM:-POST} -H 'content-type: application/json' \
		-H 'cookie: signon_session=$1' --data-binary @- -w '\n%{http_code}' https://127.0.0.1:8083${YP-/api/v1/nc}$2" 2>&1)" || true
	YCODE="$(tail -1 <<< "$out")"; YBODY="$(sed '$d' <<< "$out" || true)"
}
# fnset <session> <target> <keys> <code>: a function kept at yui -> its id in FNID
fnset() { ycall "$1" /dev/fn/set "$(jo cid "$CLUSTER" target "$2" 'secrets[]' "$3" code "$4")"; FNID="$(jv "$YBODY" 'd["id"]')"; FNCODES="${FNCODES:-}$YCODE "; }
# a function's output as print left it, its last newline taken off: "<output>|<error>"
out_of() { q $DB "select rtrim(coalesce(output, ''), E'\\n') || '|' || coalesce(error_msg, '') from public.rppd_function_log where fn_id = $1 order by id desc limit 1" 2>/dev/null || true; }
# the stub's Cloudflare accounts, which mail, and its bots: accounts <json>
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
YTG_DNS_API='http://$ADDR:$STUB_PORT/resolve'
ANTHROPIC_API_KEY='$CLAUDE_KEY'
YTG_CLAUDE_API='http://$ADDR:$STUB_PORT'
YTG_LOCAL_LLM='http://$ADDR:$STUB_PORT'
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
	if [ "$iso" = "t t t t" ] && [ "$org" = "$TEST_ORG" ] && [ "$(jv "$BODY" 'd["level"]')" = free ] && [ -n "$(jv "$BODY" 'd["free_until"]')" ]; then
		ok "E4 the test developer's tenant $DB: its role owns it, PUBLIC kept out, ytproxy with SET only, its organization set; its free tier not limited"
	else bad "E4 $DB's isolation [$iso] (owner, no public connect, role attributes, ytproxy SET) org [$org] answer [$BODY]"; fi
else bad "E4 no tenant: $CODE $BODY $(rh "docker exec $NAME tail -5 $MT/bo.log")"; summary; fi

# YTG_ONLY: one part alone, on this node and this developer's database (47_functions.sh). YTG_SKIP: that part left
# to a run of its own beside this one (the nightly's suite runs the two at once, each with its name and ports)
if [ -n "${YTG_ONLY:-}" ]; then source "$HERE/$YTG_ONLY"; summary; exit 0; fi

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
bo GET /v1/ytg/tenants "$WES"; w_made="$CODE $(jv "$BODY" '" ".join((str(len(d)), d[0]["db"], d[0]["state"], d[0]["project"]))')"
bo POST /v1/ytg/tenants "$WES" '{"website": "third.wes.dev"}'; w_one="$CODE $BODY"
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
	&& [[ "$w_again" == "200 None the site was not read"* ]] && [[ "$w_full" == "200 None 100 calls"* ]] && [[ "$w_made" == "200 1 a_"*" active good.wes.dev" ]] && [[ "$w_one" == 409*YG-E051* ]] && [ "$w_asked" = "4 True False True" ]; then
	ok "W1 the project's website, its host name alone: none, a scheme, a slash, another symbol, no public host or 21 characters refused (YG-E053); Claude asked the one question; its no, and a site not read, wait, DBinvent told with the answer and the developer not; an operator's alone to decide - refused by it, the next one waits for it too; Claude asked again by an operator, never past a hundred calls a day; let through, its one database made with no other call (YG-E051); three a day (YG-E055); its address alone sent"
else bad "W1 the website: none [$w_none] taken though no host alone [$w_bad] parked [$w_no] seen [$w_no_seen] its answer told [$w_tg_no] unsure [$w_waits] refused [$w_refused] the next [$w_next] the fourth [$w_often] listed [$w_list] by itself [$w_self] told [$w_tg] asked again [$w_again] once refused by an operator [$w_final] past the calls [$w_full] at last [$w_yes] made [$w_made] another [$w_one] asked of Claude [$w_asked]"; fi

# ── W2 a developer banned by hand ───────────────────────────────────────────
ZED="$(signup zed.z@gmail.com "$(pwd_)" || true)"
bo POST /v1/ytg/tenants "$ZED" '{"website": "unsure.zed.dev"}'; z_site="$CODE $(jv "$BODY" 'd["website"]["state"]')"
bo POST /v1/ytg/admin/ban "$ZED" '{"email": "zed.z@gmail.com", "reason": "x"}'; z_no="$CODE"
bo POST /v1/ytg/admin/ban "$OPS_TOK" '{"email": "zed.z@gmail.com", "reason": " "}'; z_no+=" $CODE"
bo POST /v1/ytg/admin/ban "$OPS_TOK" '{"email": "nobody@nowhere.example", "reason": "x"}'; z_no+=" $CODE $BODY"
bo POST /v1/ytg/admin/ban "$OPS_TOK" '{"email": "z.e.d.z+other@googlemail.com", "reason": "spam"}'; z_ban="$CODE $(jv "$BODY" 'd["banned"][0]')"
bo POST /v1/ytg/tenants "$ZED" '{}'; z_out="$CODE $BODY"
bo GET /v1/ytg/admin/bans "$OPS_TOK"
z_row="$(jv "$BODY" 'next((" ".join((str(b["instance"]), b["who"], b["state"], b["reason"])) for b in d["bans"] if b["email"] == "zed.z@gmail.com"), "")')"
read -r z_inst z_who _ <<< "$z_row" || true
bo POST "/v1/ytg/admin/instances/${z_inst:-0}/developers/${z_who:-none}/unban" "$OPS_TOK"; z_lift="$CODE"
bo GET /v1/ytg/tenants "$ZED"; z_lift+=" $CODE $BODY"
bo POST /v1/ytg/tenants "$ZED" '{"website": "unsure.zed.dev"}'; z_yes="$CODE"
w_first; bo POST "/v1/ytg/admin/websites/${W_ID:-0}" "$OPS_TOK" '{"approve": true}'; z_yes+=" $CODE $(jv "$BODY" 'str(d["not_made"])')"; z_db="$(jv "$BODY" 'd["db"]')"
bo GET /v1/ytg/website "$ZED"; z_yes+=" $(jv "$BODY" 'd["url"] + " " + d["state"]')"
bo GET /v1/ytg/tenants "$ZED"; z_has="$(jv "$BODY" '" ".join((d[0]["db"], d[0]["state"], d[0]["project"], str(d[0]["yui"])))')"
bo GET /v1/ytg/admin/websites "$OPS_TOK"; z_seen="$(jv "$BODY" 'next(w["db"] + " " + w["instance"] for w in d["websites"] if w["url"] == "https://unsure.zed.dev/" and w["state"] == "yes")')"
if [ "$z_site" = "202 waits" ] && [ "$z_yes" = "202 200 None https://unsure.zed.dev/ yes" ] && [[ "$z_db" == a_* ]] && [ "$z_has" = "$z_db active unsure.zed.dev True" ] && [ "$z_seen" = "$z_db m1" ] && [[ "$z_no" == "403 400 404 "*YG-E056* ]] && [ "$z_ban" = "200 zed.z@gmail.com" ] && [[ "$z_out" == 403*YG-E037* ]] \
	&& [[ "$z_row" == *" banned management: blocked by ops@example.com: spam" ]] && [ "$z_lift" = "200 200 []" ]; then
	ok "W2 a developer, no database yet, banned by hand by its address however spelled: refused (YG-E037) until the lift; an address with no account (YG-E056), no reason, no operator: no ban; its website let through by an operator's yes: the database made at once, called by its host, and seen by the operator"
else bad "W2 the ban by hand: the website [$z_site] not banned [$z_no] banned [$z_ban] its call [$z_out] listed [$z_row] lifted, served [$z_lift] let through [$z_yes] made [$z_db] its developer's [$z_has] the operator's [$z_seen]"; fi

# ── W3 a website is one account's ───────────────────────────────────────────
YAN="$(signup yan@gmail.com "$(pwd_)" || true)"
y_taken=""
for h in "good.wes.dev" "www.good.wes.dev" "GOOD.wes.dev"; do
	bo POST /v1/ytg/tenants "$YAN" "{\"website\": \"$h\"}"; [[ "$CODE $BODY" == 409*YG-E057* ]] || y_taken+="[$h: $CODE $BODY] "
done
bo GET /v1/ytg/website "$YAN"; y_none="$CODE $BODY"
bo POST /v1/ytg/tenants "$YAN" '{"website": "unsure.wes.dev"}'; y_free="$CODE $(jv "$BODY" 'd["website"]["state"]')"
if [ -z "$y_taken" ] && [ "$y_none" = "200 null" ] && [ "$y_free" = "202 waits" ]; then
	ok "W3 a website is one account's: another's that passed is refused, with www. or in capitals too (YG-E057), and nothing kept of it; one refused before may be named"
else bad "W3 a website of another account: taken $y_taken kept [$y_none] a refused one [$y_free]"; fi

# ── W4 let through while no yt-mt takes a database ──────────────────────────
q bo "update ytg_instance set accepting = false" >/dev/null || true
w_first; bo POST "/v1/ytg/admin/websites/${W_ID:-0}" "$OPS_TOK" '{"approve": true}'; y_yes="$CODE $(jv "$BODY" 'str(d["db"]) + " " + d["not_made"]')"
bo GET /v1/ytg/tenants "$YAN"; y_yes+=" $CODE $BODY"
bo GET /v1/ytg/website "$YAN"; y_yes+=" $(jv "$BODY" 'd["state"]')"
q bo "update ytg_instance set accepting = true" >/dev/null || true
y_made() { bo GET /v1/ytg/tenants "$YAN"; [ "$(jv "$BODY" 'd[0]["state"] + " " + d[0]["project"]')" = "active unsure.wes.dev" ]; }
wait_for 120 y_made && y_db=yes || y_db=no
y_mails() { rh "docker exec $NAME grep -c 'https://unsure.wes.dev/ is approved$1' $MT/bo.log" || true; }
y_ready() { [ "$(y_mails ', and its database is ready')" != 0 ]; }
wait_for 30 y_ready || true
y_mail="$(y_mails '\. Its database is being made') $(y_mails ', and its database is ready')"
if [[ "$y_yes" == "200 None YG-E005 "*" 200 [] yes" ]] && [ "$y_db" = yes ] && [ "$y_mail" = "1 1" ]; then
	ok "W4 a website let through while no yt-mt takes a database: its operator told why there is none (YG-E005); made by itself once one does; its developer told by mail that it is approved, then that it is ready"
else bad "W4 let through with no yt-mt: [$y_yes] made later [$y_db] its mails [$y_mail]"; fi

# ── W5 no free tier beside a paid license ───────────────────────────────────
PAT="$(signup pat@gmail.com "$(pwd_)" || true)"
PAT_SUB="$(sub_of pat@gmail.com || true)"
bo POST /v1/ytg/tenants "$PAT" '{"website": "unsure.pat.dev"}'; p_site="$CODE $(jv "$BODY" 'd["website"]["state"]')"
q bo "insert into lic_cluster (cluster, account, email, spki, csr) values ('e2e-paid', '$PAT_SUB', 'office@pat.example', '', '');
	insert into lic_license (cluster, tier, issued, until, text) values ('e2e-paid', 'paid', current_date, current_date + 365, 'e2e')" >/dev/null || true
w_first; bo POST "/v1/ytg/admin/websites/${W_ID:-0}" "$OPS_TOK" '{"approve": true}'; p_yes="$CODE $BODY"
bo GET /v1/ytg/website "$PAT"; p_still="$(jv "$BODY" 'd["state"]')"
bo POST /v1/ytg/tenants "$PAT" '{"website": "good.pat.dev"}'; p_other="$CODE $BODY"
bo GET /v1/ytg/tenants "$PAT"; p_has="$CODE $BODY"
q bo "delete from lic_license where cluster = 'e2e-paid'; delete from lic_cluster where cluster = 'e2e-paid'" >/dev/null || true
w_first; bo POST "/v1/ytg/admin/websites/${W_ID:-0}" "$OPS_TOK" '{"approve": false, "why": "done"}'; p_end="$CODE"
if [ "$p_site" = "202 waits" ] && [[ "$p_yes" == 409*YG-E026* ]] && [ "$p_still" = waits ] && [[ "$p_other" == 403*YG-E026* ]] && [ "$p_has" = "200 []" ] && [ "$p_end" = 200 ]; then
	ok "W5 no free tier beside a paid license, under whichever address: its website not let through, its operator told why, no other named (YG-E026)"
else bad "W5 a paid license: named [$p_site] let through [$p_yes] stands [$p_still] another [$p_other] has [$p_has] refused [$p_end]"; fi

# ── E6 a company's developer ────────────────────────────────────────────────
ANN="$(signup ann@acme.example "$(pwd_)" || true)"
# asked <what>: how often Claude was asked about a website, or the local model about a domain (all it was sent)
asked() { python3 - "$W/calls.jsonl" "$1" <<'PY' || true
import json, sys
c = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
print(sum(1 for x in c if x["path"] in ("/v1/messages", "/v1/chat/completions") and x["body"]["messages"][-1]["content"] in (sys.argv[2], f"Is https://{sys.argv[2]} a gaming project, or an individual's project that requires a free tier? Answer yes or no.")))
PY
}
a_no=""
for h in ann.acme.dev other.acme.dev; do
	bo POST /v1/ytg/tenants "$ANN" "{\"website\": \"$h\"}"; a_no+="$CODE $(jv "$BODY" 'd["website"]["state"] + " " + str(d["website"]["company"])') $(asked "$h"), "
done
bo GET /v1/ytg/website "$ANN"; a_why="$(jv "$BODY" 'd["why"]')"; bo GET /v1/ytg/tenants "$ANN"; a_no+="$CODE $BODY $(asked acme.example)"
bo POST /v1/ytg/website/review "$ANN" '{}'; a_ask="$CODE $(jv "$BODY" 'd["url"] + " " + d["state"]')"
bo POST /v1/ytg/website/review "$YAN" '{}'; a_ask+=" $CODE $(jv "$BODY" 'd["state"]')"
a_told() { [ "$(tg_seen other.acme.dev "asks for a review")" -ge 1 ]; }
wait_for 90 a_told && a_ask+=" told" || true
bo GET /v1/ytg/admin/websites "$OPS_TOK"; a_row="$(jv "$BODY" 'next(w["state"] + " " + w["by"] + " " + str(w["id"]) for w in d["websites"] if w["url"] == "https://other.acme.dev/")')"
bo POST "/v1/ytg/admin/websites/${a_row##* }" "$OPS_TOK" '{"approve": true}'; a_in="$CODE"
ANN_DB="$(jv "$BODY" 'd["db"]' || true)"
bo GET /v1/ytg/admin/websites "$OPS_TOK"; a_level="$(jv "$BODY" 'next(w["level"] + " " + w["level_why"] for w in d["websites"] if w["url"] == "https://other.acme.dev/")')"
days="$(q bo "select extract(day from free_until - created)::int from ytg_tenant where db = '$ANN_DB'" 2>/dev/null || true)"
if [ "$a_no" = "202 no True 0, 202 no True 0, 200 [] 1" ] && [[ "$a_why" == *"your email address looks like a company's" ]] && [ "$a_ask" = "200 https://other.acme.dev/ waits 200 yes told" ] && [[ "$a_row" == "waits  "* ]] \
	&& [ "$a_in" = 200 ] && [[ "$ANN_DB" == a_* ]] && [ "$days" = 30 ] && [ "$a_level" = "paying a company's email domain" ]; then
	ok "E6 a company's developer: refused at once, whatever website it names, Claude not asked, the local model once, with the domain alone; it asks for a review, DBinvent is told; let in by an operator, its free tier ends 30 days on"
else bad "E6 a company's developer: refused [$a_no] told [$a_why] a review [$a_ask] the operators' [$a_row] let in [$a_in $ANN_DB] days [$days] level [$a_level]"; fi

# ── E6b whose an email domain is, as the local model says ───────────────────
MAX="$(bsess max@mailbox.example || true)"
bo POST /v1/ytg/tenants "$MAX" '{"website": "unsure.max.dev"}'; m_is="$CODE $(jv "$BODY" 'd["website"]["state"]') $(asked unsure.max.dev) $(asked mailbox.example)"
SUE="$(bsess sue@slow.example || true)"
bo POST /v1/ytg/tenants "$SUE" '{"website": "sueapp.dev"}'; s_is="$CODE $(jv "$BODY" 'd["website"]["state"]') $(asked sueapp.dev)"
s_told() { [ "$(tg_seen sueapp.dev sue@slow.example)" -ge 1 ]; }
wait_for 90 s_told && s_tg=yes || s_tg=no
bo GET /v1/ytg/admin/websites "$OPS_TOK"; m_ends="$(jv "$BODY" '" ".join(w["level"] for w in d["websites"] if w["url"] == "https://unsure.max.dev/")')"
# nobody's to look at for the rest of the test
for i in $(jv "$BODY" '" ".join(str(w["id"]) for w in d["websites"] if w["state"] == "waits" and w["email"] in ("max@mailbox.example", "sue@slow.example"))'); do
	bo POST "/v1/ytg/admin/websites/$i" "$OPS_TOK" '{"approve": false, "why": "done"}'; m_ends+=" $CODE"
done
if [ "$m_is" = "202 waits 1 1" ] && [ "$s_is" = "202 waits 0" ] && [ "$s_tg" = yes ] && [ "$m_ends" = "free 200 200" ]; then
	ok "E6b a small provider's mailbox is a person's: free eligible, its website read by Claude; the local model not answering: the website waits, DBinvent told, Claude not asked"
else bad "E6b whose the email is: a small provider's [$m_is] no answer [$s_is] told [$s_tg] its level, both refused [$m_ends]"; fi

# ── E7 a person's project: the whole free tier ──────────────────────────────
# level <a tenant's database>: the days of its free tier, and whether a month was set
level() { q bo "select extract(day from least(coalesce(extended_until, created + interval '180 days'), free_until) - created)::int || ' ' || (free_until is not null) from ytg_tenant where db = '$1'" || true; }
# seen_as <host>: the operators' word on its developer: "<level> <why>"
seen_as() { bo GET /v1/ytg/admin/websites "$OPS_TOK"; jv "$BODY" 'next(w["level"] + " " + w["level_why"] for w in d["websites"] if w["url"] == "https://'"$1"'/")'; }
BOB="$(signup bob@gmail.com "$(pwd_)" || true)"
bo POST /v1/ytg/tenants "$BOB" '{"website": "bobapp.dev"}'
BOB_DB="$(jv "$BODY" 'd["db"]')"; b_level="$CODE $(jv "$BODY" 'd["level"] + " " + "; ".join(d["why"])')"; b_until="$(jv "$BODY" 'd["free_until"][:10]' || true)"
b_days="$(level "$BOB_DB")"; b_end="$(q bo "select (created + interval '180 days')::date from ytg_tenant where db = '$BOB_DB'" || true)"; b_seen="$(seen_as bobapp.dev)"
if [ "$b_level" = "201 free " ] && [ "$b_days" = "180 false" ] && [ -n "$b_until" ] && [ "$b_until" = "$b_end" ] && [ "$b_seen" = "free " ]; then
	ok "E7 a person's project - its own mailbox, a website of an individual's -: free eligible, the whole 180 days"
else bad "E7 a person's: [$b_level] days [$b_days] until [$b_until] of [$b_end] the operators' [$b_seen]"; fi

# ── E8 one that looks ready to pay: a month; nothing of its own accounts asked ──
# accounts made straight: the dash takes ten registrations an hour from one address
SAM="$(bsess sam@gmail.com || true)"
bo POST /v1/ytg/tenants "$SAM" '{"website": "studio.sam.dev"}'; s_level="$CODE $(jv "$BODY" 'd["level"] + " " + "; ".join(d["why"])')"
s_days="$(level "$(jv "$BODY" 'd["db"]')")"; s_seen="$(seen_as studio.sam.dev)"
COR="$(bsess cor@gmail.com || true)"
bo POST /v1/ytg/tenants "$COR" '{"website": "corp.cor.dev"}'; c_level="$CODE $(jv "$BODY" 'd["website"]["state"]')"
bo GET /v1/ytg/tenants "$COR"; c_level+=" $CODE $BODY"; c_seen="$(seen_as corp.cor.dev)"
c_word="a Cloudflare Business or Enterprise plan (custom nameservers)"
c_told() { [ "$(tg_seen "https://corp.cor.dev/" "not free: $c_word")" -ge 1 ]; }
wait_for 90 c_told && c_tg=yes || c_tg=no
w_first; bo POST "/v1/ytg/admin/websites/${W_ID:-0}/read" "$OPS_TOK" '{}'; c_again="$CODE $(jv "$BODY" 'str(d["approved"])')"
bo POST "/v1/ytg/admin/websites/${W_ID:-0}" "$OPS_TOK" '{"approve": true}'; c_days="$CODE $(level "$(jv "$BODY" 'd["db"]')")"
bo POST /v1/ytg/cloudflare "$BOB" '{"account": "0123456789abcdef0123456789abcdef", "token": "t", "domain": "bobapp.dev"}'; no_token="$CODE"
dns_asked="$(python3 - "$W/calls.jsonl" <<'PY' || true
import json, sys
c = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
d = [x["body"] for x in c if x["path"] == "/resolve"]
print(all(x["keyed"] for x in c), " ".join(sorted(x["type"] for x in d if x["name"] == "corp.cor.dev")), {k for x in d for k in x} == {"name", "type"})
PY
)"
s_word="the website is a business's"
if [ "$s_level" = "201 paying $s_word" ] && [ "$s_days" = "30 true" ] && [ "$s_seen" = "paying $s_word" ] \
	&& [ "$c_level" = "202 waits 200 []" ] && [ "$c_tg" = yes ] && [ "$c_again" = "200 None" ] && [ "$c_days" = "200 30 true" ] && [ "$c_seen" = "paying $c_word" ] \
	&& [ "$no_token" = 404 ] && [ "$dns_asked" = "True CNAME CNAME SOA SOA True" ]; then
	ok "E8 one that looks ready to pay, with a personal mailbox: a business's website - a month; a Cloudflare Business or Enterprise plan, seen in public DNS - never free by itself, whatever its site says: DBinvent told, an operator alone lets it in, for a month; no account and no token of the developer's asked for, its host name alone looked up"
else bad "E8 ready to pay: its website [$s_level] days [$s_days] seen [$s_seen] its Cloudflare plan [$c_level] told [$c_tg] read again [$c_again] let in, days [$c_days] seen [$c_seen] a token's call [$no_token] looked up [$dns_asked]"; fi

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
bo POST /v1/ytg/tenants "$(bsess hal@gmail.com || true)" '{"website": "bobapp.dev"}'; same_site="$CODE $BODY"
bo POST /v1/ytg/tenants "$(bsess kit@gmail.com false || true)" '{}'; unverified="$CODE $BODY"
# an account with no address at all: a sign-in through a service that gives none
NOADDR="$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
q bo "with u as (insert into users (email_verified) values (true) returning id)
	insert into sessions (token_hash, user_id, expires_at) select encode(sha256('$NOADDR'::bytea), 'hex'), id, now() + interval '1 hour' from u" >/dev/null
bo POST /v1/ytg/tenants "session:$NOADDR" '{}'; noaddr="$CODE $BODY"
if [[ "$two" == 403*YG-E025* || "$two" == 409*YG-E025* ]] && [[ "$same_site" == 409*YG-E057* ]] && [[ "$unverified" == 401*YG-E001* ]] && [[ "$noaddr" == 403*YG-E038* ]] && [[ "$second" == 409*YG-E051* ]]; then
	ok "B5 one free tier a person: its mailbox spelled another way (YG-E025), its website under another account (YG-E057), an address not confirmed (YG-E001) or none (YG-E038), a second database (YG-E051) - each refused"
else bad "B5 one free tier: the mailbox [$two] a second database [$second] its website [$same_site] not verified [$unverified] no address [$noaddr]"; fi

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
accounts "{\"bots\": [\"$BOT\", \"$OPSBOT\"], \"$DCFA\": {\"token\": \"$DCFT\"}}"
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
bo POST "/v1/ytg/tenants/$TID/yui" "$CARL"; not_its="$CODE"
bo POST "/v1/ytg/tenants/$TID/yui" "$TEST_TOK"
enter "$(jv "$BODY" 'd["ticket"]')" https://evil.example; elsewhere="$YENTER$YS"
open_yui "$TEST_TOK" "$TID"; DEVS="$YS"; let="$YENTER $YURL"
enter "$YTICKET" "$DASH_ORIGIN"; twice="$YENTER$YS"
DEV_ID="$(yui_of "$TEST_ORG" || true)"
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

# ── E29 the developer's keys in etcd and its queue, at yui ──────────────────
ycall "$DEVS" /dev/kv/set "$(jo cid "$CLUSTER" key g/e29 value "hello $K1")"; kv_set="$YCODE"
ycall "$BOBS" /dev/kv/set "$(jo cid "$CLUSTER" key g/e29 value "bob")"; kv_set="$kv_set $YCODE"
ycall "$DEVS" /dev/kv/get "$(jo cid "$CLUSTER" key g/e29)"; kv_got="$(jv "$YBODY" 'd["text"]')"
ycall "$BOBS" /dev/kv "$(jo cid "$CLUSTER" key g/)"; kv_bob="$(jv "$YBODY" '[k["text"] for k in d["keys"] if k["key"] == "g/e29"][0]')"
ycall "$DEVS" /dev/kv/set "$(jo cid "$CLUSTER" key /a/x value 1)"; kv_out="$YCODE"
ycall "$DEVS" /dev/kv/drop "$(jo cid "$CLUSTER" key g/e29)"
ycall "$DEVS" /dev/kv/get "$(jo cid "$CLUSTER" key g/e29)"; kv_gone="$YCODE"
# a function on a queue of its database: a message sent at yui is its call; bob's yui has no such queue
FNCODES=""; fnset "$DEVS" /q/e29 '' 'print("got=" + str(VALUE))'; F_Q="$FNID"
taken() { ycall "$DEVS" /dev/queue "$(jo cid "$CLUSTER")"; [ "$(jv "$YBODY" '[q["consumers"] for q in d["queues"] if q["name"] == "e29"][0]')" -ge 1 ] 2>/dev/null; }
[ -n "$F_Q" ] && wait_for 200 taken || true
ycall "$BOBS" /dev/queue/put "$(jo cid "$CLUSTER" name e29 message "bob's")"; q_bob="$YCODE"
ycall "$DEVS" /dev/queue/put "$(jo cid "$CLUSTER" name e29 message "m-$K2")"; q_put="$YCODE"
heard() { [[ "$(out_of "${F_Q:-0}")" == "got="*"m-$K2"* ]]; }
wait_for 60 heard || true
o_q="$(out_of "${F_Q:-0}")"
ycall "$DEVS" /dev/fn/drop "$(jo cid "$CLUSTER" id# "${F_Q:-0}")"
if [ "$kv_set" = "200 200" ] && [ "$kv_got" = "hello $K1" ] && [ "$kv_bob" = bob ] && [ "$kv_out" = 400 ] && [ "$kv_gone" = 404 ] \
	&& [ "$q_put" = 200 ] && [ "$q_bob" = 400 ] && [[ "$o_q" == "got="*"m-$K2"* ]]; then
	ok "E29 the developer's keys at yui, its own range alone (another developer's key of the same name stays), and its queue: a message sent is its function's call, another developer's yui has no such queue"
else bad "E29 keys: set [$kv_set] read [$kv_got] bob's [$kv_bob] out of the range [$kv_out] deleted [$kv_gone]; queue: function [$F_Q $FNCODES] sent [$q_put $YBODY] by bob [$q_bob] its call [$o_q]"; fi

# ── E30 a key of its own for each database, and /my_queues ──────────────────
# each database's master key and mark in the cluster's store; the first developer's sealed key put in the second's row of
# the same name, as one who writes both tables could: it opens nothing there
own_keys="$(q postgres "select count(*) from public.yt_config where module = 'X' and name in ('ukey/$DB/tm', 'ukey/$DB/sealed', 'ukey/$BOB_DB/tm', 'ukey/$BOB_DB/sealed')" || true)"
K4="own-$(pwd_)"; K5="bob-$(pwd_)"
ycall "$DEVS" /dev/env/set "$(jo cid "$CLUSTER" name E30 value "$K4")"; k30="$YCODE"
ycall "$BOBS" /dev/env/set "$(jo cid "$CLUSTER" name E30 value "$K5")"; k30="$k30 $YCODE"
FNCODES=""; fnset "$BOBS" public.notes E30 'print("e30=" + SECRET.get("E30"))'; F_B30="$FNID"
# bob_out: its function's last call
bob_out() { q $BOB_DB "select rtrim(coalesce(output, ''), E'\\n') || '|' || coalesce(error_msg, '') from public.rppd_function_log where fn_id = ${F_B30:-0} order by id desc limit 1" 2>/dev/null || true; }
bob_row() { ysql_as "$BOBS" "insert into public.notes (id, v) values ((extract(epoch from clock_timestamp()) * 1000)::bigint, 'fn')"; sleep 8; }
b_own() { bob_row; [[ "$(bob_out)" == "e30=$K5|"* ]]; }
[ -n "$F_B30" ] && wait_for 300 b_own || true
o_b30="$(bob_out)"
THEIRS="$(q $DB "select secret from yt_sec.env where name = 'E30'" || true)"
BOBS_OWN="$(q $BOB_DB "select secret from yt_sec.env where name = 'E30'" || true)"
[ -n "$THEIRS" ] && q $BOB_DB "update yt_sec.env set secret = '$THEIRS' where name = 'E30'" > /dev/null || true
b_shut() { bob_row; [[ "$(bob_out)" == "|"?* ]]; }
[ -n "$THEIRS" ] && wait_for 200 b_shut || true
o_stolen="$(bob_out)"
[ -n "$BOBS_OWN" ] && q $BOB_DB "update yt_sec.env set secret = '$BOBS_OWN' where name = 'E30'" > /dev/null || true
stolen="$(q $BOB_DB "select count(*) from public.rppd_function_log where output like '%$K4%' or error_msg like '%$K4%'" || true)"
# /my_queues/<name> of a function is the queue of its own database; both have a queue of that name, each with its function
fnset "$BOBS" /q/e30 '' 'print("bob got=" + str(VALUE))'; F_BQ="$FNID"
fnset "$DEVS" /q/e30 '' 'print("got=" + str(VALUE))'; F_DQ="$FNID"
fnset "$DEVS" public.items '' 'ETCD.put("/my_queues/e30/p/" + str(ID), "mine-" + str(ID))'; F_PUT="$FNID"
fnset "$DEVS" public.items '' "ETCD.put(\"/q/$BOB_DB.e30/p/\" + str(ID), \"theirs\")
print(\"put\")"; F_THEIRS="$FNID"
fnset "$DEVS" public.items '' "print(\"read=\" + str(ETCD.get(\"/a/${BOB_DB#a_}/g/e29\")))"; F_READ="$FNID"
m_heard() {
	ysql "insert into public.items (id, name, qty) values ((extract(epoch from clock_timestamp()) * 1000)::bigint, 'fn', 1)"
	sleep 8
	[[ "$(out_of "${F_DQ:-0}")" == "got="*mine-* ]] && [ -n "$(out_of "${F_THEIRS:-0}")" ] && [ -n "$(out_of "${F_READ:-0}")" ]
}
[ "$FNCODES" = "200 200 200 200 200 200 " ] && wait_for 300 m_heard || true
o_mine="$(out_of "${F_DQ:-0}")"; o_theirs="$(out_of "${F_THEIRS:-0}")"; o_read="$(out_of "${F_READ:-0}")"
b_heard="$(q $BOB_DB "select count(*) from public.rppd_function_log where fn_id = ${F_BQ:-0}" || true)"
for f in "$F_DQ" "$F_PUT" "$F_THEIRS" "$F_READ"; do ycall "$DEVS" /dev/fn/drop "$(jo cid "$CLUSTER" id# "${f:-0}")"; done
for f in "$F_BQ" "$F_B30"; do ycall "$BOBS" /dev/fn/drop "$(jo cid "$CLUSTER" id# "${f:-0}")"; done
if [ "$own_keys" = 4 ] && [ "$k30" = "200 200" ] && [[ "$o_b30" == "e30=$K5|"* ]] && [[ "$o_stolen" == "|"?* ]] && [ "$stolen" = 0 ] \
	&& [[ "$o_mine" == "got="*mine-* ]] && [[ "$o_theirs" == "|"*"/q/$BOB_DB.e30/"* ]] && [[ "$o_read" == "|"*"/a/${BOB_DB#a_}/g/e29"* ]] && [ "$b_heard" = 0 ]; then
	ok "E30 each database has its own key in the cluster's store: one developer's sealed key copied into another's database opens nothing there ($(printf %s "${o_stolen#|}" | tr '\n' ' ' | head -c 90)); a function's /my_queues/ is its own database's queue alone, another developer's queue and keys refused"
else bad "E30 own keys [$own_keys] set [$k30] bob's own [$o_b30] a copy of the other's [$o_stolen] seen [$stolen]; functions [$FNCODES] /my_queues [$o_mine] another's queue [$o_theirs] another's key [$o_read] bob's queue heard [$b_heard]"; fi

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

# ── E31 a user's own secrets on its devices ─────────────────────────────────
# fay's three devices, ivy's one: set on fay's first, read on the second; ivy has none of that name, and its own under
# it; plain nowhere on the server - not in the store's rows, the database or etcd's copy
S31="s31-$(pwd_)"; I31="i31-$(pwd_)"
s_put="$(in_cell c7 "select yt_secret_put('token', '$S31')" || true)"
s_two="$(in_cell c71 "select yt_secret('token')" || true)"
s_none="$(in_cell c11 "select coalesce(yt_secret('token'), 'none') || ' ' || yt_secrets()" || true)"
s_ivy="$(in_cell c11 "select yt_secret_put('token', '$I31')" || true) $(in_cell c11 "select yt_secret('token') = '$I31'" || true)"
s_still="$(in_cell c72 "select (yt_secret('token') = '$S31') || ' ' || yt_secrets()" || true)"
s_bad="$(in_cell c7 "select yt_secret_put('a/b', 'x')" || true)"
s_big="$(in_cell c7 "select yt_secret_put('big', hex(zeroblob(2049)))" || true)"
s_rows="$(q postgres "select count(*) from public.yt_config where module = 'X' and name like 'ukey/$DB/s/%'" || true)"
s_plain="$(q postgres "select count(*) from public.yt_config where value like '%$S31%' or value like '%$(printf %s "$S31" | base64 -w0 | cut -c1-20)%'" || true)"
s_copy="$(direct c71 "$FAY" get "/a/$TEN/d/$FAY/secret/token" || true)"
s_gone="$(in_cell c71 "select yt_secret_remove('token') || ' ' || yt_secret_remove('token')" || true)"
s_after="$(in_cell c7 "select coalesce(yt_secret('token'), 'none')" || true) $(direct c71 "$FAY" get "/a/$TEN/d/$FAY/secret/token" || true)"
in_cell c72 "select yt_secret_put('kept', 'until the wipe')" >/dev/null || true
if [ "$s_put" = token ] && [ "$s_two" = "$S31" ] && [ "$s_none" = "none []" ] && [ "$s_ivy" = "token 1" ] && [ "$s_still" = '1 ["token"]' ] \
	&& [[ "$s_bad" == *YT-E2046* ]] && [[ "$s_big" == *YT-E096* ]] && [ "$s_rows" = 2 ] && [ "$s_plain" = 0 ] && [[ "$s_copy" == "ok YTE1"* ]] \
	&& [[ "$s_copy" != *"$S31"* ]] && [ "$s_gone" = "1 0" ] && [ "$s_after" = "none ok" ]; then
	ok "E31 a user's own secret: set on one of its devices, read on the others, removed from all; another user has its own under that name; sealed in the store and in etcd"
else bad "E31 a user's own secrets: set [$s_put] on the second [$([ "$s_two" = "$S31" ] && echo yes || echo "no: $s_two")] another user's [$s_none] its own [$s_ivy] still [$s_still] a bad name [$s_bad] too long [$s_big] rows [$s_rows] plain [$s_plain] the copy [$(printf %s "$s_copy" | head -c 60)] removed [$s_gone] after [$s_after]"; fi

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

# ── G1 the developer's schema at yui ────────────────────────────────────────
open_yui "$TEST_TOK" "$TID" schema; DEVS="$YS"; landed="$YENTER $YLOC"
APP_SQL="CREATE TABLE notes (id uuid PRIMARY KEY, user_id uuid, body TEXT, created_at timestamptz);
CREATE TABLE catalog (id INTEGER PRIMARY KEY, name TEXT NOT NULL);
CREATE TABLE costs (id INTEGER PRIMARY KEY, amount NUMERIC);"
ycall "$DEVS" /dev/schema/read "$(jo cid "$CLUSTER" sql "$APP_SQL" from sqlite)"
r_lite="$YCODE $(jv "$YBODY" '",".join(t["name"] + ":" + str(len(t["columns"])) for t in d["tables"])')"
# what the editor sends back: the tables as they were read
TABS="$(jv "$YBODY" 'd["tables"]')"
# shellcheck disable=SC2016 # MySQL's own quotes
ycall "$DEVS" /dev/schema/read "$(jo cid "$CLUSTER" sql 'CREATE TABLE `orders` (`id` char(36) NOT NULL, `total` decimal(10,2) DEFAULT NULL, PRIMARY KEY (`id`)) ENGINE=InnoDB;' from mysql)"
r_my="$YCODE $(jv "$YBODY" 'd["tables"][0]["name"] + ":" + ",".join(c["type"] for c in d["tables"][0]["columns"])')"
ycall "$DEVS" /dev/schema/read "$(jo cid "$CLUSTER" sql 'CREATE TABLE app.users (id uuid NOT NULL, mail text); ALTER TABLE ONLY app.users ADD CONSTRAINT users_pkey PRIMARY KEY (id);' from postgres)"
r_pg="$YCODE $(jv "$YBODY" 'd["tables"][0]["schema"] + "." + d["tables"][0]["name"] + ":" + str(d["tables"][0]["columns"][0]["key"])')"
# tabs <tables>: a change of the editor's
tabs() { python3 -c 'import json,sys; print(json.dumps({"cid": sys.argv[1], "tables": json.loads(sys.argv[2])}))' "$CLUSTER" "$1"; }
ycall "$DEVS" /dev/schema/apply "$(tabs "$(python3 -c 'import json,sys; t = json.loads(sys.argv[1])[0]; t["schema"] = "yt_sec"; t["name"] = "device"; print(json.dumps([t]))' "$TABS")")"
r_not="$YCODE"
ycall "$DEVS" /dev/schema/plan "$(tabs "$TABS")"
planned="$YCODE $(jv "$YBODY" 'len([s for s in d["sql"] if "create table" in s.lower()])')"
before="$(q $DB "select to_regclass('public.notes') is null" || true)"
ycall "$DEVS" /dev/schema/apply "$(tabs "$TABS")"; applied="$YCODE"; said="$YBODY"
mine="$(q $DB "select string_agg(relname || ':' || pg_get_userbyid(relowner), ' ' order by relname) from pg_class where relname in ('notes', 'catalog', 'costs') and relkind = 'r'" || true)"
if [ "$landed" = "303 /v/open/schema" ] && [ "$r_lite" = "200 notes:4,catalog:2,costs:2" ] && [ "$r_my" = "200 orders:char(36),numeric(10,2)" ] && [ "$r_pg" = "200 app.users:True" ] \
	&& [[ "$r_not" == 4* ]] && [ "$planned" = "200 3" ] && [ "$before" = t ] && [ "$applied" = 200 ] && [ "$mine" = "catalog:$DB costs:$DB notes:$DB" ]; then
	ok "G1 the developer's schema page: its SQLite app's tables read, checked and made in $DB, its own; MySQL's and PostgreSQL's read too; a table of the server's refused"
else bad "G1 the schema: landed [$landed] sqlite [$r_lite] mysql [$r_my] postgres [$r_pg] the server's own [$r_not] planned [$planned] not there before [$before] applied [$applied $said] tables [$mine]"; fi

# ── G2 whose rows ───────────────────────────────────────────────────────────
# topen <table> <mode> [<owner>]: at yui -> its status
topen() { ycall "$DEVS" /dev/table/open "$(jo cid "$CLUSTER" table "$1" mode "$2" ${3:+owner "$3"})"; echo "$YCODE"; }
opened="$(topen public.notes own user_id) $(topen public.catalog read) $(topen public.costs shared) $(topen public.costs server) $(topen public.notes own nothing)"
ycall "$DEVS" /dev/schema "$(jo cid "$CLUSTER")"
modes="$(jv "$YBODY" '" ".join(t["name"] + ":" + t["mode"] + ":" + (t["owner"] or "") for t in sorted(d["tables"], key=lambda t: t["name"]) if t["name"] in ("notes", "catalog", "costs"))')"
mkdir -p "$W/app/schema"
jv "$YBODY" 'd["device_yaml"]' > "$W/app/schema/S1__schema.yaml"
in_file="$(for t in notes catalog costs; do grep -c "tableName: $t\$" "$W/app/schema/S1__schema.yaml" || true; done | tr '\n' ' ')"
ycall "$DEVS" /dev/cluster "$(jo cid "$CLUSTER")"
clus="$YCODE $(jv "$YBODY" 'str(d["node"]["members"]) + " " + d["db"] + " " + str(d["bytes"] > 0) + " " + str(d["devices"] > 0) + " " + str(len(d["days"]) > 0) + " " + str(any(t["table"].endswith("notes") for t in d["tables"]))')"
# the cluster and its node: shown with the schema, no developer's to change
ycall "$DEVS" /dev/schema "$(jo cid "$CLUSTER")"
place="$(jv "$YBODY" 'str(d["cluster"] == "'"$CLUSTER"'") + " " + str(d["node"]["addr"] != "" and ":" not in d["node"]["addr"]) + " " + d["db"]')"
theirs=""
for c in "GET /c/c/$CLUSTER" "PATCH /c/c/$CLUSTER" "DELETE /c/c/$CLUSTER" "POST /c/stat/$CLUSTER" "PUT /c/stat/$CLUSTER" "DELETE /c/stat/$CLUSTER/$NODEU" "PUT /c/tables/$CLUSTER/config/public/notes" "POST /c/pause/$CLUSTER"; do
	YM="${c%% *}" YP="" ycall "$DEVS" "${c#* }" '{}'
	# its body is read first where there is one: refused for that (4xx) or for who asks; the rest for who asks alone
	case "$c" in P[UA]*|POST*stat*) [[ "$YCODE" == 4* && "$YCODE" != 404 ]] ;; *) [ "$YCODE" = 403 ] ;; esac || theirs+="[$c: $YCODE] "
done
still="$(q postgres "select value from public.yt_config where module = 'C' and name = 'leader_uuid'" || true)"
if [ "$place" = "True True $DB" ] && [ -z "$theirs" ] && [ "$still" = "$NODEU" ] && [[ "$opened" == "200 200 200 200 4"* ]] && [ "$modes" = "catalog:read: costs:server: notes:own:user_id" ] && [ "$in_file" = "1 1 0 " ] && [ "$clus" = "200 1 $DB True True True True" ]; then
	ok "G2 whose rows each table holds, said at yui; the app's schema file has those that come to devices alone; the cluster page: one node, $DB, its devices and days; the cluster and its node shown over the schema, none of their calls taken from a developer"
else bad "G2 the place [$place] calls taken [$theirs] the node [$still] the modes: opened [$opened] shown [$modes] in the file [$in_file] the cluster [$clus]"; fi

# ── G3 the app with a database of before ────────────────────────────────────
APP="$LITE_ROOT/samples/app/app.py"
# app <file> <user> <op> [<arg>]: the sample app, for its signed-in user
app() { YT_EXT="$EXT" YT_SCHEMA="$W/app/schema" YT_MIGRATE_DIRS="$W/app/schema" ACCESS_TOKEN="$2" timeout 170 python3 "$APP" "$W/app/$1" "${@:3}" 2>&1 || true; }
# lite_q <file> <sql>: rows of the app's file, read beside it
lite_q() { python3 -c 'import sqlite3,sys; print(" ".join("|".join("" if x is None else str(x) for x in r) for r in sqlite3.connect(sys.argv[1]).execute(sys.argv[2])))' "$W/app/$1" "$2" 2>&1 || true; }
newuser gus@gmail.com; GUS="$NU"
newuser hal@gmail.com; HAL="$NU"
python3 - "$W/app/notes.db" "$APP_SQL" <<'X'
import sqlite3, sys, uuid
c = sqlite3.connect(sys.argv[1])
c.executescript(sys.argv[2])
c.executemany("INSERT INTO notes (id, body, created_at) VALUES (?, ?, ?)", [(str(uuid.uuid4()), f"before {i}", f"2026-01-0{i} 10:00:00+00") for i in (1, 2)])
c.execute("INSERT INTO costs VALUES (1, 9.5)")
c.commit()
X
dba $DB "insert into public.catalog values (1, 'bolt'), (2, 'nut')" >/dev/null || true
a1="$(app notes.db "$GUS" add "a first note")"
notes_of() { q $DB "select coalesce(string_agg(body, ',' order by created_at), '') from public.notes where user_id = '$1'" 2>/dev/null; }
three() { [ "$(notes_of "$GUS")" = "before 1,before 2,a first note" ]; }
wait_for 60 three || true
kept="$(lite_q notes.db "select group_concat(body, ',') from (select body from notes order by created_at)")"
down="$(lite_q notes.db "select group_concat(name, ',') from (select name from catalog order by id)")"
alone="$(lite_q notes.db "select amount from costs")"
# the app writes the read-only table all the same: nothing of it goes up
python3 - "$W/app/notes.db" "$EXT" <<'X' || true
import sqlite3, sys
c = sqlite3.connect(sys.argv[1], isolation_level=None)
c.enable_load_extension(True)
c.load_extension(sys.argv[2])
c.execute("INSERT INTO catalog VALUES (3, 'from a device')")
X
a2="$(app notes.db "$GUS" add "a second note")"
four() { [ "$(notes_of "$GUS")" = "before 1,before 2,a first note,a second note" ]; }
wait_for 60 four || true
cat_up="$(q $DB "select string_agg(name, ',' order by id) from public.catalog" || true)"
if four && [ "$kept" = "before 1,before 2,a first note" ] && [ "$down" = "bolt,nut" ] && [ "$alone" = 9.5 ] && [ "$cat_up" = "bolt,nut" ]; then
	ok "G3 the sample app on a SQLite file with rows of before: all of them reached $DB as its user's, none lost; the read-only table came down and nothing of it went up"
else bad "G3 the app: first [$(tail -3 <<< "$a1" | tr '\n' ' ')] second [$(tail -3 <<< "$a2" | tr '\n' ' ')] in $DB [$(notes_of "$GUS")] in the file [$kept] the catalog here [$down] there [$cat_up] the device's own [$alone]"; fi

# ── G4 a second device, another user ────────────────────────────────────────
s2="$(app second.db "$GUS" list | tr '\n' ',')"
app other.db "$HAL" add "hal's own" >/dev/null
o2="$(lite_q other.db "select group_concat(body, ',') from notes")"
if [[ "$s2" == *"before 1"*"before 2"*"a first note"*"a second note"* ]] && [ "$o2" = "hal's own" ]; then
	ok "G4 the user's second device has the user's rows; another user's device its own alone"
else bad "G4 the devices: the second [$s2] another user's [$o2]"; fi

# ── G5 an update of the app with a table more ───────────────────────────────
ycall "$DEVS" /dev/schema/read "$(jo cid "$CLUSTER" sql 'CREATE TABLE tags (id INTEGER PRIMARY KEY, name TEXT);' from sqlite)"
ycall "$DEVS" /dev/schema/apply "$(tabs "$(jv "$YBODY" 'd["tables"]')")"; tag_made="$YCODE"
dba $DB "insert into public.tags values (1, 'of before')" >/dev/null || true
tag_open="$(topen public.tags shared)"
ycall "$DEVS" /dev/schema "$(jo cid "$CLUSTER")"
jv "$YBODY" 'd["device_yaml"]' > "$W/app/schema/S1__schema.yaml"
a3="$(app notes.db "$GUS" list)"
tag_here="$(lite_q notes.db "select group_concat(name, ',') from tags")"
still="$(lite_q notes.db "select count(*) from notes")"
if [ "$tag_made $tag_open" = "200 200" ] && [ "$tag_here" = "of before" ] && [ "$still" = 4 ]; then
	ok "G5 an update of the app with a table more: the server's rows of before came to the device that had joined already"
else bad "G5 the update: made [$tag_made] opened [$tag_open] on the device [$tag_here] its notes [$still] - $(tail -3 <<< "$a3" | tr '\n' ' ')"; fi

# ── G6 a table opened in the dash ───────────────────────────────────────────
# dopen <json>: -> "<status> <made or the code>"
dopen() { bo POST "/v1/ytg/tenants/$TID/tables" "$TEST_TOK" "$1"; echo "$CODE $(jv "$BODY" 'd.get("code") or d["made"]')"; }
d_no="$(dopen '{"table": "public.made", "owner_column": "user_id"}')"
d_yes="$(dopen '{"table": "public.made", "owner_column": "user_id", "create": true}')"
d_again="$(dopen '{"table": "public.made", "owner_column": "user_id", "create": true}')"
d_col="$(dopen '{"table": "public.made", "owner_column": "nobody"}')"
made_as="$(q $DB "select string_agg(attname, ',' order by attnum) || ' ' || (select pg_get_userbyid(relowner) from pg_class where oid = 'public.made'::regclass) from pg_attribute where attrelid = 'public.made'::regclass and attnum > 0" 2>/dev/null || true)"
rule() { q $DB "select concat_ws(' ', d->'value'->'Table'->'az_routing'->>'az', d->'value'->'Table'->'az_routing'->>'no_up', d->'value'->'Table'->'cell_owner'->>'column') from (select public.yt_ct_decode(value)::jsonb d from public.yt_config where module = 'A' and name = 'public.made') x" 2>&1; }
rule1="$(rule)"
rule2="$(dopen '{"table": "public.made", "shared": true, "devices": "read"}' >/dev/null; rule)"
rule3="$(dopen '{"table": "public.made", "devices": "none"}' >/dev/null; rule)"
d_sys="$(dopen '{"table": "yt_sec.mine", "shared": true, "create": true}')"
if [ "$d_no" = "409 YG-E014" ] && [ "$d_yes" = "200 True" ] && [ "$d_again" = "200 False" ] && [ "$d_col" = "409 YG-E059" ] && [ "$made_as" = "id,user_id,body,created_at $DB" ] \
	&& [ "$rule1" = '["cells"] false user_id' ] && [ "$rule2" = '["cells"] true' ] && [ -z "$rule3" ] && [[ "$d_sys" == 409* ]]; then
	ok "G6 a table opened in the dash: made when it is not there, once; its user's column checked; read only on devices, back on the server only"
else bad "G6 the dash's table: not there [$d_no] made [$d_yes] again [$d_again] no column [$d_col] as [$made_as] rules [$rule1] [$rule2] [$rule3] the server's schema [$d_sys]"; fi

# ── G7 a developer's forms ──────────────────────────────────────────────────
# yform <save|validate> <path> <base> [more yaml]: a form of the developer's at yui -> YCODE, YBODY
yform() {
	ycall "$DEVS" "/forms/$1" "$(python3 -c 'import json,sys
cid, path, base, more = sys.argv[1:]
print(json.dumps({"cid": cid, "path": path, "doc": "title: Made\nbase: %s\nschema: {type: object, properties: {}}\n%s" % (base, more)}))' "$CLUSTER" "$2" "$3" "${4:-}")"
}
# frow <page|save|get> <json of the call's own>: the form's rows
frow() { ycall "$DEVS" "/rows/$1" "$(python3 -c 'import json,sys
print(json.dumps({"cid": sys.argv[1], "path": "made", **json.loads(sys.argv[2])}))' "$CLUSTER" "$2")"; }
ycall "$DEVS" /forms/list "$(jo cid "$CLUSTER")"; f_none="$YCODE $YBODY"
ycall "$DEVS" /forms/get "$(jo cid "$CLUSTER" path made)"; f_new="$YCODE"
yform save made "table:$DB.public.not_made"; f_early="$YCODE $(grep -c 'no table public.not_made in your database' <<< "$YBODY")"
yform save made "table:$DB.public.made"; f_save="$YCODE $(jv "$YBODY" 'str(d["version"]) + " " + d["state"]')"
f_pub="$(ycall "$DEVS" /forms/publish "{\"cid\": \"$CLUSTER\", \"path\": \"made\", \"version\": 1}"; echo "$YCODE $(jv "$YBODY" 'd["state"]')")"
frow save "{\"values\": {\"user_id\": \"$(cat /proc/sys/kernel/random/uuid)\", \"body\": \"by a form\"}}"; f_row="$YCODE"
frow page '{"size": 10}'; f_page="$YCODE $(grep -c 'by a form' <<< "$YBODY")"
f_there="$(q $DB "select count(*) || ' ' || (select pg_get_userbyid(relowner) from pg_class where oid = 'public.yt_nc_form'::regclass) from public.made where body = 'by a form'" 2>&1)"
# over what is not the developer's: refused at the save, and - its document changed in the database - at the opening
f_bad=""
while IFS='|' read -r base more; do
	yform save other "$base" "$more"; [ "$YCODE" = 422 ] || f_bad+="[$base $more: $YCODE] "
done <<EOF
table:$BOB_DB.public.notes|
table:$DB.public.yt_config|
table:$DB.yt_sec.ban|
function:$DB.public.yt_info|
config:A|
etcd:/approval/q/|
table:$DB.public.made|meta: [{query: "select value from public.yt_config"}]
table:$DB.public.made|history: public.yt_config
EOF
# the document alone changed, then its row's base with it
q $DB "update public.yt_nc_form set doc = replace(doc, 'public.made', 'public.yt_config') where path = 'made'" >/dev/null 2>&1 || f_bad+="[not changed] "
frow page '{"size": 10}'; f_open="$YCODE"
q $DB "update public.yt_nc_form set base = 'table:$DB.public.yt_config' where path = 'made'" >/dev/null 2>&1 || f_bad+="[not changed] "
frow page '{"size": 10}'; f_open+=" $YCODE"
ycall "$BOBS" /forms/open "$(jo cid "$CLUSTER" path made)"; f_bob="$YCODE"
if [ "$f_none" = "200 []" ] && [ "$f_new" = 404 ] && [ "$f_early" = "422 1" ] && [ "$f_save" = "200 1 draft" ] && [ "$f_pub" = "200 published" ] && [ "$f_row" = 200 ] && [ "$f_page" = "200 1" ] \
	&& [ "$f_there" = "1 $DB" ] && [ -z "$f_bad" ] && [ "$f_open" = "403 403" ] && [[ "$f_bob" == 40[34] ]]; then
	ok "G7 a developer's form at yui: saved, published, a row put in by it; one over another database, the product's tables or functions, the configuration, etcd or with a query of its own refused, at the save and at the opening; not another developer's"
else bad "G7 the forms: none yet [$f_none] new [$f_new] over no table [$f_early] saved [$f_save] published [$f_pub] a row [$f_row] read [$f_page] there [$f_there] taken [$f_bad] opened after a change [$f_open] by bob [$f_bob: $YBODY]"; fi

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

# ── F1-F14 the developer's secrets and its functions' calls ──────────────────
if [ "${YTG_SKIP:-}" = functions.sh ]; then echo "  --    F1-F14: in the run beside this one (47_functions.sh)"; else source "$HERE/functions.sh"; fi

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
left_x="$(q postgres "select count(*) from public.yt_config where module = 'X' and name like 'ukey/$DB/%'" || true)"
left_g="$(q yt_global "select (select count(*) from usr where db = '$DB') + (select count(*) from cell where db = '$DB')" || true)"
left_yui="$(q postgres "select (select count(*) from roles where name in ('dba-$DB', 'tenant-$DB')) + (select count(*) from users where id = '$DEV_ID')" || true)"
left_bo="$(q bo "select (select count(*) from ytg_tenant where db = '$DB') + (select count(*) from ytg_org where idp_org = '$TEST_ORG')" || true)"
kept_bans="$(q bo "select count(*) from ytg_dev_ban where who = '$DEV_ID'" || true)"
etcd_gone="$(rh "docker logs $NAME 2>&1 | grep -a -c 'YT-E2025 .*$DB'" || true)"
if [ "$other_wipe" = 403 ] && [ "$unconfirmed" = 400 ] && [ "$wiped" = "200 [\"$DB\"]" ] && [ "$left_db" = "0:0" ] && [ "$left_k" = 0 ] && [ "$left_x" = 0 ] \
	&& [ "$left_g" = 0 ] && [ "$left_yui" = 0 ] && [ "$left_bo" = 0 ] && [ "${KEEP_BANS:-0}" -ge 2 ] && [ "$kept_bans" = "$KEEP_BANS" ] && [ "${etcd_gone:-0}" -ge 1 ]; then
	ok "E27 the developer wiped its account (its address named again; another's or an unconfirmed call refused): $DB, its role, its etcd keys, its cells' K rows, its keys and its users' secrets, its yt_global rows, yui's sign-in rows and the back office's records gone - its audit history kept ($kept_bans ban rows)"
else bad "E27 the wipe: another's [$other_wipe] unconfirmed [$unconfirmed] its own [$wiped] database:role [$left_db] K rows [$left_k] keys and secrets [$left_x] yt_global [$left_g] yui [$left_yui] records [$left_bo] audit [$KEEP_BANS -> $kept_bans] etcd [$etcd_gone]"; fi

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
