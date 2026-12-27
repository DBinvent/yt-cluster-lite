#!/usr/bin/env bash
# SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
# suites.txt, read: sourced by the runners (nightly/nightly.sh, topology/run_a.sh), and by hand -
#   suites.sh names [name...]    every suite, or those named: a suite, or a family as its suites
#   suites.sh matrix [name...]   the same as GitHub's matrix of jobs (.github/workflows/suites.yml)
#   suites.sh check              every script and phase is in one suite, or by hand; none twice
_SUITES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUITE_NAMES=()
declare -A SUITE_FIXTURE SUITE_FAMILY SUITE_RUNS
while read -r _n _f _fam _runs; do
	case "$_n" in ''|'#'*|-) continue ;; esac
	SUITE_NAMES+=("$_n"); SUITE_FIXTURE[$_n]="${_f%%+*}"; SUITE_FAMILY[$_n]="$_fam"; SUITE_RUNS[$_n]="$_runs"
done < "$_SUITES_DIR/suites.txt"
unset _n _f _fam _runs

# suites_named <name...>: the suites those names stand for, in the list's order; a name that is neither a suite
# nor a family is given back as it is, after them. topology-1 .. topology-4: the family topology, its parts until
# 2026-12-27
suites_named() {
	local s x out="" rest=""
	for s in "${SUITE_NAMES[@]}"; do
		for x in "$@"; do
			case "$x" in topology-[1-4]) x=topology ;; esac
			if [ "$x" = "$s" ] || [ "$x" = "${SUITE_FAMILY[$s]}" ]; then out="$out $s"; break; fi
		done
	done
	for x in "$@"; do
		case "$x" in topology-[1-4]) x=topology ;; esac
		[ -n "${SUITE_FIXTURE[$x]:-}" ] && continue
		case " ${SUITE_FAMILY[*]} $rest " in *" $x "*) ;; *) rest="$rest $x" ;; esac
	done
	echo $out $rest
}
suites_matrix() { # one job a suite; etcd: it needs the etcd scripts' client
	local s sep="" etcd
	printf '{"include": ['
	for s in "$@"; do
		grep -qE "^$s +[a-z]+\+yxetcd " "$_SUITES_DIR/suites.txt" && etcd=true || etcd=false
		printf '%s{"suite": "%s", "fixture": "%s", "etcd": %s, "runs": "%s"}' "$sep" "$s" "${SUITE_FIXTURE[$s]}" "$etcd" "${SUITE_RUNS[$s]}"
		sep=", "
	done
	echo ']}'
}
suites_check() { # 0 when the list is whole; else what is not, a line each
	local have want bad=0 x
	have="$(grep -vE '^(#|$)' "$_SUITES_DIR/suites.txt" | awk '{for (i = 4; i <= NF; i++) if ($i != "grown" && $i != "run_all.sh") print $i}' | sort)"
	want="$( { cd "$_SUITES_DIR/topology" && ls [0-9]*.sh | grep -vE '^(00_build|10_up|90_down)\.sh$'; cd "$_SUITES_DIR/topo" && ls t[0-9]*.sh
		sed -n 's/^PHASES="\(.*\)"$/\1/p' "$_SUITES_DIR/rmc/test.sh" | tr ' ' '\n'; } | sort)"
	for x in $(comm -13 <(echo "$have" | uniq) <(echo "$want")); do echo "suites.txt: $x is in no suite"; bad=1; done
	for x in $(comm -23 <(echo "$have" | uniq) <(echo "$want")); do echo "suites.txt: there is no $x"; bad=1; done
	for x in $(echo "$have" | uniq -d); do echo "suites.txt: $x is in two suites"; bad=1; done
	return $bad
}
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
	_cmd="${1:-}"; [ $# -eq 0 ] || shift
	[ $# -gt 0 ] || set -- "${SUITE_NAMES[@]}"
	case "$_cmd" in
		names) suites_named "$@" | tr ' ' '\n' ;;
		matrix)
			_l="$(suites_named "$@")"
			for _s in $_l; do [ -n "${SUITE_FIXTURE[$_s]:-}" ] || { echo "no suite or family $_s in suites.txt" >&2; exit 1; }; done
			suites_matrix $_l ;;
		check) suites_check && echo "suites.txt: ${#SUITE_NAMES[@]} suites, every script in one" ;;
		*) sed -n '3,6s/^# //p' "$0"; exit 2 ;;
	esac
fi
