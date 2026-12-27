#!/usr/bin/env bash
# [server-functions] RPPD cadence: a pipeline that goes quiet is noticed.
#
# A pipeline process (pp) feeds an etcd queue `/q/<name>`. A row of `rppd_cron`
# with `cadence = true` names the queue's consumer function (`fn_id`) and the
# EXPECTED cadence as a cron expression. The rppd master - the cluster leader -
# evaluates every 5 s:
#
#   due      the SECOND cron fire after the last message seen (`last_seen`), or
#            after the master started when there never was one - i.e. the end of
#            the first full cron period. '* * * * *', last message 12:00:10 ->
#            next fire 12:01:00 -> due 12:02:00.
#   overdue  ok -> 'watch' (since=now, attempt=1, one message to watch_q), then
#            one more every retry_sec (attempt+1) while on watch;
#            since + watch_min minutes -> 'deadline', ONE message to deadline_q,
#            never repeated. watch_min = 0 goes straight from ok to deadline.
#   message  watch|deadline -> 'ok', attempt 0, and an 'ok' message (`was`,
#            `down_sec`) on the queue of the state it left.
#   bad row  fn not on a /q/ path, or a cron that does not parse: error_msg is
#            set and the row is never evaluated.
#
# Messages are etcd queue producer keys `<q>/producer/<rppd_cron.id>-<epoch_ms>`
# whose value is JSON: {pp, queue, fn_id, state, due_at, last_seen, late_sec,
# attempt} for watch/deadline, {pp, queue, fn_id, state:'ok', was, down_sec,
# last_seen} for ok.
#
# Fixture A, after 92_rppd.sh (serve_rppd, the rppd tables) and 93_etcd.sh
# (serve_etcd, the `yxetcd` client staged into every container).
#
# ## How the test sees what rppd did
#
# - The pp is driven from OUTSIDE, with `yxetcd put /q/<name>/producer/<n>` - the
#   same third-party etcd client 93_etcd.sh uses, so nothing here depends on the
#   code under test to produce its own input.
# - The watch and deadline queues are consumed by two observer functions that
#   insert each message's JSON value into `cad_seen`. A queue message goes to ONE
#   consumer (etcds queue.rs, first watcher that accepts) and that consumer can
#   be on any node, so every count below is a SUM over every node's `cad_seen`.
#   An exactly-once message is therefore exactly one row across the cluster.
# - State is read from `rppd_cron` on the current leader: that is the rppd master,
#   the node that evaluates and persists it.
#
# ## Why every node gets the functions and the rows, and why rppd_cron is synced
#
# rppd loads `rppd_function` and `rppd_cron` at STARTUP from the node's own
# database (no rppd_event triggers in this build - 92_rppd.sh), so the rows are
# written on every node with identical explicit ids before one `restart_all`.
# Any node may become master (C6), and a message carries `pp` = the row id, so
# the id must mean the same row everywhere.
#
# Every node also has its OWN PostgreSQL. A pp message consumed on a follower
# persists `last_seen` there, and the master re-reads `last_seen` from
# `rppd_cron` every tick - so the row has to replicate for the master to see it,
# and for a new master to continue a watch the old one started (C6). The test
# therefore puts `rppd_cron` under cluster sync (register_table); rppd's own
# bare COMMITs then become cluster commits through `yt_cluster.auto_complete`.
# `CAD_SYNC=0` leaves it node-local: C1-C5 still mean something when every
# message happens to land on the master, C6's "state persisted" cannot pass.
#
# ## Quorum
#
# C6 stops the leader. At the fixture default (min_cluster_size = every voter)
# a cluster tolerates no node loss (89_recover.sh), so min_cluster_size is
# lowered to a majority for this script and put back on EXIT, with a final
# restart so the restored value and an rppd without the test's functions are
# what the next script starts from.
#
# Timing: ~10 min (setup ~2, C1 3, C2 ~5, C3-C5 ~1, cleanup ~1); C6, the failover: 92f_rppd_cadence_failover.sh.
# CAD_KEEP=1 skips the cleanup, for inspecting a failed run.
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"
echo "== rppd cadence: watch, deadline and recovery of a pipeline that goes quiet =="
source "$(dirname "${BASH_SOURCE[0]}")/cadence_lib.sh"

# ── C1: on time ──────────────────────────────────────────────────────────────
echo
echo "-- C1 on time: $Q_A gets a message every ${FEED_SEC}s for ${C1_SEC}s, cron '* * * * *'"
notok=0; polls=0; ls1=""; prev_b=""
t0=$SECONDS
while [ $((SECONDS - t0)) -lt "$C1_SEC" ]; do
	st="$(rowv "$A" state)"
	polls=$((polls+1))
	if [ "$st" != "ok" ]; then
		notok=$((notok+1))
		echo "     +$((SECONDS - t0))s A state [${st:-<none>}]"
	fi
	if [ -z "$ls1" ] && [ $((SECONDS - t0)) -ge 50 ]; then
		ls1="$(rowv "$A" "extract(epoch from last_seen)::bigint")"
		ls1="${ls1:-none}"
	fi
	# C4's row runs alongside, silent from the start; its transition is noted here
	bst="$(rowv "$B" state)"
	if [ "$bst" != "$prev_b" ]; then echo "     +$((SECONDS - t0))s B (watch_min=0) state [${bst:-<none>}]"; prev_b="$bst"; fi
	sleep 5
done
ls2="$(rowv "$A" "extract(epoch from last_seen)::bigint")"
age="$(rowv "$A" "extract(epoch from now() - last_seen)::int")"
echo "     $(fed_count "$Q_A") put to $Q_A so far, $(seen "q='pp:A'") consumed"
check "C1 A stayed 'ok' at every poll ($polls polls)" "0" "$notok"
if [[ "$ls1" =~ ^[0-9]+$ ]] && [[ "$ls2" =~ ^[0-9]+$ ]] && [ $((ls2 - ls1)) -ge 60 ]; then
	ok "C1 last_seen advanced with the messages (+$((ls2 - ls1))s over the window)"
else
	bad "C1 last_seen did not advance: [${ls1:-none}] at +50 s, [${ls2:-none}] at the end"
fi
in_range "${age:-x}" 0 $((FEED_SEC + 20)) \
	&& ok "C1 last_seen is current (${age}s old, messages every ${FEED_SEC}s)" \
	|| bad "C1 last_seen is [${age:-null}]s old with a message every ${FEED_SEC}s"
check "C1 attempt stays 0" "0" "$(rowv "$A" attempt)"
check "C1 no watch message for A" "0" "$(seen "q='watch' and body->>'pp'='$A'")"
check "C1 no deadline message for A" "0" "$(seen "q='deadline' and body->>'pp'='$A'")"
check "C1 no message for C either (also fed)" "0" "$(seen "body->>'pp'='$C'")"
# [rppd-spare] a forever spare opens no queue watcher: a message etcd handed it ended in a
# last_seen write it must refuse, and the cadence went to 'watch' while fed (ytserv P18)
for _n in "${NODES[@]}"; do
	is_spare_node "$_n" || continue
	check "C1 forever spare $_n took no queue message (no refused cadence write)" "0" \
		"$(rh "docker logs --since 10m $_n 2>&1 | { grep -c 'forever-Spare.*rppd_cron' || true; }")"
done
rows_dump

# ── C2: watch with retry, then the deadline ──────────────────────────────────
echo
echo "-- C2 watch with retry: $Q_A goes quiet (watch_min=$A_WATCH_MIN, retry_sec=$A_RETRY)"
feed_drop "$Q_A"
sleep 3   # a round already in flight may put once more; last_seen says when
# Due is the end of the first full period after the last message: 60-120 s,
# plus a 5 s tick, plus up to one feed interval since that message.
if until_is 170 watch rowv "$A" state; then
	ok "C2 A went to 'watch' ${POLL_T}s after its feed stopped"
else
	bad "C2 A never went to 'watch' within 170 s of its feed stopping (state [${POLL_V:-<none>}])"
fi
sw="$(rowv "$A" "extract(epoch from since)::bigint")"
gap="$(rowv "$A" "extract(epoch from since - last_seen)::int")"
in_range "${gap:-x}" 61 135 \
	&& ok "C2 the watch began ${gap}s after the last message - after the SECOND cron fire, not the first" \
	|| bad "C2 since - last_seen = [${gap:-null}]s; due is the second fire after last_seen, so 61..125 s"
check "C2 attempt is 1 on entering watch" "1" "$(rowv "$A" attempt)"

w1="$(mw watch "$A" watch) and $(num attempt) = 1"
until_ge 30 1 seen "$w1" || true
check "C2 one watch message with attempt 1 on $Q_W" "1" "$(seen "$w1")"
check "C2 ...it names the pp's queue and function" "1" \
	"$(seen "$w1 and body->>'queue'='$Q_A' and body->>'fn_id'='$F_A'")"
check "C2 ...late_sec >= 0" "1" "$(seen "$w1 and $(num late_sec) >= 0")"
# rounded up, not to the nearest: last_seen has microseconds, and a message in a
# minute's last half second is just over 60 s before its due, which ::int made 60
due="$(seen_val "ceil(extract(epoch from $(tsf due_at) - $(tsf last_seen)))::int" "$w1")"
dsec="$(seen_val "extract(second from $(tsf due_at))::int" "$w1")"
if in_range "${due:-x}" 61 120 && [ "${dsec:-x}" = "0" ]; then
	ok "C2 due_at is a cron fire ${due}s after last_seen - the end of the first full period"
else
	bad "C2 due_at - last_seen = [${due:-?}]s, seconds = [${dsec:-?}]; expected 61..120 s on a whole minute"
fi

t1="$(seen_val "extract(epoch from at)::bigint" "$w1")"
w2="$(mw watch "$A" watch) and $(num attempt) = 2"
if until_ge 60 1 seen "$w2"; then
	t2="$(seen_val "extract(epoch from at)::bigint" "$w2")"
	g=$(( ${t2:-0} - ${t1:-0} ))
	in_range "$g" 20 55 \
		&& ok "C2 the watch message repeated ${g}s later with attempt 2 (retry_sec=$A_RETRY)" \
		|| bad "C2 attempt 2 came ${g}s after attempt 1, expected ~$A_RETRY s"
else
	bad "C2 no second watch message (attempt 2) within 60 s - retry_sec=$A_RETRY did not repeat it"
fi

if until_is 150 deadline rowv "$A" state; then
	ok "C2 A went to 'deadline'"
else
	bad "C2 A never reached 'deadline' (state [${POLL_V:-<none>}]) - watch_min=$A_WATCH_MIN"
fi
sd="$(rowv "$A" "extract(epoch from since)::bigint")"
d=$(( ${sd:-0} - ${sw:-0} ))
in_range "$d" 110 140 \
	&& ok "C2 the deadline came ${d}s after the watch began (watch_min=$A_WATCH_MIN)" \
	|| bad "C2 the deadline came ${d}s after the watch began, expected ~$((A_WATCH_MIN * 60)) s"
wd="$(mw deadline "$A" deadline)"
until_ge 30 1 seen "$wd" || true
check "C2 one deadline message on $Q_DL" "1" "$(seen "$wd")"
check "C2 ...naming the pp's queue and function" "1" \
	"$(seen "$wd and body->>'queue'='$Q_A' and body->>'fn_id'='$F_A'")"
nw="$(seen "$(mw watch "$A" watch)")"
echo "     watch messages for A while on watch: $nw"
sleep 60
check "C2 the deadline message is never repeated (still 1 after 60 s)" "1" "$(seen "$wd")"
check "C2 no watch message after the deadline" "$nw" "$(seen "$(mw watch "$A" watch)")"
check "C2 A stays in 'deadline'" "deadline" "$(rowv "$A" state)"

# ── C3: recovery ─────────────────────────────────────────────────────────────
echo
echo "-- C3 recovery: one message to $Q_A"
pp_put_retry "$Q_A" || bad "C3 could not put the recovery message"
if until_is 30 ok rowv "$A" state; then
	ok "C3 A is back to 'ok' ${POLL_T}s after the message"
	[ "$POLL_T" -le 20 ] \
		&& ok "C3 ...within 20 s" \
		|| bad "C3 ...but only after ${POLL_T}s (persist <= 5 s + one 5 s tick)"
else
	bad "C3 A is still [${POLL_V:-<none>}] 30 s after a message arrived"
fi
wo="$(mw deadline "$A" ok) and body->>'was'='deadline'"
until_ge 30 1 seen "$wo" || true
check "C3 one 'ok' message on $Q_DL with was='deadline'" "1" "$(seen "$wo")"
check "C3 ...down_sec > 0 and last_seen set" "1" \
	"$(seen "$wo and $(num down_sec) > 0 and $(tsf last_seen) is not null")"
check "C3 no 'ok' message on $Q_W - A left deadline, not watch" "0" "$(seen "$(mw watch "$A" ok)")"
check "C3 attempt back to 0" "0" "$(rowv "$A" attempt)"
[ "$(seen "$wo")" = "1" ] || seen_dump "q in ('watch','deadline') and body->>'pp'='$A'"
feed_add "$Q_A"   # keep A quiet for the rest of the run

# ── C4: watch_min = 0 ────────────────────────────────────────────────────────
echo
echo "-- C4 watch_min=0: $Q_B has had no message since the master started"
if until_is 60 deadline rowv "$B" state; then
	ok "C4 B is in 'deadline'"
else
	bad "C4 B is [${POLL_V:-<none>}], never 'deadline', minutes after it was due"
fi
bage="$(rowv "$B" "extract(epoch from now() - since)::int")"
if [[ "${bage:-x}" =~ ^[0-9]+$ ]] && [ "$bage" -lt 60 ]; then sleep $((60 - bage)); fi
wbd="$(mw deadline "$B" deadline)"
check "C4 exactly one deadline message, never repeated" "1" "$(seen "$wbd")"
check "C4 ...with last_seen null - nothing ever arrived" "1" \
	"$(seen "$wbd and jsonb_typeof(body->'last_seen') = 'null'")"
check "C4 no watch message at all - straight from ok to deadline" "0" "$(seen "q='watch' and body->>'pp'='$B'")"
pp_put_retry "$Q_B" || bad "C4 could not put the recovery message"
if until_is 30 ok rowv "$B" state; then
	ok "C4 B is back to 'ok' ${POLL_T}s after a message"
else
	bad "C4 B is still [${POLL_V:-<none>}] 30 s after a message arrived"
fi
wbo="$(mw deadline "$B" ok) and body->>'was'='deadline'"
until_ge 30 1 seen "$wbo" || true
check "C4 one 'ok' message on $Q_DL with was='deadline'" "1" "$(seen "$wbo")"
check "C4 ...down_sec > 0" "1" "$(seen "$wbo and $(num down_sec) > 0")"
check "C4 still nothing on $Q_W for B" "0" "$(seen "q='watch' and body->>'pp'='$B'")"
feed_add "$Q_B"

# ── C5: rows that must not be evaluated ──────────────────────────────────────
echo
echo "-- C5 bad rows: D's function is on a plain table, E's cron does not parse"
for r in "$D" "$E"; do
	case "$r" in "$D") why="fn on public.cad_plain";; *) why="cron 'not a cron'";; esac
	em="$(rowv "$r" "coalesce(error_msg,'')")"
	[ -n "$em" ] \
		&& ok "C5 row $r ($why) has error_msg: ${em:0:120}" \
		|| bad "C5 row $r ($why) has no error_msg"
	check "C5 row $r stays 'ok'" "ok" "$(rowv "$r" state)"
	check "C5 no cadence message names row $r" "0" "$(seen "body->>'pp'='$r'")"
done
check "C5 the valid rows carry no error_msg" "0" \
	"$(qt "$L" "select count(*) from rppd_cron where id in ($A,$B,$C) and error_msg is not null")"

[ "$fail" -gt 0 ] && diag
summary
