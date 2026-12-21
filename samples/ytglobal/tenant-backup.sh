#!/bin/bash
# SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
# YT global node: each tenant's database (a_*) dumped (pg_dump -Fc) and encrypted (AES-256, PBKDF2) with the key in
# TENANT_BACKUP_KEY - a file kept outside every database - into $TENANT_BACKUP_DIR/<db>/<UTC date>.dump.enc; the last
# TENANT_BACKUP_KEEP (7) kept; the one dropped off that list kept as the file <db>/.expired, each next one replacing
# it (one copy past KEEP, never more). Run daily as postgres (a cron line or a timer);
# copy the directory to another host - nothing here leaves this one.
# A failed dump's part is kept as the file <db>/.failed (the last one).
#   restore: openssl enc -d -aes-256-cbc -pbkdf2 -iter 200000 -pass file:<key> -in <f> | pg_restore -d <db>
set -Eeuo pipefail
OUT="${TENANT_BACKUP_DIR:-/var/lib/tenant-backup}"
KEY="${TENANT_BACKUP_KEY:?TENANT_BACKUP_KEY: the key file}"
KEEP="${TENANT_BACKUP_KEEP:-7}"
[ -r "$KEY" ] || { echo "[tenant-backup] $KEY does not read"; exit 1; }
day="$(date -u +%Y%m%d)"
fails=0
# the list first: a listing that fails (no server, no login) is a failed backup, not an empty one
dbs="$(psql -h /var/run/postgresql -qAt \
	-c "select datname from pg_database where datname ~ '^a_[a-z0-9]{12}\$' and not datistemplate order by 1")" \
	|| { echo "[tenant-backup] the databases do not list"; exit 1; }
for db in $dbs; do
	install -d -m 700 "$OUT/$db"
	f="$OUT/$db/$day.dump.enc"
	if pg_dump -h /var/run/postgresql -Fc "$db" \
			| openssl enc -aes-256-cbc -pbkdf2 -iter 200000 -salt -pass "file:$KEY" -out "$f.part"; then
		mv "$f.part" "$f"
		ls -1t "$OUT/$db"/*.dump.enc | tail -n +"$((KEEP + 1))" | while read -r old; do mv "$old" "$OUT/$db/.expired"; done
	else
		echo "[tenant-backup] $db: not dumped"; fails=$((fails + 1)); mv "$f.part" "$OUT/$db/.failed" 2>/dev/null || true
	fi
done
echo "[tenant-backup] $day: done, $fails not dumped"
exit "$fails"
