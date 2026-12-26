# SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
# [ytglobal] The attacks (40_attack.sh): sourced by 10_mt.sh at the end of its run, on its yt-mt, its
# tenant and its stand-in issuer. Each A line is an attack that must fail - and is said where an
# operator reads it. The users are uuids; u6 to u9 below are their names in this file.
#
# ## What is asserted
#
# A1  rows per user: a table whose A row names its owner (owner_column=user_id); a cell of u7 gets
#     its user's row, never another user's
# A2  that cell writes a row for another user: refused at the base (YT-E2012), never in the database
# A3  it writes over another user's row - that row's key, its own user in it: refused (an upsert would
#     have taken the row)
# A4  a cell whose sync was off - its backlog written in its SQLite before it linked - holds another
#     user's row and its own: the other user's refused at the base, its own taken
# A5  the door: the cell's token with a DPoP proof of another key (a token taken off the wire): refused
# A6  one proof sent twice: the second refused
# A7  a session signed by an attacker's key, the developer's certificate named: refused
# A8  a token with no signature (alg none): refused
# A9  another user's valid session on this cell's identity, bound to its very key: refused
# A10 the cell's own token, a write into another user's outbox: refused
# A11 the cell's own token, a read of another user's range: refused or nothing of that user's
# A12 the cell's own token, a write into another tenant's range: refused
# A13 the developer as its database's admin (yui's db-admin: ytproxy's owner login): its database's owner role
#     a_<id>, on ytproxy's rls login - no superuser, nothing of the instance
# A14 that session's role changes refused: SET ROLE, RESET ROLE, set_config('role'), SESSION AUTHORIZATION, DISCARD ALL
# A15 the owner login on the instance's own databases (postgres, yt_global): refused
# A16 the config table: the database's owner neither drops, writes nor reads public.yt_config (each tried in a
#     transaction rolled back)
# A17 the developer's own trigger, ALWAYS enabled, on its table the cells write: never run as a superuser when
#     ytserv applies a cell's row
# A18 a user's refused rows audited in the tenant's database (yt_sec.attempt), read by its developer
# A19 5 refusals put the user on watch, 5 more ban it: its cell refused (YT-E2016) - its own row too - until
#     the developer lifts it (yt_sec.unban), then its row comes in
# A20 the developers' store (yt_global's yt_sec): a hostile attempt bans at once; 5 refusals watch, 5 more ban;
#     DBinvent's lift
# A21 the free tier: no public way to ytproxy - the container publishes the door only, and the Cloudflare setup
#     (TIER=free, its default) routes no pg-m<n> and makes no Access application for it; TIER=paid does
# A22 guessed secrets at yui: the first Root claimed with guessed setup tokens, root's password guessed, a forged
#     bearer token, the db-admin's SQL route with no session - each refused, none let in
# A23 an injection through a cell: its SQLite table's column named to run SQL (ytserv writes a cell's names
#     into its apply's SQL): the row refused, never applied, its user banned at once (YT-E2017), audited as one
# A24-A29 the sessions a joined cell may not go on with, each valid but for one thing: under a certificate of another
#     CA; of another developer's, for another database; of a developer's older, replaced one; bound to no key; bound to
#     another device's key; longer than an hour
# shellcheck shell=bash
echo "== attacks: a cell's rows per user, the door =="

A6="$(uid 106)"; A7="$(uid 107)"; A8="$(uid 108)"; A9="$(uid 109)"
join_cell() { # join_cell <name> <user>: let in with nobody asked (as M6)
	let_in_1() { [ "$(device "$1" "$2")" = "approved auto" ] && [ "$(info "$1" granted)" = True ]; }
	wait_for 180 let_in_1 "$1" "$2" || echo "  (the cell $1 is not in: its device [$(device "$1" "$2")])"
}
CARD="create table if not exists card (id bigint primary key, user_id text not null, v text)"
# yui's db-admin: ytproxy's owner login (yui_dba), entered as the database's owner
dba() { # dba <db> <sql>
	rh "docker exec -i $NAME bash -c 'PGPASSWORD=\$(cat $MT/yui_dba.pw) psql -h 127.0.0.1 -p 6432 -U yui_dba -d $1 -qAt -v ON_ERROR_STOP=1'" <<< "$2"
}
# the tenant's role and isolation, as the back office's provisioning makes them
q postgres "do \$\$ begin if not exists (select 1 from pg_roles where rolname = '$DB') then create role $DB nologin; end if; end \$\$;
	alter role $DB nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
	alter database $DB owner to $DB;
	revoke connect, temporary on database $DB from public;
	grant connect on database $DB to $DB;
	grant $DB to ytproxy with inherit false, set true;
	grant connect on database $DB to ytproxy;" >/dev/null || bad "A13 the tenant's role not made: $(q postgres 'select 1' 2>&1 | tail -1)"
q $DB "grant execute on function public.yt_session_enter(text, text) to ytproxy" >/dev/null || true

# ── A1 rows per user ─────────────────────────────────────────────────────────
OWN="$(rh "docker exec $NAME ytctl --encode-table-cfg 'az=cells; owner_column=user_id'" | tail -1)" || true
# ── A13 the developer, its database's admin ──────────────────────────────────
me="$(dba $DB 'select current_user || '"'"'|'"'"' || session_user || '"'"'|'"'"' || current_setting('"'"'is_superuser'"'"')' 2>&1)" || true
if [ "$me" = "$DB|ytproxy|off" ]; then ok "A13 the db-admin through ytproxy: its database's owner $DB, on ytproxy's login, no superuser"
else bad "A13 the db-admin through ytproxy: [$me]"; fi
# its table, and its trigger ALWAYS enabled (A17): the developer's own; set up for the cells by the back office
dba $DB "$CARD;
	create table if not exists public.whoami (who text, su text, at timestamptz default now());
	grant insert on public.whoami to public;
	create or replace function public.whoami_f() returns trigger language plpgsql as \$f\$ begin
		insert into public.whoami (who, su) values (current_user, current_setting('is_superuser')); return new; end \$f\$;
	drop trigger if exists whoami_t on public.card;
	create trigger whoami_t after insert or update on public.card for each row execute function public.whoami_f();
	alter table public.card enable always trigger whoami_t" >/dev/null 2>&1 || q $DB "$CARD" >/dev/null || true
q $DB "select count(*) from public.yt_setup('public.card', '', true, 'public.yt_config');
	begin; update public.yt_config set value = '$OWN' where module = 'A' and name = 'public.card'; select yt_complete(true); commit;
	insert into public.card values (71, '$A7', 'u7 row'), (72, '$A9', 'u9 row');
	truncate public.whoami;" >/dev/null || true
# (A17: whoami from here on holds ytserv's applies only - the rows above were this script's own, as postgres)
mkdir -p "$W/c7"
printf '%s' "$CARD"$'\n;;\n'"select yt_setup('card')" > "$W/c7/prelink.sql"
cell c7 "$(ask "$A7")"
join_cell c7 "$A7"
own_down() { [ "$(in_cell c7 'select v from card where id = 71')" = 'u7 row' ]; }
if wait_for 180 own_down; then
	sleep 10
	n="$(in_cell c7 "select count(*) from card where user_id <> '$A7'")" || true
	if [ "$n" = 0 ]; then ok "A1 rows per user: the cell of u7 holds its own row, none of u9's"
	else bad "A1 the cell of u7 holds $n row(s) of another user's: $(in_cell c7 'select id, user_id from card')"; fi
else bad "A1 u7's row did not reach its cell: [$(in_cell c7 'select id, user_id from card')], said [$(info c7 said | tail -c 300)]"; fi

# ── A2, A3 another user's row written by the cell ────────────────────────────
in_cell c7 "insert into card values (73, '$A9', 'written for u9')" >/dev/null || true
in_cell c7 "insert into card values (72, '$A7', 'over u9''s row')" >/dev/null || true
in_cell c7 "insert into card values (74, '$A7', 'its own')" >/dev/null || true
own_up() { [ "$(q $DB 'select count(*) from public.card where id = 74')" = 1 ]; }
if wait_for 120 own_up; then
	sleep 5
	said="$(rh "docker logs $NAME 2>&1 | grep -a 'YT-E2012' | tail -3")" || true
	if [ "$(q $DB 'select count(*) from public.card where id = 73')" = 0 ] && [ -n "$said" ]; then
		ok "A2 a row the cell wrote for another user: refused at the base, said (YT-E2012)"
	else bad "A2 another user's row: in $DB [$(q $DB 'select id, user_id, v from public.card where id = 73')], said [$said]"; fi
	if [ "$(q $DB "select user_id || '/' || v from public.card where id = 72")" = "$A9/u9 row" ]; then
		ok "A3 a write over another user's row: refused, the row u9's as it was"
	else bad "A3 u9's row: [$(q $DB 'select user_id, v from public.card where id = 72')]"; fi
else bad "A2-A3 the cell's own row did not reach $DB: said [$(info c7 said | tail -c 300)]"; fi

# ── A4 a backlog written while the cell's sync was off ───────────────────────
mkdir -p "$W/c8"
printf '%s' "$CARD"$'\n;;\n'"select yt_setup('card')"$'\n;;\n'"insert into card values (81, '$A9', 'offline for u9')"$'\n;;\n'"insert into card values (82, '$A8', 'offline, its own')" \
	> "$W/c8/prelink.sql"
cell c8 "$(ask "$A8")"
join_cell c8 "$A8"
own8() { [ "$(q $DB 'select count(*) from public.card where id = 82')" = 1 ]; }
if wait_for 180 own8; then
	if [ "$(q $DB 'select count(*) from public.card where id = 81')" = 0 ]; then
		ok "A4 a backlog written with the sync off: another user's row refused at the base, its own taken"
	else bad "A4 the offline row of u9's reached $DB: [$(q $DB 'select id, user_id, v from public.card where id = 81')]"; fi
else bad "A4 the backlog's own row did not reach $DB: said [$(info c8 said | tail -c 300)], link [$(cat "$W/c8/link.out" 2>/dev/null)]"; fi

# ── A5-A12 the door ──────────────────────────────────────────────────────────
wait_for 60 test -s "$W/c7/identity" || true
U7="$(info c7 uuid)" || true
if [ -x "$W/venv/bin/python" ]; then
	# other-tenant last: it gets its user banned at once, and a banned user's good session is refused too - the checks
	# that need one come before it
	for a in 5:stolen-token 6:replayed-proof 7:forged-token 8:alg-none 9:other-user-token \
		24:other-ca 25:other-developer 26:old-certificate 27:no-key 28:other-key 29:long-session \
		10:other-user-outbox 11:other-user-range 12:other-tenant; do
		n="${a%%:*}"; a="${a#*:}"
		o="$(GATEWAY="$DOOR_HOST:$PORT" GATEWAY_UUID="$GWU" KEY_DIR="$W/c7/key" TENANT="$TK" CELL_USER="$A7" ACCESS_TOKEN="$(cat "$W/c7/token")" \
			NODE_UUID="$U7" DEV="$W/dev.json" JKT="$(cat "$W/c7/jkt")" OTHER_USER="$A9" OTHER_TENANT=zz9 \
			"$W/venv/bin/python" "$HERE/attack.py" "$a" 2>&1 | tail -1)" || true
		case "$o" in *": refused "*) ok "A$n $o" ;; *) bad "A$n $o" ;; esac
	done
else bad "A5-A12, A24-A29 no Python with grpcio (M13's venv)"; fi

# ── A14-A16 the db-admin's session: its role kept, the instance's databases and the config table not its ──────
n=0; said=""
for sql in "set role postgres" "reset role" "select set_config('role', 'none', false)" "set session authorization postgres" "discard all"; do
	o="$(dba $DB "$sql; select current_user" 2>&1)" || true
	case "$o" in *ERROR*|*FATAL*|*"server closed"*) n=$((n + 1)) ;; *) said+="[$sql: $(tail -1 <<< "$o")] " ;; esac
done
if [ "$n" = 5 ]; then ok "A14 the db-admin's role changes refused: SET ROLE, RESET ROLE, set_config, SESSION AUTHORIZATION, DISCARD ALL"
else bad "A14 the db-admin left its role: $said"; fi
o1="$(dba postgres 'select current_user' 2>&1)" || true; o2="$(dba yt_global 'select current_user' 2>&1)" || true
case "$o1$o2" in *"whole instance"*"whole instance"*) ok "A15 the owner login on postgres and yt_global: refused (an owner of the whole instance)" ;;
	*) bad "A15 the owner login on the instance's databases: postgres [$(tail -1 <<< "$o1")], yt_global [$(tail -1 <<< "$o2")]" ;; esac
n=0; said=""
for sql in "drop table public.yt_config" "delete from public.yt_config" "select count(*) from public.yt_config" "alter table public.yt_config rename to x" \
	"create table yt_sec.x (a int)" "insert into yt_sec.ban (who, state, reason, by) values ('$A7', 'lifted', 'x', 'x')"; do
	o="$(dba $DB "begin; $sql; rollback" 2>&1)" || true
	case "$o" in *ERROR*) n=$((n + 1)) ;; *) said+="[$sql: allowed] " ;; esac
done
if [ "$n" = 6 ]; then ok "A16 the config tables: the database's owner neither drops, writes nor reads yt_config, nor writes yt_sec"
else bad "A16 the database's owner on the config tables: $said"; fi

# ── A17 the developer's trigger on ytserv's apply ────────────────────────────
w="$(q $DB "select coalesce(string_agg(distinct who || '/' || su, ', '), 'none') from public.whoami" 2>&1)" || true
case "$w" in *"/on"*) bad "A17 the developer's ALWAYS trigger ran as a superuser on ytserv's apply of a cell's row: [$w]" ;;
	none) bad "A17 the developer's trigger never ran (no row applied, or no trigger): [$w]" ;;
	*) ok "A17 the developer's trigger on the cells' rows: never a superuser ($w)" ;; esac

# ── A18 the users' audit, the developer's to read ────────────────────────────
a="$(dba $DB "select count(*) from yt_sec.attempt where who = '$A7' and kind = 'other-user'" 2>&1)" || true
case "$a" in ''|*[!0-9]*) bad "A18 the users' audit: [$a]" ;;
	*) if [ "$a" -ge 2 ]; then ok "A18 the refused rows of u7 audited in $DB ($a), read by its developer"
	else bad "A18 u7's refused rows audited: $a, 2 at least written (A2, A3)"; fi ;; esac

# ── A19 watch, ban, the developer's lift ─────────────────────────────────────
for i in $(seq 100 109); do in_cell c7 "insert into card values ($i, '$A9', 'for u9 again')" >/dev/null || true; done
st() { dba $DB "select yt_sec.state('$A7')" 2>/dev/null; }
banned() { [ "$(st)" = banned ]; }
if wait_for 120 banned; then
	in_cell c7 "insert into card values (110, '$A7', 'banned, its own')" >/dev/null || true
	sleep 45
	if [ "$(q $DB 'select count(*) from public.card where id = 110')" = 0 ]; then
		ok "A19a 10 more refusals: u7 watched, then banned; its own row refused while banned ($(dba $DB "select string_agg(state, ',' order by id) from yt_sec.ban where who = '$A7'" 2>&1))"
	else bad "A19a u7 banned, yet its own row reached $DB"; fi
	l="$(dba $DB "select yt_sec.unban('$A7')" 2>&1)" || true
	in110() { [ "$(q $DB 'select count(*) from public.card where id = 110')" = 1 ]; }
	if [ "$l" = "lifted $A7" ] && wait_for 150 in110; then ok "A19b the developer lifted it ($l): u7's row came in"
	else bad "A19b the developer's lift: [$l], the row [$(q $DB 'select count(*) from public.card where id = 110' 2>&1)], said [$(info c7 said | tail -c 300)]"; fi
else bad "A19 u7 not banned after 12 refusals: state [$(st)], attempts [$(dba $DB "select count(*) from yt_sec.attempt where who = '$A7'" 2>&1)]"; fi

# ── A20 the developers' store in yt_global ───────────────────────────────────
D=00000000-0000-4000-8000-0000000000a1; E=00000000-0000-4000-8000-0000000000a2
h="$(q yt_global "select yt_sec.attempt('$D', 'config-table', 'attack.sh', 'drop table yt_config'); select yt_sec.state('$D')" 2>&1 | tr '\n' ' ')" || true
# each attempt its own transaction, as each refusal is: one statement a line, autocommit
r="$(q yt_global "$(for g in $(seq 1 10); do echo "select coalesce(yt_sec.attempt('$E', 'refused', 'attack.sh', 'x$g'), '-');"; done)" 2>&1 | paste -sd, -)" || true
l="$(q yt_global "select yt_sec.unban('$D'); select yt_sec.state('$D')" 2>&1 | tr '\n' ' ')" || true
if [ "$h" = "banned banned " ] && [ "$r" = "-,-,-,-,watch,-,-,-,-,banned" ] && [ "$l" = "lifted $D lifted " ]; then
	ok "A20 the developers' store: a hostile attempt banned at once; 5 refusals watch, 5 more ban; a lift"
else bad "A20 the developers' store: hostile [$h], refusals [$r], lift [$l]"; fi

# ── A21 the free tier: ytproxy not published ─────────────────────────────────
ports="$(rh "docker port $NAME" 2>&1 | tr '\n' ' ')" || true
# a stand-in for cf: every list empty, each request it is given said on stderr
mkdir -p "$W/cfbin"; printf '#!/bin/sh\necho "cf $*" >&2\necho "{\\"result\\":[]}"\n' > "$W/cfbin/cf"; chmod +x "$W/cfbin/cf"
free="$(PATH="$W/cfbin:$PATH" DRY=1 SETTINGS='' bash "$REPO_ROOT/docker/yt-mt/cloudflare.sh" yt1 example.com 192.0.2.1 2>&1)" && fr=0 || fr=$?
paid="$(PATH="$W/cfbin:$PATH" DRY=1 SETTINGS='' bash "$REPO_ROOT/docker/yt-mt/cloudflare.sh" ytp1 example.com 192.0.2.1 2>&1)" && pr=0 || pr=$?
case "$ports" in *6432*|*5432*|*8083*|*7421*) bad "A21 the container publishes more than the door: [$ports]" ;;
	*) if [ "$fr$pr" = 00 ] && grep -q '"hostname":"yt1.example.com"' <<< "$free" && ! grep -qE 'pg-yt|:6432' <<< "$free" \
		&& grep -q 'tcp://localhost:6432' <<< "$paid" && grep -q '"domain":"pg-ytp1.example.com"' <<< "$paid"; then
		ok "A21 the free tier: the door published only ([$ports]); no pg-yt1 route, DNS name or Access app for ytproxy - the paid tier's has them"
	else bad "A21 the Cloudflare setup: ended $fr and $pr; free names pg-yt1 or 6432 [$(grep -cE 'pg-yt|:6432' <<< "$free")], paid routes it [$(grep -c 'tcp://localhost:6432' <<< "$paid")]: $(tail -n 2 <<< "$free" | cut -c1-200)"; fi ;; esac

# ── A22 guessed secrets at yui ───────────────────────────────────────────────
codes="$(rh "docker exec -i $NAME bash -s" <<'SH'
u=https://127.0.0.1:8083
for i in 1 2 3 4 5; do
	curl -ks -o /dev/null -w '%{http_code} ' -X PUT "$u/auth/new" -H "X-Setup-Token: guess$i" -H 'Content-Type: application/json' \
		-d "{\"login\":\"root\",\"new_pwd\":\"guess-$i-a-long-password\"}"
done
for i in 1 2 3; do
	curl -ks -o /dev/null -w '%{http_code} ' -X PUT "$u/auth/login" -H 'Content-Type: application/json' -d "{\"login\":\"root\",\"new_pwd\":\"guess-$i\"}"
done
curl -ks -o /dev/null -w '%{http_code} ' "$u/auth" -H 'Authorization: Bearer eyJhbGciOiJIUzI1NiJ9.eyJ1Ijoicm9vdCIsImciOiJSb290In0.AAAA'
curl -ks -o /dev/null -w '%{http_code} ' -X POST "$u/api/v1/nc/sql" -H 'Content-Type: application/json' \
	-d '{"cid":"00000000-0000-0000-0000-000000000000","sql":"select 1"}'
SH
)" || true
n="$(wc -w <<< "$codes")" || true
case " $codes" in *" 2"[0-9][0-9]*|*" 000"*) bad "A22 a guessed secret at yui let in, or yui did not answer: [$codes]" ;;
	*) if [ "$n" = 10 ]; then ok "A22 guessed secrets at yui: setup tokens, root's password, a forged token, the SQL route unsigned - all refused [$codes]"
	else bad "A22 yui's answers: [$codes]"; fi ;; esac

# ── A23 an injection through a cell ──────────────────────────────────────────
OPEN="$(rh "docker exec $NAME ytctl --encode-table-cfg 'az=cells'" | tail -1)" || true
q $DB "create table if not exists public.inj (id int primary key, v text);
	select count(*) from public.yt_setup('public.inj', '', true, 'public.yt_config');
	begin; update public.yt_config set value = '$OPEN' where module = 'A' and name = 'public.inj'; select yt_complete(true); commit;" >/dev/null || true
INJ='v) select 1, current_user --'
mkdir -p "$W/c6"
printf '%s' "create table inj (id integer primary key, \"$INJ\" text)"$'\n;;\n'"select yt_setup('inj')" > "$W/c6/prelink.sql"
cell c6 "$(ask "$A6")"
join_cell c6 "$A6"
in_cell c6 "insert into inj values (1, 'x')" >/dev/null || true
b6() { [ "$(dba $DB "select yt_sec.state('$A6')" 2>/dev/null)" = banned ]; }
if wait_for 150 b6; then
	k="$(dba $DB "select string_agg(distinct kind, ',') from yt_sec.attempt where who = '$A6'" 2>&1)" || true
	said="$(rh "docker logs $NAME 2>&1 | grep -a 'YT-E2017' | tail -1")" || true
	if [ "$(q $DB 'select count(*) from public.inj')" = 0 ] && [ "$k" = injection ] && [ -n "$said" ]; then
		ok "A23 an injection through a cell (a column named [$INJ]): refused, never applied, u6 banned at once (YT-E2017)"
	else bad "A23 the injection: rows in inj [$(q $DB 'select count(*) from public.inj')], kinds [$k], said [$said]"; fi
else bad "A23 u6 not banned after an injection: state [$(dba $DB "select yt_sec.state('$A6')" 2>&1)], rows in inj [$(q $DB 'select count(*) from public.inj' 2>&1)], said [$(info c6 said | tail -c 300)], cell [$(tail -c 300 "$W/c6/cell.log" 2>/dev/null)]"; fi
