#!/usr/bin/env bash
# [s3] The edges of the blobs' way into an S3 store (yt-pgxt s3.md): restores, keys, rollbacks,
# old rows and refusals. The modes themselves: 39_s3_blob.sh.
#
# ## What is asserted
#
# S15 a table dropped and made again gets its trigger back; a directory with a trailing /
# S16 a restore: a moved row written back, its NULL or its zero byte, leaves the object alone
# S17 a rollback, then the same key again on this node, still open past the wait: the object stays
# S18 a directory open to others where the files go is refused; a partitioned table is too
# S19 a key's text does not depend on the session: DateStyle, TimeZone
# S20 a moved NOT NULL column turned to `copy`: its marker does not replace the object
# S21 a rollback, and a member holds a row of that key: the object stays
# S22 a rollback, and another node's write under way: its object stays
# S23 a mode off and on again: the rows written between go; a row a trigger missed is found later
# S24 an old row's key has another's object: it is not replaced until that write's time is out and
#     every member's row holds this value; of the same content the row just clears
# S25 an old row's upload holds no row lock
# S26 a key column that cannot name an object: a type of a user's, generated, an empty key
# S27 an UPDATE to a key already there sends nothing
# S28 two INSERTs of one new key, the second behind the first's outcome, on a key not first in the
#     table
# S29 a `copy` row that would fail again ends as failed
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"
source "$(dirname "${BASH_SOURCE[0]}")/skv_lib.sh"
echo "== s3: restores, keys, rollbacks, old rows, refusals =="
source "$(dirname "${BASH_SOURCE[0]}")/s3_lib.sh"

echo "-- the keys, the store set, two tables with a blob gone to it (S1, S2: 39_s3_blob.sh)"
if skv_setup; then ok "S15s1 the secret store on: all hold v1"; else bad "S15s1 v1 not held on:$(not_holding 1)"; fi
o="$(printf '%s' "$AK:$SK" | yx "$L" --skv put s3_keys)"
case "$o" in *rror*) bad "S15s2 the secret: $o";; *) ok "S15s2 the keys are a secret";; esac
printf '%s' "wrongkey:wrongsecret" | yx "$L" --skv put s3_bad >/dev/null
sleep 3
e="$(cfg_put_s3 "endpoint=http://$S3:9000; bucket=$BUCKET; secret=s3_keys; tickets=on")"
[ -z "$e" ] && ok "S15s3 the store set" || bad "S15s3: $e"
table_new s3_m "id int primary key, note text, photo bytea" "$(blob_cfg 'blob=photo:move; timeout_sec=8')"
left="$(trigger_on s3_m yt_s3_blob)" && ok "S15s4 s3_m: the trigger on every node" || bad "S15s4 s3_m: the trigger not on:$left"
table_new s3_n "id int primary key, photo bytea not null" "$(blob_cfg 'blob=move')"
left="$(trigger_on s3_n yt_s3_blob)" && ok "S15s5 s3_n, its column NOT NULL: the trigger" || bad "S15s5 s3_n: not on:$left"
ORIG="$(sha_of "$BYTES")"
K1="$(key_of s3_m photo 1)"
e="$(cw "$O" "insert into s3_m values (1, 'one', $BYTES)")"
check "S15s6 a row of s3_m, its blob in the store" ":$ORIG" "$e:$(obj_sha "$K1")"
e="$(cw "$O" "insert into s3_n values (1, $BYTES)")"
check "S15s7 a row of s3_n, its blob in the store" ":$ORIG" "$e:$(obj_sha "$(key_of s3_n photo 1)")"

echo "-- S15 a table made again, and a directory with a trailing /"
e="$(cfg_put_s3 "endpoint=http://$S3:9000; bucket=$BUCKET; secret=s3_keys; tickets=on; tmp_dir=/tmp/")"
[ -z "$e" ] && ok "S15 the store set again, tmp_dir=/tmp/" || bad "S15: $e"
table_new s3_again "id int primary key, photo bytea" "$(blob_cfg 'blob=photo:quick')"
left="$(trigger_on s3_again yt_s3_blob)" && ok "S15a the trigger" || bad "S15a not on:$left"
e="$(cw "$O" "insert into s3_again values (1, $BYTES)")"
check "S15b a write through that directory" "" "$e"
obj_wait "$(key_of s3_again photo 1)" 200 60 && ok "S15c it goes" || bad "S15c not sent: $(info "$O" E s3)"
for n in "${NODES[@]}"; do q "$n" "drop table s3_again; create table s3_again (id int primary key, photo bytea)" >/dev/null; done
register_table "$PUB.s3_again" "$(blob_cfg 'blob=photo:quick')"
left="$(trigger_on s3_again yt_s3_blob)" && ok "S15d dropped and made again: its trigger is back" || bad "S15d not on:$left"
e="$(cw "$O" "insert into s3_again values (2, $BYTES)")"
check "S15e and a write moves" "t" "$(q "$O" "select photo is null from s3_again where id = 2")"

echo "-- S16 a restore"
e="$(cw "$O" "delete from s3_m where id = 1")"
check "S16 a moved row deleted" "" "$e"
e="$(cw "$O" "insert into s3_m values (1, 'restored', null)")"
check "S16a written back, its column NULL" "" "$e"
sleep 2
check "S16b the object is as it was" "$ORIG" "$(obj_sha "$K1")"
Kn="$(key_of s3_n photo 1)"
e="$(cw "$O" "delete from s3_n where id = 1")"
e="$(cw "$O" "insert into s3_n values (1, '\\x00'::bytea)")"
check "S16c NOT NULL: written back, its zero byte" "" "$e"
sleep 2
check "S16d the object is as it was" "$ORIG" "$(obj_sha "$Kn")"
e="$(cw "$O" "insert into s3_m values (30, 'new', null)")"
check "S16e a NULL with no object: still a zero-size one" "200:0" "$(obj_code "$(key_of s3_m photo 30)"):$(obj_size "$(key_of s3_m photo 30)")"

echo "-- S17 a rollback, then the same key again"
K17="$(key_of s3_m photo 17)"
e="$(err_of "$(qx "$O" "begin; insert into s3_m values (17, 'one', $OTHER); rollback;")")"
check "S17 a write rolled back" "" "$e"
e="$(err_of "$(qx "$O" "begin; insert into s3_m values (17, 'two', $BYTES); select pg_sleep(14); commit;")")"
check "S17a the same key again, slowly, commits" "" "$e"
check "S17b the object is the one committed" "200:$ORIG" "$(obj_code "$K17"):$(obj_sha "$K17")"

echo "-- S18 what is refused"
for n in "${NODES[@]}"; do rh "docker exec $n sh -c 'rm -rf /tmp/s3shared; mkdir -p /tmp/s3shared/yt-s3; chmod 777 /tmp/s3shared/yt-s3; chown -R postgres /tmp/s3shared'" 2>/dev/null; done
e="$(cfg_put_s3 "endpoint=http://$S3:9000; bucket=$BUCKET; secret=s3_keys; tmp_dir=/tmp/s3shared")"
said=""
for ((i = 0; i < 30; i += 2)); do said="$(info "$O" E s3)"; case "$said" in *"own directory"*) break;; esac; sleep 2; done
case "$said" in *"own directory"*) ok "S18 a directory open to others: refused, and said";; *) bad "S18 [$said]";; esac
e="$(err_of "$(qx "$O" "select yt_s3_probe('/tmp/s3shared')")")"
case "$e" in *"own directory"*) ok "S18a the backend refuses it too";; *) bad "S18a [$e]";; esac
e="$(cfg_put_s3 "endpoint=http://$S3:9000; bucket=$BUCKET; secret=s3_keys")"
for n in "${NODES[@]}"; do q "$n" "drop table if exists s3_part; create table s3_part (id int, photo bytea, primary key (id)) partition by range (id); create table s3_part_1 partition of s3_part for values from (0) to (100)" >/dev/null; done
register_table "$PUB.s3_part" "$(blob_cfg 'blob=photo:move')"
said=""
for ((i = 0; i < 30; i += 2)); do said="$(info "$O" E s3)"; case "$said" in *"partitioned"*) break;; esac; sleep 2; done
case "$said" in *"partitioned"*) ok "S18b a partitioned table: refused, and said";; *) bad "S18b [$said]";; esac
check "S18c no trigger on it" "0" "$(q "$O" "select count(*) from pg_trigger where tgrelid = '$PUB.s3_part'::regclass and tgname = 'yt_s3_blob'")"
register_table "$PUB.s3_part" ""

echo "-- S19 a key's text"
table_new s3_date "d date primary key, photo bytea" "$(blob_cfg 'blob=photo:move')"
left="$(trigger_on s3_date yt_s3_blob)" && ok "S19 the trigger" || bad "S19 not on:$left"
e="$(err_of "$(qx "$O" "begin; set local datestyle = 'SQL, DMY'; insert into s3_date values ('2026-11-05', $BYTES); commit;")")"
check "S19a a date key, written under another DateStyle" "" "$e"
check "S19b its key is the ISO text" "$ORIG" "$(obj_sha "$(key_of s3_date photo 2026-11-05)")"
table_new s3_ts "t timestamptz primary key, photo bytea" "$(blob_cfg 'blob=photo:move')"
left="$(trigger_on s3_ts yt_s3_blob)" && ok "S19c the trigger" || bad "S19c not on:$left"
e="$(err_of "$(qx "$O" "begin; set local timezone = 'Asia/Tokyo'; insert into s3_ts values ('2026-11-05 21:00:00+09', $BYTES); commit;")")"
check "S19d a time key, written under another TimeZone" "" "$e"
check "S19e its key is the UTC text" "$ORIG" "$(obj_sha "$(key_of s3_ts photo '2026-11-05%252012%253A00%253A00%252B00')")"

echo "-- S20 a moved NOT NULL column turned to copy"
register_table "$PUB.s3_n" "$(blob_cfg 'blob=copy')"
Kn="$(key_of s3_n photo 1)"
reach "select state from yt_s3_blob where tbl = '$PUB.s3_n' and pk = '{\"id\": \"1\"}'" done 120 && ok "S20 its record says done" || bad "S20 [$(q "$O" "select state, error from yt_s3_blob where tbl = '$PUB.s3_n'")] $(info "$L" E s3)"
check "S20a and the object is the blob, not the marker" "$ORIG" "$(obj_sha "$Kn")"
e="$(cw "$O" "insert into s3_n values (40, '\\x00'::bytea)")"
K40="$(key_of s3_n photo 40)"
obj_wait "$K40" 200 60 && ok "S20b one zero byte with no object: sent as a value" || bad "S20b not sent: $(info "$O" E s3)"
check "S20c its size" "1" "$(obj_size "$K40")"
register_table "$PUB.s3_n" "$(blob_cfg 'blob=move')"

echo "-- S21 a rollback, and a member holds the row"
K21="$(key_of s3_m photo 21)"
for n in "${NODES[@]}"; do [ "$n" = "$O" ] || q "$n" "begin; set local yt.node = 'local'; insert into s3_m values (21, 'elsewhere', null); commit" >/dev/null; done
# the members refuse it, or take it: a rollback either way
qx "$O" "begin; insert into s3_m values (21, 'mine', $BYTES); rollback;" >/dev/null 2>&1
sleep 14
check "S21a the object stays: a member's row may need it" "200:$ORIG" "$(obj_code "$K21"):$(obj_sha "$K21")"
for n in "${NODES[@]}"; do [ "$n" = "$O" ] || q "$n" "begin; set local yt.node = 'local'; delete from s3_m where id = 21; commit" >/dev/null; done

echo "-- S22 a rollback, and another node's write under way"
K22="$(key_of s3_m photo 22)"
e="$(err_of "$(qx "$O" "begin; insert into s3_m values (22, 'one', $OTHER); rollback;")")"
check "S22 a write rolled back" "" "$e"
e="$(err_of "$(qx "$F" "begin; insert into s3_m values (22, 'two', $BYTES); select pg_sleep(14); commit;")")"
check "S22a another node's commits, slowly" "" "$e"
check "S22b its object is there" "200:$ORIG" "$(obj_code "$K22"):$(obj_sha "$K22")"

echo "-- S23 a mode off and on"
table_new s3_onoff "id int primary key, photo bytea" "$(blob_cfg 'blob=photo:move')"
left="$(trigger_on s3_onoff yt_s3_blob)" && ok "S23 the trigger" || bad "S23 not on:$left"
register_table "$PUB.s3_onoff" ""
reach "select count(*) from pg_trigger where tgrelid = '$PUB.s3_onoff'::regclass and tgname = 'yt_s3_blob'" 0 60 || bad "S23a its trigger stays"
e="$(cw "$O" "insert into s3_onoff values (1, $BYTES)")"
check "S23b a write with the mode off" "" "$e"
register_table "$PUB.s3_onoff" "$(blob_cfg 'blob=photo:move')"
reach "select count(*) from s3_onoff where photo is not null" 0 120 && ok "S23c on again: the row goes" || bad "S23c [$(q "$O" "select count(*) from s3_onoff where photo is not null")]"
check "S23d byte for byte" "$ORIG" "$(obj_sha "$(key_of s3_onoff photo 1)")"
e="$(err_of "$(qx "$O" "begin; set local yt.s3_skip = 'on'; insert into s3_onoff values (2, $BYTES); commit;")")"
check "S23e a row the trigger missed" "" "$e"
reach "select count(*) from s3_onoff where photo is not null" 0 180 && ok "S23f a later look finds it" || bad "S23f it stays: $(info "$L" E s3)"
check "S23g byte for byte" "$ORIG" "$(obj_sha "$(key_of s3_onoff photo 2)")"

echo "-- S24 an old row, and an object there"
table_new s3_stale "id int primary key, photo bytea" "$(blob_cfg 'blob=photo:move')"
left="$(trigger_on s3_stale yt_s3_blob)" && ok "S24 the trigger" || bad "S24 not on:$left"
e="$(cw "$O" "insert into s3_stale values (1, $OTHER), (2, $BYTES), (3, $OTHER)")"
check "S24a objects there" "" "$e"
register_table "$PUB.s3_stale" ""
reach "select count(*) from pg_trigger where tgrelid = '$PUB.s3_stale'::regclass and tgname = 'yt_s3_blob'" 0 60 || bad "S24b its trigger stays"
e="$(cw "$O" "update s3_stale set photo = $BYTES")"
check "S24c the rows hold a blob again" "" "$e"
# one member's row 3 holds another value, as one with a newer write would
L="$(leader_now)"; M=""; for n in "${NODES[@]}"; do [ "$n" = "$L" ] || { M="$n"; break; }; done
q "$M" "begin; set local yt.node = 'local'; update s3_stale set photo = $OTHER where id = 3; commit" >/dev/null
register_table "$PUB.s3_stale" "$(blob_cfg 'blob=photo:move')"
reach "select photo is null from s3_stale where id = 2" t 90 && ok "S24d of the same content: the row clears" || bad "S24d [$(q "$O" "select photo is null from s3_stale where id = 2")]"
check "S24e of other content: the row keeps its blob" "f" "$(q "$O" "select photo is null from s3_stale where id = 1")"
check "S24f and the object is not replaced" "$(sha_of "$OTHER")" "$(obj_sha "$(key_of s3_stale photo 1)")"
reach "select photo is null from s3_stale where id = 1" t 240 && ok "S24g that write's time out: the object is replaced" || bad "S24g [$(q "$O" "select photo is null from s3_stale where id = 1")]"
check "S24h byte for byte" "$ORIG" "$(obj_sha "$(key_of s3_stale photo 1)")"
check "S24i a member's row differs: that object is not replaced" "$(sha_of "$OTHER")" "$(obj_sha "$(key_of s3_stale photo 3)")"
q "$M" "begin; set local yt.node = 'local'; update s3_stale set photo = $BYTES where id = 3; commit" >/dev/null
reach "select photo is null from s3_stale where id = 3" t 120 && ok "S24j it holds this value again: it goes" || bad "S24j [$(q "$L" "select photo is null from s3_stale where id = 3")] $(info "$L" E s3)"
check "S24k byte for byte" "$ORIG" "$(obj_sha "$(key_of s3_stale photo 3)")"

echo "-- S25 an old row's upload holds no lock"
table_new s3_lock "id int primary key, note text, photo bytea" ""
e="$(cw "$O" "insert into s3_lock values (1, 'a', $BYTES)")"
check "S25 a row" "" "$e"
reach "select count(*) from s3_lock where id = 1" 1 60 || bad "S25a not on every node"
rh "docker pause $S3 >/dev/null" 2>/dev/null
register_table "$PUB.s3_lock" "$(blob_cfg 'blob=photo:move')"
sleep 15
L="$(leader_now)"
e="$(err_of "$(qx "$L" "begin; set local lock_timeout = '3s'; select 1 from s3_lock where id = 1 for update; rollback;")")"
check "S25b with the store silent, the leader's row can be locked" "" "$e"
rh "docker unpause $S3 >/dev/null" 2>/dev/null
reach "select photo is null from s3_lock where id = 1" t 400 && ok "S25c and it goes when the store is back" || bad "S25c [$(q "$L" "select photo is null from s3_lock where id = 1")] $(info "$L" E s3)"

echo "-- S26 a key column that cannot name an object"
for n in "${NODES[@]}"; do q "$n" "drop table if exists s3_enum; drop type if exists s3_e; create type s3_e as enum ('a', 'b'); create table s3_enum (e s3_e primary key, photo bytea); drop table if exists s3_gen; create table s3_gen (a int, g int generated always as (a + 1) stored primary key, photo bytea)" >/dev/null; done
register_table "$PUB.s3_enum" "$(blob_cfg 'blob=photo:move')"
said=""
for ((i = 0; i < 30; i += 2)); do said="$(info "$O" E s3)"; case "$said" in *"pg_catalog"*) break;; esac; sleep 2; done
case "$said" in *"pg_catalog"*) ok "S26 a type of a user's: refused, and said";; *) bad "S26 [$said]";; esac
check "S26a no trigger on it" "0" "$(q "$O" "select count(*) from pg_trigger where tgrelid = '$PUB.s3_enum'::regclass and tgname = 'yt_s3_blob'")"
register_table "$PUB.s3_enum" ""
register_table "$PUB.s3_gen" "$(blob_cfg 'blob=photo:move')"
said=""
for ((i = 0; i < 30; i += 2)); do said="$(info "$O" E s3)"; case "$said" in *"generated"*) break;; esac; sleep 2; done
case "$said" in *"generated"*) ok "S26b a generated one: refused, and said";; *) bad "S26b [$said]";; esac
register_table "$PUB.s3_gen" ""
e="$(err_of "$(qx "$O" "begin; create trigger yt_s3_blob before insert on s3_gen for each row execute function yt_s3_blob('/tmp', 'photo', 'move'); insert into s3_gen (a, photo) values (1, $BYTES); rollback;")")"
case "$e" in *"no value yet"*) ok "S26c the trigger itself: no object under an empty key";; *) bad "S26c [$e]";; esac
check "S26d and no such object" "404" "$(obj_code "$(key_of s3_gen photo '')")"

echo "-- S27 an UPDATE to a key already there"
e="$(cw "$O" "insert into s3_m values (31, 'from', $BYTES), (32, 'to', $BYTES)")"
check "S27 two rows" "" "$e"
e="$(cw "$O" "update s3_m set id = 32, photo = $OTHER where id = 31")"
case "$e" in *"duplicate key"*) ok "S27a refused by the unique check";; *) bad "S27a [$e]";; esac
check "S27b and the object of the row there is as it was" "$ORIG" "$(obj_sha "$(key_of s3_m photo 32)")"

echo "-- S28 two INSERTs of one new key"
table_new s3_two "a int, b int, photo bytea, primary key (b, a)" "$(blob_cfg 'blob=photo:move')"
left="$(trigger_on s3_two yt_s3_blob)" && ok "S28 the trigger" || bad "S28 not on:$left"
K28="$(key_of s3_two photo 1/2)"
qx "$O" "begin; insert into s3_two values (1, 2, $OTHER); select pg_sleep(4); rollback;" >/dev/null 2>&1 &
first=$!
sleep 1.5
e="$(cw "$O" "insert into s3_two values (1, 2, $BYTES)")"
wait "$first" || true
check "S28a the second waits for the first's outcome, and commits" "" "$e"
sleep 14
check "S28b its object is the one that stays" "200:$ORIG" "$(obj_code "$K28"):$(obj_sha "$K28")"

echo "-- S29 a copy row that would fail again"
table_new s3_cpk "id int primary key, photo bytea" "$(blob_cfg 'blob=photo:copy')"
left="$(trigger_on s3_cpk yt_s3_copy_photo)" && ok "S29 the trigger" || bad "S29 not on:$left"
s3_down
e="$(cw "$O" "insert into s3_cpk values (1, $BYTES)")"
check "S29a a write with the store down" "" "$e"
reach "select count(*) from yt_s3_blob where tbl = '$PUB.s3_cpk'" 1 60 || bad "S29b the record is not on every node"
for n in "${NODES[@]}"; do q "$n" "alter table s3_cpk drop constraint s3_cpk_pkey" >/dev/null; done
s3_up || bad "S29c the store did not come back"
reach "select state from yt_s3_blob where tbl = '$PUB.s3_cpk'" failed 120 && ok "S29d it ends as failed, said on its row" || bad "S29d [$(q "$O" "select state, error from yt_s3_blob where tbl = '$PUB.s3_cpk'")]"
register_table "$PUB.s3_cpk" ""

summary
