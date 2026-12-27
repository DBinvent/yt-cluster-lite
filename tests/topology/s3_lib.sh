# [s3] what the two parts of the S3 test share (39_s3_blob.sh, 39b_s3_edges.sh; sourced after env.sh and
# skv_lib.sh): the helpers, then the store itself, RustFS, beside the nodes with its bucket made.
# SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)

# where it stopped, when a helper stops the script
set -E
trap 'echo "  stopped at line $LINENO: $BASH_COMMAND" | cut -c1-200 >&2' ERR

S3=yx-s3
S3_IMAGE="${S3_IMAGE:-rustfs/rustfs:1.0.2}"
AK=s3testaccess
SK=s3testsecret123
BUCKET=blobs
PUB=public
TABLES="s3_m s3_n s3_q s3_c s3_old s3_oldc s3_big s3_bigc s3_dir s3_role s3_rolec s3_again s3_part s3_date s3_ts s3_onoff s3_stale s3_lock s3_enum s3_gen s3_two s3_cpk"

VOTERS=()
for _n in "${NODES[@]}"; do is_spare_node "$_n" || VOTERS+=("$_n"); done

qx() { # qx <node> <sql> -> psql's output WITH its errors
	printf '%s\n' "$2" | rh "docker exec -i -u postgres -e PGOPTIONS='-c lock_timeout=30s -c statement_timeout=120s' $1 \
psql -X -tAq -v ON_ERROR_STOP=1 -d $YX_DB 2>&1" 2>&1 || true
}
err_of() { printf '%s\n' "$1" | { grep -m1 -E 'ERROR:|FATAL:|PANIC:|psql: error|server closed the connection|Error response from d' || true; }; }
cw() { err_of "$(qx "$1" "begin; $2; select yt_complete(true); commit;")"; }
leader_now() {
	local n
	for n in "${NODES[@]}"; do case "$(info "$n" O cluster)" in *Leader) echo "$n"; return;; esac; done
}
# the store, from a node: <what curl prints> for <key>
s3curl() { rh "docker exec $O curl -s -m 60 --aws-sigv4 'aws:amz:us-east-1:s3' --user $AK:$SK $*" 2>/dev/null || true; }
obj_code() { s3curl "-o /dev/null -w '%{http_code}' http://$S3:9000/$BUCKET/$1"; }
obj_size() { s3curl "-o /dev/null -w '%{size_download}' http://$S3:9000/$BUCKET/$1"; }
obj_sha()  { rh "docker exec $O sh -c \"curl -s -m 60 --aws-sigv4 'aws:amz:us-east-1:s3' --user $AK:$SK http://$S3:9000/$BUCKET/$1 | sha256sum | cut -d' ' -f1\"" 2>/dev/null || true; }
key_of() { printf '%s/%s/%s/%s/%s' "$YX_DB" "$PUB" "$1" "$2" "$3"; }
obj_wait() { # obj_wait <key> <code> <seconds>: until the store answers so
	local i
	for ((i = 0; i < $3; i += 2)); do [ "$(obj_code "$1")" = "$2" ] && return 0; sleep 2; done
	return 1
}
sha_of() { q "$O" "select encode(sha256($1), 'hex')"; }
s3_up() { rh "docker start $S3 >/dev/null" 2>/dev/null; local i; for ((i = 0; i < 30; i += 1)); do [ "$(s3curl "-o /dev/null -w '%{http_code}' http://$S3:9000/$BUCKET/")" != "000" ] && return 0; sleep 1; done; return 1; }
s3_down() { rh "docker stop -t 1 $S3 >/dev/null" 2>/dev/null; }
blob_cfg() { "$REPO_ROOT"/target/release/ytctl --encode-table-cfg "$1" | tail -1; }
table_new() { # table_new <table> <columns>: on every node, registered with its config
	local n
	for n in "${NODES[@]}"; do q "$n" "drop table if exists $1; create table $1 ($2)" >/dev/null; done
	register_table "$PUB.$1" "$3"
}
trigger_on() { # trigger_on <table> <name>: on every node, or the nodes it is not on
	local i n left
	for ((i = 0; i < 45; i += 3)); do
		left=""
		for n in "${NODES[@]}"; do [ "$(q "$n" "select count(*) from pg_trigger where tgrelid = '$PUB.$1'::regclass and tgname = '$2'")" = 1 ] || left="$left $n"; done
		[ -z "$left" ] && return 0
		sleep 3
	done
	echo "$left"
	return 1
}
differing() { # differing <sql>: the nodes whose answer differs from the first's
	local n first out=""
	first="$(q "${NODES[0]}" "$1")"
	for n in "${NODES[@]}"; do [ "$(q "$n" "$1")" = "$first" ] || out="$out $n"; done
	printf '%s' "$out"
}
reach() { # reach <sql> <want> <seconds>: until every node answers so
	local i
	for ((i = 0; i < $3; i += 2)); do
		[ -z "$(for n in "${NODES[@]}"; do [ "$(q "$n" "$1")" = "$2" ] || echo "$n"; done)" ] && return 0
		sleep 2
	done
	return 1
}
tickets() { # tickets <node> <table> <seconds>: the tickets on its queue, each acknowledged
	rh "docker exec -i $1 python3 -" <<PY 2>&1 || true
import etcd3, json, sys, time, uuid
c = etcd3.client(host='$1', port=$YX_PORT)
key = '/q/s3:$YX_DB.$PUB.$2/c/' + str(uuid.uuid4())
events, cancel = c.watch(key)
got = []
import threading
threading.Timer($3, cancel).start()
for e in events:
    v = e.value.decode()
    if not v.startswith('{'):
        continue
    d = json.loads(v)
    print(d['state'], d.get('result', {}).get('identical'), d.get('column'), json.dumps(d.get('pk')), d.get('destination'))
    c.delete(e.key)
PY
}
cleanup() {
	set +e
	rh "docker rm -f $S3 >/dev/null" 2>/dev/null
	for n in "${NODES[@]}"; do q "$n" "drop role if exists s3_app" >/dev/null 2>&1; done
	cw "$(leader_now)" "delete from $YX_CFG where module='B'" >/dev/null
	local n t
	for n in "${NODES[@]}"; do
		for t in $TABLES; do
			q "$n" "drop table if exists $PUB.$t" >/dev/null 2>&1
			cfg_delete "$n" "$PUB.$t" A >/dev/null 2>&1 || true
		done
		q "$n" "drop table if exists $PUB.yt_s3_blob" >/dev/null 2>&1
		cfg_delete "$n" "$PUB.yt_s3_blob" A >/dev/null 2>&1 || true
		rh "docker exec $n sh -c 'rm -rf /tmp/yt-s3'" 2>/dev/null
	done
	skv_cleanup
}

await_cluster
L="$(leader_now)"
[ -n "$L" ] || { bad "no leader"; summary; }
trap cleanup EXIT
FOLLOWERS=(); for n in "${VOTERS[@]}"; do [ "$n" = "$L" ] || FOLLOWERS+=("$n"); done
O="${FOLLOWERS[0]}"; F="${FOLLOWERS[1]}"
echo "  leader $L, writer $O, other $F"
# the store's rows of module B, given as name=value; ..., and the 2 s they may be read after
cfg_put_s3() {
	local values="" kv k v old="$IFS"
	IFS=';'
	for kv in $1; do
		k="${kv%%=*}"; k="${k// /}"; v="${kv#*=}"
		values="${values:+$values,}('$k','B','$v')"
	done
	IFS="$old"
	# a 40001 "behind on this node - catching up, retry" is the node asking for the retry a driver
	# makes: made here too, for up to 30 s; any other answer is the caller's to check
	local e i
	for ((i = 0; i < 15; i++)); do
		e="$(cw "$L" "delete from $YX_CFG where module='B'; insert into $YX_CFG (name,module,value) values $values")"
		case "$e" in *"catching up, retry"*) sleep 2 ;; *) break ;; esac
	done
	printf '%s' "$e"
	sleep 3
}
# secret_wait <secret> <label>: until every node's module B names that secret (60 s); the seconds it
# took, or each node's rows
secret_wait() {
	local t0=$SECONDS n on=""
	if reach "select string_agg(value, ',') from $YX_CFG where module='B' and name='secret'" "$1" 60; then
		ok "$2 ($((SECONDS - t0)) s)"
	else
		for n in "${NODES[@]}"; do on="$on $n=$(q "$n" "select string_agg(value, ',') from $YX_CFG where module='B' and name='secret'")"; done
		bad "$2:$on"
	fi
}
# what most of the cases write, and what stands in for another's
BYTES="decode(repeat('ab01', 5000), 'hex')"
OTHER="decode(repeat('77aa', 700), 'hex')"

echo "-- the store"
ship_image "$S3_IMAGE" || echo "  WARN  $S3_IMAGE did not reach $YX_HOST"
rh "docker rm -f $S3 >/dev/null 2>&1; docker run -d --name $S3 --network $YX_NET -e RUSTFS_ACCESS_KEY=$AK -e RUSTFS_SECRET_KEY=$SK $S3_IMAGE >/dev/null" 2>/dev/null
up=""
for ((i = 0; i < 60; i += 2)); do
	up="$(s3curl "-o /dev/null -w '%{http_code}' -X PUT http://$S3:9000/$BUCKET")"
	case "$up" in 200|409) break;; esac
	sleep 2
done
case "$up" in 200|409) ok "the store answers, its bucket made";; *) bad "the store: [$up]"; summary;; esac
