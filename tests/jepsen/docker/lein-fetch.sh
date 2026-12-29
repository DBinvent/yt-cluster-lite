#!/usr/bin/env bash
# [lein-cache] Leiningen for the control image, run on the docker host by run.sh:
#
#   lein-fetch.sh OUT_DIR VERSION LEIN_SH_SHA256 LEIN_JAR_SHA256
#
# Puts lein and leiningen-VERSION-standalone.jar into OUT_DIR (the build context)
# from a copy kept on the docker host outside docker (~/.cache/yt-jepsen/lein-VERSION),
# so a rebuild needs no Codeberg: the host's image prune before an image build takes
# the layer cache, and Codeberg's downloads failed for a whole jepsen suite (nightly
# 2026-12-28, 17 builds in 16 minutes, curl 92). A missing copy comes from the earlier
# yt-jepsen-control image, else from Codeberg with retries; each file is kept only
# when its checksum matches (the Dockerfile checks them again).
set -euo pipefail
out="$1" v="$2" sh_sum="$3" jar_sum="$4"
jar="leiningen-$v-standalone.jar"
cache="${XDG_CACHE_HOME:-$HOME/.cache}/yt-jepsen/lein-$v"
good() {
	[ -f "$1/lein" ] && [ -f "$1/$jar" ] \
		&& echo "$sh_sum  $1/lein" | sha256sum -c --status - \
		&& echo "$jar_sum  $1/$jar" | sha256sum -c --status -
}
if ! good "$cache"; then
	mkdir -p "$cache"
	tmp="$(mktemp -d "$cache.XXXXXX")"
	if docker image inspect yt-jepsen-control >/dev/null 2>&1 \
		&& c="$(docker create yt-jepsen-control 2>/dev/null)"; then
		docker cp "$c:/usr/local/bin/lein" "$tmp/lein" >/dev/null 2>&1 || true
		docker cp "$c:/root/.lein/self-installs/$jar" "$tmp/$jar" >/dev/null 2>&1 || true
		docker rm -f "$c" >/dev/null 2>&1 || true
	fi
	if ! good "$tmp"; then
		get() { curl -fsSL --http1.1 --retry 8 --retry-all-errors --retry-delay 15 --max-time 300 -o "$2" "$1"; }
		get "https://codeberg.org/leiningen/leiningen/raw/tag/$v/bin/lein" "$tmp/lein"
		get "https://codeberg.org/leiningen/leiningen/releases/download/$v/$jar" "$tmp/$jar"
	fi
	good "$tmp" || { echo "Leiningen $v: no copy whose checksums match" >&2; exit 1; }
	mv -f "$tmp/lein" "$tmp/$jar" "$cache/"
	rmdir "$tmp"
fi
mkdir -p "$out"
cp "$cache/lein" "$cache/$jar" "$out/"
