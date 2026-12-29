#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# One version: VERSION, yt-sqlite's and sqlpkg.json's agree (sqlpkg installs the release sqlpkg.json
# names). Each file that does not is listed, exit 1.
#   tools/one_version.sh            the files as they are (CI: .github/workflows/sqlite.yml)
#   tools/one_version.sh --staged   the files as the next commit has them (.githooks/pre-commit)
set -uo pipefail
cd "$(dirname "$(readlink -f "$0")")/.." || exit 2
case "${1:-}" in
	"") src() { cat -- "$1" 2>/dev/null; } ;;
	--staged) src() { git show ":$1" 2>/dev/null; } ;;
	*) sed -n '3,6s/^# \{0,1\}//p' "$0"; exit 2 ;;
esac

v="$(src VERSION | tr -d ' \r\n')"
[[ "$v" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "VERSION is \"$v\", not a version"; exit 1; }
bad=0
is() { # <file> <its version>
	[ "$2" = "$v" ] || { echo "$1 is ${2:-without a version}, VERSION is $v"; bad=1; }
}
is yt-sqlite/Cargo.toml "$(src yt-sqlite/Cargo.toml | tr -d '\r' | sed -n 's/^version *= *"\([^"]*\)".*/\1/p' | head -1)"
is sqlpkg.json "$(src sqlpkg.json | tr -d '\r' | sed -n 's/^ *"version" *: *"\([^"]*\)".*/\1/p' | head -1)"
[ "$bad" = 0 ] && echo "one version: $v"
exit "$bad"
