#!/usr/bin/env bash
# [self-balance] The cluster's DNS leaves a busy node out of a part of its answers (yt-cluster health.md, "Self
# balancing"): the settings `self_balance`, `self_balance_near_pct`, `self_balance_free_pct`, the cluster's own rows in
# the config table. ytproxy has no part in it and keeps serving on a busy node.
#
# The load here is connections: a node's own (its CPU and memory are the one docker host's, the same for all).
# n3 is filled to 95 % of its max_connections, so its health is crit.
#
#   B1  nobody busy: the row `balance` of yt_info('E') is there on every node, its part 0; n3 is in every answer
#   B2  n3 busy: its health is crit and no fault, its part above 0, and the row names the other nodes that serve - not
#       n7 (a Spare) and not n3 itself; the other nodes' part stays 0
#   B3  300 lookups of the cluster's name, asked of n1, of n5 and of n3 itself: about that part of the answers is
#       without n3, each beginning with a node of the row, every one of them in turn; an answer lives 5 s
#   B4  the calls that reach n3 are served by its ytproxy: a busy node refuses nobody
#   B5  self_balance_free_pct written to the config table, no restart: no node has that much room, n3 is in every answer
#   B6  self_balance off: n3 is in every answer, which lives 60 s; its ytproxy still serves; on again, a part
#   B7  sessions waiting for a lock are a fault: now ytproxy refuses, and serves again once they are gone
#   B8  every node as busy as n3: it is in every answer
#   B9  no paid license: self_balance cannot be turned on (YT-E2112), and one that was on is not in force
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"
echo "== self balancing: the DNS leaves a busy node out of a part of its answers =="

PX=n3; PX_PW=px-balance-pw; RELAY_PORT=6543; DNS_PORT=5354
PXBIN=/usr/local/bin/yt-cluster/ytproxy
READ_SEC=6 # the DNS takes the loads with each ping, about 1.2 s, the proxy asks its node each second: in force by then
MAIN=(); for n in "${NODES[@]}"; do is_spare_node "$n" || MAIN+=("$n"); done

to_file() { # to_file <node> <path> - stdin into a file in the node
	if [ "$YX_HOST" = "local" ]; then docker exec -i "$1" sh -c "cat > $2"
	else "${YX_SSH[@]}" "$YX_HOST" "docker exec -i $1 sh -c 'cat > $2'"; fi
}
leader() {
	local n
	for n in "${MAIN[@]}"; do case "$(info "$n" O cluster)" in *Leader) echo "$n"; return ;; esac; done
}
cset() { # cset <name> <value> - a cluster setting through the cluster itself, as an operator writes it; psql's words
	qe "$(leader)" "begin; delete from $YX_CFG where module='C' and name='$1';
	    insert into $YX_CFG (name,module,value) values ('$1','C','$2'); select yt_complete(true); commit;"
}
bal() { # bal <node> <python expression over r, the row> - e.g. r['p']
	info "$1" E balance | python3 -c "
import json,sys
try: r = json.load(sys.stdin)
except Exception: print('no row'); sys.exit()
print($2)"
}
crit() { case "$(info "$1" E health)" in crit*) echo yes ;; *) echo no ;; esac; }
until_is() { # until_is <want> <seconds> <command...> - its last answer
	local want="$1" t="$2" got="" i; shift 2
	for ((i = 0; i < t; i += 2)); do
		got="$("$@")" || true
		[ "$got" = "$want" ] && break
		sleep 2
	done
	printf '%s' "$got"
}
# connections that do nothing, up to 95 % of max_connections: what makes a node busy here
printf '%s\n' 'for i in $(seq 1 "$1"); do psql -d "$2" -c "select pg_sleep(1800)" >/dev/null 2>&1 & done; wait' > /tmp/yx-fill.$$
fill() { # fill <node>
	local k
	k="$(q "$1" "select ceil(current_setting('max_connections')::int * 0.95) - count(*) from pg_stat_activity")"
	to_file "$1" /tmp/fill.sh < /tmp/yx-fill.$$
	rh "docker exec -d -u postgres $1 sh /tmp/fill.sh $k $YX_DB"
}
drain() { q "$1" "select count(pg_terminate_backend(pid)) from pg_stat_activity where query like 'select pg_sleep(1800)%'" >/dev/null || true; }

for n in "${NODES[@]}"; do
	cfg_write "$n" self_balance C true
	cfg_write "$n" health_tick_sec C 2
	# the suite's docker host may be half full itself: its memory is each node's, and what counts here is connections
	cfg_write "$n" self_balance_free_pct C 85
	cfg_write "$n" serve_dns C true
	cfg_write "$n" dns_port C 5354
done
restart_all
await_cluster

rh "docker exec $PX test -x $PXBIN" || { bad "no ytproxy in the deb ($PXBIN in $PX)"; summary; }
# the nodes' PostgreSQL listens on its socket only: a relay in the node takes the proxy's connections to it
cat <<'PY' | to_file "$PX" /tmp/ytb-relay.py
import asyncio, os, sys
async def pipe(r, w):
    try:
        while b := await r.read(65536):
            w.write(b)
            await w.drain()
    except Exception:
        pass
    finally:
        w.close()
async def handle(cr, cw):
    try:
        sr, sw = await asyncio.open_unix_connection("/var/run/postgresql/.s.PGSQL.5432")
    except Exception:
        cw.close()
        return
    await asyncio.gather(pipe(cr, sw), pipe(sr, cw))
async def main():
    srv = await asyncio.start_server(handle, "0.0.0.0", int(sys.argv[1]))
    open("/tmp/ytb-relay.pid", "w").write(str(os.getpid()))
    async with srv:
        await srv.serve_forever()
asyncio.run(main())
PY
rh "docker exec -d -u postgres $PX python3 /tmp/ytb-relay.py $RELAY_PORT"
verifier="$(rh "docker exec $PX $PXBIN --hash $PX_PW")"
cat <<TOML | to_file "$PX" /tmp/ytb.toml
listen = "127.0.0.1:6433"
admin_listen = "127.0.0.1:6434"
nodes = ["$PX:$RELAY_PORT"]
local = "$PX:$RELAY_PORT"

[[users]]
name = "postgres"
secret = '$verifier'

[[backend]]
user = "postgres"
password = "peer"

[pool]
max_per_node_db_user = 2

[local_check]
conninfo = "host=/var/run/postgresql user=postgres dbname=$YX_DB"
TOML
rh "docker exec -d -u postgres $PX sh -c 'echo \$\$ > /tmp/ytb.pid; exec $PXBIN --config /tmp/ytb.toml > /tmp/ytb.log 2>&1'"
# calls <n>: n clients of the proxy, one after another, each with one statement; a line each - 1, or the refusal
printf '%s\n' 'for i in $(seq 1 "$1"); do psql "host=127.0.0.1 port=6433 user=postgres dbname=$2 sslmode=disable" -tAqc "select 1" 2>&1 | tr "\n" " "; echo; done' \
	| to_file "$PX" /tmp/calls.sh
calls() { rh "docker exec -u postgres -e PGPASSWORD=$PX_PW $PX sh /tmp/calls.sh $1 $YX_DB"; }
served() { grep -c '^1 *$' <<< "$1" || true; }
one() { served "$(calls 1)"; }
check "ytproxy on $PX serves" "1" "$(until_is 1 60 one)"

# lookups <node> <n>: n A queries for the cluster's name to that node's DNS; a line each: the answer's life in seconds,
# then the addresses as they come. By hand: the image has python3 and no dig
cat > /tmp/yx-lookups.$$ <<'PY'
import socket, struct, sys
port, n = int(sys.argv[1]), int(sys.argv[2])
q = struct.pack(">HHHHHH", 0x5944, 0x0100, 1, 0, 0, 0) + b"\5local\11pgcluster\3lan\0" + struct.pack(">HH", 1, 1)
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.settimeout(3)
def skip(d, o):
    while True:
        k = d[o]
        if k == 0:
            return o + 1
        if k & 0xC0 == 0xC0:
            return o + 2
        o += k + 1
for _ in range(n):
    s.sendto(q, ("127.0.0.1", port))
    d = s.recv(4096)
    o, ttl, ips = skip(d, 12) + 4, set(), []
    for _ in range(struct.unpack(">H", d[6:8])[0]):
        o = skip(d, o)
        t, _, life, size = struct.unpack(">HHIH", d[o:o + 10])
        o += 10
        if t == 1:
            ttl.add(life)
            ips.append(socket.inet_ntoa(d[o:o + size]))
        o += size
    print(",".join(map(str, sorted(ttl))), *ips)
PY
for n in n1 n5 "$PX"; do to_file "$n" /tmp/lookups.py < /tmp/yx-lookups.$$; done
lookups() { rh "docker exec $1 python3 /tmp/lookups.py $DNS_PORT $2"; }
PX_IP="$(rh "docker exec $PX hostname -i" | awk '{print $1}')"
with_px() { grep -cwF "$PX_IP" <<< "$1" || true; }
lives() { awk '{print $1}' <<< "$1" | sort -u | xargs; }
every() { # every <what> <seconds an answer lives> - of 60 lookups at n1
	local out; out="$(lookups n1 60)"
	check "$1" "60, $2 s" "$(with_px "$out"), $(lives "$out") s"
}
fault() { info "$PX" E health.fault; }

# B1
for n in "${MAIN[@]}"; do
	check "B1 $n: a balance row, nothing to send away" "0.0" "$(until_is 0.0 30 bal "$n" "r['p']")"
done
every "B1 $PX is in every answer" 5

# B2
fill "$PX"
check "B2 $PX is busy: its health is crit" "yes" "$(until_is yes 60 crit "$PX")"
check "B2 and it is no fault" "none" "$(fault)"
# so many connections at once are load of the docker host too, and a node's CPU is the host's load of the last minute: on
# a host of 4 cores every node read 100 for longer than 30 s, and nobody had room
check "B2 a part of its calls is to go" "True" "$(until_is True 180 bal "$PX" "0 < r['p'] < 1 and r['load'] >= 92")"
echo "  $PX: $(info "$PX" E balance)"
want="$(for n in "${MAIN[@]}"; do [ "$n" = "$PX" ] || echo "$(node_uuid "$n" | cut -c1-8).pgcluster.lan"; done | sort | xargs)"
check "B2 the row names the other nodes that serve, by their DNS names" "$want" "$(bal "$PX" "' '.join(sorted(t['node'] for t in r['to']))")"
for n in n1 n5; do check "B2 $n keeps its calls" "0.0" "$(bal "$n" "r['p']")"; done

# B3
sleep "$READ_SEC"
free_ips="$(for n in "${MAIN[@]}"; do [ "$n" = "$PX" ] || rh "docker exec $n hostname -i" | awk '{print $1}'; done | sort | xargs)"
for n in n1 n5 "$PX"; do
	p="$(bal "$PX" "round(r['p']*100)")"
	out="$(lookups "$n" 300)"
	gone=$(( (300 - $(with_px "$out")) / 3 ))
	[ $((gone - p)) -le 15 ] && [ $((p - gone)) -le 15 ] && ok "B3 asked of $n: $gone of 100 answers are without $PX, the row says $p" \
		|| bad "B3 asked of $n: $gone of 100 answers are without $PX, the row says $p"
	check "B3 asked of $n: an answer lives 5 s" "5" "$(lives "$out")"
	first="$(grep -vwF "$PX_IP" <<< "$out" | awk '{print $2}' | sort | uniq -c)"
	check "B3 asked of $n: the answers without $PX begin with every node that has room" "$free_ips" "$(awk '{print $2}' <<< "$first" | sort | xargs)"
done
echo "$first"

# B4
check "B4 ytproxy on $PX serves every call, the health still crit" "30 yes" "$(served "$(calls 30)") $(crit "$PX")"

# B5 - the live setting: below 1 % no node has room
cset self_balance_free_pct 1 >/dev/null
check "B5 self_balance_free_pct 1, written to the config table: nowhere to go" "0.0" "$(until_is 0.0 30 bal "$PX" "r['p']")"
sleep "$READ_SEC"
every "B5 $PX is in every answer" 5
cset self_balance_free_pct 85 >/dev/null
check "B5 back at 85 a part goes again" "True" "$(until_is True 30 bal "$PX" "r['p'] > 0")"

# B6
cset self_balance false >/dev/null
check "B6 off: no row" "no row" "$(until_is "no row" 30 bal "$PX" "r['p']")"
sleep "$READ_SEC"
every "B6 $PX is in every answer" 60
check "B6 ytproxy on $PX still serves, the health still crit" "10 yes" "$(served "$(calls 10)") $(crit "$PX")"
cset self_balance true >/dev/null
check "B6 on again: a part goes" "True" "$(until_is True 30 bal "$PX" "r['p'] > 0")"

# B7 - on its own: the connections of B2 end first, or there is none left to wait for the lock
drain "$PX"
q "$PX" "create table if not exists yxt_lock (id int)" >/dev/null || true
printf '%s\n' 'psql -d "$1" -c "begin; lock table yxt_lock; select pg_sleep(1800)" >/dev/null 2>&1 & sleep 2' \
	'for i in $(seq 1 60); do psql -d "$1" -c "select count(*), pg_sleep(0) from yxt_lock" >/dev/null 2>&1 & done; wait' | to_file "$PX" /tmp/locks.sh
rh "docker exec -d -u postgres $PX sh /tmp/locks.sh $YX_DB"
check "B7 60 sessions wait for a lock: a fault" "blocked" "$(until_is blocked 60 fault)"
check "B7 ytproxy refuses" "0" "$(until_is 0 20 one)"
out="$(calls 5)"
check "B7 every call is refused, with the reason" "5" "$(grep -c 'this host is unavailable: the node.s health is crit' <<< "$out" || true)"
q "$PX" "select count(pg_terminate_backend(pid)) from pg_stat_activity where pid <> pg_backend_pid() and query like '%yxt_lock%'" >/dev/null || true
check "B7 the sessions gone, no fault" "none" "$(until_is none 60 fault)"
check "B7 ytproxy serves again" "1" "$(until_is 1 20 one)"
q "$PX" "drop table if exists yxt_lock" >/dev/null || true

# B8 - so many connections at once are load of the docker host too, every node's for a minute or two
for n in "${MAIN[@]}"; do fill "$n"; done
check "B8 every node as busy: nothing goes" "0.0 True" "$(until_is "0.0 True" 60 bal "$PX" "'%s %s' % (r['p'], r['avg'] >= 90)")"
sleep "$READ_SEC"
every "B8 $PX is in every answer" 5
for n in "${MAIN[@]}"; do drain "$n"; done

# B9
cset license '' >/dev/null
lic() { info "$PX" E balance; }
check "B9 the license gone, it is not in force" "off: a paid license is needed" "$(until_is "off: a paid license is needed" 30 lic)"
sleep "$READ_SEC"
every "B9 $PX is in every answer" 60
cset self_balance false >/dev/null
out="$(cset self_balance true)" || true
case "$out" in *YT-E2112*) ok "B9 without a paid license it cannot be turned on: YT-E2112" ;; *) bad "B9 turned on without a license - got [$out]" ;; esac
out="$(qe "$(leader)" "begin; update $YX_CFG set value='true' where module='C' and name='self_balance'; select yt_complete(true); commit;")" || true
case "$out" in *YT-E2112*) ok "B9 nor by an update: YT-E2112" ;; *) bad "B9 turned on by an update without a license - got [$out]" ;; esac
check "B9 the refused row is on no node" "false false" "$(q n1 "select value from $YX_CFG where module='C' and name='self_balance'") $(q "$PX" "select value from $YX_CFG where module='C' and name='self_balance'")"

[ "$fail" -eq 0 ] || { echo "--- ytproxy log ($PX)"; rh "docker exec $PX tail -30 /tmp/ytb.log" || true; }
for n in "${MAIN[@]}"; do drain "$n"; done
rh "docker exec $PX sh -c 'kill \$(cat /tmp/ytb.pid /tmp/ytb-relay.pid) 2>/dev/null; true'" || true
mv -f /tmp/yx-fill.$$ /tmp/yx-fill.last 2>/dev/null || true
mv -f /tmp/yx-lookups.$$ /tmp/yx-lookups.last 2>/dev/null || true
summary
