#!/usr/bin/env bash
# [ytglobal] MySQL 8 over TLS on yt-lite-mysql's side: a MySQL 8.4 on the docker host whose
# user is made with REQUIRE SSL, yt-lite-mysql deploying a schema there (`--migrate <dir> --once`) with each
# ssl-mode its URL may name.
#
# Settings (tests/.env): YX_HOST, the docker host; YTG_MYSQL_IMAGE (mysql:8.4); YTG_MYSQL_PORT (13306);
# YTG_MYSQL_HOST, the docker host's address as this host reaches it (YX_HOST's); YT_LITE_MYSQL (the
# workspace's target/release/yt-lite-mysql: cargo build --release -p yt-core --features mysql --bin yt-lite-mysql).
#
# ## What is asserted
#
# T1 ssl-mode=required: the schema deployed with its capture triggers - the user may not connect without TLS,
#    so the session was TLS
# T2 ssl-mode=disabled: refused by the server (the user requires SSL)
# T3 ssl-mode=verify_ca with the server's CA (its ca.pem): deployed again, the triggers kept
# T4 ssl-mode=verify_ca with another CA: refused before a statement is sent
# T5 the user's sessions are TLS: their status Ssl_cipher
# T6 MySQL 8's binary log (on by default): a user without SUPER makes the capture triggers only with
#    log_bin_trust_function_creators on - off, the deploy is refused (1419), and refused again on a second run:
#    a failed deploy is not recorded as done
source "$(dirname "${BASH_SOURCE[0]}")/../topology/env.sh"
echo "== ytglobal: yt-lite-mysql to MySQL 8 over TLS =="

IMG="${YTG_MYSQL_IMAGE:-mysql:8.4}"
NAME=ytg-mysql
PORT="${YTG_MYSQL_PORT:-13306}"
HOST="${YTG_MYSQL_HOST:-${YX_HOST#*@}}"
[ "$HOST" = local ] && HOST=127.0.0.1
BIN="${YT_LITE_MYSQL:-$LITE_ROOT/target/release/yt-lite-mysql}"
[ -x "$BIN" ] || { bad "no yt-lite-mysql at $BIN (cargo build --release -p yt-core --features mysql --bin yt-lite-mysql)"; summary; }
W="$(mktemp -d "${TMPDIR:-/tmp}/ytg-mysql.XXXXXX")"
ROOTPW="r$(openssl rand -hex 12)"; PW="u$(openssl rand -hex 12)"
finish() { rh "docker stop $NAME >/dev/null 2>&1" || true; [ "$fail" -eq 0 ] || echo "  (the run's files in $W)"; }
trap finish EXIT

rh "docker run -d --rm --name $NAME -e MYSQL_ROOT_PASSWORD=$ROOTPW -p $PORT:3306 $IMG --log-bin-trust-function-creators=1 >/dev/null" \
	|| { bad "T0 MySQL did not start"; summary; }
my() { rh "docker exec -i $NAME mysql -uroot -p$ROOTPW -N -B" <<< "$1" 2>/dev/null; }
up=0; for _ in $(seq 1 60); do my "select 1" >/dev/null && { up=1; break; }; sleep 2; done
[ "$up" = 1 ] || { bad "T0 MySQL is not ready in 120 s"; summary; }
my "create database ytg; create database ytg2; create user 'ytg'@'%' identified by '$PW' require ssl;
	grant all on ytg.* to 'ytg'@'%'; grant all on ytg2.* to 'ytg'@'%';" \
	|| { bad "T0 the user"; summary; }
rh "docker exec $NAME cat /var/lib/mysql/ca.pem" > "$W/ca.pem" && grep -q 'BEGIN CERTIFICATE' "$W/ca.pem" \
	|| { bad "T0 the server's CA"; summary; }
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout "$W/other.key" -out "$W/other.pem" \
	-subj /CN=another-ca -days 1 2>/dev/null

mkdir -p "$W/schema"
cat > "$W/schema/S1__accounts.yaml" <<'EOF'
database:
  - schemaName: s_app
    tables:
      - table:
          tableName: accounts
          columns:
            - column:
                name: id
                type: bigserial
                constraint:
                  primaryKey: true
            - column:
                name: name
                type: varchar(80)
EOF
DBN=ytg
url() { echo "mysql://ytg:$PW@$HOST:$PORT/$DBN?ssl-mode=$1${2:+&ssl-ca=$2}"; }
deploy() { timeout 120 "$BIN" "$(url "$@")" --migrate "$W/schema" --once > "$W/out.$1" 2>&1; }
triggers() { my "select count(*) from information_schema.triggers where trigger_schema = '$1'"; }

if deploy required && [ "$(triggers ytg)" -ge 1 ]; then ok "T1 ssl-mode=required: the schema and $(triggers ytg) capture trigger(s) deployed for a user that requires SSL"
else bad "T1 ssl-mode=required: triggers [$(triggers ytg)] $(tail -2 "$W/out.required")"; fi

if deploy disabled; then bad "T2 ssl-mode=disabled: let in"
elif grep -qiE 'access denied|ssl|secure transport' "$W/out.disabled"; then ok "T2 ssl-mode=disabled: refused by the server"
else bad "T2 ssl-mode=disabled: failed otherwise: $(tail -2 "$W/out.disabled")"; fi

if deploy verify_ca "$W/ca.pem" && [ "$(triggers ytg)" -ge 1 ]; then ok "T3 ssl-mode=verify_ca with the server's CA: deployed again, the triggers kept"
else bad "T3 verify_ca: $(tail -2 "$W/out.verify_ca")"; fi

mv "$W/out.verify_ca" "$W/out.verify_ca.own"
if deploy verify_ca "$W/other.pem"; then bad "T4 verify_ca with another CA: let in"
elif grep -qiE 'certificate|tls|ssl|unknown ?issuer|invalid peer' "$W/out.verify_ca"; then ok "T4 verify_ca with another CA: refused"
else bad "T4 verify_ca with another CA: failed otherwise: $(tail -2 "$W/out.verify_ca")"; fi

o="$(my "select count(*) from information_schema.tables where table_schema = 'ytg' and table_name like '%accounts%'")"
c="$(rh "docker exec -i $NAME mysql -uytg -p$PW --ssl-mode=REQUIRED -N -B ytg" <<< "show session status like 'Ssl_cipher'" 2>/dev/null | cut -f2)"
if [ "${o:-0}" -ge 1 ] && [ -n "$c" ]; then ok "T5 the table is there ($o), the user's sessions are TLS: $c"
else bad "T5 table [$o], cipher [$c]"; fi

my "set global log_bin_trust_function_creators = 0"
DBN=ytg2
if deploy required; then bad "T6 binary log, no SUPER, log_bin_trust_function_creators off: deployed ($(triggers ytg2) triggers)"
elif grep -q '1419' "$W/out.required" && ! deploy required && grep -q '1419' "$W/out.required"; then
	ok "T6 binary log, no SUPER, log_bin_trust_function_creators off: refused (1419), and again on a second run"
else bad "T6 the second run: $(tail -2 "$W/out.required")"; fi
my "set global log_bin_trust_function_creators = 1"
summary
