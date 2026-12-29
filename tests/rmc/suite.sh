#!/usr/bin/env bash
# SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
# One suite on the three linked clusters, as ../suites.txt names it: a new layout, then what it runs - topo's
# scripts and test.sh's phases. The nightly and GitHub (suites.yml) run it alike, after build.sh.
#
#   ./suite.sh t0_jobs.sh t3_group.sh
#   ./suite.sh grown P4a             # grown: P2's nodes are in the layout from the start (RMC_GROWN=1)
#
# RMC_UP_LOG: the bring-up's whole output (default /tmp/nightly-rmc-up.log). YX_FAIL_LOGS: a folder for the
# nodes' logs of what failed - the bring-up, a script, the phases. 0 when nothing failed
cd "$(dirname "$0")" || exit 1
keep_logs() { [ -z "${YX_FAIL_LOGS:-}" ] || ( . ./lib.sh; save_node_logs "$1" ) || true; }
phases=(); scripts=()
for x in "$@"; do
    case "$x" in
        grown) export RMC_GROWN=1 ;;
        t[0-9]*.sh) scripts+=("$x") ;;
        *) phases+=("$x") ;;
    esac
done
[ $(( ${#phases[@]} + ${#scripts[@]} )) -gt 0 ] || { echo "  FAIL  rmc/suite.sh: nothing to run"; exit 1; }
./up_logged.sh "${RMC_UP_LOG:-/tmp/nightly-rmc-up.log}" || { keep_logs up; exit 1; }
rc=0
for x in ${scripts[@]+"${scripts[@]}"}; do
    t0=$SECONDS
    echo "== ${x%.sh}"; "../topo/$x" || { rc=1; keep_logs "${x%.sh}"; }
    echo "-- ${x%.sh}: $((SECONDS - t0)) s"
done
[ ${#phases[@]} -eq 0 ] || ./test.sh "${phases[@]}" || { rc=1; keep_logs "$(IFS=-; echo "${phases[*]}")"; }
exit $rc
