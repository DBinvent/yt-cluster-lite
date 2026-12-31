#!/usr/bin/env bash
# What piles up in cargo's target directories, deleted; what a build still uses, kept:
#
#   nightly/prune.sh [-n] <target dir>...      -n: only shown, nothing deleted
#   nightly/prune.sh [-n] --checkouts          target/ of each checkout the nightly builds, beside this one
#
# Gone is what no build has used for PRUNE_DAYS days (3):
#   incremental/<crate>-<hash>   the compiler's caches, by the time they were written
#   build/<crate>/<hash>         a crate's old builds and test binaries, by the time they were read or
#                                written: cargo reads the fingerprint of each one it still uses, every
#                                time. This is cargo 1.100's layout; a build script's directory of the
#                                layout before it has no fingerprint/ in it and is left alone
#   deps/<file>                  the same in the layout before it
# Not under 3 days: relatime writes a read down once a day only, so what every night uses can look
# almost two days old. A thing deleted too early costs its compilation again, nothing else.
# A line for each directory: what went and what is left. Not while a cargo runs in it.
set -uo pipefail
DAYS="${PRUNE_DAYS:-3}"
SHOW=0; [ "${1:-}" = -n ] && { SHOW=1; shift; }
if [ "${1:-}" = --checkouts ]; then
	ROOT="$(cd "$(dirname "$(readlink -f "$0")")/../../.." && pwd)"
	set -- "$ROOT"/{yt-cluster,yt-cluster-lite,sge,rppd,etcd,schema_guard,signon}/target
fi
[ $# -gt 0 ] || { sed -n '2,16s/^# \{0,1\}//p' "$0"; exit 2; }
[[ "$DAYS" =~ ^[1-9][0-9]*$ ]] || { echo "prune.sh: PRUNE_DAYS is a number of days, 1 or more: $DAYS" >&2; exit 2; }

# stale <target dir>: the paths to delete, each ended by a NUL
stale() {
	local d
	find "$1" -maxdepth 4 -type d \( -name incremental -o -name build -o -name deps \) -prune -print0 2>/dev/null | while IFS= read -r -d '' d; do
		case "$d" in
			*/incremental) find "$d" -mindepth 1 -maxdepth 1 -type d -mtime +$((DAYS - 1)) -print0 ;;
			*/deps) find "$d" -maxdepth 1 -type f -atime +$((DAYS - 1)) -mtime +$((DAYS - 1)) -print0 ;;
			# every build there, without the ones a file of which was read or written since
			*/build) LC_ALL=C comm -z -23 \
				<(find "$d" -mindepth 3 -maxdepth 3 -type d -name fingerprint -printf '%P\0' | cut -z -d/ -f1,2 | LC_ALL=C sort -zu) \
				<(find "$d" -mindepth 3 -type f \( -atime -"$DAYS" -o -mtime -"$DAYS" \) -printf '%P\0' | cut -z -d/ -f1,2 | LC_ALL=C sort -zu) \
				| while IFS= read -r -d '' u; do printf '%s\0' "$d/$u"; done ;;
		esac
	done
}

gb() { awk -v k="${1:-0}" 'BEGIN { printf "%.1fG", k / 1048576 }'; }
for t in "$@"; do
	[ -d "$t" ] && [ ! -L "$t" ] || continue
	# only cargo's own: it marks each target directory it makes
	[ -f "$t/CACHEDIR.TAG" ] || { echo "prune.sh: $t: not a cargo target directory (no CACHEDIR.TAG), left alone" >&2; continue; }
	mapfile -d '' -t old < <(stale "$t")
	all="$(du -sk "$t" 2>/dev/null | cut -f1)"; gone=0
	if [ ${#old[@]} -gt 0 ]; then
		gone="$(printf '%s\0' "${old[@]}" | du -ck --files0-from=- 2>/dev/null | tail -1 | cut -f1)"
		[ "$SHOW" = 1 ] || printf '%s\0' "${old[@]}" | xargs -0 rm -rf --
	fi
	if [ "$SHOW" = 1 ]; then echo "$t: $(gb "$all"), of it $(gb "$gone") not used for $DAYS days (${#old[@]} builds and caches)"
	else echo "$t: $(gb "$all") -> $(gb "$(du -sk "$t" 2>/dev/null | cut -f1)") (${#old[@]} builds and caches not used for $DAYS days)"; fi
done
exit 0
