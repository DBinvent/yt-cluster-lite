#!/usr/bin/env bash
# [topology] Fixture A: bring the cluster up, then run everything that exists.
#
# Split from run_all.sh because the two fixtures have different lifecycles -
# A is long-lived and B is torn down between SKV phases (PLAN.md §5).
#
# Failure policy is PLAN.md §4a: **record and carry on**. A red script does not
# stop the run, because one complete coverage picture is worth more than an
# early exit, and nothing here changes ytserv or ytctl mid-run.
cd "$(dirname "$0")"
LOG="${YX_LOG:-/tmp/yxtopo-run-a.log}"

# The 7-node fixture: the original six plus n7, whose PostgreSQL is reached
# over TCP so it can never be Main (membership.md, Forever-Spare) while staying
# a full etcd, rppd and queue member. It is in the ROSTER but not the quorum -
# `min_cluster_size` is 6, and a 7-node roster still forming a 6-node cluster
# is itself the assertion 24_db_local.sh makes.
#
# Seven is also what makes 23_split.sh meaningful: it partitions 4/3, an odd
# split with a genuine minority. Six partitions 3/3, where "both sides elected"
# and "neither did" look identical from either side.
export YX_NODES="${YX_NODES:-n1 n2 n3 n4 n5 n6 n7}"
export YX_AZ="${YX_AZ:-n1=top,n2=top,n3=east,n4=east,n5=west,n6=west,n7=west}"
export YX_TIER="${YX_TIER:-top=0,east=1,west=1}"
export YX_SPARE_NODES="${YX_SPARE_NODES:-n7}"

# [ytserv-all] The server-function scripts call Python functions, which only ytserv-all - the build
# with rppd - has; everything else runs on the regular ytserv. ../suites.txt says which scripts are
# which (its fixtures functions and topology), what a suite runs, and in what order.
#   YX_SUITE=<name>    that suite's scripts, on the build it needs: what the nightly and GitHub run
#   YX_GROUP           with no suite, by hand: all (the default: every suite's, on ytserv-all), py (the
#                      server-function ones, on ytserv-all) or regular (the rest, on the regular ytserv)
# Every script starts from the fixture's config and a restarted cluster (pre_case), so a suite needs
# nothing of another, and a script moves to another by its line in that file.
. ../suites.sh
export YX_GROUP="${YX_GROUP:-all}" YX_SUITE="${YX_SUITE:-}"
if [ -n "$YX_SUITE" ]; then
	case "${SUITE_FIXTURE[$YX_SUITE]:-}" in
		topology) YX_GROUP=regular ;;
		functions) YX_GROUP=py ;;
		*) echo "YX_SUITE=$YX_SUITE: not a suite of this fixture (../suites.txt)" >&2; exit 2 ;;
	esac
fi
case "$YX_GROUP" in
	all|py) export YX_SERVER_BIN=ytserv-all ;;
	regular) export YX_SERVER_BIN=ytserv ;;
	*) echo "YX_GROUP=$YX_GROUP: all, py or regular" >&2; exit 2 ;;
esac
scripts() { # what this run covers, in the list's order
	local s
	if [ -n "$YX_SUITE" ]; then echo "${SUITE_RUNS[$YX_SUITE]}"; return; fi
	for s in "${SUITE_NAMES[@]}"; do
		case "$YX_GROUP ${SUITE_FIXTURE[$s]}" in
			"all topology"|"all functions"|"py functions"|"regular topology") echo "${SUITE_RUNS[$s]}" ;;
		esac
	done
}

exec > >(tee -a "$LOG") 2>&1
echo "================================================================"
echo "fixture A  started $(date -Is)  ${YX_SUITE:+suite: $YX_SUITE  }group: $YX_GROUP, nodes on $YX_SERVER_BIN"
echo "================================================================"

rc=0
# Every test case starts clean and wiped (env.sh pre_case): its nodes running and
# ready, the fixture's config back, the WAL wiped and the cluster restarted - so a
# case that failed halfway cannot fail the next one too. Not before 10_up (which
# builds the fixture) or 05_gitsrv; YX_NO_PRECASE=1 skips it.
step() {
	echo
	echo "───────── $1 ─────────"
	case "$1" in
		# 12_ext_update.sh: a container of its own, no cluster - nothing to reset for it
		10_up.sh|05_gitsrv.sh|12_ext_update.sh) ;;
		*) [ "${YX_NO_PRECASE:-0}" = 1 ] || bash -c 'source ./env.sh; pre_case' ;;
	esac
	# [nightly] when it began on the docker host's clock, for its nodes' logs below
	local t0; t0="$(YX_NO_SWEEP=1 bash -c 'source ./env.sh; rh "date +%s"' 2>/dev/null | tail -1)"
	case "$t0" in ''|*[!0-9]*) t0="$(date +%s)" ;; esac
	local s0=$SECONDS
	if ./"$1"; then
		echo "── $1: PASS ($((SECONDS - s0)) s)"
	else
		echo "── $1: FAIL ($((SECONDS - s0)) s; recorded; continuing per PLAN.md §4a)"
		[ -z "${YX_FAIL_LOGS:-}" ] || YX_NO_SWEEP=1 bash -c 'source ./env.sh; save_node_logs "$0" "$1"' "$t0" "$1" || true
		rc=1
	fi
}

# Named scripts resume a run; no arguments means the whole sequence.
#
# Resumable because this is a long run on a shared box and it has twice been
# killed by unrelated memory pressure. The fixture is long-lived, so re-running
# `10_up.sh` after an interruption would throw away a healthy elected cluster to
# rebuild an identical one - and the destructive step is exactly the one not to
# repeat by reflex.
if [ $# -gt 0 ]; then
	echo "resuming: $*"
	for t in "$@"; do step "$t"; done
else
	# P7c - the destructive half. Recreates n1..n7 from the new image; a rebuilt
	# image does NOT reach a running container, which is why this and
	# 00_build.sh always go together.
	step 10_up.sh
	# in the list's order. 32_schema_change.sh is held out of every suite (2026-10-12, the owner's
	# call) until the TCP spare stops missing rows committed during a roll (its S7/S8 on n7); run it
	# by hand meanwhile, on a running fixture: ../nightly/locked.sh ./run_a.sh 32_schema_change.sh
	for t in $(scripts); do step "$t"; done
fi

echo
echo "================================================================"
echo "fixture A  finished $(date -Is)  rc=$rc"
echo "================================================================"
exit $rc
