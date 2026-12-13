#!/usr/bin/env bash
# [shard-dns] A client sent to its shard (yt-cluster dns.md, "Each az's name"): a write
# another az owns is refused with SQLSTATE 25006, its error naming that az by the
# cluster's DNS name, and the cluster's DNS answers that name with the az's live
# nodes - where the same write goes through.
#
#   D1  each node's DNS answers east.<zone> with east's nodes (n3 n4) and top.<zone>
#       with top's (n1 n2); a name that is no az is NXDOMAIN
#   R1  sd_t is pinned by its owner column (outer=pin): n1 (top) writing owner='east'
#       is refused 25006 YT-E1870, naming east.<zone>; the row is on no node
#   R2  the same write on a node east.<zone> answers with goes through, held by east only
#   R3  wz_t is held by top and east, written by top only (write=top): n3 (east) is
#       refused 25006 YT-E1868, naming top.<zone>; what top writes reaches east
#   P1  ytproxy on n3 (east), its nodes all the cluster's: a write of a top row the
#       proxy cannot place (an expression) is refused by n3 and sent again by the proxy
#       where the refusal names - the client sees no error, the row is top's
#   P2  a literal of the shard column, named in the column list: the proxy sends the
#       write to top before it runs; without a column list the proxy cannot tell the
#       column's value, and the refusal's forward takes it there (P2b)
#   P3  a table only top writes: the proxy sends the write to top before it runs
#   P4  BEGIN, the refused write, COMMIT: the BEGIN held, the transaction moved to top
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"
echo "== shard dns: a write another az owns is refused 25006, naming the az's DNS name =="

ZONE=pgcluster.lan
DNS_PORT=5354

# One A query to the node's own cluster DNS, from inside its container: the
# addresses, sorted and space-separated, or "rcode=<n>". Plain UDP from python3 (the
# image has it, and no dig): the query is built and the answer read by hand.
DNS_PY='
import socket, struct, sys
name, port = sys.argv[1], int(sys.argv[2])
q = struct.pack(">HHHHHH", 0x5944, 0x0100, 1, 0, 0, 0)
q += b"".join(bytes([len(p)]) + p.encode() for p in name.rstrip(".").split(".")) + b"\0" + struct.pack(">HH", 1, 1)
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.settimeout(3)
s.sendto(q, ("127.0.0.1", port))
d = s.recv(4096)
_, flags, qd, an, _, _ = struct.unpack(">HHHHHH", d[:12])
def skip(o):
    while True:
        n = d[o]
        if n == 0:
            return o + 1
        if n & 0xC0 == 0xC0:
            return o + 2
        o += n + 1
o = 12
for _ in range(qd):
    o = skip(o) + 4
ips = []
for _ in range(an):
    o = skip(o)
    t, _, _, rl = struct.unpack(">HHIH", d[o:o + 10])
    o += 10
    if t == 1 and rl == 4:
        ips.append(socket.inet_ntoa(d[o:o + 4]))
    o += rl
print(" ".join(sorted(ips, key=socket.inet_aton)) if flags & 0xF == 0 else "rcode=%d" % (flags & 0xF))
'
dns_a() { # dns_a <node> <name>
	if [ "$YX_HOST" = "local" ]; then
		printf '%s\n' "$DNS_PY" | docker exec -i "$1" python3 - "$2" "$DNS_PORT" 2>&1
	else
		printf '%s\n' "$DNS_PY" | "${YX_SSH[@]}" "$YX_HOST" "docker exec -i $1 python3 - $2 $DNS_PORT" 2>&1
	fi
}
# a node's address on the cluster's network, sorted with others as the DNS sorts (by
# number, as python's inet_aton key above)
ips_of() { # ips_of <node>...
	local n
	for n in "$@"; do rh "docker exec n1 getent hosts $n" | awk '{print $1; exit}'; done | sort -V | xargs
}
# the node a DNS answer's first address is
node_at() { # node_at <ip>
	local n
	for n in "${NODES[@]}"; do
		[ "$(ips_of "$n")" = "$1" ] && { echo "$n"; return; }
	done
}
# psql's error with its SQLSTATE (VERBOSITY verbose: "ERROR:  25006: ...")
qv() { qe "$1" "\\set VERBOSITY verbose
$2"; }

for n in "${NODES[@]}"; do
	q "$n" "drop table if exists sd_t; create table sd_t (id bigint primary key, owner text, v text);
	        drop table if exists wz_t; create table wz_t (id bigint primary key, v text);" >/dev/null
done
sleep 2
PIN="$("$REPO_ROOT"/target/release/ytctl --encode-table-cfg 'shard=owner; outer=pin' | tail -1)"
WAZ="$("$REPO_ROOT"/target/release/ytctl --encode-table-cfg 'az=top,east; write=top' | tail -1)"
echo "  sd_t: $PIN"
echo "  wz_t: $WAZ"
register_table public.sd_t "$PIN"
register_table public.wz_t "$WAZ"
# the cluster's DNS on every node; pre_case takes these rows back for the next script
for n in "${NODES[@]}"; do
	cfg_write "$n" serve_dns C true
	cfg_write "$n" dns_port C "$DNS_PORT"
done
restart_all
await_cluster

# D1 - the az names. The records follow the ping tick: asked again for a while
EAST="$(ips_of n3 n4)" || true; TOP="$(ips_of n1 n2)" || true
for n in n1 n3 n5; do
	got=""
	for _ in $(seq 1 12); do
		got="$(dns_a "$n" "east.$ZONE")" || true
		[ "$got" = "$EAST" ] && break
		sleep 5
	done
	check "D1 $n: east.$ZONE answers with east's nodes" "$EAST" "$got"
	check "D1 $n: top.$ZONE answers with top's nodes" "$TOP" "$(dns_a "$n" "top.$ZONE" || true)"
done
check "D1 a name that is no az is NXDOMAIN" "rcode=3" "$(dns_a n1 "north.$ZONE" || true)"

# R1 - top writes a row east owns
out="$(qv n1 "begin; insert into sd_t values (1,'east','from-top'); select yt_complete(true); commit;")" || true
echo "  n1: $(printf '%s\n' "$out" | grep -m1 ERROR)"
case "$out" in *"ERROR:  25006:"*) ok "R1 the refusal is 25006" ;; *) bad "R1 the refusal is 25006 - got [$out]" ;; esac
case "$out" in *YT-E1870*"east.$ZONE"*) ok "R1 it names east.$ZONE" ;; *) bad "R1 it names east.$ZONE - got [$out]" ;; esac
sleep 3
for n in "${NODES[@]}"; do
	check "R1 $n holds no refused row" "0" "$(q "$n" "select count(*) from sd_t where id=1")"
done

# R2 - the same write where the name sends it
first="$(dns_a n1 "east.$ZONE" || true)"
to="$(node_at "${first%% *}")" || true
az_to=none; [ -n "$to" ] && az_to="${NODE_AZ[$to]:-none}"
check "R2 east.$ZONE leads to an east node" "east" "$az_to"
out="$(qv "${to:-n3}" "begin; insert into sd_t values (1,'east','sent-east'); select yt_complete(true); commit;")" || true
case "$out" in *ERROR*) bad "R2 the write on ${to:-n3} - got [$out]" ;; *) ok "R2 the write on ${to:-n3} goes through" ;; esac
sleep 6
for n in "${NODES[@]}"; do
	want=""; [ "${NODE_AZ[$n]}" = east ] && want="sent-east"
	check "R2 $n(az=${NODE_AZ[$n]}) holds it only in east" "$want" "$(q "$n" "select v from sd_t where id=1")"
done

# R3 - east writes a table only top writes
out="$(qv n3 "begin; insert into wz_t values (1,'from-east'); select yt_complete(true); commit;")" || true
echo "  n3: $(printf '%s\n' "$out" | grep -m1 ERROR)"
case "$out" in *"ERROR:  25006:"*) ok "R3 the refusal is 25006" ;; *) bad "R3 the refusal is 25006 - got [$out]" ;; esac
case "$out" in *YT-E1868*"top.$ZONE"*) ok "R3 it names top.$ZONE" ;; *) bad "R3 it names top.$ZONE - got [$out]" ;; esac
q n1 "begin; insert into wz_t values (2,'from-top'); select yt_complete(true); commit;" >/dev/null
sleep 6
check "R3 the refused row is not on top" "0" "$(q n1 "select count(*) from wz_t where id=1")"
check "R3 what top writes reaches east" "from-top" "$(q n3 "select v from wz_t where id=2")"

# P - ytproxy sends the write to its shard itself (ytproxy design.md "A client sent to its
# shard"). The deb's ytproxy, the build under test, is in every node already. Only on a node
# without it (an older deb): built here from YTPROXY's checkout (as the labac suite builds it),
# placed into n3 as 93_etcd.sh places its tool. The nodes' PostgreSQL listens on its socket
# only: a relay on each node takes the proxy's connections to it (peer, as postgres).
PX=n3; PX_PW=px-shard-pw; RELAY_PORT=6543
DEB_PXBIN=/usr/local/bin/yt-cluster/ytproxy
to_file() { # to_file <node> <path> - stdin into a file in the node
	if [ "$YX_HOST" = "local" ]; then docker exec -i "$1" sh -c "cat > $2"
	else "${YX_SSH[@]}" "$YX_HOST" "docker exec -i $1 sh -c 'cat > $2'"; fi
}
if rh "docker exec $PX test -x $DEB_PXBIN"; then
	PXBIN=$DEB_PXBIN
	echo "  ytproxy: the deb's, $DEB_PXBIN in $PX"
else
	YTPROXY_ROOT="${YTPROXY:-$(cd "$TESTS_ROOT/../.." && pwd)/ytproxy}"
	YTPROXY_BIN="$YTPROXY_ROOT/target/release/ytproxy"
	if [ -f "$YTPROXY_ROOT/Cargo.toml" ]; then
		echo "  no ytproxy in the deb: building it in $YTPROXY_ROOT ..."
		( cd "$YTPROXY_ROOT" && cargo build --release --features labac 2>&1 | tail -1 )
	fi
	if [ ! -x "$YTPROXY_BIN" ]; then
		bad "P no ytproxy: none in the deb ($DEB_PXBIN in $PX), none built at $YTPROXY_BIN - set YTPROXY to its checkout"
		summary
	fi
	STAGE=/tmp/ytproxy-stage
	if [ "$YX_HOST" = "local" ]; then
		cp "$YTPROXY_BIN" "$STAGE"
	else
		scp -q "$YTPROXY_BIN" "$YX_HOST:$STAGE" || { bad "P could not stage ytproxy on $YX_HOST"; summary; }
	fi
	rh "docker cp $STAGE $PX:/usr/local/bin/ytproxy" >/dev/null 2>&1 || bad "P ytproxy placed into $PX"
	PXBIN=/usr/local/bin/ytproxy
fi
RELAY_PY='
import asyncio, os, sys
async def pipe(r, w):
    try:
        while True:
            b = await r.read(65536)
            if not b:
                break
            w.write(b)
            await w.drain()
    except Exception:
        pass
    finally:
        try:
            w.close()
        except Exception:
            pass
async def handle(cr, cw):
    try:
        sr, sw = await asyncio.open_unix_connection("/var/run/postgresql/.s.PGSQL.5432")
    except Exception:
        cw.close()
        return
    await asyncio.gather(pipe(cr, sw), pipe(sr, cw))
async def main():
    srv = await asyncio.start_server(handle, "0.0.0.0", int(sys.argv[1]))
    open("/tmp/ytp-relay.pid", "w").write(str(os.getpid()))
    async with srv:
        await srv.serve_forever()
asyncio.run(main())
'
roster=""
for n in "${NODES[@]}"; do
	printf '%s\n' "$RELAY_PY" | to_file "$n" /tmp/ytp-relay.py
	rh "docker exec -d -u postgres $n python3 /tmp/ytp-relay.py $RELAY_PORT"
	roster="$roster${roster:+, }\"$n:$RELAY_PORT\""
done
verifier="$(rh "docker exec $PX $PXBIN --hash $PX_PW")"
cat <<TOML | to_file "$PX" /tmp/ytp.toml
listen = "127.0.0.1:6433"
admin_listen = "127.0.0.1:6434"
nodes = [$roster]
local = "$PX:$RELAY_PORT"

[[users]]
name = "postgres"
secret = '$verifier'

[[backend]]
user = "postgres"
password = "peer"

# the node's own state, and (by [shard]'s defaults) its DNS and the tables' shard rules
[local_check]
conninfo = "host=/var/run/postgresql user=postgres dbname=$YX_DB"
TOML
rh "docker exec -d -u postgres $PX sh -c 'echo \$\$ > /tmp/ytp.pid; exec $PXBIN --config /tmp/ytp.toml > /tmp/ytp.log 2>&1'"
# psql through the proxy, its errors in the output (VERBOSITY verbose: "ERROR:  25006: ...")
pq() { # pq <sql>
	local cmd="docker exec -i -u postgres -e PGPASSWORD=$PX_PW $PX psql -h 127.0.0.1 -p 6433 -U postgres -d $YX_DB -tAq"
	if [ "$YX_HOST" = "local" ]; then printf '%s\n' "\\set VERBOSITY verbose
$1" | bash -c "$cmd" 2>&1
	else printf '%s\n' "\\set VERBOSITY verbose
$1" | "${YX_SSH[@]}" "$YX_HOST" "$cmd" 2>&1; fi
}
px_stat() { # px_stat <counter> - from the proxy's /stats
	rh "docker exec $PX python3 -c 'import json, urllib.request as u; print(json.load(u.urlopen(\"http://127.0.0.1:6434/stats\"))[\"counters\"][\"$1\"])'" 2>/dev/null
}
got=""
for _ in $(seq 1 30); do
	got="$(pq "select 1")" || true
	[ "$got" = 1 ] && break
	sleep 1
done
check "P ytproxy on $PX answers" "1" "$got"

out="$(pq "insert into sd_t values (11, lower('TOP'), 'px-forward');")" || true
case "$out" in *ERROR*) bad "P1 the write through the proxy - got [$out]" ;; *) ok "P1 the refused write goes through the proxy" ;; esac
check "P1 the proxy forwarded it" "1" "$(px_stat forwards)"
out="$(pq "insert into sd_t (id, owner, v) values (12, 'top', 'px-routed');")" || true
case "$out" in *ERROR*) bad "P2 the write through the proxy - got [$out]" ;; *) ok "P2 the write goes through the proxy" ;; esac
check "P2 sent to top before it ran: no forward" "1" "$(px_stat forwards)"
out="$(pq "insert into wz_t values (13, 'px-wz');")" || true
case "$out" in *ERROR*) bad "P3 the write through the proxy - got [$out]" ;; *) ok "P3 the write goes through the proxy" ;; esac
check "P3 sent to top before it ran: no forward" "1" "$(px_stat forwards)"
check "P2 P3 counted as routed" "2" "$(px_stat shard_routed)"
out="$(pq "insert into sd_t values (15, 'top', 'px-positional');")" || true
case "$out" in *ERROR*) bad "P2b the write through the proxy - got [$out]" ;; *) ok "P2b a write with no column list goes through the proxy" ;; esac
check "P2b it was forwarded" "2" "$(px_stat forwards)"
out="$(pq "begin;
insert into sd_t values (14, lower('TOP'), 'px-txn');
commit;")" || true
case "$out" in *ERROR*) bad "P4 the transaction through the proxy - got [$out]" ;; *) ok "P4 the transaction goes through the proxy" ;; esac
check "P4 the proxy forwarded it" "3" "$(px_stat forwards)"
check "P the proxy sent no client elsewhere" "0" "$(px_stat elsewhere)"
sleep 6
check "P1 the row is top's" "px-forward" "$(q n1 "select v from sd_t where id=11")"
check "P2 the row is top's" "px-routed" "$(q n2 "select v from sd_t where id=12")"
check "P3 the row reaches east" "px-wz" "$(q n3 "select v from wz_t where id=13")"
check "P4 the row is top's" "px-txn" "$(q n1 "select v from sd_t where id=14")"
check "P2b the row is top's" "px-positional" "$(q n2 "select v from sd_t where id=15")"
check "P east holds none of top's rows" "0" "$(q n3 "select count(*) from sd_t where id between 11 and 15")"
[ "$fail" -eq 0 ] || { echo "--- ytproxy log ($PX)"; rh "docker exec $PX tail -30 /tmp/ytp.log" || true; }
rh "docker exec $PX sh -c 'kill \$(cat /tmp/ytp.pid) 2>/dev/null; true'" || true
for n in "${NODES[@]}"; do rh "docker exec $n sh -c 'kill \$(cat /tmp/ytp-relay.pid) 2>/dev/null; true'" || true; done
summary
