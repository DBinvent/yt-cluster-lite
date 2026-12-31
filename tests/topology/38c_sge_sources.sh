#!/usr/bin/env bash
# [sge-worker] Where a roll's scripts come from, and a roll that goes wrong
# (yt-pgxt sge_worker.md): a zip, a folder or a git repository, on the origin alone or on every node; a
# roll cut off, abandoned, halted, or never told finished.
#
# ## What is asserted (W1 and W2: sge_lib.sh)
#
# W11 a zip on the origin alone: refused from a node without it; carried to every other
#     node, each row with the archive's tag, md5 and size; the origin's wins over another
#     file at that path; the origin killed, the others still get it from a copy
# W12 a folder on the origin alone: zipped there and carried the same way
# W13 git, on a branch that is not the default: each node's own clone, all on the one commit
#     resolved before the roll, though the branch moves during it
# W14 ytserv killed under its psql, between two scripts: the script left going is ended, the
#     one recorded is not applied twice, and no false failure
# W15 abandoned by its operator: no leader finishes it, and a later version goes
# W16 a node that cannot write its row says so: the roll halts, not told forever; fixed and set
#     back by its operator, it finishes
# W17 a node never told a halted roll finished: a leader tells it again, and later rolls go
# W28 one schema file handed over in a session (yt_sge_file), module M with no source at all: planned and
#     rolled on every node, each row with the one archive made of it; a file handed over on another node, or
#     a version that cannot name one: refused
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"
echo "== sge worker: a roll's scripts from a zip, a folder, git; rolls that go wrong =="
source "$(dirname "${BASH_SOURCE[0]}")/sge_lib.sh"

echo "-- W11 a zip, on the origin alone"
fresh_nodes
# git beside it is not asked: a zip is first, and this address answers nothing
set_source "source_zip=$ZDIR/rel.zip; source_git=https://example.invalid/none.git"
roll "$F" 20.0
op_wait "$F" 20.0 yt:failed && ok "W11 from a node without the archive, refused: $(op_msg "$F" 20.0 | cut -c1-70)" || bad "W11 a roll with no archive: [$(op_msg "$F" 20.0)]"
q "$F" "delete from $HIST where version = '20.0'" >/dev/null
Z="$TMP/rel.zip"
mkzip "$Z" "V20_0__z.sql=alter table $T add column z int;"
md5="$(md5sum "$Z" | cut -c1-32)"; size="$(stat -c %s "$Z")"
want="zip:rel.zip@${md5:0:12} $md5 $size"
put_file "$O" "$Z" "$ZDIR/rel.zip"
roll "$O" 20.0
left="$(wait_msg 20.0 yt:done 180 "${NODES[@]}")" && ok "W11b carried to every node" || bad "W11b not done on:$left"
same_schema W11b
check "W11c the column" "1" "$(q "$L" "select count(*) from information_schema.columns where table_name = '$T' and column_name = 'z'")"
d="$(each_row_says 20.0 "$want")"
[ -z "$d" ] && ok "W11d every node's row: $want" || bad "W11d the rows differ, not [$want]:$d"
rh "docker exec $F test -e $ZDIR/rel.zip" 2>/dev/null && bad "W11e a file at the path on $F" || ok "W11e nothing written where the operator names"

# another file at that path on one node: the origin's is what rolls
Y="$TMP/other.zip"
mkzip "$Y" "V21_0__wrong.sql=alter table $T add column wrong int;"
put_file "$G" "$Y" "$ZDIR/rel.zip"
mkzip "$Z" "V21_0__y.sql=alter table $T add column y int;"
md5="$(md5sum "$Z" | cut -c1-32)"; size="$(stat -c %s "$Z")"
want="zip:rel.zip@${md5:0:12} $md5 $size"
put_file "$O" "$Z" "$ZDIR/rel.zip"
roll "$O" 21.0
left="$(wait_msg 21.0 yt:done 180 "${NODES[@]}")" && ok "W11f another file on $G: every node has it" || bad "W11f not done on:$left"
same_schema W11f
check "W11g the origin's scripts on $G" "1:0" "$(q "$G" "select count(*) filter (where column_name = 'y') || ':' || count(*) filter (where column_name = 'wrong') from information_schema.columns where table_name = '$T'")"
d="$(each_row_says 21.0 "$want")"
[ -z "$d" ] && ok "W11h every row the same archive" || bad "W11h:$d"

# the origin gone with the first copy: the others carry on from theirs
mkzip "$Z" "V22_0__x.sql=select pg_sleep(8); alter table $T add column x int;"
md5="$(md5sum "$Z" | cut -c1-32)"; size="$(stat -c %s "$Z")"
want="zip:rel.zip@${md5:0:12} $md5 $size"
put_file "$O" "$Z" "$ZDIR/rel.zip"
roll "$O" 22.0
wait_msg 22.0 yt:done 60 "$O" >/dev/null || bad "W11i the origin did not finish its part"
told_another 22.0 "$O" || bad "W11i no other node told"
rh "docker kill $O >/dev/null" 2>/dev/null; echo "  $O killed, holding the archive"
others=(); for n in "${NODES[@]}"; do [ "$n" = "$O" ] || others+=("$n"); done
left="$(wait_msg 22.0 yt:done 240 "${others[@]}")" && ok "W11i the origin killed: the others have it from a copy" || bad "W11i not done on:$left"
rh "docker start $O >/dev/null" 2>/dev/null
node_ready "$O"
left="$(wait_msg 22.0 yt:done 120 "$O")" && ok "W11j back, its part stands" || bad "W11j $O:$left"
same_schema W11i
d="$(each_row_says 22.0 "$want")"
[ -z "$d" ] && ok "W11k every row the same archive" || bad "W11k:$d"

echo "-- W12 a folder, on the origin alone"
fresh_nodes
for n in "${NODES[@]}"; do rh "docker exec $n rm -rf $DIR" 2>/dev/null; done
set_source "source_dir=$DIR"
roll "$F" 30.0
op_wait "$F" 30.0 yt:failed && ok "W12 from a node without the folder, refused: $(op_msg "$F" 30.0 | cut -c1-70)" || bad "W12 a roll with no folder: [$(op_msg "$F" 30.0)]"
q "$F" "delete from $HIST where version = '30.0'" >/dev/null
printf '%s\n' "alter table $T add column w int;" | rh "docker exec -i $O sh -c 'mkdir -p $DIR/sub && cat > $DIR/V30_0__w.sql && chmod -R a+rX $DIR'"
roll "$O" 30.0
left="$(wait_msg 30.0 yt:done 180 "${NODES[@]}")" && ok "W12b zipped and carried to every node" || bad "W12b not done on:$left"
same_schema W12b
check "W12c the column" "1" "$(q "$L" "select count(*) from information_schema.columns where table_name = '$T' and column_name = 'w'")"
tags="$(for n in "${NODES[@]}"; do row_note "$n" 30.0; done | sort -u)"
case "$tags" in
	"zip:sge_w.zip@"*) [ "$(printf '%s\n' "$tags" | wc -l)" = 1 ] && ok "W12d one archive on every row: $tags" || bad "W12d several: $tags";;
	*) bad "W12d not an archive: $tags";;
esac

echo "-- W13 git, each node its own clone"
fresh_nodes
R="$TMP/repo"
git init -q -b main "$R"
git -C "$R" config user.email t@example.invalid; git -C "$R" config user.name t
printf 'not a script\n' > "$R/README"
# [rollout] the diff file of each version git rolls here, in every commit from the first on
for v in 41.0 95.1 96.0 99.0 100.0 102.0 103.0; do printf '%s\n' "$DIFF_OK" > "$R/rollout-$v.yaml"; done
git -C "$R" add -A; git -C "$R" commit -qm base
git -C "$R" checkout -q -b rel
printf 'alter table %s add column g1 int;\n' "$T" > "$R/V40_0__g.sql"
git -C "$R" add -A; git -C "$R" commit -qm one
first="$(git -C "$R" rev-parse HEAD)"
for n in "${NODES[@]}"; do ship_repo "$n"; done
set_source "source_git=file://$GDIR/repo; source_git_ref=rel"
roll "$O" 41.0
wait_msg 41.0 yt:done 120 "$O" >/dev/null || bad "W13 the first node did not finish"
# the branch moves, with a script the target would take: no node is to run it
printf 'alter table %s add column g2 int;\n' "$T" > "$R/V40_1__g.sql"
git -C "$R" add -A; git -C "$R" commit -qm two
for n in "${NODES[@]}"; do ship_repo "$n"; done
left="$(wait_msg 41.0 yt:done 180 "${NODES[@]}")" && ok "W13 every node has it" || bad "W13 not done on:$left"
same_schema W13
check "W13b the commit resolved before the roll on every node, not the branch's next" "1:0" "$(q "$L" "select count(*) filter (where column_name = 'g1') || ':' || count(*) filter (where column_name = 'g2') from information_schema.columns where table_name = '$T'")"
tags="$(for n in "${NODES[@]}"; do q "$n" "select script_tag from $HIST where target = '$(node_uuid "$n")' and version = '41.0' order by id desc limit 1"; done | sort -u)"
check "W13c every row that commit" "$first" "$tags"

echo "-- W14 ytserv killed under its psql, between two scripts"
fresh_nodes
for n in "${NODES[@]}"; do
	q "$n" "create table if not exists sw_once (id int primary key); create table if not exists sw_once_mark (x int)" >/dev/null
	rh "docker exec $n rm -rf $DIR" 2>/dev/null
done
set_source "source_dir=$DIR"
printf '%s\n' "insert into sw_once values (1);" | rh "docker exec -i $O sh -c 'mkdir -p $DIR && cat > $DIR/V50_0__one.sql'"
# the first run outlasts the restart, and is ended by it; none after sleeps: a script's row comes
# after it, so one that ended in that moment is run again, as sge_worker.md says
printf '%s\n' "select pg_sleep(120) where not exists (select 1 from sw_once_mark); insert into sw_once values (2);" | rh "docker exec -i $O sh -c 'cat > $DIR/V50_1__two.sql && chmod -R a+rX $DIR'"
roll "$O" 51.0
going=0
for ((i = 0; i < 60; i += 1)); do
	[ "$(q "$O" "select count(*) from pg_stat_activity where application_name = 'sge-roll' and query like '%pg_sleep%'")" = "1" ] && { going=1; break; }
	sleep 1
done
[ "$going" = 1 ] && ok "W14 the second script is going" || bad "W14 the second script never showed"
check "W14a the first script ran" "1" "$(q "$O" "select count(*) from sw_once")"
# its command kept, for after: the entrypoint holds the container open, and starts no other. The
# su around it, as the entrypoint gave it: root's to run, and it reads the app key itself
rh "docker exec $O sh -c 'cat /proc/\$(pgrep -f \"^su postgres\" | head -1)/cmdline > /tmp/yt.cmd'"
rh "docker exec $O pkill -9 -f yt-cluster/ytserv >/dev/null 2>&1; true"
echo "  $O ytserv killed, its psql left going"
check "W14b the script's row is there already" "1" "$(q "$O" "select count(*) from $HIST where source = 'V50_0__one.sql' and ok")"
for n in "${NODES[@]}"; do q "$n" "insert into sw_once_mark values (1)" >/dev/null; done
rh "docker exec -d $O sh -c 'exec xargs -0 -a /tmp/yt.cmd env >> /tmp/yt.w14.log 2>&1'"
left="$(wait_msg 51.0 yt:done 240 "${NODES[@]}")" && ok "W14c it finishes, on every node" || bad "W14c not done on:$left"
d="$(differing "select string_agg(id::text, ',' order by id) from sw_once")"
[ -z "$d" ] && ok "W14d each script once, on every node" || bad "W14d:$d"
check "W14e and no more than each" "1,2" "$(q "$O" "select string_agg(id::text, ',' order by id) from sw_once")"
check "W14f the script left going is ended" "0" "$(q "$O" "select count(*) from pg_stat_activity where application_name = 'sge-roll'")"
for n in "${NODES[@]}"; do q "$n" "drop table if exists sw_once; drop table if exists sw_once_mark" >/dev/null; done

echo "-- W15 abandoned by its operator"
fresh_nodes
for n in "${NODES[@]}"; do rh "docker exec $n rm -rf $DIR" 2>/dev/null; done
q "$G" "create table sw_block (x int)" >/dev/null
printf '%s\n' "create table sw_block (x int);" | rh "docker exec -i $O sh -c 'mkdir -p $DIR && cat > $DIR/V60_0__block.sql && chmod -R a+rX $DIR'"
roll "$O" 60.0
left="$(wait_msg 60.0 yt:failed 180 "$G")" && ok "W15 $G failed" || bad "W15 $G:$left"
sleep 4
for n in "${NODES[@]}"; do q "$n" "update $HIST set msg = 'yt:abandoned', ok = false where msg like 'yt:%' and version = '60.0'" >/dev/null; done
q "$G" "drop table sw_block" >/dev/null
sleep 35   # two of a leader's looks
check "W15b no leader finished it" "" "$(q "$L" "select msg from $HIST where target = '$(node_uuid "$L")' and version = '60.0' and msg <> 'yt:abandoned'")"
rh "docker exec $O rm -f $DIR/V60_0__block.sql" 2>/dev/null
printf '%s\n' "alter table $T add column ab int;" | rh "docker exec -i $O sh -c 'cat > $DIR/V61_0__ab.sql && chmod -R a+rX $DIR'"
roll "$O" 61.0
left="$(wait_msg 61.0 yt:done 180 "${NODES[@]}")" && ok "W15c a later version goes" || bad "W15c not done on:$left"
same_schema W15c
for n in "${NODES[@]}"; do q "$n" "drop table if exists sw_block" >/dev/null; done

echo "-- W16 a node that cannot write its row"
fresh_nodes
printf '%s\n' "alter table $T add column cw int;" | rh "docker exec -i $O sh -c 'mkdir -p $DIR && cat > $DIR/V80_0__cw.sql && chmod -R a+rX $DIR'"
roll "$O" 80.0
q "$G" "alter table $HIST rename to sw_hist_away" >/dev/null
for ((i = 0; i < 120; i += 2)); do case "$(op_msg "$O" 80.0)" in "yt:failed halted"*) break;; esac; sleep 2; done
case "$(op_msg "$O" 80.0)" in
	"yt:failed halted"*) ok "W16 the roll halts: $(op_msg "$O" 80.0 | cut -c1-70)";;
	*) bad "W16 not halted: [$(op_msg "$O" 80.0)]";;
esac
case "$(op_msg "$O" 80.0)" in *"does not exist"*) ok "W16a in the database's words";; *) bad "W16a [$(op_msg "$O" 80.0)]";; esac
check "W16b the leader not reached" "" "$(msg_of "$L" 80.0)"
q "$G" "alter table public.sw_hist_away rename to sge_history" >/dev/null
sleep 62   # what it said has gone by
q "$O" "update $HIST set msg = 'yt:roll', ok = false where coalesce(target,'') = '' and version = '80.0' and msg like 'yt:%'" >/dev/null
left="$(wait_msg 80.0 yt:done 180 "${NODES[@]}")" && ok "W16c set back by its operator, it finishes" || bad "W16c not done on:$left"
same_schema W16c

echo "-- W17 a node never told a halted roll finished"
# as if its message was lost: a row still says halted, and every node's own says done
q "$G" "insert into $HIST (source, source_type, version, msg) values ('roll', 'Y', '80.0', 'yt:failed halted as if never told')" >/dev/null
told=""
for ((i = 0; i < 60; i += 2)); do
	told="$(q "$G" "select count(*) from $HIST where version = '80.0' and msg like 'yt:failed halted%'")"
	[ "$told" = 0 ] && break
	sleep 2
done
check "W17 a leader tells it again" "0" "$told"
printf '%s\n' "alter table $T add column cx int;" | rh "docker exec -i $O sh -c 'cat > $DIR/V81_0__cx.sql && chmod -R a+rX $DIR'"
roll "$O" 81.0
left="$(wait_msg 81.0 yt:done 180 "${NODES[@]}")" && ok "W17b a later version goes" || bad "W17b not done on:$left"
same_schema W17b

echo "-- W28 a schema file handed over in a session"
fresh_nodes
set_source "checksum=true"
handed() { # handed <node> <column>: a file of the table sw_handed with that column beside its id -> its tag
	q "$1" "select public.yt_sge_file(\$y\$database:
  - schemaName: public
    tables:
      - table:
          tableName: sw_handed
          columns:
            - column:
                name: id
                type: int
                constraint:
                  primaryKey: true
            - column:
                name: $2
                type: text
\$y\$)"
}
tag="$(handed "$O" note)"
case "$tag" in file:????????????????????????????????) ok "W28 its tag: $tag";; *) bad "W28 no tag: [$tag]";; esac
id="$(ci_row "$O" 110.0 yt:plan "$tag")"
m="$(check_wait "$O" "$id" 180)"
check "W28b its plan, the same on every node [$(check_states "$O" "$id" | cut -c1-200)]" "yt:same" "$m"
check "W28c a plan makes nothing" "" "$(q "$O" "select to_regclass('public.sw_handed')")"
# no follower of this fixture may pause for a trial, and a file has no diff file beside it: all at once
id="$(ci_row "$O" 110.0 "yt:roll force" "$tag")"
left="$(wait_msg 110.0 yt:done 240 "${NODES[@]}")" && ok "W28d on every node" || bad "W28d not done on:$left [$(q "$O" "select msg from $HIST where id = $id")]"
m=""; for ((i = 0; i < 30; i += 2)); do m="$(q "$O" "select msg from $HIST where id = $id")"; [ "$m" = "yt:done" ] && break; sleep 2; done
check "W28d2 and the row that asked for it, by the file's own tag" "yt:done" "$m"
d="$(differing "select string_agg(column_name || ':' || data_type, ',' order by column_name) from information_schema.columns where table_name = 'sw_handed'")"
[ -z "$d" ] && ok "W28e the same table on every node" || bad "W28e differs:$d"
check "W28f its column" "1" "$(q "$L" "select count(*) from information_schema.columns where table_name = 'sw_handed' and column_name = 'note'")"
tags="$(for n in "${NODES[@]}"; do q "$n" "select script_tag from $HIST where target = '$(node_uuid "$n")' and version = '110.0' order by id desc limit 1"; done | sort -u)"
case "$tags" in zip:schema.zip@????????????) ok "W28g one archive on every row: $tags";; *) bad "W28g the rows' archives: [$tags]";; esac
ci_row "$F" 111.0 yt:roll "$tag" >/dev/null
op_wait "$F" 111.0 yt:failed; m="$(op_msg "$F" 111.0)"
case "$m" in *YT-E2115*) ok "W28h not handed over on that node: refused";; *) bad "W28h [$m]";; esac
ci_row "$O" 1x yt:roll "$tag" >/dev/null
op_wait "$O" 1x yt:failed; m="$(op_msg "$O" 1x)"
case "$m" in *YT-E2116*) ok "W28i a version that names no file: refused";; *) bad "W28i [$m]";; esac

sge_end
