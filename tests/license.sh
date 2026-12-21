# Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
# [license] Sourced by the suites: DBinvent's own suites run with no limits (billing D35, D38). A cluster
# with no paid license keeps the limits - sequential TX only, no lease, TX shaped - so each suite puts a
# test license in its cluster's config, the setting `license` (module C), with its other rows:
# an enterprise one (cluster `*`), signed with DBinvent's key, from
#   YT_TEST_LICENSE       its text (on GitHub: the organization's secret, 90 days), else
#   YT_TEST_LICENSE_B64   its text in base64 (the nightly's, to a host it reaches over ssh), else
#   YT_TEST_LICENSE_FILE  a file (default ~/.config/dbinvent/test-license.yaml: the nightly's, 2 days).
# None: nothing is put - the suite runs as a cluster with no license does, limited.

# the test license's text, or nothing
yt_test_license() {
	if [ -n "${YT_TEST_LICENSE:-}" ]; then
		printf '%s\n' "$YT_TEST_LICENSE"
		return 0
	fi
	# a host the nightly reaches over ssh: its text in base64
	if [ -n "${YT_TEST_LICENSE_B64:-}" ]; then
		printf '%s' "$YT_TEST_LICENSE_B64" | base64 -d
		return 0
	fi
	local f="${YT_TEST_LICENSE_FILE:-$HOME/.config/dbinvent/test-license.yaml}"
	[ -r "$f" ] && cat "$f"
	return 0
}

# license_sql <config table>: the statements that put it, its text dollar-quoted as signed; nothing
# without one
license_sql() {
	local t
	t="$(yt_test_license)"
	[ -n "$t" ] || return 0
	case "$t" in *'$yt_lic$'*) echo "license.sh: the test license holds \$yt_lic\$: not put" >&2; return 0 ;; esac
	printf "delete from %s where module = 'C' and name = 'license'; insert into %s (name, module, value) values ('license', 'C', \$yt_lic\$%s\$yt_lic\$);" "$1" "$1" "$t"
}
