# SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
# [ytglobal] The developer's secrets (SKV) and its functions' calls, end to end: sourced by 50_e2e.sh near its end, and
# alone, after its E1-E4, by 47_functions.sh. Everything is done as the developer and its users do it: the secrets, the
# functions, the table and the queue at yui, the questions and the answers in the users' own SQLite files.
#
# public.ask is each user's own: a row is a question, a function's answer is written into it. No function prints or
# answers a secret: `mark` is its length and a sum over its characters, made here from what was set.
#
# ## What is asserted
#
# F1  a secret set at yui, of quotes, a newline and letters of other alphabets: listed by name, its value in no answer of
#     yui's, no table, no log; a name out of the rules and a value over 8192 bytes refused
# F2  a row a user writes on its device calls the function, which reads the secret - every character of it - and answers
#     on that device, on no other user's; the call and what it printed at yui
# F3  the secret set again: the function goes on with the new value, its code untouched; SECRET.check takes the new one
#     and not the old one
# F4  the secret deleted: the call fails and says which name, the user's row is kept, unanswered; set again: answered
# F5  a function calls another: messages put on /my_queues/<name>, each taken once by the function on it, which has a
#     secret of its own; one that is not listed is refused by its name
# F6  the function's code changed at yui: the next calls run it; the function deleted: no call any more
# F7  a user's own secret (yt_secret_put) is no function's: SECRET has none of that name, its copy in etcd is sealed
# F8  a key's value is 1 MiB at most: one of that size set and read at yui, a longer one refused at yui, and one a function
#     puts
# F9  a queue deleted at yui: the messages that waited thrown away, the queue listed no more; its function goes with it
# F10 a form deleted at yui by the developer whose it is, every version of it; its table's rows stay
# F11 the parts together, as the recorded demo has them: a table from its YAML, a form that hides the key and labels its
#     fields, a row saved in the form; the function on the table counts into a key and puts on a queue, the queue's
#     function writes the rows
# F12 the deleted queue of a function is listed no more, a load of the functions later
# F13 a row written on one device of a user is on that user's other device while both are linked - so are its change and
#     its delete - and on no other user's; one written while the other device is off is there after its next start; a row
#     both write at once ends the same on both and at the cluster; nothing of it is sent up again
# F14 a table of every user's rows: a row one user's device writes is on another user's device
FCELLS=(f1 f2 f3)
TEN="${DB#a_}"
if [ -n "${YTG_ONLY:-}" ]; then
	# what the lines between E5 and E21 leave there: the developer's certificate and sign-in, the instance's node
	TID="$(q bo "select id from ytg_tenant where db = '$DB'" || true)"
	dev key "$W/dev.json"; certify "$W/dev.json" "$DB" "$TID" "$TEST_TOK"
	[ "$CODE" = 200 ] || { bad "F0 the developer's certificate: $CODE $BODY"; summary; }
	node "$HERE/developer.mjs" serve "$DEV_PORT" "$W/dev.json" > "$W/sign-in.log" 2>&1 &
	PIDS+=("$!")
	wait_for 30 test -s "$W/sign-in.log" || true
	q bo "update ytg_instance set node = '$(q postgres "select value from public.yt_config where module = 'C' and name = 'leader_uuid'")' where name = 'm1' and node = ''" >/dev/null || true
fi
open_yui "$TEST_TOK" "$TID"; FS="$YS"
[ -n "$FS" ] || bad "F0 the developer is not let in at yui: [$YENTER] $CODE $BODY"

# mark <text>: a secret told without telling it, as the functions' own `mark` does
mark() { python3 -c '
import sys
s = 0
for ch in sys.argv[1]:
    s = (s * 131 + ord(ch)) % 1000000007
print(f"{len(sys.argv[1])}:{s}")' "$1"; }
MARK='def mark(v):
    s = 0
    for ch in v:
        s = (s * 131 + ord(ch)) % 1000000007
    return str(len(v)) + ":" + str(s)

'
# fsql <sql>: the developer's statement at yui; fset <target> <keys> <code> [<id>]: a function kept, or changed -> FNID, YCODE
fsql() { local s="${DEVS:-}"; DEVS="$FS"; ysql "$1"; DEVS="$s"; }
fset() { ycall "$FS" /dev/fn/set "$(jo cid "$CLUSTER" target "$1" 'secrets[]' "$2" code "$3" ${4:+id# "$4"})"; FNID="$(jv "$YBODY" 'd["id"]')"; }
secret() { ycall "$FS" /dev/env/set "$(jo cid "$CLUSTER" name "$1" value "$2")"; }
# ask <cell> <user> <id> <question>: a user's row, written on its device; answer <cell> <id>: what stands there
ask_() { in_cell "$1" "insert into ask (id, user_id, q) values ('$3', '$2', '${4//\'/\'\'}')" >/dev/null || true; }
answer_() { in_cell "$1" "select answer from ask where id = '$2'" || true; }
# is_ <cell> <id> <pattern>: the answer there is like it
is_() { [[ "$(answer_ "$1" "$2")" == $3 ]]; }
FN=0
# until_ <seconds> <question> <pattern>: gil asks again and again until a new question is answered so -> LAST, the
# answer last seen. A function or a secret is in force a while after it is set at yui
until_() {
	local end=$((SECONDS + $1)) id
	while :; do
		FN=$((FN + 1)); id="u$FN"; ask_ f1 "$GIL" "$id" "$2"
		if wait_for 12 is_ f1 "$id" "?*"; then LAST="$(answer_ f1 "$id")"; else LAST=""; fi
		# shellcheck disable=SC2053
		[[ "$LAST" == $3 ]] && return 0
		[ "$SECONDS" -lt "$end" ] || return 1
	done
}
flog() { q $DB "select count(*) from public.rppd_function_log where $1" 2>/dev/null || true; }
last_error() { q $DB "select coalesce(error_msg, '') from public.rppd_function_log where fn_id = ${1:-0} order by id desc limit 1" 2>/dev/null | tr '\n' ' ' || true; }

# ── the table and the users ─────────────────────────────────────────────────
fsql "create table public.ask (id text primary key, user_id text not null, q text not null, answer text not null default '')"; f_tab="$YCODE"
ycall "$FS" /dev/table/open "$(jo cid "$CLUSTER" table public.ask mode own owner user_id)"; f_tab+=" $YCODE"
newuser gil@gmail.com; GIL="$NU"; newuser hal@gmail.com; HAL="$NU"
cell f1 "$(ask "$GIL")"; cell f2 "$(ask "$GIL")"; cell f3 "$(ask "$HAL")"
f_in=""
for c in f1 f2; do f_in+="$(admitted $c "$GIL" && echo yes || echo "no [$(told $c | head -c 200)]") "; done
f_in+="$(admitted f3 "$HAL" && echo yes || echo "no [$(told f3 | head -c 200)]")"
for c in "${FCELLS[@]}"; do
	in_cell $c "create table if not exists ask (id text primary key, user_id text not null, q text not null, answer text not null default '')" >/dev/null || true
	in_cell $c "select yt_setup('ask')" >/dev/null || true
done
[ "$f_tab" = "200 200" ] && [ "$f_in" = "yes yes yes" ] || bad "F0 the table at yui [$f_tab $YBODY] the devices [$f_in]"

# ── F1 a secret set at yui ──────────────────────────────────────────────────
R1="f1$(head -c 9 /dev/urandom | od -An -tx1 | tr -d ' \n')"
V1="$R1 \"it's\" \\ \$HOME % 100"$'\n'"äß 漢字 🔑 |,;"
V2="f2$(head -c 9 /dev/urandom | od -An -tx1 | tr -d ' \n')"
V3="f3$(head -c 9 /dev/urandom | od -An -tx1 | tr -d ' \n')"
N1="n1$(head -c 9 /dev/urandom | od -An -tx1 | tr -d ' \n')"
secret F_KEY "$V1"; f_set="$YCODE"; said="$YBODY"
secret F_NEXT "$N1"; f_set+=" $YCODE"; said+="$YBODY"
secret "@secret/token" x; f_bad="$YCODE"
secret F_BIG "$(printf 'x%.0s' $(seq 8193))"; f_bad+=" $YCODE"
ycall "$FS" /dev/env "$(jo cid "$CLUSTER")"; said+="$YBODY"
f_names="$(jv "$YBODY" '" ".join(k["name"] for k in d["keys"] if k["name"].startswith("F_"))')"

# the function on the table: its answer to each question that has none, and the messages it puts for the next one
F_CODE="$MARK"'c = DB.cursor()
c.execute("select id, q from public.ask where answer = %s order by id limit 100", ("",))
put = []
for i, q in c.fetchall():
    if q == "next":
        c.execute("update public.ask set answer = %s where id = %s and answer = %s returning id", ("sent", i, ""))
        if c.fetchone() is not None:
            put.append(i)
    else:
        a = "VERSION " + mark(SECRET.get("F_KEY")) + " " + str(SECRET.check("F_KEY", q))
        c.execute("update public.ask set answer = %s where id = %s", (a, i))
        print("answered " + i)
DB.commit()
for i in put:
    ETCD.put("/my_queues/f-next/p/" + i, i)'
fset public.ask F_KEY "${F_CODE/VERSION/v1}"; F_ASK="$FNID"; f_kept="$YCODE"
# the one on its queue: a message taken is an answer, by a secret of its own
fset /q/f-next F_NEXT "$MARK"'c = DB.cursor()
try:
    other = "opened " + SECRET.get("F_KEY")
except PermissionError as e:
    other = "refused"
c.execute("update public.ask set answer = %s where answer = %s and position(id in %s::text) > 0 returning id", ("next " + mark(SECRET.get("F_NEXT")) + " " + other, "sent", str(VALUE)))
r = c.fetchone()
print("took " + ("nothing of " + str(VALUE) if r is None else r[0]))
DB.commit()'; F_TAKE="$FNID"; f_kept+=" $YCODE"

# ── F2 a user's row is its call ─────────────────────────────────────────────
until_ 240 "how" "v1 *" || true
f_first="$LAST"
ask_ f1 "$GIL" g-1 "gil"; ask_ f3 "$HAL" h-1 "hal"
W1="v1 $(mark "$V1") False"
wait_for 120 is_ f1 g-1 "?*" || true; wait_for 120 is_ f3 h-1 "?*" || true
f_ans="$(answer_ f1 g-1)|$(answer_ f3 h-1)"
f_other="$(in_cell f3 "select count(*) from ask where user_id <> '$HAL'" || true)$(in_cell f2 "select count(*) from ask where user_id <> '$GIL'" || true)"
ycall "$FS" /dev/fn/log "$(jo cid "$CLUSTER")"; said+="$YBODY"
f_log="$(jv "$YBODY" 'any(c["fn"] == '"${F_ASK:-0}"' and "answered h-1" in (c["output"] or "") for c in d["calls"])')"
# F1's word on where the value is not: yui's answers above, the database's rows, the functions' log, the node's and yui's logs
f_plain="$(q $DB "select (select count(*) from yt_sec.env where secret like '%$R1%') + (select count(*) from public.rppd_function_log where output like '%$R1%' or error_msg like '%$R1%')
	+ (select count(*) from public.ask where answer like '%$R1%') + (select count(*) from public.yt_config where value like '%$R1%')" || true)"
f_plain+=" $(q postgres "select count(*) from public.yt_config where value like '%$R1%'" || true)"
f_plain+=" $(rh "docker logs $NAME 2>&1 | grep -a -c -e '$R1' -e '$N1'" || true) $(grep -c -e "$R1" -e "$N1" <<< "$said" || true)"
if [ "$f_set" = "200 200" ] && [ "$f_bad" = "400 400" ] && [ "$f_names" = "F_KEY F_NEXT" ] && [ "$f_plain" = "0 0 0 0" ]; then
	ok "F1 a secret set at yui: listed by its name, its value in no answer of yui's, no table and no log, also after its function read it; a name out of the rules and one over 8192 bytes refused"
else bad "F1 a secret: set [$f_set] refused [$f_bad] listed [$f_names] its value seen in tables, config, logs, yui's answers [$f_plain]"; fi
if [ "$f_kept" = "200 200" ] && [ "$f_ans" = "$W1|$W1" ] && [ "$f_other" = 00 ] && [ "$f_log" = True ]; then
	ok "F2 a row written on a user's device is the function's call: it read the secret, every character of it, and its answer is on that device, on no other user's; the call is in yui's log"
else bad "F2 a call from a device: kept [$f_kept] first [$f_first] answers [$f_ans] not [$W1] others' rows [$f_other] in the log [$f_log] its error [$(last_error "$F_ASK" | head -c 400)]"; fi

# ── F3 the secret set again ─────────────────────────────────────────────────
secret F_KEY "$V2"; f_set="$YCODE"
until_ 180 "$V2" "v1 $(mark "$V2") *" || true
f_new="$LAST"
ask_ f1 "$GIL" g-2 "$V1"; wait_for 60 is_ f1 g-2 "?*" || true; f_old="$(answer_ f1 g-2)"
if [ "$f_set" = 200 ] && [ "$f_new" = "v1 $(mark "$V2") True" ] && [ "$f_old" = "v1 $(mark "$V2") False" ]; then
	ok "F3 the secret set again: the function goes on with the new value, its code untouched; SECRET.check takes the new one and not the old one"
else bad "F3 set again [$f_set]: the new one's answer [$f_new] the old one's [$f_old] not [v1 $(mark "$V2")]"; fi

# ── F4 the secret deleted, and set again ────────────────────────────────────
ycall "$FS" /dev/env/drop "$(jo cid "$CLUSTER" name F_KEY)"; f_drop="$YCODE $(jv "$YBODY" 'd["dropped"]')"
until_ 180 "gone" "" || true
f_err=""; wait_for 40 eval '[[ "$(last_error "$F_ASK")" == *F_KEY* ]]' || true
f_err="$(last_error "$F_ASK")"
ask_ f1 "$GIL" g-3 "held"
g3() { [ "$(q $DB "select count(*) from public.ask where id = 'g-3' and answer = ''" 2>/dev/null)" = 1 ]; }
wait_for 60 g3 && f_held=yes || f_held=no
secret F_KEY "$V3"; f_drop+=" $YCODE"
until_ 180 "back" "v1 $(mark "$V3") *" || true
wait_for 60 is_ f1 g-3 "?*" || true; f_back="$(answer_ f1 g-3)"
if [ "$f_drop" = "200 True 200" ] && [[ "$f_err" == *F_KEY* ]] && [[ "$f_err" != *"$V2"* ]] && [ "$f_held" = yes ] && [ "$f_back" = "v1 $(mark "$V3") False" ]; then
	ok "F4 the secret deleted: the call fails and names it, the user's row is kept, unanswered; set again: that row is answered too"
else bad "F4 deleted and set again [$f_drop]: the call's error [$(head -c 300 <<< "$f_err")] the row kept [$f_held] answered after [$f_back] not [v1 $(mark "$V3") False]"; fi

# ── F5 a function calls another ─────────────────────────────────────────────
ftaken() { ycall "$FS" /dev/queue "$(jo cid "$CLUSTER")"; [ "$(jv "$YBODY" '[q["consumers"] for q in d["queues"] if q["name"] == "f-next"][0]')" -ge 1 ] 2>/dev/null; }
wait_for 120 ftaken && f_q=yes || f_q="no [$(head -c 200 <<< "$YBODY")]"
for i in 1 2 3 4 5; do ask_ f1 "$GIL" "x-$i" next; done
ask_ f3 "$HAL" x-6 next
n_done() { [ "$(q $DB "select count(*) from public.ask where id like 'x-%' and answer like 'next %'" 2>/dev/null)" = 6 ]; }
wait_for 120 n_done || true
WN="next $(mark "$N1") refused"
wait_for 60 is_ f1 x-5 "next *" || true; wait_for 60 is_ f3 x-6 "next *" || true
f_next="$(in_cell f1 "select count(*) || ' ' || min(answer) || '|' || max(answer) from ask where id like 'x-%'" || true) $(answer_ f3 x-6)"
sleep 10 # a message taken twice would be a call more
f_calls="$(flog "fn_id = ${F_TAKE:-0} and output like 'took x-%'") $(flog "fn_id = ${F_TAKE:-0}")"
if [ "$f_q" = yes ] && [ "$f_next" = "5 $WN|$WN $WN" ] && [ "$f_calls" = "6 6" ]; then
	ok "F5 a function calls another by its queue: six messages, six calls, each answered on its user's device by the second one's own secret; a secret it does not list is refused"
else bad "F5 the next function: on its queue [$f_q] answers [$f_next] not [$WN] its calls [$f_calls] error [$(last_error "$F_TAKE" | head -c 400)]"; fi

# ── F6 the code changed, the function deleted ───────────────────────────────
fset public.ask F_KEY "${F_CODE/VERSION/v2}" "$F_ASK"; f_ch="$YCODE $([ "$FNID" = "$F_ASK" ] && echo same || echo "$FNID")"
until_ 180 "again" "v2 *" || true; f_v2="$LAST"
f_stay=""; for i in 1 2 3; do ask_ f1 "$GIL" "y-$i" stay; wait_for 60 is_ f1 "y-$i" "?*" || true; f_stay+="$(answer_ f1 "y-$i" | cut -c1-2)"; done
ycall "$FS" /dev/fn/drop "$(jo cid "$CLUSTER" id# "${F_ASK:-0}")"; f_ch+=" $YCODE"
until_ 180 "nobody" "" && f_none=yes || f_none="no [$LAST]"
ask_ f1 "$GIL" z-1 "nobody"; sleep 20; f_none+="$(answer_ f1 z-1)"
ycall "$FS" /dev/fn "$(jo cid "$CLUSTER")"; f_list="$(jv "$YBODY" 'any(f["id"] == '"${F_ASK:-0}"' for f in d["functions"])')"
if [ "$f_ch" = "200 same 200" ] && [ "$f_v2" = "v2 $(mark "$V3") False" ] && [ "$f_stay" = v2v2v2 ] && [ "$f_none" = yes ] && [ "$f_list" = False ]; then
	ok "F6 the function's code changed at yui: the next calls run the new one alone; the function deleted: a row is nobody's call any more"
else bad "F6 the code changed [$f_ch]: answers [$f_v2] then [$f_stay]; deleted: unanswered [$f_none] still listed [$f_list]"; fi

# ── F7 a user's own secret is no function's ─────────────────────────────────
OWN="own$(head -c 9 /dev/urandom | od -An -tx1 | tr -d ' \n')"
u_put="$(in_cell f1 "select yt_secret_put('token', '$OWN')" || true)$(in_cell f2 "select yt_secret('token') = '$OWN'" || true)"
fset public.ask token "try:
    print(\"opened \" + SECRET.get(\"token\"))
except KeyError as e:
    print(\"none\")
print(\"copy \" + str(ETCD.get(\"/a/$TEN/d/$GIL/secret/token\")[0]))"; F_SNOOP="$FNID"; u_kept="$YCODE"
snooped() { fsql "insert into public.ask (id, user_id, q) values ('s' || extract(epoch from clock_timestamp()), '$GIL', 'x')"; sleep 8; [ "$(flog "fn_id = ${F_SNOOP:-0}")" -ge 1 ]; }
wait_for 180 snooped || true
u_out="$(out_of "${F_SNOOP:-0}" | tr '\n' ' ')"
u_seen="$(flog "output like '%$OWN%' or error_msg like '%$OWN%'") $(rh "docker logs $NAME 2>&1 | grep -a -c '$OWN'" || true)"
if [ "$u_put" = token1 ] && [ "$u_kept" = 200 ] && [[ "$u_out" == "none copy "*YTE1* ]] && [ "$u_seen" = "0 0" ]; then
	ok "F7 a user's own secret is on its devices alone: the developer's function has none of that name, and what it reads in etcd is sealed"
else bad "F7 a user's own secret: set and read [$u_put] function [$u_kept] what it saw [$(head -c 300 <<< "$u_out")] in the logs [$u_seen]"; fi

# ── F8 a value's size ───────────────────────────────────────────────────────
# klen: the length of the value yui answered (an answer too long to be a program's argument, as jv takes it)
klen() { python3 -c 'import json,sys; print(len(json.load(sys.stdin)["text"]))' <<< "$YBODY" 2>/dev/null || true; }
# big <bytes>: a value of that length set at yui
big() { ycall "$FS" /dev/kv/set "$(python3 -c 'import json,sys; print(json.dumps({"cid": sys.argv[1], "key": "g/f8", "value": "v" * int(sys.argv[2])}))' "$CLUSTER" "$1")"; }
big 1048576; k_set="$YCODE"
ycall "$FS" /dev/kv/get "$(jo cid "$CLUSTER" key g/f8)"; k_len="$(klen)"
big 1048577; k_set+=" $YCODE"; k_why="$YBODY"
fset /q/f-big "" "for n in (1000000, 1048577):
    try:
        ETCD.put(\"/a/$TEN/g/f8fn\", \"w\" * n)
        print(\"put \" + str(n))
    except Exception as e:
        print(\"refused \" + str(n) + \" \" + str(e))
for i in (1, 2, 3):
    ETCD.put(\"/my_queues/f-none/p/m\" + str(i), \"x\")
print(\"done\")"; F_BIG="$FNID"; k_kept="$YCODE"
kready() { ycall "$FS" /dev/queue "$(jo cid "$CLUSTER")"; [ "$(jv "$YBODY" '[q["consumers"] for q in d["queues"] if q["name"] == "f-big"][0]')" -ge 1 ] 2>/dev/null; }
wait_for 150 kready || true
ycall "$FS" /dev/queue/put "$(jo cid "$CLUSTER" name f-big message go)"; k_kept+=" $YCODE"
kran() { [ "$(flog "fn_id = ${F_BIG:-0}")" -ge 1 ]; }
wait_for 60 kran || true
k_out="$(out_of "${F_BIG:-0}" | tr '\n' ' ')"
ycall "$FS" /dev/kv/get "$(jo cid "$CLUSTER" key g/f8fn)"; k_fn="$(klen)"
if [ "$k_set" = "200 400" ] && [ "$k_len" = 1048576 ] && [[ "$k_why" == *YT-E2035* ]] && [ "$k_kept" = "200 200" ] && [[ "$k_out" == "put 1000000 refused 1048577 "*YT-E2035* ]] && [ "$k_fn" = 1000000 ]; then
	ok "F8 a key's value of 1 MiB is set and read at yui; one byte more is refused, at yui and from a function"
else bad "F8 a value's size: set [$k_set] read [$k_len] why [$(head -c 200 <<< "$k_why")] the function [$k_kept] said [$(head -c 400 <<< "$k_out")] its key holds [$k_fn] error [$(last_error "$F_BIG" | head -c 300)]"; fi

# ── F9 a queue deleted ──────────────────────────────────────────────────────
qnames() { ycall "$FS" /dev/queue "$(jo cid "$CLUSTER")"; jv "$YBODY" '" ".join(sorted(q["name"] for q in d["queues"]))'; }
q_was="$(qnames)"
ycall "$FS" /dev/queue/drop "$(jo cid "$CLUSTER" name f-none)"; q_gone="$YCODE $(jv "$YBODY" '"%s %s" % (d["functions"], d["messages"])')"
ycall "$FS" /dev/queue/drop "$(jo cid "$CLUSTER" name f-big)"; q_gone+="|$YCODE $(jv "$YBODY" 'd["functions"]')"
ycall "$FS" /dev/queue/drop "$(jo cid "$CLUSTER" name f-never)"; q_gone+="|$YCODE"
q_end="$(qnames)"
ycall "$FS" /dev/fn "$(jo cid "$CLUSTER")"; q_fn="$(jv "$YBODY" 'any(f["id"] == '"${F_BIG:-0}"' for f in d["functions"])')"
if [ "$q_gone" = "200 0 3|200 1|404" ] && [[ " $q_end " != *" f-none "* ]] && [ "$q_fn" = False ]; then
	ok "F9 a queue deleted at yui: the three messages that waited thrown away and it is listed no more; a queue's function deleted with it"
else bad "F9 the queues [$q_was] deleted [$q_gone] listed after [$q_end] the function still there [$q_fn]"; fi

# ── F10 a form deleted ──────────────────────────────────────────────────────
o_doc="title: Questions
base: table:$DB.public.ask
schema: {type: object, properties: {}}"
ycall "$FS" /forms/save "$(jo cid "$CLUSTER" path f10 doc "$o_doc")"; o_was="$YCODE"
ycall "$FS" /forms/publish "$(jo cid "$CLUSTER" path f10 version# 1)"; o_was+=" $YCODE"
ycall "$FS" /forms/save "$(jo cid "$CLUSTER" path f10 doc "$o_doc")"; o_was+=" $YCODE"
ycall "$FS" /forms/list "$(jo cid "$CLUSTER")"; o_own="$(jv "$YBODY" '[f["own"] for f in d if f["path"] == "f10"]')"
ycall "$FS" /forms/drop "$(jo cid "$CLUSTER" path f10)"; o_drop="$YCODE $(jv "$YBODY" 'd["dropped"]')"
ycall "$FS" /forms/drop "$(jo cid "$CLUSTER" path f10)"; o_drop+=" $YCODE"
ycall "$FS" /forms/list "$(jo cid "$CLUSTER")"; o_left="$(jv "$YBODY" '[f["path"] for f in d if f["path"] == "f10"]')"
o_rows="$(q $DB "select count(*) > 0 from public.ask" || true)"
if [ "$o_was" = "200 200 200" ] && [ "$o_own" = "[true]" ] && [ "$o_drop" = "200 True 404" ] && [ "$o_left" = "[]" ] && [ "$o_rows" = t ]; then
	ok "F10 the developer's own form deleted at yui, its published version and its draft; the table's rows stay"
else bad "F10 a form: made [$o_was] own [$o_own] deleted [$o_drop] still listed [$o_left] rows [$o_rows]"; fi

# ── F11 the parts together ──────────────────────────────────────────────────
# as the recorded demo has them: what the model writes from "Create users table with activity status and inventory for
# games" and "Create a form to edit users active status" is given here as it wrote it, this node has no model
p_yaml="database:
  - schemaName: public
    tables:
      - table:
          tableName: players
          columns:
            - column: {name: id, type: uuid, defaultValue: \"gen_random_uuid()\", constraint: {primaryKey: true}}
            - column: {name: username, type: \"varchar(50)\", constraint: {nullable: false}}
            - column: {name: activity_status, type: boolean, defaultValue: \"true\"}
            - column: {name: inventory, type: jsonb}
"
ycall "$FS" /dev/schema/apply "$(jo cid "$CLUSTER" yaml "$p_yaml")"; p_was="$YCODE"; p_said="$(head -c 200 <<< "$YBODY")"
ycall "$FS" /dev/table/open "$(jo cid "$CLUSTER" table public.players mode read)"; p_was+=" $YCODE"
fsql "insert into public.players (username, activity_status) values ('ann', true), ('bob', true), ('cora', true), ('dan', false)"; p_was+=" $YCODE"
ycall "$FS" /forms/save "$(jo cid "$CLUSTER" path f11 doc "title: \"Edit user activity status\"
base: table:$DB.public.players
fields:
  id: {hidden: true}
  username: {label: \"Name\", readonly: true}
  activity_status: {label: \"Activity Status\"}
  inventory: {readonly: true}")"; p_was+=" $YCODE"
ycall "$FS" /forms/publish "$(jo cid "$CLUSTER" path f11 version# 1)"; p_was+=" $YCODE"
ycall "$FS" /forms/open "$(jo cid "$CLUSTER" path f11)"
p_form="$(jv "$YBODY" '"%s %s %s" % (d["schema"]["properties"]["username"]["title"], d["schema"]["properties"]["activity_status"]["title"], "id" in d["schema"]["properties"])')"
# the one on the table: how many are active into a key, each active player with nothing yet onto a queue
fset public.players "" "c = DB.cursor()
c.execute(\"select count(*) from public.players where activity_status\")
n = c.fetchone()[0]
ETCD.put(\"/a/$TEN/g/active_players\", str(n))
c.execute(\"select id::text, username from public.players where activity_status and inventory is null\")
for i, name in c.fetchall():
    ETCD.put(\"/my_queues/gift/p/\" + i, i)
    print(\"gift for \" + name)"; P_COUNT="$FNID"; p_fn="$YCODE"
# the one on the queue: the first item
fset /q/gift "" 'c = DB.cursor()
c.execute("update public.players set inventory = '"'"'{\"sword\": 1}'"'"' where inventory is null and position(id::text in %s::text) > 0 returning username", (str(VALUE),))
r = c.fetchone()
if r is not None:
    print("a sword for " + r[0])
DB.commit()'; P_GIFT="$FNID"; p_fn+=" $YCODE"
pready() { ycall "$FS" /dev/queue "$(jo cid "$CLUSTER")"; [ "$(jv "$YBODY" '[q["consumers"] for q in d["queues"] if q["name"] == "gift"][0]')" -ge 1 ] 2>/dev/null; }
wait_for 150 pready || true
# dan's row by the form: the list gives its key, though the form hides it
ycall "$FS" /rows/page "$(jo cid "$CLUSTER" path f11 page# 0 size# 50)"
P_DAN="$(jv "$YBODY" '[r["id"] for r in d["rows"] if r["username"] == "dan"][0]')"; p_page="$YCODE"; [ -n "$P_DAN" ] || p_page+=" [$(head -c 200 <<< "$YBODY")]"
ycall "$FS" /rows/get "$(python3 -c 'import json,sys; print(json.dumps({"cid": sys.argv[1], "path": "f11", "key": {"id": sys.argv[2]}}))' "$CLUSTER" "$P_DAN")"; p_page+=" $YCODE"
ycall "$FS" /rows/save "$(python3 -c 'import json,sys; print(json.dumps({"cid": sys.argv[1], "path": "f11", "key": {"id": sys.argv[2]}, "values": {"activity_status": True}}))' "$CLUSTER" "$P_DAN")"; p_page+=" $YCODE"
pgiven() { [ "$(q $DB "select count(*) from public.players where activity_status and inventory->>'sword' = '1'")" = 4 ]; }
wait_for 120 pgiven && p_given=yes || p_given="$(q $DB "select string_agg(username || ' ' || coalesce(inventory::text, '-'), ', ' order by username) from public.players" || true)"
ycall "$FS" /dev/kv/get "$(jo cid "$CLUSTER" key g/active_players)"; p_key="$(jv "$YBODY" 'd["text"]')"
if [ "$p_was" = "200 200 200 200 200" ] && [ "$p_form" = "Name Activity Status False" ] && [ "$p_fn" = "200 200" ] && [ "$p_page" = "200 200 200" ] && [ "$p_given" = yes ] && [ "$p_key" = 4 ]; then
	ok "F11 a table from its YAML, a form that hides the key and shows its labels: a row saved in it calls the function on the table, which counts into a key and puts on a queue, and the queue's own function writes each row"
else bad "F11 the parts together: made [$p_was $p_said] the form [$p_form] functions [$p_fn] the row by the form [$p_page] given [$p_given] the key [$p_key] errors [$(last_error "$P_COUNT" | head -c 200)] [$(last_error "$P_GIFT" | head -c 200)]"; fi

# ── F12 a function's queue deleted ends ─────────────────────────────────────
qleft() { [[ " $(qnames) " != *" f-big "* ]]; }
if wait_for 240 qleft; then ok "F12 the deleted queue of a function is listed no more: its watch ended with the function"
else bad "F12 the deleted queue is listed still, 4 minutes later: [$(qnames)]"; fi
# ── F13 a user's own devices ────────────────────────────────────────────────
fsql "create table public.step (id text primary key, user_id text not null, v text not null)"; d_was="$YCODE"
fsql "create table public.wall (id text primary key, v text not null)"; d_was+=" $YCODE"
ycall "$FS" /dev/table/open "$(jo cid "$CLUSTER" table public.step mode own owner user_id)"; d_was+=" $YCODE"
ycall "$FS" /dev/table/open "$(jo cid "$CLUSTER" table public.wall mode shared)"; d_was+=" $YCODE"
for c in "${FCELLS[@]}"; do
	in_cell $c "create table if not exists step (id text primary key, user_id text not null, v text not null)
;;
create table if not exists wall (id text primary key, v text not null)
;;
select yt_setup('step')
;;
select yt_setup('wall')" >/dev/null || true
done
steps_() { in_cell "$1" "select group_concat(id || '=' || v, ' ') from (select id, v from step order by id)" || true; }
has_() { [ "$(steps_ "$1")" = "$2" ]; }
waits_() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("waiting"))' "$W/$1/info.json" 2>/dev/null || true; }
in_cell f3 "insert into step values ('h', '$HAL', 'hal')" >/dev/null || true
in_cell f1 "insert into step values ('a', '$GIL', 'one'), ('b', '$GIL', 'one')" >/dev/null || true
wait_for 60 has_ f2 "a=one b=one" || true; d_new="$(steps_ f2)"
in_cell f2 "update step set v = 'two' where id = 'a'
;;
delete from step where id = 'b'" >/dev/null || true
wait_for 60 has_ f1 "a=two" || true; d_chg="$(steps_ f1)"
# the second device off, and on again: the same file, another process
pkill -f "cell.py $W/f2 " || true; sleep 2
in_cell f1 "insert into step values ('c', '$GIL', 'while off')
;;
update step set v = 'three' where id = 'a'" >/dev/null || true
wait_for 60 eval '[ "$(q $DB "select count(*) from public.step where v in ('"'while off', 'three'"')")" = 2 ]' || true
rm_info() { mv -f "$W/f2/info.json" "$W/f2/info.was" 2>/dev/null || true; }
rm_info; cell f2 "$(ask "$GIL")"; admitted f2 "$GIL" || true
wait_for 60 has_ f2 "a=three c=while off" || true; d_off="$(steps_ f2)"
# both at once, each a row the other has
for n in 1 2 3; do
	in_cell f1 "update step set v = 'f1-$n' where id = 'a'" >/dev/null & d_p1=$!
	in_cell f2 "update step set v = 'f2-$n' where id = 'a'" >/dev/null & d_p2=$!
	wait "$d_p1" "$d_p2" || true
done
d_same() { D1="$(steps_ f1)"; D2="$(steps_ f2)"; D3="$(q $DB "select string_agg(id || '=' || v, ' ' order by id) from public.step where user_id = '$GIL'")"; [ -n "$D1" ] && [ "$D1" = "$D2" ] && [ "$D2" = "$D3" ] && [ "$(waits_ f1)$(waits_ f2)" = 00 ]; }
wait_for 60 d_same && d_one=yes || d_one="$D1 | $D2 | $D3"
d_hal="$(steps_ f3)"
# nothing goes round: the places both devices sent up to stand still
d_sent() { q postgres "select string_agg(name || value, ' ' order by name) from public.yt_config where name like 'relay.%'"; }
sleep 5; d_up="$(d_sent)"; sleep 8; [ "$d_up" = "$(d_sent)" ] && d_up=still || d_up=moving
if [ "$d_was" = "200 200 200 200" ] && [ "$d_new" = "a=one b=one" ] && [ "$d_chg" = "a=two" ] && [ "$d_off" = "a=three c=while off" ] && [ "$d_one" = yes ] && [ "$d_hal" = "h=hal" ] && [ "$d_up" = still ]; then
	ok "F13 a user's two devices: a row, its change and its delete on one are on the other while both are linked, and what came while it was off after its next start; written on both at once it ends the same on both; another user's device has none of it"
else bad "F13 a user's two devices: made [$d_was] new [$d_new] changed [$d_chg] after a start [$d_off] both at once [$d_one] another user's [$d_hal] sent up again [$d_up] f2 [$(told f2 | head -c 300)]"; fi

# ── F14 a table of every user's rows ────────────────────────────────────────
in_cell f3 "insert into wall values ('w', 'from hal')" >/dev/null || true
wall_() { [ "$(in_cell "$1" "select v from wall where id = 'w'")" = "from hal" ]; }
s_got=""; for c in f1 f2; do wait_for 60 wall_ $c && s_got+="yes " || s_got+="no "; done
in_cell f1 "update wall set v = 'from gil' where id = 'w'" >/dev/null || true
s_back() { [ "$(in_cell f3 "select v from wall where id = 'w'")" = "from gil" ]; }
wait_for 60 s_back && s_got+=yes || s_got+=no
if [ "$s_got" = "yes yes yes" ]; then ok "F14 a table of every user's rows: a row one user's device writes is on another user's devices, and its change comes back"
else bad "F14 a shared table's row on the others' devices: [$s_got]"; fi

ycall "$FS" /dev/queue/drop "$(jo cid "$CLUSTER" name gift)"; ycall "$FS" /dev/fn/drop "$(jo cid "$CLUSTER" id# "${P_COUNT:-0}")"
for f in "$F_TAKE" "$F_SNOOP"; do ycall "$FS" /dev/fn/drop "$(jo cid "$CLUSTER" id# "${f:-0}")"; done
