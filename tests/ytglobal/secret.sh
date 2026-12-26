# SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
# [ytglobal] A user's own secrets beside MySQL and PostgreSQL (45_secret.sh): sourced by 10_mt.sh at the end of its
# run, on its yt-mt, its tenant and its developer. The services' `--secret` is a run of its own beside the node; the
# SQLite cell c1 of the same user reads and sets the same secrets by SQL.
#
# ## What is asserted
#
# K1  yt-lite-mysql on an empty MySQL joins through the door as a cell of c1's user, with a session for its own key
# K2  --secret put (from the standard input), get (to the standard output, byte for byte) and list beside the running
#     node; the same value on the user's SQLite cell, and the other way round
# K3  yt-lite's --secret beside a PostgreSQL database, with that node's identity: the same secrets
# K4  removed there, gone on every device; none of that name and a wrong ask: said with their codes, exit 1
# K5  the node beside it goes on: one device, let in once
MBIN="${YT_LITE_MYSQL:-$LITE_ROOT/target/release/yt-lite-mysql}"
PBIN="${YT_LITE:-$LITE_ROOT/target/release/yt-lite}"
MPORT="${YTG_MYSQL_PORT:-13306}"
for b in "$MBIN" "$PBIN"; do
	[ -x "$b" ] || { bad "K1 no $b (cargo build --release -p yt-core --features 'service mysql')"; summary; }
done
MPW="r$(openssl rand -hex 12)"; MU="$(python3 -c 'import uuid; print(uuid.uuid4())')"; MK="$W/mysql-key"; MS="$W/mysql-session"
rh "docker stop ytg-mysql >/dev/null 2>&1" || true
rh "docker run -d --rm --name ytg-mysql -e MYSQL_ROOT_PASSWORD=$MPW -e MYSQL_DATABASE=app -p $MPORT:3306 ${YTG_MYSQL_IMAGE:-mysql:8.4} \
	--log-bin-trust-function-creators=1 >/dev/null" || bad "K1 MySQL did not start"
my_up() { rh "docker exec -i ytg-mysql mysql -h 127.0.0.1 -uroot -p$MPW -N -B app" <<< "select 1" >/dev/null 2>&1; }
wait_for 120 my_up || bad "K1 MySQL is not ready in 120 s"
MNODE=("$MBIN" "mysql://root:$MPW@$DOOR_HOST:$MPORT/app" --uuid "$MU" --upper "http://$DOOR_HOST:$PORT" --root "$ROOT"
	--cluster-db "$DB" --key-dir "$MK") # the node's own command
# its first start makes the device's key; then its session for that key, and the node with it
timeout 20 "${MNODE[@]}" > "$W/mysql-key.log" 2>&1 || true
dev session "$W/dev.json" "{\"user\": \"$UU1\", \"jkt\": \"$(cat "$MK/cell.jkt" 2>/dev/null)\", \"seconds\": 1800}" > "$MS" || true
MNODE+=(--token "@$MS" --access-token "@$MS")
my_lite() { "${MNODE[@]}" "$@"; }
"${MNODE[@]}" > "$W/mysql-node.log" 2>&1 & # the binary itself: ended with the run
MPID=$!; PIDS+=("$MPID")
my_in() { [ "$(q $DB "select state from yt_sec.device where uuid::text = '$MU'" 2>/dev/null)" = approved ]; }
if wait_for 180 my_in; then ok "K1 yt-lite-mysql joined through the door as a cell of the SQLite cell's user"
else bad "K1 yt-lite-mysql: $(tail -3 "$W/mysql-node.log")"; fi

SEC="line 1 $(openssl rand -hex 8)
line 2"
# the join's own turn first: the user's keys come with a sign-in after it
got_in() { my_lite --secret list >/dev/null 2>&1; }
wait_for 60 got_in || true
put="$(printf '%s' "$SEC" | my_lite --secret put:token 2>&1)" && put="done[$put]" || true
got="$(my_lite --secret get:token 2>&1 || true)"
there="$(in_cell c1 "select yt_secret('token')" || true)"
in_cell c1 "select yt_secret_put('of-sqlite', 'from the cell')" >/dev/null || true
back="$(my_lite --secret get:of-sqlite 2>&1 || true)"
names="$(my_lite --secret list 2>&1 | tr '\n' ' ' || true)"
if [ "$put" = "done[]" ] && [ "$got" = "$SEC" ] && [ "$there" = "$SEC" ] && [ "$back" = "from the cell" ] && [ "$names" = "of-sqlite token " ]; then
	ok "K2 beside MySQL: a secret set from the standard input, read byte for byte, the same on the user's SQLite cell; that cell's read here; both listed"
else bad "K2 beside MySQL: put [$put] get [$got] in SQLite [$there] SQLite's here [$back] list [$names]"; fi

# yt-lite with the same identity, in the container: a database of its instance stands for the user's own PostgreSQL
q postgres "create database leaf" >/dev/null || true
q leaf "create extension yt_cluster" >/dev/null || true
tar -C "$MK" -cf - . | rh "docker exec -i $NAME bash -c 'mkdir -p /tmp/leaf/key && tar -C /tmp/leaf/key -xf - && chown -R postgres /tmp/leaf && chmod 700 /tmp/leaf/key'"
printf 'upper=http://127.0.0.1:7443\nupper_root=%s\ncluster_db=%s\nkey_dir=/tmp/leaf/key\naccess_token=%s\n' "$ROOT" "$DB" "$(cat "$MS")" \
	| rh "docker exec -i -u postgres $NAME bash -c 'umask 077; cat > /tmp/leaf/conf'"
rh "docker exec -i $NAME bash -c 'cat > /tmp/leaf/yt-lite && chmod 755 /tmp/leaf/yt-lite'" < "$PBIN"
pg() { # pg <ask>: yt-lite's answer, its errors with it
	rh "docker exec -i -u postgres $NAME /tmp/leaf/yt-lite 'postgresql://postgres@localhost/leaf?host=/var/run/postgresql' \
		--uuid $MU --file /tmp/leaf/conf -q --secret $1 2>&1" || true
}
p_got="$(pg get:token < /dev/null)"; p_put="$(printf 'of pg' | pg put:of-pg)"; p_there="$(in_cell c1 "select yt_secret('of-pg')" || true)"
if [ "$p_got" = "$SEC" ] && [ -z "$p_put" ] && [ "$p_there" = "of pg" ]; then ok "K3 beside PostgreSQL: the same secrets read and set by yt-lite --secret"
else bad "K3 beside PostgreSQL: get [$p_got] put [$p_put] in SQLite [$p_there]"; fi

for n in token of-sqlite of-pg; do my_lite --secret "remove:$n" >/dev/null 2>&1 || true; done
none="$(in_cell c1 "select yt_secrets() || coalesce(yt_secret('token'), 'none')" || true)"
e_none="$(my_lite --secret get:token 2>&1 && echo " 0" || echo " 1")"; e_ask="$(my_lite --secret gt:token 2>&1 && echo " 0" || echo " 1")"
if [ "$none" = "[]none" ] && [[ "$e_none" == *YT-E093*1 ]] && [[ "$e_ask" == *YT-E092*1 ]]; then
	ok "K4 removed there, gone on every device; none of that name and a wrong ask said, exit 1"
else bad "K4 after the removal in SQLite [$none] none of the name [$e_none] a wrong ask [$e_ask]"; fi

devs="$(q $DB "select count(*) || ' ' || count(*) filter (where state = 'approved') from yt_sec.device where uuid::text = '$MU'" || true)"
if kill -0 "$MPID" 2>/dev/null && [ "$devs" = "1 1" ]; then ok "K5 the node beside it goes on: one device, let in once"
else bad "K5 the node: its devices [$devs] $(tail -3 "$W/mysql-node.log")"; fi
rh "docker stop ytg-mysql >/dev/null 2>&1" || true
