#!/usr/bin/env bash
# The mpp test: statements over a three-node cluster, answered by the nodes that
# hold the tables (MPP, yt-cluster's mpp.md): each holder reads its part in a
# snapshot of its own, as the caller, and the asking node puts the parts together.
# Every answer is checked row for row against the same statement over the whole
# tables on yt1 (schema ref, data/ref.sql).
#
#   ./test.sh      # the round up.sh made (MPP_MODEL=0 or 1)
#
# Round without the model (MODEL=0: no model service configured at all):
#   1. the cluster
#   2. statements as written, 'sql: <statement>' (no model): pinned shards, whole
#      tables, joins across holders, top-N, CTEs; numeric, dates, timestamps,
#      booleans, doubles, NULL vs '' vs the text \N, quotes and newlines;
#      yt_llm() typed by the caller
#   3. refused, never a partial number: a ring-hash shard, DML, a table not there, a column
#      not there (at the statement answer, before any page)
#   4. a role: the nodes read as the caller - its tables answered, others refused
#   5. a statement cancelled: no read of a part left on any node, the snapshots
#      it kept ended, and the node answers again
#   6. a holder down: its shard refused, a whole table read on the nodes left;
#      back up: the shard answered again
# Round with the model (MODEL=1):
#   1. the cluster
#   2. questions: a shard's answered by the nodes (whatever statement the model
#      wrote, its rows are that statement's over ref), a question on whole tables
#      by this node's PostgreSQL; a statement as written still asks no model
. "$(dirname "$0")/lib.sh"
state

mkdir -p "$HERE/results"
LOG="$HERE/results/run-$(date -u +%Y%m%d-%H%M%S).log"
exec > >(tee "$LOG") 2>&1
PASSED=0; FAILED=0
check() { # check <label> <1|0> <detail>
    if [ "$2" = 1 ]; then PASSED=$((PASSED + 1)); say "PASS $1: $3"; else FAILED=$((FAILED + 1)); say "FAIL $1: $3"; fi
}
ok() { "$@" >/dev/null 2>&1 && echo 1 || echo 0; }
# graded <node> [role]: data/grade.sql and the SQL on stdin in one psql session on
# <node> (as [role] when given); its PASS and FAIL lines counted, an ERROR a FAIL
# - a session that ran no check at all (the container gone, psql not connecting) is a FAIL too
graded() {
    local out line l rc n=0 role="${2:+SET ROLE $2;}"
    out=$({ cat "$HERE/data/grade.sql"; echo "SET search_path = shop, public; $role"; cat; } \
          | docker exec -i -u postgres "$(cname "$1")" psql -X -q -At -d "$DB" 2>&1); rc=$?
    while IFS= read -r line; do
        l=$(sed -n 's/^.*NOTICE: *//p' <<< "$line")
        [ -n "$l" ] || { case "$line" in *ERROR*|*FATAL*|*"psql: error"*) FAILED=$((FAILED + 1)); say "FAIL $1: $line";; esac; continue; }
        case "$l" in
            PASS*) PASSED=$((PASSED + 1)); n=$((n + 1));;
            FAIL*) FAILED=$((FAILED + 1)); n=$((n + 1));;
            yt_llm*) continue;;
        esac
        say "$l"
    done <<< "$out"
    [ "$n" -gt 0 ] && [ "$rc" = 0 ] || { FAILED=$((FAILED + 1)); say "FAIL $1: no check ran (exit $rc): $(head -1 <<< "$out")"; }
}
# the answer to a statement as written on yt1: a number, or the error
count_of() { q yt1 <<< "SET search_path = shop, public; SELECT yt_llm_query('sql: $1', 0, 1)->'data'->0->>'n'" 2>&1 | tail -1; }

say "== mpp test $(date -u '+%F %T') UTC, $([ "$MODEL" = 1 ] && echo "with the model service $LLM_HOST" || echo "no model service")"

say "== 1. the cluster"
named=$(for n in "${NODES[@]}"; do info "$n" E leader; done | grep -v '^None$' | grep -c .)
leaders=$(for n in "${NODES[@]}"; do info "$n" E leader; done | sort -u | grep .)
check cluster.leader "$([ "$named" = 3 ] && [ "$(grep -c . <<< "$leaders")" = 1 ] && echo 1 || echo 0)" "$named of 3 nodes name a leader: $leaders"
for n in "${NODES[@]}"; do
    h=$(q "$n" <<< "SELECT (SELECT count(*) FROM shop.clicks) || ' ' || (SELECT count(*) FROM shop.events) || ' ' || (SELECT count(*) FROM shop.customers)")
    check "cluster.$n.data" "$([ "$h" = "2000 3000 300" ] && echo 1 || echo 0)" "holds $h (clicks: its third of 6000, events: of 9000, customers: all 300), ytserv $(info "$n" E version)"
done

if [ "$MODEL" = 1 ]; then
    say "== 2. questions to the model"
    graded yt1 <<'SQL'
SELECT pg_temp.ask('B1', $q$How many times was each button clicked?$q$, 'df', 'read on 3 nodes');
SELECT pg_temp.ask('B2', $q$What is the total amount of the events of each kind?$q$, 'df', 'read on 3 nodes');
SELECT pg_temp.ask('B3', $q$How many clicks came from the customers of each country?$q$, 'df');
SELECT pg_temp.ask('B4', $q$How many customers are there in each country?$q$, 'sql');
SELECT pg_temp.run_sql('B5', $s$SELECT count(*) AS n FROM clicks$s$, 3, 'read on 3 nodes');
SQL
    say "== $PASSED PASS, $FAILED FAIL (log: results/$(basename "$LOG"))"
    [ "$FAILED" = 0 ]
    exit
fi

say "== 2. statements as written ('sql: ...', no model)"
graded yt1 <<'SQL'
SELECT pg_temp.run_sql('A1', $s$SELECT count(*) AS n FROM clicks$s$, 3, 'read on 3 nodes');
SELECT pg_temp.run_sql('A2', $s$SELECT button, count(*) AS n, sum(ms) AS ms FROM clicks GROUP BY button$s$, 3);
SELECT pg_temp.run_sql('A3', $s$SELECT kind, count(*) AS n, sum(amount) AS amount, min(at) AS first_at, max(at) AS last_at, sum(ratio) AS ratio FROM events WHERE flag GROUP BY kind$s$, 3);
SELECT pg_temp.run_sql('A4', $s$SELECT c.country, count(*) AS n FROM clicks k JOIN customers c ON c.id = k.customer_id GROUP BY c.country$s$, 3);
SELECT pg_temp.run_sql('A5', $s$SELECT k.button, count(*) AS n, sum(e.amount) AS amount FROM events e JOIN clicks k ON k.id = e.click_id WHERE e.kind = 'buy' GROUP BY k.button$s$, 3);
SELECT pg_temp.run_sql('A6', $s$SELECT id, amount, at FROM events ORDER BY amount DESC, id LIMIT 5$s$, 3);
SELECT pg_temp.run_sql('A7', $s$SELECT country, count(*) AS n, min(created_at) AS first_day, sum(CASE WHEN vip THEN 1 ELSE 0 END) AS vips FROM customers GROUP BY country$s$, 3);
SELECT pg_temp.run_sql('A8', $s$SELECT id, note, note IS NULL AS no_note FROM customers WHERE id <= 12$s$, 3);
SELECT pg_temp.run_sql('A9', $s$SELECT order_date, count(*) AS n, sum(amount) AS amount FROM orders WHERE order_date >= DATE '2026-03-01' AND status <> 'cancelled' GROUP BY order_date$s$, 3);
SELECT pg_temp.run_sql('A10', $s$SELECT page, count(DISTINCT button) AS buttons, count(*) AS n FROM clicks GROUP BY page HAVING count(*) > 1000$s$, 3);
SELECT pg_temp.run_sql('A11', $s$SELECT id, button, at, ms FROM clicks WHERE ms > 100$s$, 3);
SELECT pg_temp.run_sql('A12', $s$SELECT count(*) AS n, sum(o.amount) AS amount FROM shop.orders o WHERE o.status = 'delivered'$s$, 3);
SELECT pg_temp.run_sql('A13', $s$WITH t AS (SELECT customer_id, count(*) AS n FROM clicks GROUP BY customer_id) SELECT count(*) AS customers, max(n) AS most FROM t$s$, 3);
SELECT pg_temp.typed('A14', $s$SELECT id, note FROM customers WHERE id <= 12$s$, 'id integer, note text');
SELECT pg_temp.typed('A15', $s$SELECT kind, sum(amount) AS amount, min(at) AS first_at, sum(ratio) AS ratio FROM events GROUP BY kind$s$,
    'kind text, amount numeric, first_at timestamp, ratio double precision');
SQL

say "== 3. refused"
graded yt1 <<'SQL'
SELECT pg_temp.refused('X1', $q$sql: SELECT count(*) FROM refunds$q$, 'RING_HASH');
SELECT pg_temp.refused('X2', $q$sql: DELETE FROM clicks$q$, 'not a SELECT');
SELECT pg_temp.refused('X3', $q$sql: SELECT count(*) FROM no_such_table$q$, 'no_such_table');
SELECT pg_temp.refused('X4', $q$sql: SELECT no_such_column FROM clicks$q$, 'no_such_column');
SQL
h=$(for n in "${NODES[@]}"; do q "$n" <<< "SELECT count(*) FROM shop.clicks"; done | tr '\n' ' ')
check X2.rows "$([ "$h" = "2000 2000 2000 " ] && echo 1 || echo 0)" "clicks on the nodes after the DELETE: $h"

say "== 4. a role: the nodes read as the caller (mpp_reader: customers and clicks only)"
graded yt1 mpp_reader <<'SQL'
SELECT pg_temp.run_sql('P1', $s$SELECT k.page, count(*) AS n FROM clicks k JOIN customers c ON c.id = k.customer_id WHERE c.vip GROUP BY k.page$s$, 3);
SELECT pg_temp.refused('P2', $q$sql: SELECT count(*) FROM events$q$, 'events');
SELECT pg_temp.refused('P3', $q$sql: SELECT count(*) FROM clicks k JOIN orders o ON o.customer_id = k.customer_id$q$, 'orders');
SQL

say "== 5. a statement cancelled: nothing of it left on the nodes"
# a part held on a holder: its COPY running, or done and its rows still waiting to be sent
held() { q "$1" <<< "SELECT count(*) FROM pg_stat_activity WHERE state <> 'idle' AND query LIKE 'COPY (SELECT%'"; }
snaps() { q "$1" <<< "SELECT count(*) FROM pg_stat_activity WHERE query = 'SELECT pg_catalog.pg_export_snapshot()'"; }
sum_of() { local f="$1" n s=0; for n in "${NODES[@]}"; do s=$((s + $($f "$n"))); done; echo "$s"; }
# a join of a million wide rows with itself on four values: it never ends by itself
BIG="SELECT count(*) AS n FROM big a JOIN big b ON a.v = b.v AND a.pad = b.pad"
q yt1 > "$RUN/cancel.out" 2>&1 <<< "SET statement_timeout = '20s'; SET search_path = shop, public; SELECT yt_llm_query('sql: $BIG', 0, 10);" &
pid=$!
most=0; at=""
for i in 1 2 3 4 5 6; do
    sleep 2
    r=$(sum_of held); [ "$r" -gt "$most" ] && most=$r
    at="$at $r"
done
check C1.reading "$([ "$most" -gt 0 ] && echo 1 || echo 0)" "parts held on the nodes, every 2 s:$at"
wait "$pid"
check C1.cancelled "$(grep -q 'statement timeout' "$RUN/cancel.out" && echo 1 || echo 0)" "$(grep -m1 ERROR "$RUN/cancel.out" || tail -1 "$RUN/cancel.out")"
t0=$(date +%s)
while r=$(sum_of held); [ "$r" != 0 ] && [ $(( $(date +%s) - t0 )) -lt 20 ]; do sleep 2; done
check C1.parts_ended "$([ "$r" = 0 ] && echo 1 || echo 0)" "$r parts held on the nodes $(( $(date +%s) - t0 )) s after the cancel"
# the asking node stopped working on it: no join left running there
cpu=$(docker stats --no-stream --format '{{.CPUPerc}}' "$(cname yt1)" | tr -d '%' | cut -d. -f1)
check C1.stopped "$([ "${cpu:-999}" -lt 50 ] && echo 1 || echo 0)" "yt1 at ${cpu:-?}% CPU $(( $(date +%s) - t0 )) s after the cancel"
# the snapshot each holder kept for the statement ends once no part used it for 60 s
while s=$(sum_of snaps); [ "$s" != 0 ] && [ $(( $(date +%s) - t0 )) -lt 100 ]; do sleep 5; done
check C1.snapshots_ended "$([ "$s" = 0 ] && echo 1 || echo 0)" "$s exported snapshots left on the nodes $(( $(date +%s) - t0 )) s after the cancel"
n=$(count_of 'SELECT count(*) AS n FROM clicks')
check C1.answers_again "$([ "$n" = 6000 ] && echo 1 || echo 0)" "count of clicks after it: $n"

say "== 6. a holder down: yt3"
u8() { local u; u=$(node_uuid "$1"); echo "${u:0:2}..${u: -6}"; }   # as yt_info('P') names a node
Y1=$(u8 yt1); Y3=$(u8 yt3)
docker stop -t 5 "$(cname yt3)" >/dev/null
t0=$(date +%s); wrong=""
while :; do
    n=$(count_of 'SELECT count(*) AS n FROM clicks')
    case "$n" in
        *YT-E196[24]*"$Y3"*) break;;
        ''|*[!0-9]*) ;;
        6000) ;;
        *) wrong="$wrong $n";;
    esac
    [ $(( $(date +%s) - t0 )) -lt 60 ] || break
    sleep 2
done
# refused for yt3 alone: the nodes up are not named down
check D1.refused "$(case "$n" in *"$Y1"*) echo 0;; *YT-E196[24]*"$Y3"*) echo 1;; *) echo 0;; esac)" "$(( $(date +%s) - t0 )) s after: $(sed 's/^.*ERROR: *//' <<< "$n")"
check D1.never_partial "$([ -z "$wrong" ] && echo 1 || echo 0)" "a count other than 6000 while yt3 was going down: ${wrong:-none}"
graded yt1 <<'SQL'
SELECT pg_temp.run_sql('D2', $s$SELECT country, count(*) AS n FROM customers GROUP BY country$s$, 2);
SQL
docker start "$(cname yt3)" >/dev/null
t0=$(date +%s)
until n=$(count_of 'SELECT count(*) AS n FROM clicks'); [ "$n" = 6000 ] || [ $(( $(date +%s) - t0 )) -ge 180 ]; do sleep 3; done
check D3.back "$([ "$n" = 6000 ] && echo 1 || echo 0)" "yt3 started again: count of clicks $(sed 's/^.*ERROR: *//' <<< "$n") $(( $(date +%s) - t0 )) s after"

say "== $PASSED PASS, $FAILED FAIL (log: results/$(basename "$LOG"))"
[ "$FAILED" = 0 ]
