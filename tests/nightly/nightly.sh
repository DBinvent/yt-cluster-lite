#!/usr/bin/env bash
# The nightly end-to-end run: test what changed, publish what passed.
#
#   nightly/nightly.sh                # what cron runs at 05:00 UTC
#   nightly/nightly.sh --dry-run      # say what a run would do, run nothing
#   nightly/nightly.sh --no-publish   # build and test only
#   nightly/nightly.sh --no-gha       # every suite here, none on GitHub (GHA_SUITES empty)
#   nightly/nightly.sh --suites "unit lxc"
#   nightly/nightly.sh --suites short # the short set: every suite but topo* and jepsen
#   nightly/nightly.sh --rerun-failed [<run id>] # only the failed suites of the newest run
#                                     # (or that one), the rest carried from it: see 4a
#   nightly/nightly.sh --coverage    # measure coverage this run (--no-coverage: not)
#   nightly/locked.sh <command...>    # anything else on the test hosts, under the same lock
#
# Another run in progress (the lock, nightly/state/nightly.lock), or no code
# change and no coverage due: exit 75 at once, nothing run, nothing appended, nothing sent.
# nightly/state/force (a line: why) runs it all the same - every suite, published when green -
# and goes once that run's suites have run [force]. nightly/state/gha-off (a line: why) runs every
# suite here, as --no-gha, until it is removed [gha-off].
#
# 1. Changes: a fingerprint of the .rs files of every watched repository - their
#    content, committed or not, tracked or not (ignored ones never) - against the
#    one the last run tested. A code change is a .rs change and nothing else: no
#    .rs change, no run - nothing built, nothing appended, no package, no message,
#    whatever was asked: no change, no run, no publish, no message - but for coverage
#    that is due (below), a run for that alone. This
#    repository is never watched: a change to a test is not a change to test.
# 2. Version: when the build in yt-cluster/ytctl/Cargo.toml (what ytctl --version
#    prints, 1.20.0) is the one last published, its patch is bumped - in the
#    working tree, uncommitted - and ytserv's version follows it: one number for
#    the package and the daemon. The deb carries only its major.minor (1.20):
#    each build of a release replaces the one before under the same name, in the
#    repository and on a node (apt install --reinstall).
# 3. Build: the extension for every PostgreSQL major, the release binaries, the
#    PostgreSQL 18 deb the suites install, the etcd example 93_etcd needs.
# 4. Suites (NIGHTLY_SUITES), each with its own log, its OK/PASS and FAIL lines
#    counted; a suite that exits non-zero with no FAIL line counts one failure.
#    Exit 77 is a skip: a suite whose outside service is not there (llm: the
#    model service) tested nothing - recorded as skipped, neither passed nor
#    failed, and it does not hold back the publish. A part of a suite not run (a
#    SKIP line in a suite that went on: mpp's round with the model) is said in
#    the report, not counted.
#    No suite takes an hour: one still going after SUITE_MAX_MIN (60) minutes is
#    hung - stopped with all it started here, and failed ([suite-max]).
#    unit: the workspace's tests, yt-cluster-lite's beside them, then only ytserv-all's
#    own tests - the rppd and bridge ones the plain ytserv has not ([unit-rppd]).
#    deps (owner, 2026-11-29; 2026-11-30): the owner's own projects YT builds from crates.io (found
#    in yt-cluster's Cargo.lock: etcd, diff-doc-rs, diff-data, marg, schema_guard, sge, shim ...),
#    with rppd, signon, ytproxy and ytcluster_ui (DEPS_REPOS) - are watched as YT's own code is, and
#    the unit tests of each one whose code changed run as a suite of its own, beside unit.
#    jepsen: four of jepsen/'s cases (jepsen/nightly_cases.sh) on YX_HOST, about
#    20 minutes - the ones that found most of jepsen/findings.md, judged as their
#    retests were, as a suite of its own.
#    ytglobal: YT global's free tier end to end (ytglobal/50_e2e.sh), its node on this run's deb,
#    its closed parts from their checkouts beside this one - without them skipped, said.
#    LANE_HOST set: three lanes at once, one suites.tsv - unit here, the only
#    suite this host runs; LANE_SUITES (topology, topology-py) on LANE_HOST; the rest, in turn,
#    on YX_HOST and RMC_SSH, lxc and migrate on LXC_SSH. LANE_HOST's images are built
#    where the rest's are and carried over; it builds nothing.
# 4a. --rerun-failed (owner, 2026-11-26): after a failed run, fixed - run again only the
#    suites it failed, and publish as a whole run would. The suites it passed are carried
#    into this run's suites.tsv (their log: that run's), so the totals are the whole
#    run's, never the rerun's alone; results.yaml marks each carried suite with
#    `from: <run>` and the note names the run. A run whose build failed has nothing to
#    carry: refused. A run whose suites all passed and a step after them failed (the release
#    build, the security gate, the codes, the publish) builds and tests nothing again: the
#    build and every suite carried, then the steps after them - the release that run built,
#    when it passed and its deb and rpm are still the ones it built, else the release again
#    (it builds and tests the workspace itself) - then the security gate, the codes, the
#    publish [rerun-steps].
# 5. Every suite passed (and NIGHTLY_PUBLISH=1): the release build - every glibc
#    target, EL9, musl, the extension - then the security gate (security.sh
#    security_gate: Trivy on the crates and on an image of this deb, cargo audit,
#    unsafe code - a HIGH or CRITICAL finding with a fix publishes nothing), then the
#    deb into the apt repository, the
#    EL9 rpm into REPO_DIR/yum/el9, the tarball of the static (musl) binaries into
#    REPO_DIR/paks (ytcluster_dist/build_tgz.sh), and the image dbinvent/yt
#    (ytcluster_dist/docker/publish.sh: built from the deb as apt serves it). sge is
#    neither built nor published here, nor its SBOMs written: it is a product of its
#    own (owner, 2026-10-31), watched only as the library ytserv links. A failed
#    build publishes nothing; a failed step stops the ones after it.
#    What a step replaces under the same URL - the deb (its name carries only
#    major.minor), its .sig, yum's index, the *-latest tarballs - is purged from
#    the CDN's edge after it (CF_ZONE_ID, CF_PURGE_TOKEN in .env:
#    nightly/cf-purge-token.sh): with no token that purges at the publish, nothing
#    is published. .env is read again at each purge: a token set up while a run is
#    under way counts.
# 6. The run is appended to nightly/results.yaml, oldest first: a page shows it
#    newest first by reading the list in reverse.
# 7. A run that published (a promotion) renews the badges dbinvent.com shows:
#    drawn from its entry (nightly/badge.py: shields.io renders the SVGs) into
#    REPO_DIR/paks/nightly/badge.svg and coverage.svg - served by the apt host under
#    https://apt.dbinvent.com/paks/nightly/, on the page within ten minutes, no push -
#    and nightly/coverage.md, the table behind the coverage badge. A green run for
#    coverage alone draws them too: the nightly badge comes out the same, from the
#    same promotion. Beside it the regular ytserv's own badge (nightly/safety_badge.py):
#    cargo audit over ytserv's tree, and its own crates compiled with unsafe code
#    forbidden - REPO_DIR/paks/nightly/ytserv-safety.svg, renewed the same way.
#    Any other run leaves the badges as they are. NIGHTLY_PUSH=1 commits results.yaml (and
#    nightly/coverage.yaml, coverage.md) and pushes them - the history on GitHub - on main
#    and only when no other commit is waiting to be pushed; otherwise they wait
#    for a hand push.
# 8. Last, what a release would stop at: publish.sh yt's checks alone (PUBLISH_SH,
#    default publish.sh beside the projects; no -y - its steps 1 to 4, their pulls
#    included: nothing committed, pushed, published or sent), its output into
#    BLOCKED_MD (default yt_blocked.md beside the projects), its BLOCKED lines first:
#    whoever watches that file fixes what blocks. No publish.sh there, nothing run.
#
# Coverage comes after the release (owner, 2026-11-05: not a priority): a night with new
# code runs plain, and the first night without any measures, when nightly/coverage.yaml is
# missing, lists fewer suites than a whole run, or is outdated: the newest run was all ok
# (every suite passed, or it published) and tested other sources than the last measurement
# (state/coverage.fp). So the coverage badge is a day late at best. That is a run for
# coverage alone, on the sources already tested and without the suites whose counts nothing
# collects, and it publishes nothing; if the instrumented build fails it stops there.
# --coverage by hand measures in a run with new code too: it is tested on the instrumented
# package and published as usual if green; if it fails, those sources count as not tested,
# and the next night runs them plain: the instrumented build can fail what the plain one passes,
# and that must not cost the release. Only a measurement in a green run counts, and a
# partial one (--coverage --suites, add --no-publish) never replaces a whole one: a suite
# that died early must not lower the figure. Such a run builds an instrumented
# ytserv and ytctl into a second package (nightly/coverage.sh) that every suite
# installs in place of the plain one, runs the unit tests under cargo llvm-cov,
# collects each suite's counts from its docker volume (lxc: from the container)
# and writes nightly/coverage.yaml plus a `coverage:` percent in its results.yaml
# entry; the per-file report stays in the run's logs. One try per sources: a measurement
# that did not leave a whole file is not tried again for them (state/coverage.tried.fp)
# unless asked with --coverage. Deleting coverage.yaml has the next night without new code
# measure again, unless that is what just failed.
#
# Settings: ../.env (see ../env.example). State (fingerprints, what was
# published) in nightly/state/, logs in nightly/logs/<run>/ - neither committed.
set -uo pipefail
export PATH="$HOME/.cargo/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export LANG=C.UTF-8
# cron sets LOGNAME, not USER - and rppd's default connection is $USER@$USER: under
# cron it fell back to `postgres` and 19 ytserv unit tests failed on peer auth
export USER="${USER:-$(id -un)}"

HERE="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
TESTS="$(cd "$HERE/.." && pwd)"
# the purge token and the zone from the environment, not .env: kept as they are (cf_purge)
CF_FROM_ENV="${CF_PURGE_TOKEN:+1}"; CF_ZONE_FROM_ENV="${CF_ZONE_ID:+1}"
if [ -f "$TESTS/.env" ]; then
	_keep="$(export -p)"; set -a; . "$TESTS/.env"; set +a; eval "$_keep"; unset _keep
fi
GIT_ROOT="$(cd "$TESTS/../.." && pwd)"   # the projects root: the tests are yt-cluster-lite/tests
YT_PGXT="${YT_PGXT:-$GIT_ROOT/yt-cluster}"
# the public repo beside it: the extension (ytpgc) and the protos' crate ytct builds with
YT_LITE="${YT_LITE:-$GIT_ROOT/yt-cluster-lite}"
export YT_LITE
# [license] DBinvent's suites run with no limits (billing D35): the test license (../license.sh) - the
# file YT_TEST_LICENSE_FILE, signed before each run - handed to every suite as YT_TEST_LICENSE, and to
# the rmc lane's ssh host as YT_TEST_LICENSE_B64; none: the suites run limited, and that is said
. "$TESTS/license.sh"
YT_TEST_LICENSE="$(yt_test_license)"
export YT_TEST_LICENSE
if [ -n "$YT_TEST_LICENSE" ]; then
	echo "  the test license: until $(printf '%s\n' "$YT_TEST_LICENSE" | sed -n "s/^ *until: *['\"]\{0,1\}\([0-9-]*\).*/\1/p" | head -1)"
else
	echo "  WARN  no test license (YT_TEST_LICENSE, YT_TEST_LICENSE_FILE): the suites run limited"
fi
DIST="${DIST:-$GIT_ROOT/ytcluster_dist}"
INFRA_APT="${INFRA_APT:-$GIT_ROOT/infra_apt}"
REPO_DIR="${REPO_DIR:-}"   # the apt repository root, yum/el9 under it: .env
GPG_KEY="${GPG_KEY:-D9988976429AE53380B9E08C47C722E2BC8094E8}"
PUBLIC_APT="${PUBLIC_APT:-https://apt.dbinvent.com}"   # the apt host, as the internet reaches it
# the edge's copies of what a publish replaced (purge_edge): .env; the token stays
# in this shell, no suite needs it. A publish needs it: with no token that purges,
# it replaces nothing (purge_ready)
CF_ZONE_ID="${CF_ZONE_ID:-}"
CF_PURGE_TOKEN="${CF_PURGE_TOKEN:-}"; export -n CF_PURGE_TOKEN
RMC_SSH="${RMC_SSH:-}"
RMC_DIR="${RMC_DIR:-rmc-run}"
# [lanes] LANE_HOST: a second docker host, an ssh target. The suites of LANE_SUITES
# (default topology and topology-py, fixture A's two halves - together as long as
# the rest) run there in a lane of their own, beside the rest on YX_HOST and
# RMC_SSH, and unit runs in a third, here: the one suite this host runs. LANE_HOST's
# images are built where the rest's are and carried over (docker save | docker
# load, topology/env.sh ship_image): nothing is built on it. Only suites whose
# images can be carried: topology, topology-py and the rmc layouts (topo,
# topo-faults, topo-membership, rmc). Empty: every suite in turn.
# topology-py alone on the other docker host (LANE_SUITES=topology) adds its
# length to the rest's lane: move rmc layouts here to even them up.
LANE_HOST="${LANE_HOST:-}"
LANE_SUITES="${LANE_SUITES:-topology topology-py}"
# [split] fixture A's regular group in four parts, each a suite of its own (topology/run_a.sh
# YX_PART), and jepsen's cases in two (jepsen/nightly_cases.sh JEPSEN_CASES): a failed part reruns
# alone, and the parts can go to lanes of their own (yt-cluster TODO 1). The names they had -
# topology, jepsen - still stand for all their parts: in --suites, NIGHTLY_SUITES, LANE_SUITES,
# and an earlier run's rows for --rerun-failed
TOPOLOGY_PARTS="topology-1 topology-2 topology-3 topology-4"
JEPSEN_PARTS="jepsen-1 jepsen-2"
expand_suites() { # <list>: topology and jepsen as their parts
	local s out=""
	for s in $1; do
		case "$s" in
			topology) out="${out:+$out }$TOPOLOGY_PARTS" ;;
			jepsen) out="${out:+$out }$JEPSEN_PARTS" ;;
			*) out="${out:+$out }$s" ;;
		esac
	done
	echo "$out"
}
LANE_SUITES="$(expand_suites "$LANE_SUITES")"
# [gha] GHA_SUITES: the suites yt-cluster-lite's GitHub Actions runs (.github/workflows/suites.yml),
# a job each, all at once, beside the lanes here: this run's deb, an unreleased candidate, in the
# image dbinvent/yt:nightly on Docker Hub ([nightly-tag], gha_start), the workflow started with the
# image's digest and the deb's sha256 and waited for (GHA_WAIT_MIN); each job's log is its suite's log here, counted as
# a suite's is. They need a yt-cluster package, Docker and the public repositories alone. Empty
# (or --no-gha): every suite here, as before; a coverage run keeps them here (its counts come from
# the nodes), and so does a GitHub lane that does not get going ([gha-here])
GHA_SUITES="${GHA_SUITES-topology-1 topology-2 topology-3 topology-4 topology-py hier topo topo-faults topo-membership rmc}"
GHA_REPO="${GHA_REPO:-DBinvent/yt-cluster-lite}"
GHA_WAIT_MIN="${GHA_WAIT_MIN:-180}"
in_gha() { case " $GHA_SUITES " in *" $1 "*) [ -n "$1" ] ;; *) false ;; esac; }
if [ -n "$LANE_HOST" ] && { [ -z "$RMC_SSH" ] || [ "${YX_HOST:-local}" = local ]; }; then
	echo "LANE_HOST set without RMC_SSH and YX_HOST, where its images are built - one lane" >&2
	LANE_HOST=""
fi
for _s in $LANE_SUITES; do
	case "$_s" in topology-[1-9]|topology-py|topo|topo-faults|topo-membership|rmc) ;;
		*) echo "LANE_SUITES: $_s cannot run on LANE_HOST - it stays with the rest" >&2 ;; esac
done; unset _s
in_lane() {
	[ -n "$LANE_HOST" ] || return 1
	case "$1" in topology-[1-9]|topology-py|topo|topo-faults|topo-membership|rmc) ;; *) return 1 ;; esac
	case " $LANE_SUITES " in *" $1 "*) true ;; *) false ;; esac
}
# [lanes] LXC_SSH: the host the lxc suite's LXD container runs on - an ssh target,
# its scripts and the build's files copied there (s_lxc); empty: here
LXC_SSH="${LXC_SSH:-}"
# topology-py: fixture A's server-function scripts, on ytserv-all (the build with
# Python functions); topology: the rest of it, on the regular ytserv
# [deps] the projects s_deps unit-tests when their code changed; the watch list names them too:
# the owner's own projects (an origin at github.com/DBinvent or /vkrinitsyn) whose crates YT takes
# from crates.io - found in yt-cluster's Cargo.lock, so a new one is never left out - with rppd and
# signon, and ytproxy and ytcluster_ui, which the packages ship beside ytserv (owner, 2026-11-30)
DEPS_FIXED="etcd rppd diff-doc-rs diff-data signon ytproxy ytcluster_ui"
own_deps() {
	python3 - "$GIT_ROOT" "$YT_PGXT/Cargo.lock" "$(basename "$TESTS")" <<'PY' 2>/dev/null || true
import os, re, subprocess, sys, tomllib
root, lock, tests = sys.argv[1], sys.argv[2], sys.argv[3]
used = {p["name"] for p in tomllib.load(open(lock, "rb"))["package"] if p.get("source", "").startswith("registry+")}
claimed = set()   # a crate counts once: its first project, not a second clone of it
for d in sorted(os.listdir(root)):
    top = os.path.join(root, d)
    if d == tests or not os.path.exists(os.path.join(top, ".git")):
        continue
    url = subprocess.run(["git", "-C", top, "remote", "get-url", "origin"], capture_output=True, text=True).stdout
    if not re.search(r"github\.com[:/](DBinvent|vkrinitsyn)/", url, re.I):
        continue
    names = set()
    for dirpath, dirs, files in os.walk(top):
        dirs[:] = [x for x in dirs if x not in ("target", "node_modules", ".git") and dirpath.count(os.sep) - top.count(os.sep) < 2]
        if "Cargo.toml" in files:
            try:
                names.add(tomllib.load(open(os.path.join(dirpath, "Cargo.toml"), "rb")).get("package", {}).get("name"))
            except Exception:
                pass
    mine = (names & used) - claimed
    if mine:
        claimed |= mine
        print(d)
PY
}
DEPS_REPOS="${DEPS_REPOS:-$( { echo $DEPS_FIXED; own_deps; } | tr ' ' '\n' | grep -v '^$' | sort -u | tr '\n' ' ')}"
ALL_SUITES="unit deps $TOPOLOGY_PARTS topology-py hier lxc migrate llm mpp topo topo-faults topo-membership rmc ytglobal $JEPSEN_PARTS pgbench-m2m"
# [short] the short set (owner, 2026-11-09): every suite but topo* and jepsen - `--suites short`;
# it publishes when every suite of it passed, as a whole run does
SHORT_SUITES="unit deps hier lxc migrate llm mpp rmc ytglobal"
# [tui] ytctl's TUI is tested apart from the nightly (owner, 2026-11-09): yt-pgxt's
# ytctl/tests/tui_test.sh, a suite per feature. Here ytctl's unit tests (unit) and its simple
# use (lxc: install with --batch, purge, reinstall) only
# suites a coverage measurement does not count, whose counts nothing collects: migrate
# installs the package as an operator does, and jepsen's nodes run it in an image of
# their own - asking for them would have every night measure again, since no measurement
# can list them; ytglobal's node runs a ytserv of its own build
COV_EXEMPT="migrate deps ytglobal $JEPSEN_PARTS pgbench-m2m"
NIGHTLY_SUITES="$(expand_suites "${NIGHTLY_SUITES:-$ALL_SUITES}")"
NIGHTLY_PUBLISH="${NIGHTLY_PUBLISH:-1}"
# Where the builds' containers run (the extension, the glibc/EL9/musl targets):
# a docker daemon by DOCKER_HOST syntax - ssh://<host> to keep them off this host.
# Empty: this host's own. Every build here uses build contexts and `docker cp`,
# never a bind mount, so a remote daemon builds the same thing.
NIGHTLY_DOCKER_HOST="${NIGHTLY_DOCKER_HOST:-}"
if [ -n "$NIGHTLY_DOCKER_HOST" ]; then export DOCKER_HOST="$NIGHTLY_DOCKER_HOST"; else unset DOCKER_HOST; fi
STATE="$HERE/state"
RESULTS="$HERE/results.yaml"
mkdir -p "$STATE" "$HERE/logs"

COVERAGE_FILE="$HERE/coverage.yaml"
COVERAGE=auto; COV_ASKED=0
DRY=0; ARGS="$*"; RERUN_FROM=""; RERUN=0; RERUN_STEPS=""; REL_CARRIED=0
while [ $# -gt 0 ]; do
	case "$1" in
		--dry-run) DRY=1; shift ;;
		--rerun-failed) RERUN=1; shift
			case "${1:-}" in [0-9]*-[0-9]*) RERUN_FROM="$1"; shift ;; esac ;;
		--no-publish) NIGHTLY_PUBLISH=0; shift ;;
		--no-gha) GHA_SUITES=""; shift ;;
		--suites) NIGHTLY_SUITES="$(expand_suites "$2")"; [ "$2" = short ] && NIGHTLY_SUITES="$SHORT_SUITES"; shift 2 ;;
		--coverage) COVERAGE=1; COV_ASKED=1; shift ;;
		--no-coverage) COVERAGE=0; shift ;;
		-h|--help) sed -n '2,/^set -uo/{/^set -uo/d;s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
		*) echo "unknown argument: $1" >&2; exit 2 ;;
	esac
done
# [gha-off] nightly/state/gha-off (a line: why): every suite here, as with --no-gha. GitHub is the
# default; Claude sets it only when the GitHub lane failed for some reason, and reruns them all here.
# Kept until removed by hand
GHA_OFF=""
[ -e "$STATE/gha-off" ] && [ -n "$GHA_SUITES" ] && { GHA_OFF="$(head -1 "$STATE/gha-off" 2>/dev/null)"; GHA_SUITES=""; GHA_OFF="${GHA_OFF:-set}"; }

# [rerun] 4a: the run to carry from - the newest with a suites.tsv, or the one named - and
# the suites it failed, in the nightly's own order
if [ "$RERUN" = 1 ]; then
	[ -n "$RERUN_FROM" ] || RERUN_FROM="$(for d in "$HERE"/logs/*/; do
		[ -s "$d/suites.tsv" ] && basename "$d"; done | sort | tail -1)"
	FROM_ROWS="$HERE/logs/$RERUN_FROM/suites.tsv"
	[ -n "$RERUN_FROM" ] && [ -s "$FROM_ROWS" ] || { echo "--rerun-failed: no run with a suites.tsv${RERUN_FROM:+ ($RERUN_FROM)}" >&2; exit 2; }
	if awk -F'\t' '$1=="build" && $5=="fail" {f=1} END {exit !f}' "$FROM_ROWS"; then
		echo "--rerun-failed: $RERUN_FROM's build failed - nothing to carry, run the whole nightly" >&2; exit 2
	fi
	_failed=""
	# a row of a run before the split (topology, jepsen) fails all its parts
	for _s in $ALL_SUITES; do
		_was="$_s"; case "$_s" in topology-[1-9]) _was=topology ;; jepsen-[1-9]) _was=jepsen ;; esac
		awk -F'\t' -v n="$_s" -v was="$_was" '($1==n || $1==was) && $5=="fail" {f=1} END {exit !f}' "$FROM_ROWS" && _failed="${_failed:+$_failed }$_s"
	done; unset _was
	# [rerun-steps] no suite failed, a step after them did: nothing built or tested again, the
	# steps from the failed one on (2026-12-10: a wrong path in the codes step cost a whole
	# release build and a unit run, its own release's files cleared by that build's cargo clean)
	[ -z "$_failed" ] && RERUN_STEPS="$(awk -F'\t' '$1 ~ /^(release|security-gate|codes|publish)$/ && $5=="fail" {print $1}' "$FROM_ROWS" | tr '\n' ' ')"
	RERUN_STEPS="${RERUN_STEPS% }"
	[ -n "$_failed$RERUN_STEPS" ] || { echo "--rerun-failed: $RERUN_FROM failed no suite and no step" >&2; exit 2; }
	[ -n "$RERUN_STEPS" ] && COVERAGE=0
	NIGHTLY_SUITES="$_failed"; unset _failed _s
fi

# One run at a time, on this host: the suites share one docker host, and two runs
# there tear down each other's clusters (2026-10-10: a manual run's rmc suite
# recreated the containers under another run's topo T6, and both reports were
# garbage). A run that finds the lock held does nothing at all - no build, no
# results.yaml entry, no Telegram message (cron skips the sender on exit 75) - and
# says who holds it. It has nothing to wait for either: whatever it would test,
# the running one is testing. nightly/locked.sh takes the same lock for a suite
# run by hand. A dry run changes nothing and takes no lock.
# [hold] nightly/state/hold (owner, 2026-11-26): while it exists no run starts - exit 75, as a
# busy lock gives (cron keeps the run's arguments and sends nothing). Its first line says why;
# removing it releases the nightly.
HOLD="$STATE/hold"
if [ "$DRY" != 1 ] && [ -e "$HOLD" ]; then
	echo "$(date -u +%FT%TZ) not run: held - $(head -1 "$HOLD" 2>/dev/null)" >&2
	exit 75
fi
LOCK="$STATE/nightly.lock"
exec 9>> "$LOCK"
if [ "$DRY" != 1 ] && ! flock -n 9; then
	echo "$(date -u +%FT%TZ) not run: another run holds $LOCK - $(cat "$LOCK.who" 2>/dev/null || echo unknown)" >&2
	exit 75
fi
[ "$DRY" = 1 ] || echo "nightly.sh pid $$ since $(date -u +%FT%TZ) ${ARGS:-(cron)}" > "$LOCK.who"
# [build-lock] /tmp/nightly.lock while this run goes, for the LAN at http://<this host>/build
# (nginx serves the file): a job on a docker host - a CI runner's - waits while it is there and
# the run is busy. Its lines: who, since when, and the docker hosts this run uses (for
# nightly/build-lock.sh, cron every 10 minutes, which takes it away once nothing of the
# nightly runs, after a run that could not). Gone at this run's end
BUILD_LOCK=/tmp/nightly.lock
build_lock_hosts() {
	local h out=" "
	for h in "${NIGHTLY_DOCKER_HOST#ssh://}" "${YX_HOST:-}" "${LANE_HOST:-}" "${RMC_SSH:-}" "${LXC_SSH:-}"; do
		case "$h" in "" | local | unix:* | tcp:* | */*) continue ;; esac
		case "$out" in *" $h "*) ;; *) out+="$h " ;; esac
	done
	echo "${out# }"
}
if [ "$DRY" != 1 ]; then
	( umask 022; printf 'nightly.sh pid %s since %s %s\nhosts: %s\n' "$$" "$(date -u +%FT%TZ)" "${ARGS:-(cron)}" \
		"$(build_lock_hosts)" > "$BUILD_LOCK" )
	trap 'mv -f "$BUILD_LOCK" "$BUILD_LOCK.done" 2>/dev/null' EXIT
fi

now()  { date -u +%FT%TZ; }
secs() { date +%s; }
say()  { echo "$(date -u +%T) $*"; }

# ── 1. what changed ─────────────────────────────────────────────────────────────
watch_list() {
	if [ -n "${NIGHTLY_WATCH:-}" ]; then echo "$NIGHTLY_WATCH"; return; fi
	{
		echo yt-cluster
		# --filter-platform: unfiltered, the resolve also wants other platforms' crates
		# (macOS core-foundation) that no Linux build ever fetched, so --offline failed
		# and rppd, sge and diff-doc-rs silently fell off this list
		(cd "$YT_PGXT" && timeout 300 cargo metadata --format-version 1 --offline \
			--filter-platform "$(rustc -vV | sed -n 's/^host: //p')" 2>/dev/null) | python3 -c '
import json, os, subprocess, sys
try: m = json.load(sys.stdin)
except Exception: sys.exit(0)
for p in m["packages"]:
    if p["source"] is None:
        d = os.path.dirname(p["manifest_path"])
        r = subprocess.run(["git", "-C", d, "rev-parse", "--show-toplevel"], capture_output=True, text=True).stdout.strip()
        print(os.path.basename(r or d))'
		# [deps] the projects YT takes from crates.io: a change of their code is a run (s_deps)
		echo $DEPS_REPOS ytcluster_dist infra_apt
	} | tr ' ' '\n' | grep -v '^$' | sort -u | tr '\n' ' '
}

# fp <repo dir> [dir...]: the content of every .rs file under the repository (or
# under the dirs given) - committed or not, tracked or not, ignored ones never.
# Only code counts: a doc, a script, a Cargo.toml version bump changes nothing.
# Sorted in the C locale, whatever the caller's: cron runs in it, and a run by hand
# from a UTF-8 shell sorted the same files another way - another fingerprint for the
# same code, a change the next cron run would see (2026-10-27).
fp() {
	local d="$1"; shift
	[ -e "$d/.git" ] || { echo "absent"; return; }
	local specs=() p
	if [ $# -eq 0 ]; then specs=(':(glob)**/*.rs'); else for p in "$@"; do specs+=(":(glob)$p/**/*.rs"); done; fi
	# [tests] the suites are yt-cluster-lite/tests: lite's code is watched, its tests/ never (a
	# suite's change is no code change to test, as in the yt-cluster-tests repository before)
	[ "$(cd "$d" && pwd -P)" = "$(cd "$TESTS/.." && pwd -P)" ] && specs+=(':(exclude,glob)tests/**')
	(cd "$d" && git ls-files -co --exclude-standard -z -- "${specs[@]}" 2>/dev/null \
		| LC_ALL=C sort -zu | xargs -0 -r sha256sum 2>/dev/null) | sha256sum | cut -c1-16
}
short_rev() { # <repo dir>: the commit, +dirty when the working tree differs from it
	local d="$1" r
	r=$(git -C "$d" rev-parse --short HEAD 2>/dev/null) || { echo "absent"; return; }
	if [ -n "$(git -C "$d" status --porcelain 2>/dev/null | head -1)" ]; then echo "$r+dirty"; else echo "$r"; fi
}
fingerprints() { local r; for r in $WATCH; do echo "$r $(fp "$GIT_ROOT/$r")"; done; }

WATCH="$(watch_list)"
CUR="$(fingerprints)"
LAST="$(cat "$STATE/tested.fp" 2>/dev/null)"
CHANGED="$(join -a1 <(sort <<< "$CUR") <(sort <<< "$LAST") 2>/dev/null | awk 'NF < 3 || $2 != $3 {print $1}' | tr '\n' ' ')"
# [security-gate] a run the gate stopped goes again, its sources changed or not
# (security_step, below): a full run, as any - the build is the one it publishes
[ -z "$CHANGED" ] && [ -f "$STATE/gate.blocked" ] && CHANGED="security-gate"
# [rerun] --rerun-failed runs its failed suites whatever the sources (owner, 2026-11-29): their fix
# may be in the test repository or a test's image, which the .rs fingerprint does not watch
[ -z "$CHANGED" ] && [ "$RERUN" = 1 ] && CHANGED="--rerun-failed"
# [force] nightly/state/force: sources already tested - a failed run marks them
# tested too - run again by the next run, cron's or by hand, as a changed one: every suite it is
# asked for, every dep's unit tests, published when green. Its first line says why. Removed once
# that run's suites have run (with tested.fp, below): a run stopped before then leaves it in place
FORCE=0
[ -z "$CHANGED" ] && [ -e "$STATE/force" ] && { FORCE=1; CHANGED="force"; }
TRIGGER=changes
# coverage: measured when it is due (Coverage, above); one that did not leave a whole
# file is not tried again on its own for these same sources
COV_TRIED="$(cat "$STATE/coverage.tried.fp" 2>/dev/null)"
cov_whole() { # coverage.yaml (or the file given) is there and measured every suite
	local have s
	have=" $(grep -m1 '^suites:' "${1:-$COVERAGE_FILE}" 2>/dev/null | cut -d: -f2- | tr -d '[]",') "
	# one measured before fixture A was split in two lists topology for both halves, and one
	# before its regular group was split in parts lists topology for them all
	case "$have" in *" topology-py "*) ;; *" topology "*) have="$have topology-py " ;; esac
	case "$have" in *" topology "*) have="$have $TOPOLOGY_PARTS " ;; esac
	for s in $ALL_SUITES; do case " $COV_EXEMPT $have" in *" $s "*) ;; *) return 1 ;; esac; done
}
# the newest run was all ok, and tested other sources than the last measurement: new code
# passed since then (owner, 2026-11-05). By the sources, not the build: one build number
# stands for every run until it is published. All ok: every suite passed, or it published -
# a green run of a few suites by hand vouches for nothing
cov_outdated() {
	local entry s
	entry="$(tac "$RESULTS" 2>/dev/null | sed '/^- run/q')"
	grep -q '^  result: pass$' <<< "$entry" || return 1
	if ! grep -q '^  published: {' <<< "$entry"; then
		for s in $ALL_SUITES; do grep -q "^    - {name: \"$s\", .*result: pass}" <<< "$entry" || return 1; done
	fi
	[ "$(cat "$STATE/coverage.fp" 2>/dev/null)" != "$(cat "$STATE/tested.fp" 2>/dev/null)" ]
}
cov_why() { # why this run measures, for the log
	[ -f "$COVERAGE_FILE" ] || { echo " ($(basename "$COVERAGE_FILE") missing)"; return 0; }
	cov_whole || { echo " (the last one was partial)"; return 0; }
	cov_outdated && echo " (outdated: new code passed since the last one)"
	return 0
}
if [ "$COVERAGE" = auto ]; then
	# measured on its own only by a run of every suite, and until one has: a
	# partial measurement (--coverage --suites ...) stands in its file until then
	COVERAGE=0
	if [ -z "$CHANGED" ] && [ "$NIGHTLY_SUITES" = "$ALL_SUITES" ] && [ "$COV_TRIED" != "$CUR" ] && { ! cov_whole || cov_outdated; }; then COVERAGE=1; fi
fi
# no code change, no run - exit 75, which cron's Telegram sender skips - unless coverage
# is due: then a run for that alone, on the sources already tested, publishing nothing
if [ -z "$CHANGED" ]; then
	if [ "$COVERAGE" != 1 ]; then
		say "no .rs change since the last tested run in: $WATCH - nothing run, published or sent"; exit 75
	fi
	TRIGGER=coverage; NIGHTLY_PUBLISH=0
	# the sources are tested: only the suites that count towards the figure
	_kept=""
	for _s in $NIGHTLY_SUITES; do case " $COV_EXEMPT " in *" $_s "*) ;; *) _kept="${_kept:+$_kept }$_s" ;; esac; done
	NIGHTLY_SUITES="$_kept"; unset _kept _s
fi

# ── 2. the version ──────────────────────────────────────────────────────────────
cargo_version() { grep -m1 -oP '(?<=^version = ")[^"]+' "$1"; }
bump_patch() { # <Cargo.toml>
	local v n; v="$(cargo_version "$1")"; n="${v%.*}.$(( ${v##*.} + 1 ))"
	sed -i "0,/^version = \"$v\"/s//version = \"$n\"/" "$1"; echo "$n"
}
# the package and the repository codename are both yt-cluster since 2026-10-18
published_deb() { reprepro -b "$REPO_DIR" list yt-cluster 2>/dev/null | awk '$2 == "yt-cluster" {print $NF; exit}'; }
# [deb-version] the file the repository keeps for it: one version stands for every
# build of a release, so the version it lists does not tell which build it holds
pool_deb() { reprepro -b "$REPO_DIR" --list-format '${$fullfilename}\n' list yt-cluster yt-cluster 2>/dev/null | head -1; }
DEB_V="$(cargo_version "$YT_PGXT/ytctl/Cargo.toml")"
PKG_V="${DEB_V%.*}"   # [deb-version] the package's version: major.minor
YTS_V="$(cargo_version "$YT_PGXT/ytserv/Cargo.toml")"
PUB_V="$(published_deb)"
# the build last published (written by the publish below): the repository's
# major.minor cannot say whether this build is a new one
LAST_V="$(cat "$STATE/published.version" 2>/dev/null)"
BUMPED=false
NEED_BUMP=0
if [ "$TRIGGER" != coverage ] && [ -n "$LAST_V" ] && dpkg --compare-versions "$DEB_V" le "$LAST_V"; then NEED_BUMP=1; fi

say "== nightly $(now): $TRIGGER - changed: ${CHANGED:-none} (watching: $WATCH)"
[ "$FORCE" = 1 ] && say "   [force] state/force: $(head -1 "$STATE/force" 2>/dev/null) - run as changed"
[ -n "$GHA_OFF" ] && say "   [gha-off] state/gha-off: $GHA_OFF - every suite here"
say "   deb $PKG_V, build $DEB_V (published: ${PUB_V:-none}, build ${LAST_V:-none}), ytserv $YTS_V; suites: ${NIGHTLY_SUITES:-none - the steps from the failed one: $RERUN_STEPS}${LANE_HOST:+ (lanes: unit here, ${LANE_SUITES} on $LANE_HOST)}${LXC_SSH:+, lxc on $LXC_SSH}; publish: $NIGHTLY_PUBLISH; coverage: $( [ "$COVERAGE" = 1 ] && echo "measured$(cov_why)" || echo no)"
# [deb-version] cf_purge <url>...: Cloudflare's copies of these URLs dropped (purge
# by URL) - with CF_ZONE_ID and CF_PURGE_TOKEN (an API token: Zone - Cache Purge -
# Purge, on dbinvent.com) from .env. Asked again (PURGE_ONCE unset) for about five minutes while the API
# does not answer, fails (5xx) or holds back (429): a file replaced and not purged is
# held at the edge a day; a refusal (4xx) is not asked again (review of 2026-10-27).
# 0, or 1 with PURGE_WHY (what the API or curl answered: the log) and PURGE_SHORT
# (the same in a few words of ours, none of Cloudflare's: the run's note, which is
# committed). The token goes to curl on stdin, never on a command line.
cf_purge() {
	PURGE_WHY=""; PURGE_SHORT=""
	# as .env has it now, unless the environment gave it: a token set up or replaced while
	# a run is under way counts at its next purge - the publish's, hours after the start
	# - each on its own: a zone from the environment with the token in .env stays (review
	# of 2026-10-27: it was read back empty)
	if { [ -z "$CF_FROM_ENV" ] || [ -z "$CF_ZONE_FROM_ENV" ]; } && [ -f "$TESTS/.env" ]; then
		local z t
		{ IFS= read -r z; IFS= read -r t; } < <(unset CF_ZONE_ID CF_PURGE_TOKEN; set +u
			. "$TESTS/.env" > /dev/null 2>&1; printf '%s\n%s\n' "${CF_ZONE_ID:-}" "${CF_PURGE_TOKEN:-}")
		[ -n "$CF_ZONE_FROM_ENV" ] || CF_ZONE_ID="$z"
		[ -n "$CF_FROM_ENV" ] || CF_PURGE_TOKEN="$t"
	fi
	if [ -z "$CF_ZONE_ID" ] || [ -z "$CF_PURGE_TOKEN" ]; then
		PURGE_SHORT="no CF_ZONE_ID or CF_PURGE_TOKEN in .env"; return 1
	fi
	local r code wait waits="10 20 40 60 60 60 60 -"
	# PURGE_ONCE: a check that only warns asks once - its retries held a run up to five
	# minutes each, a publish's own purge waiting again after it (review of 2026-10-27)
	[ -n "${PURGE_ONCE:-}" ] && waits="-"
	for wait in $waits; do
		r="$(printf 'header = "Authorization: Bearer %s"\n' "$CF_PURGE_TOKEN" \
			| curl -sS -m 20 -K - -X POST -H 'Content-Type: application/json' -w '\nhttp_code=%{http_code}\n' \
				--data "{\"files\": [$(printf '"%s",' "$@" | sed 's/,$//')]}" \
				"https://api.cloudflare.com/client/v4/zones/$CF_ZONE_ID/purge_cache" 2>&1)"
		code="$(grep -oP '^http_code=\K[0-9]+' <<< "$r" | tail -1)"; r="$(grep -v '^http_code=' <<< "$r")"
		[ "$code" = 200 ] && grep -q '"success": *true' <<< "$r" && return 0
		case "$code" in 429|5??|000|"") ;; *) break ;; esac
		[ "$wait" = - ] || sleep "$wait"
	done
	PURGE_WHY="$(tr -d '\n' <<< "$r" | cut -c1-300)"
	case "$code" in
		429) PURGE_SHORT="Cloudflare's API held back (HTTP 429)" ;;
		5??) PURGE_SHORT="Cloudflare's API failed (HTTP $code)" ;;
		4??) PURGE_SHORT="Cloudflare refused it (HTTP $code)" ;;
		200) PURGE_SHORT="Cloudflare did not purge it" ;;
		*) PURGE_SHORT="Cloudflare's API did not answer" ;;
	esac
	return 1
}
# said now, not hours later at the publish: a green run's publish purges the edge, or
# publishes nothing (review of 2026-10-27: a token that had gone was found only after
# the suites). A dry run asks Cloudflare nothing.
if [ "$NIGHTLY_PUBLISH" = 1 ]; then
	if [ -z "$CF_ZONE_ID" ] || [ -z "$CF_PURGE_TOKEN" ]; then
		# a run reads .env again at each purge (cf_purge): one set up by the publish counts
		say "   no CF_ZONE_ID or CF_PURGE_TOKEN in .env: set one up before the publish (nightly/cf-purge-token.sh), or a green run publishes nothing"
	elif [ "$DRY" != 1 ]; then
		if PURGE_ONCE=1 cf_purge "$PUBLIC_APT/cf-purge-token.check"; then say "   edge purge: the token purges"
		else
			case "$PURGE_SHORT" in
				# the token, or the zone: one that works, set up by the publish, counts (cf_purge)
				"Cloudflare refused"*|"Cloudflare did not"*) say "   edge purge fails - $PURGE_SHORT${PURGE_WHY:+ ($PURGE_WHY)}: set a working token up before the publish (nightly/cf-purge-token.sh), or a green run publishes nothing" ;;
				*) say "   edge purge fails now - $PURGE_SHORT${PURGE_WHY:+ ($PURGE_WHY)}: unless it works by the publish, a green run publishes nothing" ;;
			esac
		fi
	fi
fi
if [ "$DRY" = 1 ]; then
	[ "$NEED_BUMP" = 1 ] && say "   would bump the build's patch past $LAST_V, and set ytserv's version to it"
	[ "$NEED_BUMP" = 0 ] && [ "$YTS_V" != "$DEB_V" ] && say "   would set ytserv's version to the build's, $DEB_V"
	say "   dry run: nothing built, run or published"; exit 0
fi

if [ "$NEED_BUMP" = 1 ]; then
	while dpkg --compare-versions "$DEB_V" le "$LAST_V"; do DEB_V="$(bump_patch "$YT_PGXT/ytctl/Cargo.toml")"; done
	PKG_V="${DEB_V%.*}"
	BUMPED=true
	say "   bumped: build $DEB_V (deb $PKG_V)"
fi
# ytserv's version is the build's, bumped above or set by hand in ytctl/Cargo.toml:
# ytserv --version names the package it came in
if [ "$YTS_V" != "$DEB_V" ]; then
	sed -i "0,/^version = \"$YTS_V\"/s//version = \"$DEB_V\"/" "$YT_PGXT/ytserv/Cargo.toml"
	say "   ytserv $YTS_V -> $DEB_V, the build's"
	YTS_V="$(cargo_version "$YT_PGXT/ytserv/Cargo.toml")"
fi
# what this run tests, taken after the bump so the bump is not itself a change
TESTED_FP="$(fingerprints)"
declare -A REV
for r in $WATCH; do REV[$r]="$(short_rev "$GIT_ROOT/$r")"; done

RUN_ID="$(date -u +%Y%m%d-%H%M%S)"
LOGS="$HERE/logs/$RUN_ID"
mkdir -p "$LOGS"
START="$(now)"; T0="$(secs)"
ROWS="$LOGS/suites.tsv"   # name passed failed seconds result log [carried from]
: > "$ROWS"
# [rerun] 4a: the suites the earlier run passed, as it counted them - a row carried
# there already keeps the run it came from
if [ -n "$RERUN_FROM" ]; then
	# a passed row of a run before the split (topology, jepsen) is carried as it is: none of its
	# parts is rerun, they failed with it
	awk -F'\t' -v OFS='\t' -v all=" $ALL_SUITES topology jepsen " -v rerun=" $NIGHTLY_SUITES " -v from="$RERUN_FROM" '
		index(all, " " $1 " ") && !index(rerun, " " $1 " ") && $5 != "fail" {
			src = ($7 != "") ? $7 : from
			print $1, $2, $3, $4, $5, (index($6, "../") == 1 ? $6 : "../" from "/" $6), src
		}' "$FROM_ROWS" >> "$ROWS"
	say "   rerun of $RERUN_FROM's failed ${RERUN_STEPS:+steps: $RERUN_STEPS}${NIGHTLY_SUITES:+suites: $NIGHTLY_SUITES}; carried from it: $(cut -f1 "$ROWS" | tr '\n' ' ')"
fi

# count <log> <exit code>: "<passed> <failed>"
count() {
	local log="$1" rc="$2" p f
	p=$(grep -cE '^[[:space:]]*(OK|PASS)([[:space:]:]|$)' "$log")
	f=$(grep -cE '^[[:space:]]*(FAIL|GAP)([[:space:]:]|$)' "$log")
	if grep -qE '^test result: ' "$log"; then # cargo test
		p=$(grep -oE '^test result: [a-zA-Z]+\. [0-9]+ passed; [0-9]+ failed' "$log" | awk '{s+=$4} END {print s+0}')
		f=$(grep -oE '^test result: [a-zA-Z]+\. [0-9]+ passed; [0-9]+ failed' "$log" | awk '{s+=$6} END {print s+0}')
	fi
	[ "$rc" -ne 0 ] && [ "$f" -eq 0 ] && f=1
	echo "$p $f"
}
# [suite-max] no test suite takes an hour: one still going after SUITE_MAX_MIN minutes is hung
# (2026-12-03: migrate's `lxc init` waited 5.5 hours, and the run with it). run_suite gives each
# suite that limit; the build steps (build, coverage-build) have none
SUITE_MAX_MIN="${SUITE_MAX_MIN:-60}"
# every process under <pid>, deepest first, <pid> last
tree_of() { local c; for c in $(pgrep -P "$1"); do tree_of "$c"; done; echo "$1"; }
# suite_watch <pid> <minutes>: <pid> - the suite's shell - still going after them: said in its
# log, then all it started here stopped (TERM, KILL 10 s later), so the suite ends failed; a
# remote command its ssh started is not reached from here
suite_watch() {
	sleep "$(( $2 * 60 ))"
	kill -0 "$1" 2>/dev/null || return 0   # the run stopped by hand under it: nothing of it left to stop
	# from here to the end: the suite's shell, ending, stops its watch - not this part of it
	trap '' TERM
	echo "  FAIL  still going after $2 min - stopped: no suite takes an hour, this one hung (the lines above say where)"
	local p left mine="$BASHPID"
	left="$(tree_of "$1")"
	for p in $left; do [ "$p" = "$1" ] || [ "$p" = "$mine" ] || kill "$p" 2>/dev/null; done
	sleep 10
	for p in $left; do [ "$p" = "$1" ] || [ "$p" = "$mine" ] || kill -9 "$p" 2>/dev/null; done
}
# suite <name> <command...>: run it, log it, record it - a test suite (LIMIT_MIN, from
# run_suite) stopped once it passes that many minutes [suite-max]
SKIPPED=""
suite() {
	local name="$1"; shift
	local log="$LOGS/$name.log" t rc p f
	say "-- $name"
	t="$(secs)"
	# 9>&-: a daemon a suite leaves behind (its ssh master) must not hold the lock. The suite in a
	# shell of its own inside this one: its watch stops that shell's children, never this one
	(
		w="" me="$BASHPID"   # taken here: `cmd "$BASHPID" &` expands it in the forked job - its own pid
		[ "${LIMIT_MIN:-0}" -gt 0 ] && { suite_watch "$me" "$LIMIT_MIN" & w=$!; }
		( "$@" ); r=$?
		[ -n "$w" ] && kill $(tree_of "$w") 2>/dev/null
		exit "$r"
	) 9>&- > "$log" 2>&1; rc=$?
	if [ "$rc" -eq 77 ]; then
		printf '%s\t0\t0\t%s\tskipped\t%s\n' "$name" "$(( $(secs) - t ))" "$name.log" >> "$ROWS"
		SKIPPED="${SKIPPED:+$SKIPPED }$name"
		say "   $name: skipped - $(grep '^SKIP ' "$log" | tail -1 | sed 's/^SKIP [^:]*: //')"
		return 0
	fi
	read -r p f <<< "$(count "$log" "$rc")"
	local res=pass; [ "$f" -gt 0 ] && res=fail
	printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$name" "$p" "$f" "$(( $(secs) - t ))" "$res" "$name.log" >> "$ROWS"
	say "   $name: $p passed, $f failed, $(( ($(secs) - t) / 60 )) min ($res)"
	# a part of a suite not run (mpp: the round with the model) - said, not counted
	grep -q '^SKIP ' "$log" && say "   $name: not run - $(grep '^SKIP ' "$log" | tail -1 | sed 's/^SKIP [^:]*: //')"
	[ "$res" = pass ]
}

# ── 3. the build the suites install ─────────────────────────────────────────────
DEB="$LOGS/yt-cluster_${DEB_V}_amd64-pg18.deb"   # named by its build; inside, version $PKG_V
SUITE_DEB="$DEB"   # a coverage run: the instrumented one
COV="$LOGS/coverage"
# [speed] prune_target <target dir>: what piles up, gone; what a build still uses, kept - in each
# incremental/ the crate caches not written for PRUNE_DAYS days, in each deps/ the files (test
# binaries, old builds of a crate) no build has read for PRUNE_DAYS days (relatime: atime kept
# within a day)
PRUNE_DAYS="${PRUNE_DAYS:-3}"
prune_target() {
	local d
	find "$1" -maxdepth 4 -type d \( -name incremental -o -name deps \) -prune -print 2>/dev/null | while read -r d; do
		case "$d" in
			*/incremental) find "$d" -mindepth 1 -maxdepth 1 -type d -mtime +"$PRUNE_DAYS" -exec rm -rf {} + ;;
			*/deps) find "$d" -maxdepth 1 -type f -atime +"$PRUNE_DAYS" -delete ;;
		esac
	done
	return 0
}
# Each step checked by hand, as release() below: `if suite build build` is where
# bash ignores `set -e`, and a failed cargo build went on to copy whatever deb of
# this version target/debian still held - the suites would test an older build.
build() {
	# [disk] the checkouts' build output pruned first (2026-11-20): it piles up - yt-cluster's
	# reached 460G of old incremental caches and test binaries. [speed] Pruned, not cleared
	# (2026-12-17): a full cargo clean made every build compile all, dependencies too, from
	# scratch - the build step 19-26 min before it, 25-73 min with it
	for r in yt-cluster yt-cluster-lite sge rppd etcd schema_guard signon; do
		[ -d "$GIT_ROOT/$r/target" ] && prune_target "$GIT_ROOT/$r/target"
	done
	cd "$YT_PGXT" || return 1
	# the extension: yt-cluster-lite's ytpgc, by yt-cluster's wrapper (its images off this host)
	FORCE=1 bash build_ytpgc.sh || { echo "  FAIL  build: the extension (build_ytpgc.sh)"; return 1; }
	cargo build --release -p ytserv -p ytctl || { echo "  FAIL  build: cargo build ytserv ytctl"; return 1; }
	# ytserv-all, the build with rppd (Python functions): the one the test clusters run
	cargo build --release -p ytserv --features ytserv/rppd --bin ytserv-all || { echo "  FAIL  build: cargo build ytserv-all"; return 1; }
	# ytproxy, yt-lite and diff_data, which the deb carries beside ytserv (yui, the web UI: a package of its own)
	bash build_proxy_ui.sh || { echo "  FAIL  build: ytproxy, yt-lite, diff_data (build_proxy_ui.sh)"; return 1; }
	# the third-party crates by license tag, shipped beside LICENSE (the list in the
	# tree stays when this fails)
	# [sbom] the libpython the deb ships, from this host's Ubuntu package (its security updates)
	bash ytctl/libpython.sh || { echo "  FAIL  build: libpython.sh - no libpython3.12t64 on the build host"; return 1; }
	python3 -I ytctl/lib-licenses.py || echo "  WARN  lib-licenses.txt not refreshed"
	# [sbom] the SBOM of each binary, which the package ships (ytctl/sbom/), and the rows of
	# dbinvent.com's /licenses; a project without a license stops the build - a question of
	# redistribution for the owner, nothing published (owner, 2026-11-17)
	PKG_V="$PKG_V" python3 -I ytctl/deb-sbom.py || { echo "  FAIL  build: deb-sbom.py - the SBOMs (a project without a license stops it)"; return 1; }
	rm -f "target/debian/yt-cluster_${PKG_V}_amd64.deb"
	(cd ytctl && cargo deb --variant pg18 --no-build --deb-version "$PKG_V") || { echo "  FAIL  build: cargo deb"; return 1; }
	cp "target/debian/yt-cluster_${PKG_V}_amd64.deb" "$DEB" || { echo "  FAIL  build: no yt-cluster_${PKG_V}_amd64.deb"; return 1; }
	if [ -d "$GIT_ROOT/etcd" ]; then
		(cd "$GIT_ROOT/etcd" && cargo build --release --example yxetcd) || { echo "  FAIL  build: etcd's yxetcd"; return 1; }
	fi
	# [ytglobal] its image, here: its closed parts compile for 12-23 minutes when their versions went up, which is
	# no test's time, and in the suite's hour, beside the release's build, left the tests 35 minutes (2026-12-26).
	# Not made: that suite fails and says so, the rest of the run goes on
	case " $NIGHTLY_SUITES " in *" ytglobal "*)
		if ytg_image > "$LOGS/ytglobal-image.log" 2>&1; then : > "$LOGS/ytglobal-image.ok"
		else echo "  WARN  build: ytglobal's image not made ($LOGS/ytglobal-image.log)"; fi ;;
	esac
	echo "  OK    built $(basename "$DEB")"
}

# ── 4. the suites ───────────────────────────────────────────────────────────────
# [unit-rppd] the names of ytserv-all's tests the plain ytserv has not, one a line: each
# binary's own list (`-- --list`), built by the same commands the suite runs - nothing built
# again. Nothing printed when either list is empty
ytserv_all_own() {
	local all plain
	all="$(cargo test -p ytserv --features ytserv/rppd --bin ytserv-all -- --list --format terse 2>/dev/null | sed -n 's/: test$//p' | sort -u)"
	plain="$(cargo test --workspace --bin ytserv -- --list --format terse 2>/dev/null | sed -n 's/: test$//p' | sort -u)"
	[ -n "$all" ] && [ -n "$plain" ] || return 0
	comm -23 <(printf '%s\n' "$all") <(printf '%s\n' "$plain")
}
# the workspace, then ytserv-all's own tests: its rppd code builds only with the
# feature - and yt-cluster-lite's
s_unit() {
	cd "$YT_PGXT" || return 1
	local rc=0 lite_pid lite_out="$LOGS/unit-lite.out"
	# [split] (yt-cluster TODO 1) the public repo beside it - the protos' crate, the lite node and
	# yt-lite - at the same time: a target directory of its own, so neither waits on the other's
	# build lock. Its output to a file of its own, put after this one's, so the counts read whole
	(cd "$YT_LITE" && cargo test --workspace --no-fail-fast) > "$lite_out" 2>&1 & lite_pid=$!
	cargo test --workspace --no-fail-fast || rc=1
	# [unit-rppd] ytserv-all: only the tests the plain ytserv has not - the rppd and bridge features'
	# own. Every other one ran in the workspace above; under rppd the same ~1900 took 28 of the
	# suite's 47 minutes (2026-12-03), 1 minute plain. Both builds list theirs each run, so a new
	# rppd test is run with no edit here; a shared test's rppd branch is not run with the feature on
	local own
	if cargo test -p ytserv --features ytserv/rppd --bin ytserv-all --no-run; then
		own="$(ytserv_all_own)"
		if [ -n "$own" ]; then
			echo "== ytserv-all: its own $(grep -c . <<< "$own") test(s), the rest ran in the workspace above"
			# shellcheck disable=SC2086 # one name a word
			cargo test -p ytserv --features ytserv/rppd --bin ytserv-all --no-fail-fast -- --exact $own || rc=1
		else
			echo "  FAIL  unit: ytserv-all - no test of its own listed (a list failed, or ytserv-all has none)"; rc=1
		fi
	else
		echo "  FAIL  unit: ytserv-all's tests do not build"; rc=1
	fi
	wait "$lite_pid" || rc=1
	cat "$lite_out"; rm -f "$lite_out"
	return $rc
}
# [deps] the unit tests (--lib --bins: no integration test, they write beside the project) of
# each of DEPS_REPOS whose .rs changed since the last tested run; a rerun tests every one of
# them - its change is the reason it is run again - and so does a forced run [force]. None
# changed: nothing to test, nothing failed
s_deps() {
	local r rc=0 todo=""
	for r in $DEPS_REPOS; do case " $CHANGED " in *" $r "*) todo="${todo:+$todo }$r" ;; esac; done
	[ -z "$todo" ] && { [ "$RERUN" = 1 ] || [ "$FORCE" = 1 ]; } && todo="$DEPS_REPOS"
	if [ -z "$todo" ]; then echo "no change in $DEPS_REPOS since the last tested run: nothing to test"; return 0; fi
	for r in $todo; do
		[ -d "$GIT_ROOT/$r/.git" ] || { echo "  FAIL  deps: no checkout of $r at $GIT_ROOT/$r"; rc=1; continue; }
		# --bins alone for a project with no library (ytcluster_ui): --lib would fail it before any test
		local which="--lib --bins"
		(cd "$GIT_ROOT/$r" && cargo metadata --no-deps --format-version 1 --offline 2>/dev/null) \
			| grep -q '"kind":\["\(lib\|rlib\|dylib\|cdylib\|staticlib\|proc-macro\)"' || which="--bins"
		echo "== $r: cargo test --workspace $which"
		(cd "$GIT_ROOT/$r" && cargo test --workspace $which --no-fail-fast) || rc=1
	done
	return $rc
}
# a command on topology's and hier's docker host (YX_HOST: an ssh target, or local)
on_docker_host() {
	if [ "${YX_HOST:-local}" = local ]; then bash -c "$1"; else
		ssh -o BatchMode=yes -o ConnectTimeout=8 "$YX_HOST" "$1"; fi
}
# fixture A in two halves (topology/run_a.sh YX_GROUP), each a fixture of its own:
# topology the regular ytserv's, topology-py the server-function scripts' on
# ytserv-all - under an image name of its own, so the two can build on one host at once
s_topology() { # <part>: topology-<part>, a fixture of its own (topology/run_a.sh YX_PART)
	cd "$TESTS/topology"
	export YT_CLUSTER_DEB="$SUITE_DEB" YX_NODES="n1 n2 n3 n4 n5 n6 n7" YX_GROUP=regular YX_PART="$1"
	# a failed script's ytserv logs, one file per node (topology/env.sh save_node_logs)
	export YX_FAIL_LOGS="$LOGS/topology-$1-nodes"
	local rc=0
	./run_all.sh || rc=1
	./90_down.sh || true
	on_docker_host "docker rm -f gitsrv chsrv >/dev/null 2>&1; true" || true
	return $rc
}
s_topology_py() {
	cd "$TESTS/topology"
	export YT_CLUSTER_DEB="$SUITE_DEB" YX_NODES="n1 n2 n3 n4 n5 n6 n7" YX_GROUP=py \
		YX_IMAGE="${YX_PY_IMAGE:-yxtopo-py-node}" YX_FAIL_LOGS="$LOGS/topology-py-nodes"
	local rc=0
	./run_all.sh || rc=1
	./90_down.sh || true
	on_docker_host "docker rm -f gitsrv chsrv otelcol >/dev/null 2>&1; true" || true
	return $rc
}
s_hier() {
	cd "$TESTS/hier"
	export YT_CLUSTER_DEB="$SUITE_DEB"
	# a failed script's ytserv logs, one file per node (hier/run_all.sh, as topology's)
	export YX_FAIL_LOGS="$LOGS/hier-nodes"
	local rc=0
	./00_build.sh && ./run_all.sh || rc=1
	[ -x ./90_down.sh ] && ./90_down.sh || true
	return $rc
}
s_lxc() {
	[ -n "$LXC_SSH" ] || { cd "$TESTS/lxc" && ./run_all.sh; return; }
	# [lanes] on LXC_SSH: the scripts, and the files 10_push.sh takes from a build
	# tree - yt-pgxt's layout, the binaries YX_BIN_DIR names - under RMC_DIR there;
	# a coverage run's counts (YX_COV_OUT) come back after
	local at="$RMC_DIR/lxc-run" bin="target/release" rc=0 f files=()
	[ -n "${YX_BIN_DIR:-}" ] && bin="${YX_BIN_DIR#"$YT_PGXT"/}"
	# globbed inside the build tree (relative to here they matched nothing - the
	# extension's SQL went missing), listed relative to it
	for f in "$YT_PGXT/$bin/ytctl" "$YT_PGXT/$bin/ytserv" "$YT_PGXT"/target/glibc*/ytserv-glibc* \
		"$YT_PGXT"/target/glibc*/ytctl-glibc* "$YT_PGXT/target/musl/ytserv-musl" \
		"$YT_PGXT/$bin/ytserv-all"; do
		[ -e "$f" ] && files+=("${f#"$YT_PGXT"/}")
	done
	# the extension's files: yt-cluster-lite's, under lite/ there (YT_LITE)
	local ext=() e
	for e in "$YT_LITE/ytpgc/dist" "$YT_LITE/ytpgc/yt_cluster.control" "$YT_LITE"/ytpgc/yt_cluster--*.sql; do
		[ -e "$e" ] && ext+=("${e#"$YT_LITE"/}")
	done
	ssh -o BatchMode=yes "$LXC_SSH" "rm -rf $at && mkdir -p $at/tests $at/pgxt $at/lite" \
		&& rsync -a "$TESTS/lxc" "$LXC_SSH:$at/tests/" \
		&& (cd "$YT_PGXT" && rsync -aR "${files[@]}" "$LXC_SSH:$at/pgxt/") \
		&& (cd "$YT_LITE" && rsync -aR "${ext[@]}" "$LXC_SSH:$at/lite/") || return 1
	ssh -o BatchMode=yes -o ServerAliveInterval=30 "$LXC_SSH" "cd $at/tests/lxc && unset DOCKER_HOST \
		&& export YT_PGXT=\$HOME/$at/pgxt YT_LITE=\$HOME/$at/lite YX_BIN_DIR=\$HOME/$at/pgxt/$bin YX_NIC=${YX_NIC:-bridge} \
		YX_COV_OUT=${YX_COV_OUT:+\$HOME/$at/cov} && ./run_all.sh" || rc=1
	if [ -n "${YX_COV_OUT:-}" ]; then
		mkdir -p "$YX_COV_OUT" && rsync -a "$LXC_SSH:$at/cov/" "$YX_COV_OUT/" || true
	fi
	return $rc
}
# The migration (migrate/): a running database into a four-node cluster, node by
# node from dumps, under load, and a fifth node by `ytctl --copy` - LXD containers
# like lxc's, on LXC_SSH (empty: here), the scripts and the package copied there.
# About 35 minutes.
s_migrate() {
	if [ -z "$LXC_SSH" ]; then
		cd "$TESTS/migrate" && MIG_DEB="$SUITE_DEB" MIG_NIC="${YX_NIC:-bridge}" ./run_all.sh; return
	fi
	local at="$RMC_DIR/migrate-run"
	ssh -o BatchMode=yes "$LXC_SSH" "rm -rf $at && mkdir -p $at" \
		&& rsync -a --exclude run "$TESTS/migrate" "$LXC_SSH:$at/" \
		&& rsync -a "$SUITE_DEB" "$LXC_SSH:$at/" || return 1
	ssh -o BatchMode=yes -o ServerAliveInterval=30 "$LXC_SSH" "cd $at/migrate && unset DOCKER_HOST \
		&& MIG_DEB=\$HOME/$at/$(basename "$SUITE_DEB") MIG_NIC=${YX_NIC:-bridge} ./run_all.sh"
}
# the llm stack runs where LLM_SSH says (default: the rmc host), over ssh like rmc:
# the suite synced next to the package, its own .env there kept (the model host's
# address and the mTLS client certs of that host); empty: here.
# The model service is asked first (llm/probe.sh): not answering, the suite is
# skipped (77) before anything is built. Asked again after a failed run: if it
# stopped answering meanwhile, the failures say nothing about the cluster - skipped too.
LLM_SSH="${LLM_SSH-$RMC_SSH}"
s_llm() {
	local rc=0
	if [ -z "$LLM_SSH" ]; then
		cd "$TESTS/llm"
		export YT_CLUSTER_DEB="$SUITE_DEB"
		./probe.sh || return $?
		./build.sh && ./up.sh && ./test.sh || rc=1
		./down.sh || true
		[ "$rc" -eq 0 ] || PROBE_WAIT=60 ./probe.sh || return $?
		return $rc
	fi
	local at="cd $RMC_DIR/llm && unset DOCKER_HOST"
	ssh -o BatchMode=yes "$LLM_SSH" "mkdir -p $RMC_DIR/llm" \
	&& rsync -a --exclude .env --exclude run --exclude results --exclude build "$TESTS/llm/" "$LLM_SSH:$RMC_DIR/llm/" \
	|| return 1
	ssh -o BatchMode=yes "$LLM_SSH" "$at && ./probe.sh" || return $?
	rsync -a "$SUITE_DEB" "$LLM_SSH:$RMC_DIR/" \
	&& ssh -o BatchMode=yes -o ServerAliveInterval=30 "$LLM_SSH" "$at \
		&& export YT_CLUSTER_DEB=\$HOME/$RMC_DIR/$(basename "$SUITE_DEB") YX_COV_MOUNT='${YX_COV_MOUNT:-}' && rc=0; ./build.sh && ./up.sh && ./test.sh || rc=1; ./down.sh >/dev/null 2>&1; exit \$rc" \
	|| rc=1
	[ "$rc" -eq 0 ] || ssh -o BatchMode=yes "$LLM_SSH" "$at && PROBE_WAIT=60 ./probe.sh" || return $?
	return $rc
}
# [mpp] statements over the nodes that hold the tables (yt-cluster's mpp.md), on the llm
# suite's host and node image (../llm/node, the model settings of ../llm/.env): a round
# without the model service, then - when it answers - a round with it (mpp/run.sh)
s_mpp() {
	if [ -z "$LLM_SSH" ]; then
		cd "$TESTS/mpp" && YT_CLUSTER_DEB="$SUITE_DEB" ./run.sh; return
	fi
	ssh -o BatchMode=yes "$LLM_SSH" "mkdir -p $RMC_DIR/llm $RMC_DIR/mpp" \
	&& rsync -a --exclude .env --exclude run --exclude results --exclude build "$TESTS/llm/" "$LLM_SSH:$RMC_DIR/llm/" \
	&& rsync -a --exclude .env --exclude run --exclude results --exclude build "$TESTS/mpp/" "$LLM_SSH:$RMC_DIR/mpp/" \
	&& rsync -a "$SUITE_DEB" "$LLM_SSH:$RMC_DIR/" || return 1
	ssh -o BatchMode=yes -o ServerAliveInterval=30 "$LLM_SSH" "cd $RMC_DIR/mpp && unset DOCKER_HOST \
		&& YT_CLUSTER_DEB=\$HOME/$RMC_DIR/$(basename "$SUITE_DEB") YX_COV_MOUNT='${YX_COV_MOUNT:-}' ./run.sh"
}
# the rmc host: a copy of rmc/ and topo/ next to the package, its own rmc/.env kept
rmc_sync() {
	[ -n "$RMC_SSH" ] || return 0
	ssh -o BatchMode=yes "$RMC_SSH" "mkdir -p $RMC_DIR" \
	&& rsync -a --exclude results --exclude run --exclude .env "$TESTS/rmc/" "$RMC_SSH:$RMC_DIR/rmc/" \
	&& rsync -a --exclude results "$TESTS/topo/" "$RMC_SSH:$RMC_DIR/topo/" \
	&& rsync -a "$TESTS/license.sh" "$RMC_SSH:$RMC_DIR/" \
	&& rsync -a "$SUITE_DEB" "$RMC_SSH:$RMC_DIR/"
}
rmc_deb() { if [ -n "$RMC_SSH" ]; then echo "\$HOME/$RMC_DIR/$(basename "$SUITE_DEB")"; else echo "$SUITE_DEB"; fi; }
on_rmc() { # <command line, run in the rmc/ folder>
	# [license] the test license, base64 for the ssh command line
	local env="unset DOCKER_HOST; export YT_CLUSTER_DEB=$(rmc_deb) YX_COV_MOUNT='${YX_COV_MOUNT:-}' RMC_ORIGIN=\${RMC_ORIGIN:-all} RMC_JOIN=\${RMC_JOIN:-clone} RMC_LOG_LEVEL=\${RMC_LOG_LEVEL:-info} YT_TEST_LICENSE_B64=$(printf '%s' "${YT_TEST_LICENSE:-}" | base64 -w0)"
	if [ -n "$RMC_SSH" ]; then
		ssh -o BatchMode=yes -o ServerAliveInterval=30 "$RMC_SSH" "cd $RMC_DIR/rmc && $env && $1"
	else
		(cd "$TESTS/rmc" && eval "$env" && eval "$1")
	fi
}
RMC_BUILT=0
# [lanes] RMC_FROM: the topo lane's - the image is built on that host, for both lanes
# before they start (RMC_READY), and carried onto RMC_SSH
RMC_FROM=""; RMC_READY=1
rmc_prepare() {
	[ "$RMC_BUILT" = 1 ] && return 0
	rmc_sync || return 1
	if [ -n "$RMC_FROM" ]; then
		[ "$RMC_READY" = 0 ] || { echo "  FAIL  rmc-node was not built on $RMC_FROM (rmc-build.log)"; return 1; }
		ship_host_image rmc-node "$RMC_FROM" "$RMC_SSH"
	else on_rmc "./build.sh"; fi && RMC_BUILT=1
}
# ship_host_image <image> <from> <to>: an image of ssh host <from> onto <to>, same
# name and id, through this host - as topology/env.sh ship_image
ship_host_image() {
	local id at="unset DOCKER_HOST; docker image inspect -f '{{.Id}}' $1 2>/dev/null"
	id="$(ssh -o BatchMode=yes "$2" "$at")"
	[ -n "$id" ] || { echo "  FAIL  no $1 on $2"; return 1; }
	[ "$(ssh -o BatchMode=yes "$3" "$at")" = "$id" ] && return 0
	ssh -o BatchMode=yes "$2" "unset DOCKER_HOST; docker save $1" \
		| ssh -o BatchMode=yes "$3" "unset DOCKER_HOST; docker load -q" >/dev/null
	[ "$(ssh -o BatchMode=yes "$3" "$at")" = "$id" ] || { echo "  FAIL  $1 not carried from $2 to $3"; return 1; }
	echo "  OK    $1 carried from $2 to $3"
}
# a fresh layout: up.sh's own checks counted in the suite's log, and on a stop its
# last lines and a FAIL (rmc/up_logged.sh). A step of up.sh that fails reports and
# goes on - only a layout that cannot come up at all stops the suite
RMC_UP="./up_logged.sh /tmp/nightly-rmc-up.log"
s_topo()            { rmc_prepare && on_rmc "$RMC_UP && cd ../topo && rc=0 && for t in t0_jobs t1_az t2_move t3_group t6_negative t4_split; do [ -x ./\$t.sh ] || continue; echo \"== \$t\"; ./\$t.sh || rc=1; done; exit \$rc" || rmc_logs topo; }
s_topo_faults()     { rmc_prepare && on_rmc "$RMC_UP && cd ../topo && ./t5_faults.sh" || rmc_logs topo-faults; }
s_topo_membership() { rmc_prepare && on_rmc "$RMC_UP && cd ../topo && ./t7_membership.sh" || rmc_logs topo-membership; }
s_rmc()             { rmc_prepare && on_rmc "$RMC_UP && ./test.sh" || rmc_logs rmc; }
# [jepsen] four of jepsen/'s cases on YX_HOST (jepsen/nightly_cases.sh): this run holds
# the lock (JEPSEN_LOCKED); each run's output, and a failed run's store, in the run's
# logs (jepsen/)
# [split] in two halves of about 27 minutes: jepsen-1 case 2's runs (TODO 2's), jepsen-2 the others
s_jepsen() { # <half>
	local cases; case "$1" in 1) cases=2 ;; *) cases="20 24 25" ;; esac
	cd "$TESTS/jepsen" && JEPSEN_LOCKED=1 JEPSEN_CASES="$cases" JEPSEN_OUT="$LOGS/jepsen-$1" ./nightly_cases.sh --deb "$SUITE_DEB"
}
# [pgbench-m2m] (owner, 2026-11-09) six nodes over YX_HOST and LANE_HOST, pgbench on every node's
# own tables, nodes=0 and nodes=2 by a database and a schema per node; each cell heals within
# 100 x the SQL timeout of its load's end (pgbench-m2m/README.md). Both docker hosts: run last,
# after the lanes. Its log, results.tsv and the nodes' logs in the run's logs (pgbench-m2m/)
s_pgbench_m2m() {
	cd "$TESTS/pgbench-m2m" && M2M_LOCKED=1 M2M_OUT="$LOGS/pgbench-m2m" ./run.sh --deb "$SUITE_DEB"
}
# [ytglobal] YT global's free tier from sign-up to wipe, its separation and its bans (ytglobal/50_e2e.sh), on
# YX_HOST: the node made on an image of this run's deb, with the parts that are not published - by yt-cluster's
# docker/yt-mt/e2e-image.sh, the image GitHub's ytglobal.yml runs too, never pushed here. The node's and the
# cells' logs of a failed run in the run's logs (ytglobal/, ytglobal-fn/); its containers go either way
YTG_MAKE="$YT_PGXT/docker/yt-mt/e2e-image.sh"; YTG_E2E_IMAGE=dbinvent/yt-global-e2e:local
# ytg_image: that image and yt-sqlite's extension, made in the build step (build)
ytg_image() (
	base=dbinvent/yt-mt-base
	[ -x "$YTG_MAKE" ] || { echo "no checkout of the parts that are not published"; exit 1; }
	[ "${YX_HOST:-local}" = local ] || export DOCKER_HOST="ssh://$YX_HOST"
	DEB="$DEB" PUSH=0 TRIVY_GATE=0 IMAGE="$base" REPO_DIR="$REPO_DIR" INFRA_APT="$INFRA_APT" "$DIST/docker/publish.sh" "$DEB_V" \
		|| { echo "no image of $(basename "$DEB")"; exit 1; }
	BASE="$base:$DEB_V" "$YTG_MAKE" || { echo "the node's image not built ($YTG_MAKE)"; exit 1; }
	cd "$YT_LITE/yt-sqlite" && cargo build --release || { echo "yt-sqlite's extension not built"; exit 1; }
)
# The functions' lines (F: 47_functions.sh, 23 minutes) in a run of their own beside the rest, each on a node, with a
# name and ports of its own: one after the other they no longer fit the suite's hour, nor the 55 minutes the e2e's
# devices live. Their output after the rest's, so the counts read whole
s_ytglobal() {
	local rc=0 fn_pid fn_out="$LOGS/ytglobal-fn.out"
	[ -x "$YTG_MAKE" ] || { echo "SKIP ytglobal: no checkout of the parts that are not published"; return 77; }
	[ "${YX_HOST:-local}" = local ] || export DOCKER_HOST="ssh://$YX_HOST"
	[ -e "$LOGS/ytglobal-image.ok" ] || { tail -n 40 "$LOGS/ytglobal-image.log" | sed 's/^/   | /'
		echo "  FAIL  ytglobal: its image was not made in the build step (ytglobal-image.log)"; return 1; }
	YTG_ONLY=functions.sh YTG_E2E_NAME=ytg-fn YTG_E2E_PORT=17452 YTG_STUB_PORT=17465 YTG_DEV_PORT=17466 \
		YTG_LOGS="$LOGS/ytglobal-fn" "$TESTS/ytglobal/e2e_image.sh" "$YTG_E2E_IMAGE" > "$fn_out" 2>&1 & fn_pid=$!
	YTG_SKIP=functions.sh YTG_LOGS="$LOGS/ytglobal" "$TESTS/ytglobal/e2e_image.sh" "$YTG_E2E_IMAGE" || rc=1
	wait "$fn_pid" || rc=1
	cat "$fn_out"; rm -f "$fn_out"
	# the build that serves on that host, when one does, taken over with its data by this one
	local up="$YT_PGXT/docker/yt-mt/upgrade-check.sh"
	[ ! -x "$up" ] || "$up" || rc=1
	on_docker_host "docker rm -f ytg-e2e ytg-fn >/dev/null 2>&1; docker volume rm ytg-e2e ytg-fn >/dev/null 2>&1; true" || true
	return $rc
}
# a failed suite's node logs, one file per container, before the next suite's
# layout replaces the containers; returns 1, the suite stays failed
rmc_logs() { # <suite>
	local d="$LOGS/$1-nodes" c
	mkdir -p "$d" 2>/dev/null || return 1
	for c in $(on_rmc "docker ps -a --format '{{.Names}}' | grep '^rmc-'" 2>/dev/null); do
		on_rmc "docker logs $c 2>&1 | tail -c 20000000" > "$d/$c.log" 2>/dev/null || true
	done
	return 1
}
rmc_down() { on_rmc "./down.sh >/dev/null 2>&1; true" || true; }

# ── coverage (a run that measures it) ───────────────────────────────────────────
# A suite's instrumented processes write their counts into a docker volume of its
# own, yt-cluster-cov-<suite>, on the host its containers run on - the suites add
# YX_COV_MOUNT to their `docker run`. lxc pulls the directory out of its container
# before deleting it (YX_COV_OUT) and pushes the instrumented binaries (YX_BIN_DIR).
cov_vol() { echo "yt-cluster-cov-$1"; }
cov_on() { # <suite> <command line>: run it where that suite's containers run
	local to
	case "$1" in
		topology-[1-9]|topology-py|hier) in_lane "$1" || { on_docker_host "$2"; return; }; to="$LANE_HOST" ;;
		llm|mpp) to="$LLM_SSH" ;;
		topo|topo-faults|topo-membership|rmc) to="$RMC_SSH"; in_lane "$1" && to="$LANE_HOST" ;;
		*) return 0 ;;
	esac
	if [ -n "$to" ]; then ssh -o BatchMode=yes -o ConnectTimeout=8 "$to" "unset DOCKER_HOST; $2"
	else (unset DOCKER_HOST; bash -c "$2"); fi
}
cov_image() { # an image with tar, there: the suite's own node image
	case "$1" in
		topology-[1-9]) echo "${YX_IMAGE:-yxtopo-node}" ;;
		topology-py) echo "${YX_PY_IMAGE:-yxtopo-py-node}" ;;
		hier) echo "${YX_HIER_IMAGE:-yxhier-node}" ;;
		llm) echo ytllm-node ;;
		mpp) echo ytmpp-node ;;
		*) echo rmc-node ;;
	esac
}
cov_suite() { # <suite>: where it writes its counts - a fresh volume, or lxc's folder
	unset YX_COV_MOUNT YX_COV_OUT YX_BIN_DIR
	[ "$COVERAGE" = 1 ] || return 0
	case "$1" in
		unit|none|migrate|ytglobal) ;;
		lxc) mkdir -p "$COV/e2e/lxc"
			export YX_COV_OUT="$COV/e2e/lxc" YX_BIN_DIR="$YT_PGXT/target/coverage/release" ;;
		*) export YX_COV_MOUNT="-v $(cov_vol "$1"):/var/lib/yt-cluster-cov"
			cov_on "$1" "docker volume rm -f $(cov_vol "$1") >/dev/null 2>&1; true" ;;
	esac
}
cov_build() { bash "$HERE/coverage.sh" build "$DEB" "$LOGS/yt-cluster_${DEB_V}_amd64-pg18-coverage.deb"; }
# [yui] the web UI's coverage, its unit tests and the web scan of it (ZAP and Nuclei) on its
# instrumented image, on the docker host - a report: its result never fails the run (coverage.sh yui)
cov_yui() { INFRA_APT="$INFRA_APT" bash "$HERE/coverage.sh" yui "$COV"; }
s_unit_cov() { bash "$HERE/coverage.sh" unit; }
cov_report() {
	local s
	for s in $NIGHTLY_SUITES; do
		case "$s" in unit|lxc|migrate|ytglobal) continue ;; esac
		mkdir -p "$COV/e2e/$s"
		cov_on "$s" "docker run --rm -u 0 -v $(cov_vol "$s"):/c --entrypoint tar $(cov_image "$s") -C /c -cf - . 2>/dev/null; docker volume rm -f $(cov_vol "$s") >/dev/null 2>&1; true" \
			| tar -x -C "$COV/e2e/$s" 2>/dev/null
		echo "  $s: $(find "$COV/e2e/$s" -name '*.profraw' | wc -l) profile files"
	done
	RUN_ID="$RUN_ID" MEASURED="$(now)" DEB_V="$DEB_V" YTS_V="$YTS_V" SOURCE="${REV[yt-cluster]:-}" RESULT="$RESULT" SUITES="$NIGHTLY_SUITES" \
		bash "$HERE/coverage.sh" report "$COV" "$COV/coverage.yaml" && [ -s "$COV/coverage.yaml" ]
}

run_suite() { # <suite>: where it writes its counts, then the suite - SUITE_MAX_MIN at most [suite-max]
	local LIMIT_MIN="$SUITE_MAX_MIN"
	cov_suite "$1"
	case "$1" in
		unit) if [ "$COVERAGE" = 1 ]; then suite unit s_unit_cov; else suite unit s_unit; fi ;;
		deps) suite deps s_deps ;;
		topology-[1-9]) suite "$1" s_topology "${1#topology-}" ;;
		topology-py) suite topology-py s_topology_py ;;
		hier) suite hier s_hier ;;
		lxc) suite lxc s_lxc ;;
		migrate) suite migrate s_migrate ;;
		llm) suite llm s_llm ;;
		mpp) suite mpp s_mpp ;;
		topo) suite topo s_topo ;;
		topo-faults) suite topo-faults s_topo_faults ;;
		topo-membership) suite topo-membership s_topo_membership ;;
		rmc) suite rmc s_rmc ;;
		jepsen-[1-9]) suite "$1" s_jepsen "${1#jepsen-}" ;;
		ytglobal) suite ytglobal s_ytglobal ;;
		pgbench-m2m) suite pgbench-m2m s_pgbench_m2m ;;
		*) printf '%s\t0\t1\t0\tfail\t-\n' "$1" >> "$ROWS"; say "   unknown suite $1"; return 1 ;;
	esac
}
# [gha] the GitHub lane. gha_start: this run's deb in the image dbinvent/yt:nightly, built from it
# on the docker host and pushed to Docker Hub ([nightly-tag]: ytcluster_dist/docker/publish.sh
# NIGHTLY=1, the deb kept in it - Docker Hub reaches GitHub's runners), suites.yml started with
# the image by the digest pushed (a later push does not change what this run tests), and waited
# for until GitHub has the deb - a job past its package step. gha_wait, in a shell of its
# own beside the lanes: the run waited for, a row each in suites.tsv - a suite whose job ran nothing
# (no job of its name, not done in GHA_WAIT_MIN) is a failure, said.
# [gha-here] A GitHub lane that does not get going - the image not pushed, suites.yml not
# started, no run of it found, the deb not taken by GitHub (its package step failed in two jobs,
# or in the one) or not in GHA_PROBE_MIN - has its suites run here, in the lanes, as with GHA_SUITES empty: a GitHub that
# cannot test them costs minutes, not a round of failures. --no-gha: every suite here
GHA_PROBE_MIN="${GHA_PROBE_MIN:-10}"
GHA_PKG_STEP="the yt-cluster package"   # suites.yml's step that fetches the deb
gha_start() { # <suites...>: 0 when GitHub has the deb (GHA_RUN, GHA_T0 set), else 1, said why
	local suites="$*" sha out rc digest image tref since st ok bad need=2
	[ "$#" -gt 1 ] || need=1
	GHA_T0="$(secs)"; GHA_RUN=""
	sha="$(sha256sum "$SUITE_DEB" | cut -c1-64)"
	out="$(NIGHTLY=1 DEB="$SUITE_DEB" REPO_DIR="$REPO_DIR" INFRA_APT="$INFRA_APT" "$DIST/docker/publish.sh" "$DEB_V" 2>&1)"; rc=$?
	printf '%s\n' "$out" >> "$LOGS/gha.log"
	digest="$(grep -oE 'pushed [^ ]+:nightly \(sha256:[0-9a-f]{64}\)' <<< "$out" | grep -oE 'sha256:[0-9a-f]{64}' | tail -1)"
	[ "$rc" = 0 ] && [ -n "$digest" ] || { say "   GitHub lane not started: dbinvent/yt:nightly not pushed (exit $rc, $LOGS/gha.log)"; return 1; }
	image="dbinvent/yt@$digest"
	say "   dbinvent/yt:nightly pushed: $digest, in $(( $(secs) - GHA_T0 ))s"
	# the deb went to GitHub by the apt host before: none left there
	[ -d "$REPO_DIR/paks/nightly" ] && find "$REPO_DIR/paks/nightly" -maxdepth 1 -name 'yt-cluster-candidate-*.deb' -delete 2>/dev/null
	# the tests at this run's commit when GitHub has it, else main
	tref="$(git -C "$TESTS" rev-parse HEAD 2>/dev/null)"
	[ -n "$(git -C "$TESTS" branch -r --contains "$tref" 2>/dev/null)" ] || tref=main
	since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
	gh workflow run suites.yml -R "$GHA_REPO" --ref main -f image="$image" -f deb_sha256="$sha" \
		-f tests_ref="$tref" -f suites="$suites" >> "$LOGS/gha.log" 2>&1 \
		|| { say "   GitHub lane not started: suites.yml not started ($LOGS/gha.log)"; return 1; }
	# its run: the newest started by hand since (the API's own filters answer from an old index)
	for _ in $(seq 1 30); do
		GHA_RUN="$(gh api "repos/$GHA_REPO/actions/runs?per_page=30" --jq "[.workflow_runs[] | select(.event == \"workflow_dispatch\" and .path == \".github/workflows/suites.yml\" and .created_at >= \"$since\")][0].id // empty" 2>/dev/null)"
		[ -n "$GHA_RUN" ] && break; sleep 10
	done
	[ -n "$GHA_RUN" ] || { say "   GitHub lane not started: no run of suites.yml found"; return 1; }
	say "   on GitHub: https://github.com/$GHA_REPO/actions/runs/$GHA_RUN - $suites (deb ${sha:0:12}, tests $tref)"
	# [gha-here] its jobs' package steps: one passed - GitHub has the deb; failed in `need` - it has not
	while :; do
		read -r ok bad <<< "$(gh api "repos/$GHA_REPO/actions/runs/$GHA_RUN/jobs?per_page=50" --jq "[.jobs[].steps[]? | select(.name == \"$GHA_PKG_STEP\") | .conclusion | select(. != null)] | \"\\(map(select(. == \"success\")) | length) \\(map(select(. != \"success\")) | length)\"" 2>/dev/null)"
		[ "${ok:-0}" -gt 0 ] && return 0
		[ "${bad:-0}" -ge "$need" ] && { say "   GitHub lane: the deb not fetched there - its step failed in $bad job(s): $image"; return 1; }
		st="$(gh api "repos/$GHA_REPO/actions/runs/$GHA_RUN" --jq .status 2>/dev/null)"
		[ "$st" = completed ] && { say "   GitHub lane: run $GHA_RUN ended with no job past its package step"; return 1; }
		[ $(( $(secs) - GHA_T0 )) -ge $((GHA_PROBE_MIN * 60)) ] && { say "   GitHub lane: the deb not fetched there in $GHA_PROBE_MIN min (run $GHA_RUN)"; return 1; }
		sleep 20
	done
}
gha_wait() { # <suites...>: after gha_start
	local suites="$*" t0="$GHA_T0" run="$GHA_RUN" st jobs jid name concl a b log rc p f res
	gha_fail() { # <why>: a failed row for each suite not written yet
		local x
		for x in $suites; do
			grep -q "^$x"$'\t' "$ROWS" 2>/dev/null && continue
			printf '%s\t0\t1\t%s\tfail\t%s\n' "$x" "$(( $(secs) - t0 ))" "gha.log" >> "$ROWS"
			say "   $x: on GitHub - $1 (fail)"
		done
	}
	while :; do
		st="$(gh api "repos/$GHA_REPO/actions/runs/$run" --jq .status 2>/dev/null)"
		[ "$st" = completed ] && break
		[ $(( $(secs) - t0 )) -ge $((GHA_WAIT_MIN * 60)) ] && { gha_fail "not done in $GHA_WAIT_MIN min (run $run)"; return 1; }
		sleep 60
	done
	jobs="$(gh api "repos/$GHA_REPO/actions/runs/$run/jobs?per_page=50" --jq '.jobs[] | [.id, .name, (.conclusion // "none"), .started_at, .completed_at] | @tsv' 2>/dev/null)"
	while IFS=$'\t' read -r jid name concl a b; do
		in_gha "$name" || continue
		log="$LOGS/$name.log"
		# the job's log, its timestamps off: counted as a suite's here
		gh api "repos/$GHA_REPO/actions/jobs/$jid/logs" 2>/dev/null | sed -E 's/^[0-9]{4}-[0-9-]+T[0-9:.]+Z ?//' > "$log"
		rc=0; [ "$concl" = success ] || rc=1
		read -r p f <<< "$(count "$log" "$rc")"
		res=pass; [ "$f" -gt 0 ] && res=fail
		a="$(date -d "$a" +%s 2>/dev/null || echo 0)"; b="$(date -d "$b" +%s 2>/dev/null || echo 0)"
		printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$name" "$p" "$f" "$((b - a))" "$res" "$name.log" >> "$ROWS"
		say "   $name: $p passed, $f failed, $(( (b - a) / 60 )) min ($res, on GitHub)"
	done <<< "$jobs"
	gha_fail "no job of that name in run $run"
	! awk -F'\t' -v l=" $suites " 'index(l, " " $1 " ") && $5 == "fail" {x=1} END {exit !x}' "$ROWS"
}
# [lanes] LANE_HOST's lane, in a shell of its own: its suites in turn there, the
# images built where the rest's are - topology's on YX_HOST (YX_BUILD_HOST), rmc-node
# on RMC_SSH (RMC_FROM). Its rows go to the same suites.tsv.
host_lane() {
	export YX_BUILD_HOST="$YX_HOST" YX_HOST="$LANE_HOST"
	RMC_FROM="$RMC_SSH"; RMC_SSH="$LANE_HOST"; RMC_BUILT=0
	local s rc=0
	for s in $LANE_B; do run_suite "$s" || rc=1; done
	cov_suite none
	case " $LANE_B " in *" topo "*|*" topo-faults "*|*" topo-membership "*|*" rmc "*) rmc_down ;; esac
	return $rc
}
# [release-early] ran_here, release_step and release here, above the lanes: the lanes start the
# release in a shell of their own (& REL_PID), which knows only the functions read before it
# [no-double] ran_here <step or suite>: it ran in this run and passed - its row this run's own, not
# one carried from an earlier run (a carried row names that run in its 7th field)
ran_here() { awk -F'\t' -v n="$1" '$1 == n && $5 == "pass" && $7 == "" {f = 1} END {exit !f}' "$ROWS"; }
# [release-early] release_step: the release of the publish - carried, the one built beside the
# suites (waited for: its result, never a second build), or built now
release_step() {
	[ "$REL_CARRIED" = 1 ] && return 0
	if [ -n "$REL_PID" ]; then
		say "   release: waiting for the one building beside the suites"
		wait "$REL_PID"; return
	fi
	suite release release
}
release() {
	# the publish after it purges the edge, or publishes nothing: said here too, while
	# there is time to set a token up - the publish's purge reads .env again (cf_purge)
	if ! PURGE_ONCE=1 cf_purge "$PUBLIC_APT/cf-purge-token.check"; then
		case "$PURGE_SHORT" in
			# no token, or one refused: the operator's to set up; an outage: the API's to end
			"no CF_ZONE_ID"*|"Cloudflare refused"*|"Cloudflare did not"*)
				echo "  WARN  edge purge fails now - $PURGE_SHORT: set a token up before the publish (nightly/cf-purge-token.sh), or nothing is published" ;;
			*) echo "  WARN  edge purge fails now - $PURGE_SHORT: unless it works by the publish, nothing is published" ;;
		esac
	fi
	cd "$YT_PGXT" || return 1
	# SIDECARS=1: ytproxy and yui at glibc 2.34 too, for the rpm
	SIDECARS=1 BASE_IMAGE=almalinux:9 GLIBC_TAG=2_34 ./build_glibc.sh \
		|| { echo "  FAIL  release: build_glibc.sh (EL9, glibc 2.34) exited $?"; return 1; }
	# [no-double] (2026-12-17, speed) what this run did already is not done twice: its build step
	# built the extension's glibc builds (FORCE=1) - the release builds only the EL9 ones, theirs
	# cleared first so that they are built anew; its unit suite ran the workspace's tests - the
	# release's cargo test not run (SKIP_TEST). A release with no build or unit run of this run (a
	# steps' rerun, those rows carried) forces and tests as before
	local out force=1 skip_test=0; out="$(mktemp)"
	if ran_here build; then
		force=0; rm -f "$YT_LITE"/ytpgc/dist/yt_cluster*-glibc2_34.so "$YT_LITE"/ytpgc/dist/libyt_cluster*-glibc2_34.a
	fi
	ran_here unit && skip_test=1
	# [release-early] built beside the suites: unit runs in this run too, and nothing is published
	# unless it passes - a rerun round that carries unit's row tests here, as before
	case " $NIGHTLY_SUITES " in *" unit "*) skip_test=1 ;; esac
	EL9=1 FORCE="$force" SKIP_TEST="$skip_test" BUILD_HOST="${DOCKER_HOST:-}" GITHUB_OUTPUT="$out" "$DIST/build.sh" "$GIT_ROOT" \
		|| { echo "  FAIL  release: ytcluster_dist build.sh exited $?"; rm -f "$out"; return 1; }
	SKIP_EXT=1 SKIP_GLIBC=1 GITHUB_OUTPUT="$out" "$DIST/build_rpm.sh" "$GIT_ROOT" \
		|| { echo "  FAIL  release: ytcluster_dist build_rpm.sh exited $?"; rm -f "$out"; return 1; }
	REL_DEB="$(grep -oP '(?<=^deb=).*' "$out" | tail -1)"
	REL_RPM="$(grep -oP '(?<=^rpm=).*' "$out" | tail -1)"
	rm -f "$out"
	{ [ -f "$REL_DEB" ] && [ -f "$REL_RPM" ]; } \
		|| { echo "  FAIL  release: the build named no deb or rpm that exists (deb=${REL_DEB:-none} rpm=${REL_RPM:-none})"; return 1; }
	echo "deb=$REL_DEB" > "$LOGS/release.out"; echo "rpm=$REL_RPM" >> "$LOGS/release.out"
	echo "  OK    release build: $(basename "$REL_DEB"), $(basename "$REL_RPM")"
}
# [lanes] each suite to its lane: LANE_G (GitHub, while GHA_OK), LANE_LAST, LANE_B, LANE_U,
# LANE_D or LANE_REST, in the nightly's order
assign_lanes() {
	local s
	LANE_B=""; LANE_U=""; LANE_D=""; LANE_REST=""; LANE_LAST=""; LANE_G=""; LANE_X=""
	for s in $NIGHTLY_SUITES; do
		# [gha] on GitHub, beside the lanes here
		if [ "$GHA_OK" = 1 ] && in_gha "$s"; then LANE_G="${LANE_G:+$LANE_G }$s"
		# [pgbench-m2m] both docker hosts: after the lanes, alone
		elif [ "$s" = pgbench-m2m ]; then LANE_LAST=pgbench-m2m
		# [lxc-lane] (2026-12-17, speed) lxc and migrate - LXC containers, not docker - in a lane of
		# their own, beside the rest's docker suites (llm, mpp, jepsen): 37 of the 98 minutes in turn
		elif [ "$s" = lxc ] || [ "$s" = migrate ]; then LANE_X="${LANE_X:+$LANE_X }$s"
		elif in_lane "$s"; then LANE_B="${LANE_B:+$LANE_B }$s"
		elif [ -n "$LANE_HOST" ] && [ "$s" = unit ]; then LANE_U=unit
		elif [ -n "$LANE_HOST" ] && [ "$s" = deps ]; then LANE_D=deps
		else LANE_REST="${LANE_REST:+$LANE_REST }$s"; fi
	done
}

# [rerun-steps] carry_row <step>: RERUN_FROM's row of a step, as the suites' rows are carried (4a)
carry_row() {
	awk -F'\t' -v OFS='\t' -v n="$1" -v from="$RERUN_FROM" '$1 == n {
		print $1, $2, $3, $4, $5, (index($6, "../") == 1 ? $6 : "../" from "/" $6), ($7 != "" ? $7 : from) }' "$FROM_ROWS" >> "$ROWS"
}
# [rerun-steps] release_carry: RERUN_FROM's release, when it passed and its deb and rpm are still
# the ones it built - none built since (their files newer than its release.out) nor cleared (a
# build's cargo clean) - and of this build: its release.out this run's
release_carry() {
	local from="$HERE/logs/$RERUN_FROM" deb rpm
	awk -F'\t' '$1 == "release" && $5 == "pass" {f = 1} END {exit !f}' "$FROM_ROWS" || return 1
	deb="$(grep -oP '(?<=^deb=).*' "$from/release.out" 2>/dev/null)"; rpm="$(grep -oP '(?<=^rpm=).*' "$from/release.out" 2>/dev/null)"
	if [ ! -f "$deb" ] || [ ! -f "$rpm" ]; then
		say "   release built again: $RERUN_FROM's deb or rpm is gone (${deb:-no deb}, ${rpm:-no rpm})"; return 1
	fi
	if [ "$deb" -nt "$from/release.out" ] || [ "$rpm" -nt "$from/release.out" ]; then
		say "   release built again: $RERUN_FROM's deb or rpm was built again since"; return 1
	fi
	case "$(basename "$rpm")" in
		*-"$DEB_V"-*) ;;
		*) say "   release built again: $RERUN_FROM's rpm $(basename "$rpm") is not build $DEB_V"; return 1 ;;
	esac
	cp "$from/release.out" "$LOGS/release.out"
}

REL_PID=""   # [release-early] the release building beside the suites, when one is
RESULT=pass; BUILD=pass; PUBLISHED_DEB=""; PUBLISHED_RPM=""; PUBLISHED_TGZ=""; PUBLISHED_IMAGE=""; NOTE=""; COVERAGE_PCT=""; COV_NOTE=""
YUI_PCT=""; SCAN_JSON=""; SCAN_NOTE=""
COV_TRY="$COVERAGE"
if [ -n "$RERUN_STEPS" ]; then
	# [rerun-steps] nothing built or tested again: the build's row carried with the suites', and
	# the release's when its files are still that run's - else the release builds again below
	carry_row build
	if release_carry; then
		carry_row release; REL_CARRIED=1
		say "   release carried from $RERUN_FROM: $(grep -oP '(?<=^deb=).*' "$LOGS/release.out" | xargs basename), $(grep -oP '(?<=^rpm=).*' "$LOGS/release.out" | xargs basename)"
	fi
elif suite build build; then
	if [ "$COVERAGE" = 1 ]; then
		if suite coverage-build cov_build; then SUITE_DEB="$LOGS/yt-cluster_${DEB_V}_amd64-pg18-coverage.deb"
		else
			COVERAGE=0; COV_NOTE="coverage not measured: its build failed"
			# a run for coverage alone has nothing left to do: its sources are tested
			if [ "$TRIGGER" = coverage ]; then NIGHTLY_SUITES=""; RESULT=fail; NOTE="nothing run: the instrumented build failed"; fi
		fi
	fi
	# [lanes] unit, then deps, here (LANE_U, LANE_D), LANE_SUITES on LANE_HOST (LANE_B), the rest in turn
	GHA_OK=1
	if [ -n "$GHA_SUITES" ] && { [ "$COVERAGE" = 1 ] || [ -z "$REPO_DIR" ] || ! command -v gh >/dev/null; }; then
		GHA_OK=0; say "   GHA_SUITES run here: $([ "$COVERAGE" = 1 ] && echo 'a coverage run' || echo 'no REPO_DIR or no gh')"
	fi
	assign_lanes
	B_PID=""; U_PID=""; G_PID=""
	# [gha-here] GitHub not going: its suites here, in the lanes
	if [ -n "$LANE_G" ] && ! gha_start $LANE_G; then
		say "   run here instead: $LANE_G"
		GHA_OK=0; assign_lanes
	fi
	[ -n "$LANE_G" ] && { gha_wait $LANE_G & G_PID=$!; }
	# [release-early] (2026-12-17, speed) the release built beside the suites, not after them: what
	# it builds does not depend on their results - published only when every suite passed (5.),
	# stopped when one failed. A run that publishes nothing builds none
	REL_PID=""
	if [ "$NIGHTLY_PUBLISH" = 1 ] && [ "$REL_CARRIED" != 1 ]; then
		say "   release: building beside the suites - published only if every suite passes"
		# lxc pushes target/glibc*/ and ytpgc/dist/* into its container, which the release
		# rewrites: the release starts once lxc has ended (its row), 30 min at most
		{
			w=0
			case " $NIGHTLY_SUITES " in *" lxc "*)
				until awk -F'\t' '$1 == "lxc" {f = 1} END {exit !f}' "$ROWS" || [ "$w" -ge 180 ]; do sleep 10; w=$((w + 1)); done ;;
			esac
			suite release release
		} & REL_PID=$!
	fi
	if [ -n "$LANE_B$LANE_U$LANE_D" ]; then
		# rmc-node for both docker lanes, before either starts: the rest's rmc finds it built
		case " $LANE_B " in *" topo "*|*" topo-faults "*|*" topo-membership "*|*" rmc "*)
			rmc_prepare > "$LOGS/rmc-build.log" 2>&1; RMC_READY=$?
			[ "$RMC_READY" = 0 ] || say "   rmc-node not built on $RMC_SSH - $LOGS/rmc-build.log" ;;
		esac
		HERE_LANE="$(echo $LANE_U $LANE_D)"
		say "   lanes: ${HERE_LANE:+$HERE_LANE here; }${LANE_B:+$LANE_B on $LANE_HOST; }the rest in turn: ${LANE_REST:-nothing}"
		[ -n "$LANE_B" ] && { host_lane & B_PID=$!; }
		# unit, then deps: both build and test with cargo here - one after the other, not at once
		[ -n "$HERE_LANE" ] && { { h=0; for s in $HERE_LANE; do run_suite "$s" || h=1; done; exit $h; } & U_PID=$!; }
	fi
	# [lxc-lane] lxc, then migrate, beside the rest in turn
	X_PID=""
	if [ -n "$LANE_X" ]; then
		say "   lane: $LANE_X (LXC) beside the rest in turn: ${LANE_REST:-nothing}"
		{ x=0; for s in $LANE_X; do run_suite "$s" || x=1; done; exit $x; } & X_PID=$!
	fi
	for s in $LANE_REST; do run_suite "$s" || RESULT=fail; done
	cov_suite none
	case " $LANE_REST " in *" topo"*|*" rmc "*) rmc_down ;; esac
	for p in $B_PID $U_PID $G_PID $X_PID; do wait "$p" || RESULT=fail; done
	# [m2m-alone] (2026-12-18) pgbench-m2m alone on both docker hosts, the release-early build too:
	# beside its docker builds on the build host every cell ran 10-35% fewer transactions and one
	# never healed (its pulls took every PostgreSQL connection) - it starts once the release has its
	# row. A suite failed already: nothing is published - the release stopped now, as below
	if [ -n "$LANE_LAST" ] && [ -n "$REL_PID" ]; then
		if [ "$RESULT" != pass ]; then
			kill $(tree_of "$REL_PID") 2>/dev/null; wait "$REL_PID" 2>/dev/null
			sed -i '/^release\t/d' "$ROWS"; REL_PID=""
			say "   release: stopped - a suite failed, nothing is published"
		elif kill -0 "$REL_PID" 2>/dev/null && ! awk -F'\t' '$1 == "release" {f = 1} END {exit !f}' "$ROWS"; then
			say "   $LANE_LAST: waits for the release building beside the suites - alone on both docker hosts"
			while kill -0 "$REL_PID" 2>/dev/null && ! awk -F'\t' '$1 == "release" {f = 1} END {exit !f}' "$ROWS"; do sleep 15; done
			say "   $LANE_LAST: the release has ended - its turn"
		fi
	fi
	for s in $LANE_LAST; do run_suite "$s" || RESULT=fail; done
	# the lanes' skips are in their rows, not in this shell
	[ -n "$B_PID$U_PID$G_PID$X_PID" ] && SKIPPED="$(awk -F'\t' '$5 == "skipped" {printf "%s%s", (n++ ? " " : ""), $1}' "$ROWS")"
	if [ "$COVERAGE" = 1 ]; then
		# [yui] after the suites, before the report that takes its lines in: a report, never a failure
		[ "$RESULT" = pass ] && { suite yui-coverage cov_yui || true; }
		if [ "$RESULT" != pass ]; then
			COV_NOTE="coverage not counted: a suite failed"
		elif ! suite coverage cov_report; then
			COV_NOTE="coverage not measured: no report"
		elif ! cov_whole "$COV/coverage.yaml" && cov_whole; then
			COV_NOTE="coverage of these suites only, in the run's logs: nightly/$(basename "$COVERAGE_FILE") stays whole"
		else
			COVERAGE_PCT="$(grep -oP '^coverage=\K.*' "$LOGS/coverage.log" | tail -1)"
			cp "$COV/coverage.yaml" "$COVERAGE_FILE"; echo "$TESTED_FP" > "$STATE/coverage.fp"
			# both: the workspace's here, ytserv's on the badge (badge.py) - one alone read
			# as a drop, 81 -> 74, when both had gone up
			YTS_PCT="$(grep -oP 'name: "ytserv", lines: [0-9]+, percent: \K[0-9.]+' "$COVERAGE_FILE" | head -1)"
			COV_NOTE="coverage ${COVERAGE_PCT}% of yt-cluster's lines${YTS_PCT:+, ytserv ${YTS_PCT}% (on the badge)} (nightly/$(basename "$COVERAGE_FILE"))"
			YUI_PCT="$(grep -oP '^coverage_yui=\K.*' "$LOGS/yui-coverage.log" 2>/dev/null | tail -1)"
			[ -n "$YUI_PCT" ] && COV_NOTE="$COV_NOTE; yui ${YUI_PCT}% (its unit tests and the web scan)"
		fi
		# [yui] the web scan's counts, measured or not (a report)
		if [ -s "$COV/yui/scan/scan.json" ]; then
			SCAN_JSON="$COV/yui/scan/scan.json"
			SCAN_NOTE="yui: $(grep -oP '^summary_yui=\K.*' "$LOGS/yui-coverage.log" | tail -1)"
		elif [ -s "$LOGS/yui-coverage.log" ]; then
			SCAN_NOTE="web scan of yui: not run (yui-coverage.log)"
		fi
	fi
else
	BUILD=fail; RESULT=fail; NOTE="the build failed - no suite ran"
fi
# one try per sources, unless asked: only a whole file ends it, so that deleting it asks again
if [ "$COV_TRY" = 1 ]; then
	if [ -n "$COVERAGE_PCT" ] && cov_whole; then rm -f "$STATE/coverage.tried.fp"; else echo "$TESTED_FP" > "$STATE/coverage.tried.fp"; fi
fi
# tested, whatever the outcome: the same sources are not run again tomorrow - but for new
# code that failed while measured: the next night tests it plain, so a failure only the
# instrumented build has cannot cost the release (3 of the 4 last measurements failed) - and a
# build that failed: nothing was tested, and its fix may be a Cargo.toml the .rs fingerprint does
# not see (2026-11-29: sge's postgres feature)
if [ "$BUILD" = fail ]; then
	say "   not marked as tested: the build failed, no suite ran - the next night runs it"
elif [ "$COVERAGE" = 1 ] && [ "$RESULT" = fail ] && [ "$BUILD" = pass ] && [ "$TRIGGER" != coverage ]; then
	say "   not marked as tested: it failed while measured, the next night runs it plain"
else
	echo "$TESTED_FP" > "$STATE/tested.fp"
fi
# [force] taken: its suites have run (a failed build ran none - it stays for the next run)
if [ "$FORCE" = 1 ] && [ "$BUILD" != fail ] && [ "$DRY" != 1 ]; then
	rm -f "$STATE/force" && say "   [force] state/force removed: its run's suites have run"
fi

# ── 5. publish ──────────────────────────────────────────────────────────────────
# Every step checked by hand, never by `set -e`: these run as an && list (suite
# release release && suite publish publish), where bash ignores it - so
# a failed release build went on to "OK" with no file, publish "published" nothing,
# and the runs of 2026-10-12 and 13 recorded 0.18.81 and 1.18.86 as published and
# renewed the badge while apt still served 0.12.1.
publish() {
	local deb rpm rc purged key deb_urls=()
	deb="$(grep -oP '(?<=^deb=).*' "$LOGS/release.out" 2>/dev/null)"; rpm="$(grep -oP '(?<=^rpm=).*' "$LOGS/release.out" 2>/dev/null)"
	{ [ -f "$deb" ] && [ -f "$rpm" ]; } \
		|| { echo "  FAIL  publish: no release build to publish (deb=${deb:-none} rpm=${rpm:-none})"; return 1; }
	# again, before the repository changes: the token may have gone during the build
	purge_ready || return 1
	# from here on a Ctrl-C, a lost terminal (HUP) or a signal to the run's process group
	# (kill -- -<pgid>): what the steps may have replaced is purged before the run ends as
	# asked - between a replace and its purge, the edge would hand out the file before for
	# a day. A TERM to the main shell alone does not reach this shell: the publish goes on
	# to its end, purges and all, unrecorded (review of 2026-10-27)
	trap 'publish_stopped "$deb" "$rpm" INT' INT; trap 'publish_stopped "$deb" "$rpm" TERM' TERM
	trap 'publish_stopped "$deb" "$rpm" HUP' HUP
	DEB="$deb" REPO_DIR="$REPO_DIR" CONF_DIR="$DIST/repo-conf" CODENAME=yt-cluster PACKAGE=yt-cluster GPG_KEY="$GPG_KEY" \
		INSTALL_HTML="$DIST/install.html" "$INFRA_APT/scripts/publish-apt.sh"; rc=$?
	# [deb-version] the edge holds both a day (the apt host's nginx, $pool_cache) and
	# this build replaced them at the same path: its copies of the earlier one go - after
	# a publish-apt.sh that failed too, which may have replaced them before it did
	key="$(reprepro -b "$REPO_DIR" --list-format '${$filekey}\n' list yt-cluster yt-cluster 2>/dev/null | head -1)"
	[ -n "$key" ] && deb_urls+=("$PUBLIC_APT/$key")
	deb_urls+=("$PUBLIC_APT/$(basename "$deb").sig")
	purge_edge "${deb_urls[@]}"; purged=$?
	[ "$rc" = 0 ] || { echo "  FAIL  deb not published: publish-apt.sh exited $rc"; return 1; }
	# replaced, and the edge's copy not dropped through a round of retries: a second round.
	# Still not: stopped - an index the edge holds against another deb is apt's "Hash Sum
	# mismatch", and the rest checks the edge - with a note of its own: the deb went out at
	# the origin (LOGS/purge.stuck; review of 2026-10-27: the note said "the release build
	# or the publish failed" while the origin served the build)
	if [ "$purged" != 0 ]; then
		purge_edge "${deb_urls[@]}" || { echo "$PKG_V - $PURGE_SHORT" > "$LOGS/purge.stuck"; return 1; }
	fi
	# what apt now serves: the version this run built, or it was not published -
	# and, the version being the release's, this run's build of it
	local now; now="$(published_deb)"
	[ "$now" = "$PKG_V" ] || { echo "  FAIL  deb not published: the repository lists ${now:-nothing}, not $PKG_V"; return 1; }
	cmp -s "$deb" "$(pool_deb)" || { echo "  FAIL  deb not published: the repository's $PKG_V ($(pool_deb)) is not this run's build $DEB_V"; return 1; }
	# only the latest: the signatures of the versions before it go
	find "$REPO_DIR" -maxdepth 1 -name 'yt-cluster_*_amd64.deb.sig' ! -name "$(basename "$deb").sig" -delete
	echo "  OK    deb published: $(basename "$deb"), build $DEB_V"
	# its createrepo fallback bind-mounts the local repository: this host's daemon;
	# KEEP=1: only the latest rpm stays in yum/el9
	DOCKER_HOST=unix:///var/run/docker.sock KEEP=1 RPM="$rpm" REPO_DIR="$REPO_DIR" GPG_KEY="$GPG_KEY" "$DIST/publish_rpm.sh"; rc=$?
	# yum's index and its signature, rewritten in place, and the rpm, when this build is
	# one more of the version (its name carries the build: the same name again) - after a
	# publish_rpm.sh that failed too. And the deb's again: a fetch of the build before,
	# under way at an edge when the file was replaced, may have landed after the purge
	purge_edge "$PUBLIC_APT/yum/el9/repodata/repomd.xml" "$PUBLIC_APT/yum/el9/repodata/repomd.xml.asc" \
		"$PUBLIC_APT/yum/el9/packages/$(basename "$rpm")" "${deb_urls[@]}"; purged=$?
	[ "$rc" = 0 ] || { echo "  FAIL  rpm not published: publish_rpm.sh exited $rc"; return 1; }
	[ "$purged" = 0 ] || return 1
	echo "  OK    rpm published: $(basename "$rpm")"
	# what anyone can install now, as the internet sees it
	public_available "$PKG_V" "$(sha256sum < "$deb" | cut -d' ' -f1)" "$(basename "$rpm")" || return 1
	# apt serves this build from here on, whatever fails after: the next run bumps
	echo "$DEB_V" > "$STATE/published.version"
	# the deb's a last time, once a fetch of the whole of it came and went (public_available's):
	# one of the build before, that long under way, has landed by now too (review of 2026-10-27)
	purge_late "${deb_urls[@]}"
	publish_tgz || return 1
	publish_image || return 1
}
# [deb-version] publish_stopped <deb> <rpm> <signal>: the publish's trap - every URL its
# steps replace, purged, then the signal again, so the run ends as it was asked to
publish_stopped() {
	trap - INT TERM HUP
	local key; key="$(reprepro -b "$REPO_DIR" --list-format '${$filekey}\n' list yt-cluster yt-cluster 2>/dev/null | head -1)"
	echo "  WARN  publish stopped (SIG$3): purging what it may have replaced"
	if cf_purge ${key:+"$PUBLIC_APT/$key"} "$PUBLIC_APT/$(basename "$1").sig" \
		"$PUBLIC_APT/yum/el9/repodata/repomd.xml" "$PUBLIC_APT/yum/el9/repodata/repomd.xml.asc" \
		"$PUBLIC_APT/yum/el9/packages/$(basename "$2")" \
		"$PUBLIC_APT/paks/yt-cluster-latest.tar.gz" "$PUBLIC_APT/paks/yt-cluster-latest.tar.gz.sha256" \
		"$PUBLIC_APT/paks/yt-cluster-latest.tar.gz.sig" "$PUBLIC_APT/paks/yt-cluster.json"; then
		echo "  WARN  purged"
	else
		echo "  WARN  not purged: $PURGE_SHORT"
	fi
	kill -"$3" "$BASHPID"
}

# What the publish step put out besides the deb and the rpm, a line each, for the
# record (publish runs in a shell of its own): tgz=<build>, image=<ref>
PUBLISHED_OUT="$LOGS/published.out"
# [tgz] The static (musl) ytctl and ytserv and every major's extension, for a host
# with no deb or rpm (ytcluster_dist/build_tgz.sh, from the release build), into
# REPO_DIR/paks by its convention (infra_apt publish-pak.sh):
# yt-cluster-<build>-<sha8>.tar.gz with its .sha256 and .sig, the
# yt-cluster-latest.tar.gz link to it, and the manifest yt-cluster.json.
publish_tgz() {
	local out tgz sum got art i rc
	out="$(mktemp)"
	GITHUB_OUTPUT="$out" "$DIST/build_tgz.sh" "$GIT_ROOT" \
		|| { echo "  FAIL  tgz: build_tgz.sh exited $?"; rm -f "$out"; return 1; }
	tgz="$(grep -oP '(?<=^tgz=).*' "$out" | tail -1)"; rm -f "$out"
	[ -f "$tgz" ] || { echo "  FAIL  tgz: build_tgz.sh named no tarball"; return 1; }
	TGZ="$tgz" NAME=yt-cluster VERSION="$DEB_V" REPO_DIR="$REPO_DIR" GPG_KEY="$GPG_KEY" "$INFRA_APT/scripts/publish-pak.sh"; rc=$?
	# the link and the manifest revalidate within minutes; the edge's copies go now -
	# after a publish-pak.sh that failed too
	purge_late "$PUBLIC_APT/paks/yt-cluster-latest.tar.gz" "$PUBLIC_APT/paks/yt-cluster-latest.tar.gz.sha256" \
		"$PUBLIC_APT/paks/yt-cluster-latest.tar.gz.sig" "$PUBLIC_APT/paks/yt-cluster.json"
	[ "$rc" = 0 ] || { echo "  FAIL  tgz not published: publish-pak.sh exited $rc"; return 1; }
	sum="$(sha256sum < "$tgz" | cut -d' ' -f1)"; art="yt-cluster-$DEB_V-${sum:0:8}.tar.gz"
	for i in $(seq 1 6); do
		got="$(public_get -m 120 "$PUBLIC_APT/paks/$art" 2>/dev/null | sha256sum | cut -d' ' -f1)"
		[ "$got" = "$sum" ] && break
		sleep 10
	done
	[ "$got" = "$sum" ] || { echo "  FAIL  tgz not available: $PUBLIC_APT/paks/$art (sha256 ${got:0:12})"; return 1; }
	echo "  OK    tgz available: $PUBLIC_APT/paks/$art, and as paks/yt-cluster-latest.tar.gz"
	echo "tgz=$DEB_V" >> "$PUBLISHED_OUT"
}
# [image] dbinvent/yt of this build (ytcluster_dist/docker/publish.sh): built on
# DOCKER_HOST from the package as apt.dbinvent.com serves it - checked above -,
# started and checked there (docker/smoke.sh), pushed as the build, its major.minor
# and latest. The Docker Hub token: DOCKER_TOKEN in infra_apt/.env, read by infra_apt
# publish-docker.sh and kept out of this shell.
publish_image() {
	PUSH=1 REPO_DIR="$REPO_DIR" INFRA_APT="$INFRA_APT" TRIVY_GATE=1 TRIVY_IMAGE="$TRIVY_IMAGE" TRIVY_IGNORE="$TESTS/.trivyignore" \
		"$DIST/docker/publish.sh" "$DEB_V" \
		|| { echo "  FAIL  image not published: docker/publish.sh exited $?"; return 1; }
	echo "image=dbinvent/yt:$DEB_V" >> "$PUBLISHED_OUT"
	trivy_badge
}
# [trivy-badge] The Trivy badge (the README's, dbinvent.com's) is yt-cluster-lite's trivy-image.yml
# on dbinvent/yt:latest. Its daily schedule starts hours late on GitHub (2026-12-04: 9 h), so
# a red one on the image before stayed red past the publish that fixed it. Started here on
# the image just pushed, which passed the same scan in the security gate. One that does not
# start is a WARN: the badge waits for the daily run.
TRIVY_REPO="${TRIVY_REPO:-DBinvent/yt-cluster-lite}"
trivy_badge() {
	if gh workflow run trivy-image.yml -R "$TRIVY_REPO" --ref main >> "$LOGS/gha.log" 2>&1; then
		echo "  OK    trivy badge: its scan started on dbinvent/yt:latest ($TRIVY_REPO)"
	else
		echo "  WARN  trivy badge: its scan not started ($LOGS/gha.log) - the badge waits for the daily run"
	fi
}
# [sbom] each product's SBOMs and Trivy's result in its public repository: security.sh
source "$HERE/security.sh"
# [security-gate] the step between the release build and the publish (security.sh)
# One that stops a run leaves STATE/gate.blocked: the next run goes again on the same
# sources (the trigger, above), since the fix is seldom a .rs change - a crate taken up
# in Cargo.lock, a finding accepted in .trivyignore, a Debian package fixed upstream.
# A pass, or a run that fails before the gate, takes it away.
security_step() {
	local deb; deb="$(grep -oP '(?<=^deb=).*' "$LOGS/release.out" 2>/dev/null)"
	[ -f "$deb" ] || { echo "  FAIL  security: no release build to check (deb=${deb:-none})"; return 1; }
	# the image is built on another docker host or nowhere (infra_apt publish-docker.sh)
	case "${DOCKER_HOST:-}" in
		ssh://*|tcp://*) ;;
		*) echo "  FAIL  security: no build host for the image - NIGHTLY_DOCKER_HOST (ssh:// or tcp://) is needed to publish"
		   touch "$STATE/gate.blocked"; return 1 ;;
	esac
	if security_gate "$deb"; then rm -f "$STATE/gate.blocked"; else touch "$STATE/gate.blocked"; return 1; fi
}
# [publish] The apt index and the rpm as the internet sees them: through public
# DNS, not this host's /etc/hosts, which may name the apt host's LAN address. Up to
# a minute, for the edge to revalidate (the index is served max-age=0).
public_get() { curl -fsS -m 20 --doh-url https://1.1.1.1/dns-query "$@"; }
# [deb-version] The edge's copies of what a step replaced, dropped (cf_purge). A step
# of the publish, not a best effort: a file it replaced at the same URL, the edge hands
# out the one before for up to a day - a newer index against an older deb is apt's
# "Hash Sum mismatch" (2026-10-27: no token in .env, the purge only warned, and
# 1.20.4's index went out against the edge's 1.20.3).
purge_edge() { # <url>...
	if cf_purge "$@"; then echo "  OK    edge purged: $*"; return 0; fi
	echo "  FAIL  edge not purged: $* - $PURGE_SHORT${PURGE_WHY:+ ($PURGE_WHY)}"
	return 1
}
# [deb-version] purge_late <url>...: purge_edge for what a step replaced once the deb and
# the rpm are out and checked: one that fails is a WARN and a word in the run's note
# (LOGS/purge.late), not a failed step - the build is published whatever this says, and
# a failed step records it as not, and skips the ones after it (review of 2026-10-27)
purge_late() { # <url>...
	if cf_purge "$@"; then echo "  OK    edge purged: $*"; return 0; fi
	echo "  WARN  edge not purged: $* - $PURGE_SHORT${PURGE_WHY:+ ($PURGE_WHY)}"
	echo "$PURGE_SHORT" >> "$LOGS/purge.late"
}
# [deb-version] Whether purge_edge can drop what the publish will replace: a purge of
# a URL nothing is cached under, as nightly/cf-purge-token.sh checks the token it
# makes. Asked before anything changes - one that fails publishes nothing, and apt
# keeps serving the build before it, whole. Why, in a few words, for the run's note:
# LOGS/purge.why.
purge_ready() {
	if cf_purge "$PUBLIC_APT/cf-purge-token.check"; then echo "  OK    edge purge: the token purges"; return 0; fi
	local hint=""
	# no token, or one the API refuses: one to make; anything else - DNS, a timeout,
	# a 5xx - is not the token's doing
	case "$PURGE_SHORT" in "no CF_ZONE_ID"*|"Cloudflare refused"*|"Cloudflare did not"*) hint=" - nightly/cf-purge-token.sh sets a token up" ;; esac
	echo "$PURGE_SHORT$hint" > "$LOGS/purge.why"
	echo "  FAIL  nothing published: the edge purge failed - $PURGE_SHORT$hint${PURGE_WHY:+ ($PURGE_WHY)}"
	return 1
}
# [deb-version] By checksum, not version: the release's version stands for each of
# its builds. And the file itself, as the edge hands it out - the pool path is the
# release's too, and an earlier build held at the edge against this index is apt's
# "Hash Sum mismatch" (the apt host's nginx: raw/nginx-apt.conf, $pool_cache).
public_available() { # <deb version> <its sha256> <rpm file name>
	local v="" s="" f="" i
	for i in $(seq 1 12); do
		read -r v s f <<< "$(public_get "$PUBLIC_APT/dists/yt-cluster/restricted/binary-amd64/Packages" 2>/dev/null \
			| awk '/^Package: yt-cluster$/ {p = 1} p && /^Version:/ {v = $2} p && /^SHA256:/ {s = $2} p && /^Filename:/ {f = $2} p && /^$/ {exit} END {print v, s, f}')"
		[ "$v" = "$1" ] && [ "$s" = "$2" ] && break
		sleep 5
	done
	{ [ "$v" = "$1" ] && [ "$s" = "$2" ]; } \
		|| { echo "  FAIL  deb not available: $PUBLIC_APT serves ${v:-nothing}${s:+ (sha256 ${s:0:12})}, not $1 (sha256 ${2:0:12})"; return 1; }
	echo "  OK    deb available: $PUBLIC_APT serves yt-cluster $1 (sha256 ${2:0:12})"
	for i in $(seq 1 6); do
		# a fetch that failed hashes nothing: not another build (review of 2026-10-27)
		if ! s="$(public_get -m 120 "$PUBLIC_APT/$f" 2>/dev/null | sha256sum | cut -d' ' -f1)"; then
			s=""; echo "  WARN  deb file: $PUBLIC_APT/$f could not be fetched"
		elif [ "$s" = "$2" ]; then
			break
		# another build: a fetch of it under way when the file was replaced landed at this
		# edge after the purges - it holds that a day, so it is dropped again before the
		# next look (review of 2026-10-27)
		elif cf_purge "$PUBLIC_APT/$f"; then
			echo "  WARN  deb file: $PUBLIC_APT/$f is another build (sha256 ${s:0:12}) - purged again"
		else
			echo "  WARN  deb file: $PUBLIC_APT/$f is another build (sha256 ${s:0:12}) - not purged: $PURGE_SHORT"
		fi
		[ "$i" = 6 ] || sleep 10
	done
	[ "$s" = "$2" ] || { echo "  FAIL  deb not available: $PUBLIC_APT/$f $([ -n "$s" ] && echo "is another build (sha256 ${s:0:12}) - held at the edge?" || echo "could not be fetched")"; return 1; }
	echo "  OK    deb file: $PUBLIC_APT/$f is this build"
	public_get -o /dev/null -I "$PUBLIC_APT/yum/el9/packages/$3" 2>/dev/null \
		|| { echo "  FAIL  rpm not available: $PUBLIC_APT/yum/el9/packages/$3"; return 1; }
	echo "  OK    rpm available: $PUBLIC_APT/yum/el9/packages/$3"
}
# [release-early] a release building beside suites of which one failed, or in a run that does not
# publish: stopped, its row (if it wrote one) dropped - the next round builds its own
if [ -n "$REL_PID" ] && { [ "$RESULT" != pass ] || [ "$NIGHTLY_PUBLISH" != 1 ]; }; then
	kill $(tree_of "$REL_PID") 2>/dev/null; wait "$REL_PID" 2>/dev/null
	sed -i '/^release\t/d' "$ROWS"; REL_PID=""
	say "   release: stopped - a suite failed, nothing is published"
fi
# [security-gate] a run that failed before the gate: the marker goes - a failure
# waits for new code, as always
[ "$RESULT" = pass ] || rm -f "$STATE/gate.blocked"
if [ "$RESULT" = pass ] && [ "$NIGHTLY_PUBLISH" = 1 ]; then
	# [yui-early] (2026-12-17, speed) every suite passed: nightly-all.sh starts publish.sh yui now,
	# beside this release, not after the round - the marker names this run
	[ "$DRY" = 1 ] || basename "$LOGS" > "$STATE/suites-passed"
	# out, or the deb and the rpm out and a step after them failed: publish wrote
	# published.version once both were public - this run's build, the start having bumped
	# past the one there. Published either way, a pass: what apt serves is tested and
	# out, and the note names the step (owner, 2026-10-27; it said "not published" while
	# apt served the build)
	# [docs] every code of the build on docs.dbinvent.com first: none published that the site lacks
	# [rerun-steps] the release carried: its build not made again
	# [release-early] the one building beside the suites waited for, not built again
	release_step && suite security-gate security_step \
		&& suite codes "$HERE/docs_codes.sh" "$DEB_V" && suite publish publish; pub=$?
	if [ "$pub" = 0 ] || [ "$(cat "$STATE/published.version" 2>/dev/null)" = "$DEB_V" ]; then
		PUBLISHED_DEB="$PKG_V"; PUBLISHED_RPM="$DEB_V"   # the deb as apt lists it; its build: version.deb
		echo "$DEB_V" > "$STATE/published.version"
		PUBLISHED_TGZ="$(grep -oP '(?<=^tgz=).*' "$PUBLISHED_OUT" 2>/dev/null | tail -1)"
		PUBLISHED_IMAGE="$(grep -oP '(?<=^image=).*' "$PUBLISHED_OUT" 2>/dev/null | tail -1)"
		# the step by its name only - the note is committed, no host in it
		[ "$pub" = 0 ] || NOTE="published; then the $(grep -m1 -oP '(?<=FAIL  )(tgz|image)' "$LOGS/publish.log" 2>/dev/null || echo next) step failed (publish.log)"
	else
		RESULT=fail; NOTE="tested green, but the release build or the publish failed"
		# refused for the edge purge, before anything was built or replaced (purge_ready)
		[ -s "$LOGS/purge.why" ] && NOTE="tested green, but nothing published: the edge purge failed - $(cat "$LOGS/purge.why")"
		# the deb replaced at the origin, its edge copy not purged in two rounds: the rest stopped
		[ -s "$LOGS/purge.stuck" ] && NOTE="tested green; the deb $(cat "$LOGS/purge.stuck") - replaced at the origin, the edge's copy not purged: purge its URLs by hand (publish.log), the rpm and the rest not published"
		# [security-gate] stopped before anything changed
		awk -F'\t' '$1=="security-gate" && $5=="fail" {f=1} END {exit !f}' "$ROWS" \
			&& NOTE="tested green, but nothing published: the security check before the publish stopped it (security-gate.log) - the next run tries again"
		# [docs] the codes not on docs.dbinvent.com: nothing published
		awk -F'\t' '$1=="codes" && $5=="fail" {f=1} END {exit !f}' "$ROWS" \
			&& NOTE="tested green, but nothing published: the error codes did not reach docs.dbinvent.com (codes.log) - the next run tries again"
	fi
elif [ "$TRIGGER" = coverage ] && [ "$RESULT" = pass ]; then
	NOTE="tested green; a run for coverage alone publishes nothing"
elif [ "$RESULT" = pass ]; then
	NOTE="tested green; publishing is off (NIGHTLY_PUBLISH=0)"
elif [ -z "$NOTE" ]; then
	if [ "$TRIGGER" = coverage ]; then NOTE="a suite failed while measuring"; else NOTE="not published: a suite failed"; fi
fi
# published, and an edge's copy not dropped after it (purge_late)
[ -s "$LOGS/purge.late" ] && NOTE="${NOTE:+$NOTE; }the edge not purged after the publish - $(tail -1 "$LOGS/purge.late") (publish.log)"
[ -n "$COV_NOTE" ] && NOTE="${NOTE:+$NOTE; }$COV_NOTE"
[ -n "$SCAN_NOTE" ] && NOTE="${NOTE:+$NOTE; }$SCAN_NOTE"
# no host names here: results.yaml is committed (the reason is in the suite's log)
[ -n "$SKIPPED" ] && NOTE="${NOTE:+$NOTE; }skipped: $SKIPPED (its outside service did not answer)"
[ -n "$RERUN_FROM" ] && NOTE="rerun of $RERUN_FROM's failed $([ -n "$RERUN_STEPS" ] && echo "steps ($RERUN_STEPS), the build and the suites" || echo "suites ($NIGHTLY_SUITES), the others") carried from it${NOTE:+; $NOTE}"

# ── 6. the record ───────────────────────────────────────────────────────────────
END="$(now)"
# [flags-ab] topology 29b_flags_ab's one-line measurement of the flags that are off by
# default (peer_stream, one_pc): informational, it never fails the run
AB_LINE="$(grep -h '^  AB: ' "$LOGS"/topology-[1-9].log "$LOGS/topology.log" 2>/dev/null | tail -1 | sed 's/^  AB: //' || true)"
export START END TRIGGER CHANGED DEB_V YTS_V BUMPED RESULT BUILD NOTE PUBLISHED_DEB PUBLISHED_RPM PUBLISHED_TGZ PUBLISHED_IMAGE RUN_ID ROWS RESULTS COVERAGE_PCT AB_LINE YUI_PCT SCAN_JSON
export DURATION=$(( $(secs) - T0 ))
export REVS="$(for r in $WATCH; do echo "$r=${REV[$r]}"; done)"
python3 - <<'EOF'
import json, os
q = json.dumps  # a JSON string is a YAML double-quoted scalar
e = os.environ
rows = []
carried = {}
for line in open(e["ROWS"]):
    n, p, f, s, r, log, *frm = line.rstrip("\n").split("\t")
    rows.append((n, int(p), int(f), int(s), r))
    if frm and frm[0]:
        carried[n] = frm[0]  # [rerun] counted in that run, not this one
STEPS = ("build", "coverage-build", "coverage", "yui-coverage", "release", "security-gate", "publish")
suites = [r for r in rows if r[0] not in STEPS]
steps = [r for r in rows if r[0] in STEPS]
out = []
if not os.path.exists(e["RESULTS"]) or os.path.getsize(e["RESULTS"]) == 0:
    out.append("# YT Cluster nightly end-to-end runs, oldest first - one entry per run, appended by\n"
               "# nightly/nightly.sh. A page lists them newest first by reading in reverse.\n")
out.append(f"- run: {q(e['RUN_ID'])}")
out.append(f"  started: {q(e['START'])}")
out.append(f"  finished: {q(e['END'])}")
out.append(f"  minutes: {round(int(e['DURATION']) / 60)}")
out.append(f"  trigger: {e['TRIGGER']}")
out.append(f"  changed: [{', '.join(q(c) for c in e['CHANGED'].split())}]")
out.append(f"  sources: {{{', '.join(q(k) + ': ' + q(v) for k, v in (x.split('=', 1) for x in e['REVS'].split()))}}}")
out.append(f"  version: {{deb: {q(e['DEB_V'])}, ytserv: {q(e['YTS_V'])}, bumped: {e['BUMPED']}}}")
out.append("  steps:")
for n, p, f, s, r in steps:
    # [rerun-steps] a step carried (the build, the release): that run's, not this one's
    frm = f", from: {q(carried[n])}" if n in carried else ""
    out.append(f"    - {{name: {n}, result: {r}, minutes: {round(s / 60)}{frm}}}")
out.append("  suites:")
for n, p, f, s, r in suites:
    frm = f", from: {q(carried[n])}" if n in carried else ""
    out.append(f"    - {{name: {q(n)}, passed: {p}, failed: {f}, minutes: {round(s / 60)}, result: {r}{frm}}}")
if not suites:
    out[-1] = "  suites: []"
out.append(f"  totals: {{passed: {sum(r[1] for r in suites)}, failed: {sum(r[2] for r in suites)}}}")
out.append(f"  result: {e['RESULT']}")
if e.get("COVERAGE_PCT"):
    out.append(f"  coverage: {e['COVERAGE_PCT']}")
# [yui] the web UI's coverage and the web scan's counts by severity (coverage.sh yui)
if e.get("YUI_PCT"):
    out.append(f"  coverage_yui: {e['YUI_PCT']}")
if e.get("SCAN_JSON") and os.path.exists(e["SCAN_JSON"]):
    sc = json.load(open(e["SCAN_JSON"]))
    z, n = sc.get("zap", {}), sc.get("nuclei", {})
    ran = sc.get("ran") or {"zap": True, "nuclei": True}
    zs = ("{high: %d, medium: %d, low: %d}" % (z.get("high", 0), z.get("medium", 0), z.get("low", 0))) if ran.get("zap") else q("not run")
    ns = ("{critical: %d, high: %d, medium: %d, low: %d}" % (n.get("critical", 0), n.get("high", 0), n.get("medium", 0),
                                                           n.get("low", 0))) if ran.get("nuclei") else q("not run")
    ck = sc.get("checks") or {}
    out.append(f"  scan: {{zap: {zs}, nuclei: {ns}, checks: {{zap: {int(ck.get('zap', 0))}, nuclei: {int(ck.get('nuclei', 0))}}}}}")
pub = {k: v for k, v in (("deb", e["PUBLISHED_DEB"]), ("rpm", e["PUBLISHED_RPM"]), ("tgz", e.get("PUBLISHED_TGZ")),
                         ("image", e.get("PUBLISHED_IMAGE"))) if v}
out.append("  published: " + ("{" + ", ".join(f"{k}: {q(v)}" for k, v in pub.items()) + "}" if pub else "null"))
if e.get("AB_LINE"):
    out.append(f"  ab: {q(e['AB_LINE'])}")
if e["NOTE"]:
    out.append(f"  note: {q(e['NOTE'])}")
with open(e["RESULTS"], "a") as fh:
    fh.write("\n".join(out) + "\n")
EOF

# ── 7. the badge, the security reports, the history ────────────────────────────
# [sbom] each product's SBOMs and Trivy's result, after a green run
if [ "$RESULT" = pass ]; then
	security_reports >> "$LOGS/security.log" 2>&1
	say "   security: $(grep -cE '^  OK ' "$LOGS/security.log") report(s) written (security.log)"
fi
# [sbom] the published debs' libraries and licenses into dbinvent.com's D1 (its /licenses page):
# only after a publish, so the page tells what can be installed; one that fails is a WARN
if [ -n "$PUBLISHED_DEB" ]; then
	if python3 -I "$HERE/deb_libs.py" >> "$LOGS/deb-libs.log" 2>&1; then
		say "   licenses: $(tail -1 "$LOGS/deb-libs.log")"
	else
		say "   WARN  licenses: not written to the site's D1 (deb-libs.log)"
	fi
fi
# the badges vouch for what can be installed: only a promotion moves the nightly one,
# straight on the apt host; a run for coverage alone that measured it, on sources already
# tested, renews the coverage one, and badge.py draws the nightly one from the same promotion
if [ -z "$PUBLISHED_DEB" ] && { [ -z "$COVERAGE_PCT" ] || [ "$TRIGGER" != coverage ] || ! cov_whole; }; then
	say "   badges kept: this run published nothing and is no whole measurement of tested sources"
elif python3 "$HERE/badge.py" --out "$REPO_DIR/paks/nightly/badge.svg"; then
	say "   badges renewed: ${PUBLISHED_DEB:-coverage measured}"
else
	say "   badges not written: the previous ones stay"
fi
# [safety] the regular ytserv's: what it links audited, its own crates unsafe-free
if [ -n "$PUBLISHED_DEB" ]; then
	if YT_PGXT="$YT_PGXT" python3 "$HERE/safety_badge.py" --out "$REPO_DIR/paks/nightly/ytserv-safety.svg"; then
		say "   safety badge renewed"
	else
		say "   safety badge not written: the previous one stays"
	fi
fi
# [scan] the web scan's report beside its badges, paks/nightly/scan/ (report.html, ZAP's zap.html,
# scan.json): this run's, when it scanned yui - the yui page's ZAP and Nuclei badges link to it
if [ -n "$SCAN_JSON" ] && [ -s "$SCAN_JSON" ]; then
	if (d="$(dirname "$SCAN_JSON")"; dst="$REPO_DIR/paks/nightly/scan"; mkdir -p "$dst" || exit 1
		for f in report.html zap.html scan.json; do
			if [ -f "$d/$f" ]; then install -m 644 "$d/$f" "$dst/$f" || exit 1; fi
		done); then
		say "   scan report renewed"
	else
		say "   scan report not written: the previous one stays"
	fi
fi
# a run never pushes work in progress along with its history: not on main, or
# with commits of its own waiting there, the files wait for a hand push
if [ "${NIGHTLY_PUSH:-0}" = 1 ]; then
	if [ "$(git -C "$TESTS" rev-parse --abbrev-ref HEAD)" != main ] \
	   || [ -n "$(git -C "$TESTS" rev-list origin/main..HEAD 2>/dev/null)" ]; then
		say "   results not pushed: not on main, or unpushed commits wait there"
	elif PUSHED=(nightly/results.yaml) \
	     && { [ ! -f "$COVERAGE_FILE" ] || PUSHED+=(nightly/coverage.yaml); } \
	     && { [ ! -f "$HERE/coverage.md" ] || PUSHED+=(nightly/coverage.md); } \
	     && { [ ! -d "$TESTS/security" ] || PUSHED+=(security); } \
	     && git -C "$TESTS" add -- "${PUSHED[@]}" \
	     && git -C "$TESTS" commit -q -m "nightly $RUN_ID: $RESULT" -- "${PUSHED[@]}" \
	     && git -C "$TESTS" push -q origin HEAD:main; then
		say "   results pushed"
	else
		say "   results not pushed"
	fi
fi
# ── 8. what a release would stop at: publish.sh yt's checks, nothing done ────────────────────
PUBLISH_SH="${PUBLISH_SH:-$GIT_ROOT/publish.sh}"
BLOCKED_MD="${BLOCKED_MD:-$GIT_ROOT/yt_blocked.md}"
if [ -x "$PUBLISH_SH" ]; then
	# no -y, ever: its checks only; no terminal, so no colours and no question
	timeout 1800 "$PUBLISH_SH" yt < /dev/null > "$LOGS/publish-check.log" 2>&1
	rc=$?
	# every block of its conclusion - BLOCKED, BLOCKED BY PR, CHANGED (files not added; not
	# CHANGED CLEAN) - and gh's own (not signed in, the signing key not on the account)
	blocked="$(grep -E '^ +(BLOCKED|CHANGED +\[|BLOCK gh:)' "$LOGS/publish-check.log")"
	{
		echo "# publish.sh yt, checked after nightly $RUN_ID ($RESULT)"
		echo
		if [ -n "$blocked" ]; then
			echo "$(grep -c . <<< "$blocked") project(s) BLOCKED - fix each, then run publish.sh yt again:"
			echo; echo '```text'; echo "$blocked"; echo '```'
		else
			echo "Nothing blocked (publish.sh exit $rc)."
		fi
		echo; echo "## publish.sh yt's output"; echo; echo '```text'
		cat "$LOGS/publish-check.log"; echo '```'
	} > "$BLOCKED_MD.tmp" && mv "$BLOCKED_MD.tmp" "$BLOCKED_MD"   # whole or not at all: a watcher never reads half
	say "   publish.sh yt: $([ -n "$blocked" ] && echo "$(grep -c . <<< "$blocked") blocked" || echo "nothing blocked") - $BLOCKED_MD"
else
	say "   publish.sh yt not checked: no $PUBLISH_SH"
fi
say "== nightly $RESULT: $(awk -F'\t' '$1!="build"&&$1!="coverage-build"&&$1!="coverage"&&$1!="yui-coverage"&&$1!="release"&&$1!="security-gate"&&$1!="publish"{p+=$2;f+=$3} END{print p+0" passed, "f+0" failed"}' "$ROWS"), $(( ($(secs) - T0) / 60 )) min${PUBLISHED_DEB:+, published $PUBLISHED_DEB}${NOTE:+ - $NOTE}"
say "   logs: $LOGS"
[ "$RESULT" = pass ]
