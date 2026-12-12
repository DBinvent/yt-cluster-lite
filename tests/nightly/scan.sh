#!/usr/bin/env bash
# The web scan of yui by hand, as a coverage run does it after its suites (nightly/coverage.sh yui):
# yui's unit tests measured, its instrumented image built on the docker host and started with a
# PostgreSQL, scanned by ZAP and Nuclei (HTTP only), stopped and its line counts read. Then the
# scan's badge and one message.
#
#   nightly/locked.sh nightly/scan.sh      # under the nightly's lock, as any suite by hand
#
# Written: nightly/logs/scan-<UTC time>/ (yui/: unit.lcov, e2e.lcov, scan/ with the scanners'
# reports and scan.json, their counts by severity); the badge, when REPO_DIR is set,
# REPO_DIR/paks/nightly/scan.svg (badge.py --scan) - the one dbinvent.com shows; the message
# through NOTIFY, a command given the message as its last argument (unset: printed, not sent).
# The settings from ../.env, as nightly.sh reads them: NIGHTLY_DOCKER_HOST (the docker host),
# REPO_DIR, YUI_SRC and INFRA_APT (default: the checkouts beside this one). A report: findings
# never make it fail; it fails when the scan or the measurement could not run.
set -uo pipefail
HERE="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
TESTS="$(cd "$HERE/.." && pwd)"
if [ -f "$TESTS/.env" ]; then
	_keep="$(export -p)"; set -a; . "$TESTS/.env"; set +a; eval "$_keep"; unset _keep
fi
[ -n "${NIGHTLY_DOCKER_HOST:-}" ] && export DOCKER_HOST="$NIGHTLY_DOCKER_HOST"
OUT="$HERE/logs/scan-$(date -u +%Y%m%d-%H%M%S)"
mkdir -p "$OUT" || exit 1

bash "$HERE/coverage.sh" yui "$OUT" 2>&1 | tee "$OUT/scan.log"; rc=${PIPESTATUS[0]}
json="$OUT/yui/scan/scan.json"
pct="$(grep -oP '^coverage_yui=\K.*' "$OUT/scan.log" | tail -1)"
if [ -s "$json" ]; then
	# coverage.sh's summary_yui= line: the test cases in all, then the counts; a scanner that did not run says so
	summary="$(grep -oP '^summary_yui=\K.*' "$OUT/scan.log" | tail -1)"
	msg="yui by hand: $summary${pct:+; yui coverage $pct% (its unit tests and the scan)}"
	if [ -n "${REPO_DIR:-}" ]; then
		python3 "$HERE/badge.py" --scan "$json" --yui "$OUT/yui/yui.yaml" --out "$REPO_DIR/paks/nightly/scan.svg" \
			|| echo "  WARN  scan: the badges not written"
		# its report beside them (nightly.sh does the same): report.html, ZAP's zap.html, scan.json
		if (dst="$REPO_DIR/paks/nightly/scan"; mkdir -p "$dst" || exit 1
			for f in report.html zap.html scan.json; do
				if [ -f "$OUT/yui/scan/$f" ]; then install -m 644 "$OUT/yui/scan/$f" "$dst/$f" || exit 1; fi
			done); then
			echo "report: $REPO_DIR/paks/nightly/scan/report.html"
		else
			echo "  WARN  scan: the report not written"
		fi
	else
		echo "  WARN  scan: no REPO_DIR - the badge not written"
	fi
else
	msg="yui web scan by hand: not run - $OUT/scan.log"; rc=1
fi
echo "$msg"
if [ -n "${NOTIFY:-}" ]; then
	# shellcheck disable=SC2086
	$NOTIFY "$msg" || echo "  WARN  scan: the message not sent"
else
	echo "  (NOTIFY unset: the message above not sent)"
fi
exit "$rc"
