#!/usr/bin/env bash
# SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
# [e2e] 50_e2e.sh - the free tier from sign-up to wipe - on one machine with Docker, a GitHub runner
# (.github/workflows/ytglobal.yml) or any other: what is DBinvent's and not published comes out of one image.
#
#   tests/ytglobal/e2e_image.sh <image>
#
# The image is the node (YTG_IMAGE) and holds, in /opt/ytg-e2e: bin/bo-server, the back office's server; bo/id,
# the sign-in service's sources and its test server; bin/sge.
# This repository's part is built before: yt-sqlite's extension (YT_SQLITE_EXT, else yt-sqlite/target/release).
# Needs: docker, node 22 and npm (the sign-in's packages, from npm), python3 with cryptography.
# YX_HOST: another docker host (user@host, by ssh) that holds the image; local (the default) - this machine.
# YTG_E2E_ADDR: this machine's address as a container reaches it - docker0's, or the one YX_HOST sees, unless it is set.
# YTG_LOGS: a directory for the node's log and the cells' when a line failed.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
IMAGE="${1:?the image: tests/ytglobal/e2e_image.sh <image>}"
for t in docker node npm python3; do command -v "$t" >/dev/null || { echo "e2e_image: no $t on this machine"; exit 2; }; done
python3 -c 'import cryptography, sqlite3; sqlite3.connect(":memory:").enable_load_extension(True)' \
	|| { echo "e2e_image: python3 needs cryptography, and a sqlite3 that loads extensions"; exit 2; }
export YX_HOST="${YX_HOST:-local}"
[ "$YX_HOST" = local ] || export DOCKER_HOST="ssh://$YX_HOST"
P="$(mktemp -d "${TMPDIR:-/tmp}/ytg-parts.XXXXXX")"
c="$(docker create "$IMAGE")"
docker cp -q "$c:/opt/ytg-e2e/." "$P/"
docker rm -v "$c" >/dev/null
echo "== the parts of $IMAGE, made $(docker image inspect -f '{{.Created}}' "$IMAGE" | cut -c1-16)"
(cd "$P/bo/id" && npm ci --no-audit --no-fund --loglevel=error)

export YTG_IMAGE="$IMAGE" YT_BO="$P/bo" YT_BO_BIN="$P/bin/bo-server" PATH="$P/bin:$PATH"
export YTG_E2E_NAME="${YTG_E2E_NAME:-ytg-e2e}"
if [ -z "${YTG_E2E_ADDR:-}" ]; then
	if [ "$YX_HOST" = local ]; then YTG_E2E_ADDR="$(ip -4 -o addr show docker0 | awk '{sub("/.*", "", $4); print $4; exit}')"
	else YTG_E2E_ADDR="$(ssh -o BatchMode=yes "$YX_HOST" 'echo "${SSH_CLIENT%% *}"')"; fi
	[ -n "$YTG_E2E_ADDR" ] || { echo "e2e_image: no address of this machine for the containers: set YTG_E2E_ADDR"; exit 2; }
	export YTG_E2E_ADDR
fi
# the run's own files, where the logs are taken from
TMPDIR="$P/run"; export TMPDIR; mkdir -p "$TMPDIR"
rc=0
"$HERE/50_e2e.sh" || rc=$?
if [ "$rc" != 0 ] && [ -n "${YTG_LOGS:-}" ]; then
	mkdir -p "$YTG_LOGS"
	docker logs "$YTG_E2E_NAME" > "$YTG_LOGS/node.log" 2>&1 || true
	# the cells' logs alone: the rest of the run's files hold its keys
	for f in "$TMPDIR"/ytg-e2e.*/c*/cell.log; do
		[ -s "$f" ] && cp "$f" "$YTG_LOGS/$(basename "$(dirname "$f")").log"
	done
fi
exit "$rc"
