#!/usr/bin/env bash
# [server-functions] RPPD cadence, C6: a watch outlives its master. A pipeline goes quiet, the leader - the rppd
# master - is stopped while its row is on watch, and the new master goes on with the same watch: no second watch
# message, the deadline when the first one's time is out. How the test works, and its other cases:
# 92c_rppd_cadence.sh; what the two share: cadence_lib.sh.
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"
echo "== rppd cadence: a watch that outlives its master =="
source "$(dirname "${BASH_SOURCE[0]}")/cadence_lib.sh"

# fed before it goes quiet: a pipeline that never sent anything is due by the master's start, not its last message
until_ge 90 1 seen "q='pp:C'" && ok "C6 the $Q_C consumer runs ($POLL_V message(s) consumed so far)" \
	|| bad "C6 nothing consumed $Q_C in 90 s ($(fed_count "$Q_C") put)"
feed_add "$Q_B"

# ── C6: a watch that outlives its master ─────────────────────────────────────
echo
echo "-- C6 failover: $Q_C goes quiet, the leader is stopped while C is on watch (watch_min=$C_WATCH_MIN)"
L="$(leader_node)"
[ -n "$L" ] || { bad "C6 no leader to stop"; diag; summary; }
L6="$L"
pick_via "$L6"
echo "  leader $L6; pp messages now go in through $(cat "$TMP/via")"
feed_drop "$Q_C"
sleep 3
if until_is 170 watch rowv "$C" state; then
	ok "C6 C went to 'watch' ${POLL_T}s after its feed stopped"
else
	bad "C6 C never went to 'watch' (state [${POLL_V:-<none>}]) - nothing to fail over"
	diag; summary
fi
sw6="$(rowv "$C" "extract(epoch from since)::bigint")"
wc6="$(mw watch "$C" watch)"
until_ge 30 1 seen "$wc6" || true
check "C6 one watch message for C before the failover" "1" "$(seen "$wc6")"

# The state must be on another voter before the master goes, or this measures
# replication lag rather than whether a new master continues.
if [ "$CAD_SYNC" = 1 ]; then
	if until_is 20 watch qt "$(cat "$TMP/via")" "select state from rppd_cron where id=$C"; then
		ok "C6 the watch state replicated to $(cat "$TMP/via")"
	else
		bad "C6 C's 'watch' did not replicate to $(cat "$TMP/via") in 20 s (there: [${POLL_V:-?}])"
	fi
fi

echo "  stopping $L6 for ${C6_STOP_SEC}s..."
# -t 20: a clean stop (node-entrypoint.sh traps SIGTERM), no crash recovery at the start
rh "docker stop -t 20 $L6 >/dev/null" 2>/dev/null || true
STOPPED="$L6"
ts=$SECONDS
L7=""
for _ in $(seq 1 24); do
	L7="$(leader_node)"
	[ -n "$L7" ] && break
	sleep 5
done
if [ -n "$L7" ]; then
	ok "C6 $L7 leads with $L6 stopped ($((SECONDS - ts))s)"
	L="$L7"
else
	bad "C6 no new leader within 120 s of stopping $L6"
fi
left=$((C6_STOP_SEC - (SECONDS - ts)))
[ "$left" -gt 0 ] && sleep "$left"
rh "docker start $L6 >/dev/null" 2>/dev/null || true
node_ready "$L6" 600 || true   # PostgreSQL answering, network up
STOPPED=""
echo "  $L6 started again"

# Persisted, not re-derived: a master that rebuilt C from scratch would start a
# NEW watch - a later since, a second attempt-1 message, a later deadline.
if [ -n "$L7" ]; then
	now6="$(qt "$L7" "select extract(epoch from now())::bigint")"
	if [[ "${now6:-x}" =~ ^[0-9]+$ ]] && [[ "${sw6:-x}" =~ ^[0-9]+$ ]] \
		&& [ "$now6" -lt $((sw6 + C_WATCH_MIN * 60 - 10)) ]; then
		check "C6 the new leader's row is still on watch" "watch" "$(qt "$L7" "select state from rppd_cron where id=$C")"
		check "C6 ...with the since the old master set" "$sw6" \
			"$(qt "$L7" "select extract(epoch from since)::bigint from rppd_cron where id=$C")"
	else
		echo "     (too close to the deadline to inspect the watch on $L7)"
	fi
	echo "     rppd master on $L7: $(qt "$L7" "select host_name from rppd_config where master")"
	echo "     $L7's node uuid:    $(node_uuid "$L7")"
fi

if until_is $((C_WATCH_MIN * 60 + 60)) deadline row_now "$C" state; then
	ok "C6 C reached 'deadline' under the new master"
else
	bad "C6 C never reached 'deadline' after the failover (state [${POLL_V:-<none>}])"
fi
sd6="$(row_now "$C" "extract(epoch from since)::bigint")"
d6=$(( ${sd6:-0} - ${sw6:-0} ))
in_range "$d6" $((C_WATCH_MIN * 60 - 10)) $((C_WATCH_MIN * 60 + 20)) \
	&& ok "C6 the deadline came ${d6}s after the original watch began - the schedule survived" \
	|| bad "C6 the deadline came ${d6}s after the original watch began, expected ~$((C_WATCH_MIN * 60)) s"

# every observer table counts, so wait for the restarted node's PostgreSQL
for _ in $(seq 1 24); do [ "$(qt "$L6" "select 1")" = 1 ] && break; sleep 5; done
wd6="$(mw deadline "$C" deadline)"
until_ge 30 1 seen "$wd6" || true
dage="$(row_now "$C" "extract(epoch from now() - since)::int")"
if [[ "${dage:-x}" =~ ^[0-9]+$ ]] && [ "$dage" -lt 60 ]; then sleep $((60 - dage)); fi
check "C6 exactly one deadline message for C across the failover" "1" "$(seen "$wd6")"
check "C6 still exactly one watch message - the new master did not restart the watch" "1" "$(seen "$wc6")"
check "C6 C stays in 'deadline'" "deadline" "$(row_now "$C" state)"
[ "$(seen "$wd6")" = "1" ] || seen_dump "q in ('watch','deadline') and body->>'pp'='$C'"

[ "$fail" -gt 0 ] && diag
summary
