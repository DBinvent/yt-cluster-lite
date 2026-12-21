#!/usr/bin/env bash
# Code coverage of the nightly's tests: the lines of yt-cluster's Rust workspace that
# the unit tests and the end-to-end suites ran. nightly/nightly.sh measures it in a
# run where it is due (nightly.sh says when; or with --coverage), through these:
#
#   nightly/coverage.sh build <deb> <out.deb>   # instrumented ytserv, ytserv-all + ytctl, and <deb> carrying them
#   nightly/coverage.sh unit                    # the workspace's cargo tests, instrumented
#   nightly/coverage.sh report <dir> <yaml>     # <dir>/e2e/<suite>/*.profraw + the unit profiles
#   nightly/coverage.sh yui <dir>               # yui's: its unit tests + a web scan of it, into <dir>/yui
#
# yui: the web UI's lines (its checkout: YUI_SRC), the unit tests (cargo llvm-cov --bins) and
#   what a web scan reaches: its Dockerfile's coverage target - yui instrumented - built on
#   DOCKER_HOST and started there with a PostgreSQL, scanned by ZAP and Nuclei (infra_apt's
#   scripts/scan-web.sh: INFRA_APT), stopped (SIGTERM: each yui process writes its counts) and
#   its counts read in the image itself. Written: <dir>/yui/unit.lcov, e2e.lcov, scan/ (the
#   scanners' reports, scan.json their counts by severity) and yui.yaml, which report appends to
#   <yaml>. The scan is a report: its findings never fail this, nor the run.
#   [unit-first] A failed unit test is still measured (--ignore-run-fail; yui's tests badge says
#   it failed). No unit profile at all: no yui.yaml and a failure - the scan's lines alone are no
#   coverage of yui (they once put 8% on the page for 90%), so its badges stay as they were.
#
# build: ytserv, ytserv-all (the test clusters run it) and ytctl, release profile,
#   yt-pgxt's own crates compiled with
#   `-C instrument-coverage --cfg yt_coverage` (coverage-rustc.sh; the registry
#   crates plain), in yt-pgxt/target/coverage - never target/release, which the
#   release build reads. The package is <deb> with those binaries swapped in and
#   /var/lib/yt-cluster-cov (mode 1777) added: every suite installs it in place of
#   <deb>, and an instrumented process writes its counts there itself
#   (ytcluster-types/src/coverage.rs) - rewritten every 5 s, so a node killed by
#   its test keeps all but its last seconds. A suite mounts a docker volume of its
#   own over the directory (YX_COV_MOUNT), so the counts outlive the containers.
# unit: `cargo llvm-cov --workspace --no-fail-fast --no-report`, then ytserv-all's
#   (--features ytserv/rppd) - the unit suite of a coverage run, the same tests and
#   the same "test result:" lines.
# report: per suite, every end-to-end suite together, and the unit tests merged
#   with them, line by line. The unit tests are a debug build and the suites ran a
#   release one, so the two are merged as lines (lcov), not as LLVM profiles:
#   llvm-cov keeps one record per function, and a debug and a release build of
#   the same function do not share counters. Written: <yaml> (totals, per crate,
#   per suite - no paths or hosts, it is committed), <dir>/coverage.txt (every
#   file), <dir>/combined.lcov, <dir>/unit-html and <dir>/e2e-html; each suite's
#   profiles merged in <dir>/e2e/<suite>.profdata, the raw ones deleted.
#
# Counted: yt-pgxt's own sources - not the registry crates, not the sibling
# repositories ytserv builds from (rppd, sge, diff-doc-rs), not the generated
# protobuf code (protogen/). A unit test's own lines count, as cargo llvm-cov
# counts them.
set -uo pipefail
HERE="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
TESTS="$(cd "$HERE/.." && pwd)"
if [ -f "$TESTS/.env" ]; then
	_keep="$(export -p)"; set -a; . "$TESTS/.env"; set +a; eval "$_keep"; unset _keep
fi
YT_PGXT="${YT_PGXT:-$(cd "$TESTS/../.." && pwd)/yt-cluster}"
COV_TARGET="$YT_PGXT/target/coverage"
LLVM_BIN="$(rustc --print sysroot)/lib/rustlib/$(rustc -vV | awk '/^host:/{print $2}')/bin"
IGNORE='/\.cargo/|/rustc/|/target/|/protogen/'

die() { echo "  FAIL  coverage: $*"; exit 1; }

build() {
	local deb="$1" out="$2" stage
	[ -f "$deb" ] || die "no package $deb"
	command -v cargo-llvm-cov >/dev/null && [ -x "$LLVM_BIN/llvm-profdata" ] \
		|| die "needs cargo-llvm-cov and the llvm-tools component (rustup component add llvm-tools-preview)"
	(cd "$YT_PGXT" && export YT_COV_ROOT="$(realpath "$YT_PGXT")" RUSTC_WRAPPER="$HERE/coverage-rustc.sh" \
		CARGO_TARGET_DIR="$COV_TARGET" && cargo build --release -p ytserv -p ytctl \
		&& cargo build --release -p ytserv --features ytserv/rppd --bin ytserv-all) \
		|| die "the instrumented build failed"
	stage="$(mktemp -d)"
	dpkg-deb -R "$deb" "$stage" || die "cannot unpack $deb"
	install -m 755 "$COV_TARGET/release/ytserv" "$stage/usr/local/bin/yt-cluster/ytserv"
	install -m 755 "$COV_TARGET/release/ytserv-all" "$stage/usr/local/bin/yt-cluster/ytserv-all"
	install -m 755 "$COV_TARGET/release/ytctl" "$stage/usr/local/bin/ytctl"
	install -d -m 1777 "$stage/var/lib/yt-cluster-cov"
	(cd "$stage" && find . -path ./DEBIAN -prune -o -type f -printf '%P\0' | sort -z | xargs -0 md5sum > DEBIAN/md5sums)
	sed -i "s/^Installed-Size: .*/Installed-Size: $(du -sk --exclude=DEBIAN "$stage" | cut -f1)/" "$stage/DEBIAN/control"
	dpkg-deb --root-owner-group -Zgzip -b "$stage" "$out" >/dev/null || die "cannot pack $out"
	rm -rf "$stage"
	echo "  OK    coverage package: $(basename "$out")"
}

unit() {
	cd "$YT_PGXT" || return 1
	local rc=0
	# --no-report keeps the profiles of earlier measurements, and the report would merge them
	cargo llvm-cov clean --workspace || rc=1
	cargo llvm-cov --workspace --no-fail-fast --no-report || rc=1
	cargo llvm-cov -p ytserv --features ytserv/rppd --bin ytserv-all --no-fail-fast --no-report || rc=1
	return $rc
}

# lcov <out.lcov> <profraw...>: what those profiles ran in the instrumented binaries
e2e_lcov() {
	local out="$1"; shift
	"$LLVM_BIN/llvm-profdata" merge -sparse --failure-mode=all "$@" -o "${out%.lcov}.profdata" 2>"${out%.lcov}.merge.log" \
		|| { echo "  WARN  no usable profile for $(basename "$out")"; return 1; }
	"$LLVM_BIN/llvm-cov" export -format=lcov -instr-profile "${out%.lcov}.profdata" \
		-ignore-filename-regex="$IGNORE" "$COV_TARGET/release/ytserv" -object "$COV_TARGET/release/ytserv-all" -object "$COV_TARGET/release/ytctl" > "$out"
}

report() {
	local dir="$1" yaml="$2" s files
	mkdir -p "$dir"
	if (cd "$YT_PGXT" && cargo llvm-cov report --lcov --output-path "$dir/unit.lcov" --ignore-filename-regex "$IGNORE") >/dev/null 2>"$dir/unit.log"; then
		(cd "$YT_PGXT" && cargo llvm-cov report --html --output-dir "$dir/unit-html" --ignore-filename-regex "$IGNORE") >/dev/null 2>&1
	else
		echo "  WARN  no unit profiles: $(tail -1 "$dir/unit.log")"; rm -f "$dir/unit.lcov"
	fi
	for s in "$dir"/e2e/*/; do
		[ -d "$s" ] || continue
		mapfile -t files < <(find "$s" -name '*.profraw' -size +0)
		[ "${#files[@]}" -gt 0 ] || { echo "  WARN  $(basename "$s"): no profiles"; continue; }
		e2e_lcov "$dir/e2e/$(basename "$s").lcov" "${files[@]}" && echo "  OK    $(basename "$s"): ${#files[@]} profiles"
	done
	mapfile -t files < <(find "$dir/e2e" -name '*.profraw' -size +0 2>/dev/null)
	if [ "${#files[@]}" -gt 0 ] && e2e_lcov "$dir/e2e.lcov" "${files[@]}"; then
		"$LLVM_BIN/llvm-cov" show -format=html -output-dir "$dir/e2e-html" -instr-profile "$dir/e2e.profdata" \
			-ignore-filename-regex="$IGNORE" "$COV_TARGET/release/ytserv" -object "$COV_TARGET/release/ytserv-all" -object "$COV_TARGET/release/ytctl" >/dev/null 2>&1
	fi
	ROOT="$YT_PGXT" DIR="$dir" YAML="$yaml" python3 - <<'EOF'
import glob, json, os, sys
e = os.environ
root = os.path.realpath(e["ROOT"]) + "/"
d = e["DIR"]
q = json.dumps  # a JSON string is a YAML double-quoted scalar

def read(path):
    """lcov -> {repo-relative file: {line: hits}}, yt-cluster's own sources only"""
    out, cur = {}, None
    for line in open(path, errors="replace"):
        if line.startswith("SF:"):
            f = os.path.realpath(line[3:].strip())
            cur = out.setdefault(f[len(root):], {}) if f.startswith(root) and "/protogen/" not in f else None
        elif line.startswith("DA:") and cur is not None:
            n, h = line[3:].split(",")[:2]
            cur[int(n)] = cur.get(int(n), 0) + int(h)
    return out

sources = {}
if os.path.exists(f"{d}/unit.lcov"):
    sources["unit"] = read(f"{d}/unit.lcov")
for p in sorted(glob.glob(f"{d}/e2e/*.lcov")):
    sources[os.path.basename(p)[:-5]] = read(p)
e2e = read(f"{d}/e2e.lcov") if os.path.exists(f"{d}/e2e.lcov") else {}
if not sources:
    sys.exit("coverage: nothing measured - no unit profile, no suite profile")

# every line any build instrumented is a line to cover
lines = {}
for src in list(sources.values()) + [e2e]:
    for f, ls in src.items():
        lines.setdefault(f, set()).update(ls)
def hit(src, f):
    return {n for n, h in src.get(f, {}).items() if h > 0}
total = {f: set().union(*(hit(s, f) for s in sources.values())) for f in lines}

def pct(c, n): return round(100.0 * c / n, 1) if n else 0.0
def share(files, covered):
    n = sum(len(lines[f]) for f in files)
    return n, sum(len(covered(f)) for f in files), pct(sum(len(covered(f)) for f in files), n)

allf = sorted(lines)
n, c, p = share(allf, lambda f: total[f])
crates = sorted({f.split("/")[0] for f in allf})
with open(f"{d}/coverage.txt", "w") as fh:
    fh.write(f"{'file':70} {'lines':>6} {'total':>6} {'unit':>6} {'e2e':>6}\n")
    for f in allf:
        fh.write(f"{f:70} {len(lines[f]):6} {pct(len(total[f]), len(lines[f])):6} "
                 f"{pct(len(hit(sources.get('unit', {}), f)), len(lines[f])):6} {pct(len(hit(e2e, f)), len(lines[f])):6}\n")
with open(f"{d}/combined.lcov", "w") as fh:
    for f in allf:
        fh.write(f"SF:{root}{f}\n")
        for ln in sorted(lines[f]):
            fh.write(f"DA:{ln},{1 if ln in total[f] else 0}\n")
        fh.write(f"LF:{len(lines[f])}\nLH:{len(total[f])}\nend_of_record\n")

out = ["# YT Cluster code coverage: the lines of yt-cluster's Rust workspace the nightly's tests ran -",
       "# the unit tests and the end-to-end suites listed below, against an instrumented ytserv and",
       "# ytctl (nightly/coverage.sh says what counts). Written by a nightly run that measured it:",
       "# the first night with no new code measures when this file is MISSING, lists fewer suites",
       "# than a whole run, or is outdated (new code passed since, and the newest run was all ok).",
       "# Only a green run counts. Rename or delete it and such a night measures again",
       "# (nightly/nightly.sh --coverage: now). ytserv's percent is the badge's.",
       f"run: {q(e.get('RUN_ID', ''))}",
       f"measured: {q(e.get('MEASURED', ''))}",
       f"version: {{deb: {q(e.get('DEB_V', ''))}, ytserv: {q(e.get('YTS_V', ''))}}}",
       f"source: {q(e.get('SOURCE', ''))}",
       f"result: {e.get('RESULT', 'unknown')}",
       f"suites: [{', '.join(q(x) for x in e.get('SUITES', '').split())}]",
       f"lines: {{total: {n}, covered: {c}, percent: {p}}}",
       "# percent of those lines each part ran: the unit tests, the suites together, each suite",
       "by:"]
by = [("unit", sources["unit"])] if "unit" in sources else []
by += [("e2e", e2e)] if e2e else []
by += [(k, v) for k, v in sources.items() if k != "unit"]
for name, src in by:
    out.append(f"  {q(name)}: {share(allf, lambda f: hit(src, f))[2]}")
out.append("crates:")
for cr in crates:
    fs = [f for f in allf if f.split("/")[0] == cr]
    cn, cc, cp = share(fs, lambda f: total[f])
    out.append(f"  - {{name: {q(cr)}, lines: {cn}, percent: {cp}, unit: {share(fs, lambda f: hit(sources.get('unit', {}), f))[2]}, "
               f"e2e: {share(fs, lambda f: hit(e2e, f))[2]}}}")
with open(e["YAML"], "w") as fh:
    fh.write("\n".join(out) + "\n")
print(f"  OK    coverage {p}% of {n} lines ({c} run)")
print(f"coverage={p}")
EOF
	local rc=$?
	# the raw profiles - 0.6 MB a process, 340 MB a run - are in the .profdata now
	[ "$rc" -eq 0 ] && find "$dir/e2e" -name '*.profraw' -delete
	# [yui] its lines, when this run measured them (coverage.sh yui)
	[ "$rc" -eq 0 ] && [ -s "$dir/yui/yui.yaml" ] && cat "$dir/yui/yui.yaml" >> "$yaml"
	return $rc
}

# [yui] the web UI's coverage and the web scan of it (the header says how)
YUI_RUN=""
yui_clean() {
	[ -n "$YUI_RUN" ] || return 0
	docker rm -f "$YUI_RUN" "$YUI_RUN-pg" >/dev/null 2>&1
	docker network rm "$YUI_RUN" >/dev/null 2>&1
	docker volume rm -f "$YUI_RUN-cov" "$YUI_RUN-var" >/dev/null 2>&1
	return 0
}
yui() {
	local out="${1:?usage: coverage.sh yui <dir>}/yui" root src infra tag="yt-cov/yui:latest" up="" i
	root="$(cd "$TESTS/../.." && pwd)"
	src="${YUI_SRC:-$root/ytcluster_ui}"
	infra="${INFRA_APT:-$root/infra_apt}"
	[ -f "$src/Dockerfile" ] || die "no yui checkout at $src (YUI_SRC)"
	[ -x "$infra/scripts/scan-web.sh" ] || die "no scan step at $infra/scripts/scan-web.sh (INFRA_APT)"
	case "${DOCKER_HOST:-}" in ssh://*|tcp://*) ;; *) die "DOCKER_HOST names no docker host (ssh:// or tcp://)" ;; esac
	rm -rf "$out"; mkdir -p "$out/scan"
	# 1. the unit tests, in its checkout (its own target/llvm-cov-target)
	# [unit-first] --ignore-run-fail: every test run, a failed one too, and the report still written (without
	# it: none, unit 0%); it is --no-fail-fast with the report, and cargo-llvm-cov refuses the two together
	if (cd "$src" && cargo llvm-cov clean && cargo llvm-cov --bins --ignore-run-fail --lcov --output-path "$out/unit.lcov" \
		--ignore-filename-regex "$IGNORE") >"$out/unit.log" 2>&1; then
		echo "  OK    yui: unit tests measured (failed ones too: their count below)"
	else
		echo "  WARN  yui: unit tests not all measured ($out/unit.log)"
	fi
	# its test cases: every "test result:" line of the run, passed and failed summed
	read -r yui_passed yui_failed < <(grep -oP '^test result: \w+\. \K\d+ passed; \d+ failed' "$out/unit.log" \
		| awk '{p += $1; f += $3} END {print p + 0, f + 0}')
	echo "  OK    yui: $yui_passed unit tests passed, $yui_failed failed"
	echo "tests_yui=$yui_passed/$yui_failed"
	# 2. the instrumented image, on the docker host
	docker buildx build --pull --target coverage -t "$tag" "$src" >"$out/build.log" 2>&1 \
		|| die "yui's coverage image did not build ($out/build.log)"
	echo "  OK    yui: coverage image built"
	# 3. started with a PostgreSQL in a network of its own, as its image's smoke check does
	YUI_RUN="yui-cov-$$"; trap yui_clean EXIT
	docker network create "$YUI_RUN" >/dev/null || die "no docker network"
	docker run -d --name "$YUI_RUN-pg" --network "$YUI_RUN" --network-alias pg -e POSTGRES_PASSWORD=postgres \
		"${PG_IMAGE:-postgres:16}" >/dev/null || die "no PostgreSQL"
	for i in $(seq 60); do docker exec "$YUI_RUN-pg" pg_isready -q -h 127.0.0.1 -U postgres && break; sleep 1; done
	docker run -d --name "$YUI_RUN" --network "$YUI_RUN" --network-alias yui -v "$YUI_RUN-cov:/cov" \
		-v "$YUI_RUN-var:/var/yt-cluster" -e YUI_DB=postgresql://postgres:postgres@pg:5432/postgres "$tag" >/dev/null \
		|| die "yui did not start"
	for i in $(seq 90); do
		docker exec "$YUI_RUN" curl -fsk -o /dev/null https://127.0.0.1:8083/health 2>/dev/null && { up=1; break; }
		[ "$(docker inspect -f '{{.State.Running}}' "$YUI_RUN" 2>/dev/null)" = true ] || break
		sleep 1
	done
	[ -n "$up" ] || { docker logs "$YUI_RUN" 2>&1 | tail -20; die "yui did not answer at /health"; }
	echo "  OK    yui: up"
	# 4. the scan: a report - a finding fails nothing
	SCAN_NAME=yui "$infra/scripts/scan-web.sh" "https://yui:8083/" "$YUI_RUN" "$out/scan" || echo "  WARN  yui: the scan did not run in full"
	# the line a message carries (nightly.sh's note, scan.sh): the test cases in all - its unit tests,
	# ZAP's rules, Nuclei's templates - then the scan's counts; a scanner that did not run says so
	OUT="$out/scan" PASSED="$yui_passed" FAILED="$yui_failed" python3 - <<'EOF'
import json, os
e = os.environ
p, f = int(e["PASSED"] or 0), int(e["FAILED"] or 0)
try:
    s = json.load(open(f"{e['OUT']}/scan.json"))
except (OSError, ValueError):
    s = {}
ran, checks = s.get("ran") or {}, s.get("checks") or {}
z, n = s.get("zap") or {}, s.get("nuclei") or {}
def part(name, k, c, what, high):
    if not ran.get(k):
        return f"{name} not run"
    of = f" of {checks[k]:,} {what}" if checks.get(k) else ""
    return f"{name} {high}/{c.get('medium', 0)}/{c.get('low', 0)}{of}"
total = p + f + sum(int(checks.get(k, 0)) for k in ("zap", "nuclei") if ran.get(k))
print(f"summary_yui={total:,} test cases: {p:,} unit tests passed, {f} failed; web scan high/medium/low: "
      + part("ZAP", "zap", z, "rules", z.get("high", 0)) + ", "
      + part("Nuclei", "nuclei", n, "templates", n.get("critical", 0) + n.get("high", 0)))
EOF
	# 5. stopped: SIGTERM ends yui cleanly, and so it writes its counts
	docker stop -t 30 "$YUI_RUN" >/dev/null
	# 6. its counts read by the image's own LLVM tools, the lines as lcov on stdout
	if docker run --rm -v "$YUI_RUN-cov:/cov" --entrypoint sh "$tag" -c \
		'ls /cov/*.profraw >/dev/null 2>&1 && llvm-profdata merge -sparse /cov/*.profraw -o /root/yui.profdata && llvm-cov export -format=lcov -instr-profile /root/yui.profdata -ignore-filename-regex="/\.cargo/|/rustc/|/target/" /usr/local/bin/yui' \
		>"$out/e2e.lcov" 2>"$out/e2e.log" && [ -s "$out/e2e.lcov" ]; then
		echo "  OK    yui: the scan's counts read"
	else
		echo "  WARN  yui: no counts from the scan ($out/e2e.log)"; rm -f "$out/e2e.lcov"
	fi
	yui_clean; YUI_RUN=""
	# 7. the lines: the unit tests (a debug build) and the scan's (a release one) merged as lines
	SRC="$(realpath "$src")" OUT="$out" PASSED="$yui_passed" FAILED="$yui_failed" python3 - <<'EOF'
import os
e = os.environ
roots = (e["SRC"].rstrip("/") + "/", "/src/")   # its checkout here, its sources in the image

def read(path):
    """lcov -> {repo-relative file: {line: hits}}, yui's own sources only"""
    out, cur = {}, None
    if not os.path.exists(path):
        return out
    for line in open(path, errors="replace"):
        if line.startswith("SF:"):
            f = line[3:].strip()
            f = os.path.realpath(f) if os.path.exists(f) else f   # a checkout reached through a link
            rel = next((f[len(r):] for r in roots if f.startswith(r)), None)
            cur = out.setdefault(rel, {}) if rel and rel.startswith("src/") else None
        elif line.startswith("DA:") and cur is not None:
            n, h = line[3:].split(",")[:2]
            cur[int(n)] = cur.get(int(n), 0) + int(h)
    return out

unit, scan = read(f"{e['OUT']}/unit.lcov"), read(f"{e['OUT']}/e2e.lcov")
if not unit and not scan:
    raise SystemExit("  FAIL  yui coverage: nothing measured - no unit profile, no scan profile")
# [unit-first] the scan alone is a small part of yui's lines: no number, no yui.yaml, the badges kept
if not unit:
    raise SystemExit("  FAIL  yui coverage: no unit profile (unit.log) - the scan's lines alone are not drawn")
lines = {}
for src in (unit, scan):
    for f, ls in src.items():
        lines.setdefault(f, set()).update(ls)
def hit(src, f):
    return {n for n, h in src.get(f, {}).items() if h > 0}
n = sum(len(v) for v in lines.values())
def pct(c): return round(100.0 * c / n, 1) if n else 0.0
total = pct(sum(len(hit(unit, f) | hit(scan, f)) for f in lines))
by_unit = pct(sum(len(hit(unit, f)) for f in lines))
by_scan = pct(sum(len(hit(scan, f)) for f in lines))
covered = sum(len(hit(unit, f) | hit(scan, f)) for f in lines)
with open(f"{e['OUT']}/yui.yaml", "w") as fh:
    fh.write("# yui, the web UI: its own lines its unit tests and the web scan of it ran (coverage.sh yui)\n"
             f"yui: {{lines: {n}, covered: {covered}, percent: {total}, unit: {by_unit}, scan: {by_scan},"
             f" tests: {int(e['PASSED'] or 0)}, failed: {int(e['FAILED'] or 0)}}}\n")
print(f"  OK    yui coverage {total}% of {n} lines (unit {by_unit}%, scan {by_scan}%)")
print(f"coverage_yui={total}")
EOF
}

case "${1:-}" in
	build) shift; build "$@" ;;
	unit) unit ;;
	report) shift; report "$@" ;;
	yui) shift; yui "$@" ;;
	*) sed -n '2,/^set -uo/{/^set -uo/d;s/^# \{0,1\}//;p}' "$0"; exit 2 ;;
esac
