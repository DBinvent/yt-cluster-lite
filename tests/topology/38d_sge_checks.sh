#!/usr/bin/env bash
# [sge-worker] The checks before a roll: every node's plan, snapshot and dump, compared
# (yt-pgxt sge_worker.md): a row asks, each node answers, and the node that differs is named.
#
# ## What is asserted (W1 and W2: sge_lib.sh)
#
# W18 a plan every node makes, compared: the same on all, nothing applied, and the version it
#     planned still rolls
# W19 a snapshot every node makes: the same on all, without the cluster's own tables
# W20 a table on one node alone: that node named as different, and its text there to read
# W21 a node down: no answer, never the same
# W22 a check during a roll: refused
# W24 a script that writes rows: each node counts its own, and they still make one plan; a node
#     whose database makes the script do something else is named
# W25 every node's whole schema by pg_dump: the same, without the cluster's own tables or what
#     each run makes its own; an index on one node and a function changed on one: that node
#     named, its group's text showing it
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"
echo "== sge worker: plans, snapshots and dumps compared across the nodes =="
source "$(dirname "${BASH_SOURCE[0]}")/sge_lib.sh"

# the folder on the origin alone: W18i is a node without it
fresh_nodes
for n in "${NODES[@]}"; do rh "docker exec $n rm -rf $DIR" 2>/dev/null; done
rh "docker exec $O sh -c 'mkdir -p $DIR && chmod a+rX $DIR'"

echo "-- W18 a plan every node makes, compared"
fresh_nodes
set_source "source_dir=$DIR"
printf '%s\n' "alter table $T add column pc int;" | rh "docker exec -i $O sh -c 'cat > $DIR/V90_0__pc.sql && chmod -R a+rX $DIR'"
id="$(check_row "$O" 90.0 yt:plan)"
m="$(check_wait "$O" "$id" 180)"
check "W18 every node makes the same plan [$(check_states "$O" "$id" | cut -c1-200)]" "yt:same" "$m"
check "W18b each node's text is there" "${#NODES[@]}" "$(q "$O" "select count(*) from ${HIST}_check where history_id = $id and kind = 'plan' and state = 'same' and body like '%V90_0__pc.sql%add pc%'")"
check "W18c the text does not name a node's own" "0" "$(q "$O" "select count(*) from ${HIST}_check where history_id = $id and body like '%sge-tmp%'")"
d=""; for n in "${NODES[@]}"; do [ "$(q "$n" "select count(*) from information_schema.columns where table_name = '$T' and column_name = 'pc'")" = 0 ] || d="$d $n"; [ -z "$(msg_of "$n" 90.0)" ] || d="$d $n:row"; done
[ -z "$d" ] && ok "W18d nothing applied, and no node has a row of its own" || bad "W18d:$d"
check "W18e the row does not say applied" "f" "$(q "$O" "select ok from $HIST where id = $id")"
roll "$O" 90.0
left="$(wait_msg 90.0 yt:done 180 "${NODES[@]}")" && ok "W18f the version it planned still rolls" || bad "W18f not done on:$left"
same_schema W18f
# the roll ends with its driver on the origin, just after the last row says done: a plan asked
# before is refused as during the roll (YT-E1138)
for ((i = 0; i < 30; i++)); do [ "$(info "$O" E sge)" = idle ] && break; sleep 1; done
id="$(check_row "$O" 90.0 yt:plan)"
m="$(check_wait "$O" "$id" 180)"
check "W18g after the roll: the same" "yt:same" "$m"
check "W18h and nothing left to do" "0" "$(q "$O" "select count(*) from ${HIST}_check where history_id = $id and body like '%V90_0__pc.sql%'")"
id="$(check_row "$F" 90.0 yt:plan)"
m="$(check_wait "$F" "$id" 60)"
case "$m" in "yt:failed"*"sge_w"*) ok "W18i from a node without the folder: refused, and it says why";; *) bad "W18i [$m]";; esac

echo "-- W19 a snapshot every node makes"
fresh_nodes
id="$(check_row "$O" 0 yt:snapshot)"
m="$(check_wait "$O" "$id" 120)"
check "W19 every node's schema the same [$(check_states "$O" "$id" | cut -c1-200)]" "yt:same" "$m"
check "W19b one text, from every node" "${#NODES[@]}:1" "$(q "$O" "select count(*) || ':' || count(distinct md5) from ${HIST}_check where history_id = $id")"
check "W19c it holds the application's table" "${#NODES[@]}" "$(q "$O" "select count(*) from ${HIST}_check where history_id = $id and body like '%tableName: $T%'")"
check "W19d not the cluster's own" "0" "$(q "$O" "select count(*) from ${HIST}_check where history_id = $id and (body like '%tableName: sge_history%' or body like '%tableName: yt_config%')")"
check "W19e the worker is idle again" "idle" "$(info "$O" E sge)"
# the last checks are kept, each with its row: older ones must not push a roll's rows out of
# what a node looks at
for i in $(seq 1 25); do
	old="$(q "$O" "insert into $HIST (source, source_type, version, msg) values ('check', 'Y', '0', 'yt:same') returning id")"
	q "$O" "insert into ${HIST}_check (history_id, kind, node, state) values ($old, 'snapshot', 'n', 'same')" >/dev/null
done
id="$(check_row "$O" 0 yt:snapshot)"
check_wait "$O" "$id" 120 >/dev/null || true
check "W19f the last 20 checks kept" "20" "$(q "$O" "select count(distinct history_id) from ${HIST}_check")"
check "W19g an older one's history row gone with it" "$(q "$O" "select count(distinct history_id) from ${HIST}_check")" "$(q "$O" "select count(*) from $HIST where source = 'check' and msg like 'yt:same%'")"

echo "-- W20 a table on one node alone"
fresh_nodes
q "$G" "create table sw_only_one (x int)" >/dev/null
id="$(check_row "$O" 0 yt:snapshot)"
m="$(check_wait "$O" "$id" 120)"
check "W20 that node is named" "yt:differs $(node_uuid "$G")" "$m"
check "W20b its text shows the table" "1" "$(q "$O" "select count(*) from ${HIST}_check where history_id = $id and state = 'differs' and node = '$(node_uuid "$G")' and body like '%tableName: sw_only_one%'")"
check "W20c the others do not" "$(( ${#NODES[@]} - 1 ))" "$(q "$O" "select count(*) from ${HIST}_check where history_id = $id and state = 'same' and body not like '%sw_only_one%'")"
q "$G" "drop table sw_only_one" >/dev/null
id="$(check_row "$O" 0 yt:snapshot)"
check "W20d dropped, the same again" "yt:same" "$(check_wait "$O" "$id" 120)"

echo "-- W21 a node down"
fresh_nodes
rh "docker stop -t 2 $G >/dev/null" 2>/dev/null; echo "  $G stopped"
id="$(check_row "$O" 0 yt:snapshot)"
m="$(check_wait "$O" "$id" 180)"
check "W21 no answer, never the same" "yt:differs no answer: $(node_uuid "$G")" "$m"
check "W21b the table says so" "no answer" "$(q "$O" "select state from ${HIST}_check where history_id = $id and node = '$(node_uuid "$G")'")"
rh "docker start $G >/dev/null" 2>/dev/null
node_ready "$G"
await_cluster
id="$(check_row "$O" 0 yt:snapshot)"
check "W21c back, the same again" "yt:same" "$(check_wait "$O" "$id" 120)"

echo "-- W22 a check during a roll"
fresh_nodes
printf '%s\n' "select pg_sleep(25); alter table $T add column cr int;" | rh "docker exec -i $O sh -c 'cat > $DIR/V91_0__slow.sql && chmod -R a+rX $DIR'"
roll "$O" 91.0
for ((i = 0; i < 60; i += 1)); do [ "$(msg_of "$O" 91.0)" = "yt:pending" ] && break; sleep 1; done
id="$(check_row "$F" 91.0 yt:plan)"
m="$(check_wait "$F" "$id" 60)"
case "$m" in "yt:failed"*"in progress"*) ok "W22 refused: $(printf '%s' "$m" | cut -c1-70)";; *) bad "W22 not refused: [$m]";; esac
check "W22a it is on record as refused" "refused" "$(q "$F" "select state from ${HIST}_check where history_id = $id")"
left="$(wait_msg 91.0 yt:done 240 "${NODES[@]}")" && ok "W22b the roll is not disturbed" || bad "W22b not done on:$left"
same_schema W22b

echo "-- W24 a script that writes rows: each node counts its own"
fresh_nodes
# a table of each node's own, as many rows as its place in the list: no two counts the same
i=0
for n in "${NODES[@]}"; do
	i=$((i + 1))
	q "$n" "drop table if exists sw_cnt; create table sw_cnt (id int primary key, v int); insert into sw_cnt select g, 0 from generate_series(1, $i) g" >/dev/null
done
printf '%s\n' "update sw_cnt set v = v + 1;" | rh "docker exec -i $O sh -c 'cat > $DIR/V97_0__cnt.sql && chmod -R a+rX $DIR'"
id="$(check_row "$O" 97.0 yt:plan)"
m="$(check_wait "$O" "$id" 180)"
check "W24 one plan, though no two nodes count the same [$(check_states "$O" "$id" | cut -c1-200)]" "yt:same" "$m"
check "W24b every node's text, each with its own count" "${#NODES[@]}:${#NODES[@]}" \
	"$(q "$O" "select count(*) || ':' || count(distinct body) from ${HIST}_check where history_id = $id and body like '%sw_cnt%' and body like '%V97_0__cnt.sql%'")"
check "W24c one group, of every node" "1:${#NODES[@]}:1" "$(q "$O" "select count(*) || ':' || max(count) || ':' || bool_and(reference)::int from ${HIST}_check_groups where history_id = $id")"
# a node that already has what a script adds: its plan says it adds nothing
printf '%s\n' "alter table $T add column if not exists cn int;" | rh "docker exec -i $O sh -c 'cat > $DIR/V97_1__cn.sql && chmod -R a+rX $DIR'"
q "$G" "alter table $T add column cn int" >/dev/null
id="$(check_row "$O" 97.1 yt:plan)"
m="$(check_wait "$O" "$id" 180)"
check "W24d a node whose database makes the script do otherwise: named" "yt:differs $(node_uuid "$G")" "$m"
q "$G" "alter table $T drop column cn" >/dev/null
rh "docker exec $O rm -f $DIR/V97_0__cnt.sql $DIR/V97_1__cn.sql" 2>/dev/null

group_diff() { # group_diff <node> <id>: each group's text against the reference's, as a CI shows it
	local ref
	ref="$(q "$1" "select body from ${HIST}_check_groups where history_id = $2 and reference limit 1")"
	q "$1" "select md5 from ${HIST}_check_groups where history_id = $2 and not reference" | while read -r md; do
		diff -u <(printf '%s\n' "$ref") <(q "$1" "select body from ${HIST}_check_groups where history_id = $2 and md5 = '$md'") | sed -n '3,40p'
	done
}
dump_md5() { q "$O" "select md5 from ${HIST}_check where history_id = $1 and node = '$(node_uuid "$2")'"; }
echo "-- W25 every node's whole schema, by pg_dump"
fresh_nodes
id="$(check_row "$O" 0 yt:dump)"
m="$(check_wait "$O" "$id" 180)"
check "W25 every node's whole schema the same [$(check_states "$O" "$id" | cut -c1-200)] $(group_diff "$O" "$id" | tr '\n' ' ' | cut -c1-600)" "yt:same" "$m"
check "W25b one text, from every node" "${#NODES[@]}:1" "$(q "$O" "select count(*) || ':' || count(distinct md5) from ${HIST}_check where history_id = $id")"
check "W25c the application's table in it, not the cluster's own tables, sequences or views" "${#NODES[@]}:0" \
	"$(q "$O" "select count(*) filter (where body like '%CREATE TABLE public.$T (%') || ':' || count(*) filter (where body ~ 'CREATE (TABLE|SEQUENCE|VIEW) public\\.sge_history') from ${HIST}_check where history_id = $id")"
check "W25d nothing a run makes its own: no restrict key, no session settings" "0" \
	"$(q "$O" "select count(*) from ${HIST}_check where history_id = $id and (strpos(body, chr(92) || 'restrict') > 0 or strpos(body, 'SET statement_timeout') > 0)")"
before_g="$(dump_md5 "$id" "$G")"; before_o="$(dump_md5 "$id" "$O")"
q "$G" "create index sw_one_ix on $T (v)" >/dev/null
id="$(check_row "$O" 0 yt:dump)"
m="$(check_wait "$O" "$id" 180)"
check "W25e an index on one node: that node named" "yt:differs $(node_uuid "$G")" "$m"
check "W25f its own text changed, the others' not" "changed:same" \
	"$([ "$(dump_md5 "$id" "$G")" != "$before_g" ] && echo changed || echo same):$([ "$(dump_md5 "$id" "$O")" = "$before_o" ] && echo same || echo changed)"
check "W25g two groups: that node's shows the index" "2:1" \
	"$(q "$O" "select count(*) || ':' || count(*) filter (where not reference and nodes = array['$(node_uuid "$G")'] and body like '%CREATE INDEX sw_one_ix%') from ${HIST}_check_groups where history_id = $id")"
case "$(group_diff "$O" "$id")" in *"+CREATE INDEX sw_one_ix"*) ok "W25h a diff between the groups shows it";; *) bad "W25h no diff: [$(group_diff "$O" "$id" | head -5)]";; esac
q "$G" "drop index sw_one_ix" >/dev/null
for n in "${NODES[@]}"; do q "$n" "create or replace function sw_fn() returns int language sql as 'select 1'" >/dev/null; done
q "$G" "create or replace function sw_fn() returns int language sql as 'select 2'" >/dev/null
id="$(check_row "$O" 0 yt:dump)"
check "W25i a function changed on one node: that node named" "yt:differs $(node_uuid "$G")" "$(check_wait "$O" "$id" 180)"
q "$G" "create or replace function sw_fn() returns int language sql as 'select 1'" >/dev/null
id="$(check_row "$O" 0 yt:dump)"
check "W25j put back, the same again" "yt:same" "$(check_wait "$O" "$id" 180)"
for n in "${NODES[@]}"; do q "$n" "drop function sw_fn()" >/dev/null; done
id="$(check_row "$O" 0 yt:dump)"
check_wait "$O" "$id" 180 >/dev/null || true
check "W25k dropped everywhere, as it was before" "$before_g" "$(dump_md5 "$id" "$G")"

sge_end
