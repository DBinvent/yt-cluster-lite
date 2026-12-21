#!/usr/bin/env bash
# [ytglobal] Sizing: how many tenants one yt-mt takes on this docker host - tenants
# provisioned in steps, each with a table and the free tier's write rate for a while, then each step's
# figures against the sizing lines: busy connections at the step's peak (70% of max_connections), memory (80% of
# the container's limit), disk (70% of the volume's file system). The count the back office records as the
# instance's max_tenants is the last step under every line.
#
# Settings (tests/.env): YX_HOST, the docker host; YTG_IMAGE (dbinvent/yt-mt:local); YTG_SIZING_STEPS
# (10 20 40); YTG_SIZING_MEM (4g, the container's limit); YTG_SIZING_CPUS (2); YTG_SIZING_WRITES (60: a
# tenant's writes in a step's load minute - the free tier's 20000 a day is about 14 a minute, so 60 is a busy one).
#
# ## What is asserted
#
# Z1 the yt-mt starts with the container's limits
# Z2 each step: its tenants provisioned (ytctl --users-db <db> --create) - a step that cannot provision them
#    all ends the run, its figures said
# Z3 each step: busy connections at the peak, memory - said; a line crossed ends the run there. The disk
#    is said too (its file system's use, the tenants' own bytes) but ends nothing: on a shared host the file
#    system holds other data, so its line is counted apart
# Z4 the result: the tenants this host takes under the busy and memory lines (the last step under both),
#    and under the disk line - the tenants at the free tier's 250 MB each that fit before the file system
#    reaches 70% - for the instance's record: the smaller of the two
source "$(dirname "${BASH_SOURCE[0]}")/../topology/env.sh"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
echo "== ytglobal: a yt-mt's tenants on this host (sizing) =="

IMG="${YTG_IMAGE:-dbinvent/yt-mt:local}"
NAME=ytg-size
STEPS="${YTG_SIZING_STEPS:-10 20 40}"
MEM="${YTG_SIZING_MEM:-4g}"
CPUS="${YTG_SIZING_CPUS:-2}"
WRITES="${YTG_SIZING_WRITES:-60}"
MT=/var/lib/postgresql/yt-mt
W="$(mktemp -d "${TMPDIR:-/tmp}/ytg-size.XXXXXX")"
finish() {
	if [ "$fail" -eq 0 ] && [ "${YTG_KEEP:-0}" != 1 ]; then
		rh "docker rm -f $NAME >/dev/null 2>&1; docker volume rm $NAME >/dev/null 2>&1" || true
	else echo "  (kept: container $NAME on the docker host)"; fi
}
trap finish EXIT
q() { rh "docker exec -i $NAME gosu postgres psql -h /var/run/postgresql -U postgres -d $1 -qAt -v ON_ERROR_STOP=1" <<< "$2"; }
yx() { rh "docker exec $NAME gosu postgres ytctl $* --yes -U postgres -d postgres -t public.yt_config" 2>&1 || true; }
# [stall] seconds by the clock: a check that takes 10 s itself (a row written, then read) counted 2 a round, so
# "300" waited 25 minutes and a run of the e2e reached its hour on two such waits
wait_for() { local end=$((SECONDS + $1)); shift; while :; do "$@" >/dev/null 2>&1 && return 0; [ "$SECONDS" -lt "$end" ] || return 1; sleep 2; done; }
made() { [ "$(q postgres "select count(*) from pg_database where datname like 'a_z%'")" -ge "$1" ]; }

# ── Z1 the yt-mt, limited ───────────────────────────────────────────────────
python3 "$HERE/jwt.py" keys "$W/id"
rh "docker rm -f $NAME >/dev/null 2>&1; docker volume rm $NAME >/dev/null 2>&1" || true
rh "docker run -d --name $NAME --hostname $NAME --label com.dbinvent.keep=ytg-test -v $NAME:/var/lib/postgresql \
	--memory $MEM --cpus $CPUS \
	-e POSTGRES_PASSWORD=$(head -c 18 /dev/urandom | base64 | tr -d '/+=') -e YT_HOST=$NAME \
	-e SECRET=ytg-$(head -c 18 /dev/urandom | base64 | tr -d '/+=') -e YT_MT_ISSUER=https://id.ytg.test -e YT_MT_AUDIENCE=ytg-door \
	$IMG" >/dev/null
wait_for 60 rh "docker exec $NAME test -d $MT" || true
rh "docker exec -i $NAME bash -c 'cat > $MT/jwks.json && chown postgres:postgres $MT/jwks.json'" < "$W/id/jwks.json"
# its setup: done, or failed (said at once), within 15 minutes of wall clock
conf=""; end=$((SECONDS + 900))
while [ "$SECONDS" -lt "$end" ]; do
	conf="$(rh "docker logs $NAME 2>&1 | grep -a -m1 -oE '\[yt-mt-conf\] done|yt-mt-conf failed'" || true)"
	[ -n "$conf" ] && break; sleep 5
done
if [ "$conf" = "[yt-mt-conf] done" ]; then ok "Z1 the yt-mt is up: $MEM, $CPUS CPUs"
else bad "Z1 the yt-mt did not set itself up"; summary; fi
MAXC="$(q postgres 'show max_connections')"
MEMB="$(rh "docker inspect -f '{{.HostConfig.Memory}}' $NAME")"

# ── Z2, Z3 the steps ────────────────────────────────────────────────────────
have=0; took=0
printf '  %-8s %-14s %-10s %-10s %-10s %-12s\n' tenants "busy/max" "busy %" "mem %" "disk %" "tenants MB" | tee "$W/figures"
for n in $STEPS; do
	for ((i = have + 1; i <= n; i++)); do yx --users-db "a_z$i" --create >/dev/null; done
	if ! wait_for 600 made "$n"; then
		bad "Z2 step $n: $(q postgres "select count(*) from pg_database where datname like 'a_z%'") of $n provisioned in 10 min"; break
	fi
	for ((i = have + 1; i <= n; i++)); do
		q "a_z$i" "create table if not exists public.t (id bigint primary key, v text);
			select count(*) from public.yt_setup('public.t', '', true, 'public.yt_config');" >/dev/null 2>&1 || true
	done
	ok "Z2 step $n: $n tenants provisioned"
	have=$n
	# a load minute: each tenant's writes at the same time, the busy connections sampled every 2 s
	for ((i = 1; i <= n; i++)); do
		rh "docker exec -d $NAME gosu postgres bash -c 'for k in \$(seq 1 $WRITES); do psql -h /var/run/postgresql -qAt -d a_z$i \
			-c \"insert into public.t values (\$RANDOM\$RANDOM, now()::text) on conflict do nothing\" >/dev/null; sleep \$((60 / $WRITES)).\$((RANDOM % 9)); done'"
	done
	peak=0
	for _ in $(seq 1 30); do
		b="$(q postgres "select count(*) from pg_stat_activity where state <> 'idle' and backend_type = 'client backend'")"
		[ "${b:-0}" -gt "$peak" ] && peak=$b
		sleep 2
	done
	used="$(rh "docker stats --no-stream --format '{{.MemUsage}}' $NAME" | cut -d/ -f1 | python3 -c '
import sys, re
s = sys.stdin.read().strip(); m = re.match(r"([\d.]+)\s*([KMGT]?i?B)", s)
u = {"B": 1, "KiB": 1024, "MiB": 1024**2, "GiB": 1024**3, "TiB": 1024**4, "kB": 1e3, "MB": 1e6, "GB": 1e9}
print(int(float(m.group(1)) * u.get(m.group(2), 1)) if m else 0)')"
	read -r fs_size fs_used <<< "$(rh "docker exec $NAME df -B1 --output=size,used /var/lib/postgresql" | tail -1)"
	disk=$((fs_used * 100 / fs_size))
	mine="$(q postgres "select (coalesce(sum(pg_database_size(datname)), 0) / 1048576)::bigint from pg_database where datname like 'a_z%'")"
	bp=$((peak * 100 / MAXC)); mp=$(( MEMB > 0 ? used * 100 / MEMB : 0 ))
	printf '  %-8s %-14s %-10s %-10s %-10s %-12s\n' "$n" "$peak/$MAXC" "$bp" "$mp" "$disk" "$mine" | tee -a "$W/figures"
	if [ "$bp" -ge 70 ] || [ "$mp" -ge 80 ]; then
		ok "Z3 step $n: a line crossed (busy $bp%, memory $mp%) - $took is this host's count by them"; break
	fi
	ok "Z3 step $n: busy $bp%, memory $mp% - under both lines (disk $disk% of the file system, the tenants' $mine MB)"
	took=$n
done
# the disk line: tenants at 250 MB each until the file system is at 70%
by_disk=$(( (fs_size * 70 / 100 - fs_used) / (250 * 1048576) ))
[ "$by_disk" -lt 0 ] && by_disk=0
if [ "$took" -gt 0 ]; then
	ok "Z4 under busy and memory: at least $took tenants; under the disk line: $by_disk more at 250 MB each (the file system at $disk%) - the instance's count is the smaller"
else bad "Z4 no step stayed under the busy and memory lines"; fi
summary
