-- SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
-- YT global node: the yt_global database - the users registered for a number of devices of their own, the cells the join
-- check admitted, and the join check itself: an rppd function in the sandbox (Monty), the auto step of every
-- tenant's approval queue cell-join.<db> (its definition, written at provisioning by whoever holds etcd's root:
-- {"steps": [{"name": "user", "need": 1, "auto": "cell-join-check"}]}). Run once in yt_global as postgres,
-- after rppd made its tables there (C rows serve_rppd, rppd_db yt_global; rppd_jwt_issuers for JWT.verify).
create table if not exists usr (
    sub text not null,                  -- the user's subject in its sign-in's tokens
    db text not null,                   -- the tenant's database the user may join cells to
    cells_max int not null default 3,   -- cells a user may join to that database
    active boolean not null default true,
    updated timestamptz not null default now(),
    primary key (sub, db)
);
create table if not exists cell (
    uuid uuid primary key,              -- the cell, as its join named it
    db text not null,
    sub text not null,
    joined timestamptz not null default now()
);
create index if not exists cell_db_sub on cell (db, sub);
-- the join check: a message of the step `user` (etcd approval.md "Steps"), the join's offer its value;
-- the token verified against the sign-in's keys (rppd_jwt_issuers), its subject a registered, active
-- user of that database, under its cells' cap - then its vote; anything else leaves the step to the
-- tenant's owners
insert into rppd_function (code, checksum, schema_table, topic, runtime, verbose_debug, cleanup_logs_min)
select $code$
import json
m = json.loads(VALUE.decode() if isinstance(VALUE, bytes) else VALUE)
offer = json.loads(m["value"])
claims = JWT.verify(offer["token"])
sub, db, cell = claims["sub"], offer["db"], offer["uuid"]
c = DB.cursor()
c.execute("select cells_max from usr where sub = %s and db = %s and active", (sub, db))
row = c.fetchone()
# a cell already admitted for another user or database is not voted for: its owners decide
c.execute("select db, sub from cell where uuid = %s::uuid", (cell,))
held = c.fetchone()
if row is None:
    print("cell-join " + cell + ": " + sub + " is not a user of " + db)
elif held is not None and (held[0] != db or held[1] != sub):
    print("cell-join " + cell + ": admitted for another user or database already")
else:
    c.execute("select count(*) from cell where db = %s and sub = %s and uuid <> %s::uuid", (db, sub, cell))
    if c.fetchone()[0] >= row[0]:
        print("cell-join " + cell + ": " + sub + " has " + str(row[0]) + " cells of " + db + " already")
    else:
        c.execute("insert into cell (uuid, db, sub) values (%s::uuid, %s, %s) on conflict (uuid) do nothing", (cell, db, sub))
        DB.commit()
        ETCD.put(m["vote_key"], m["approve"])
        print("cell-join " + cell + ": approved for " + sub + " in " + db)
$code$, 'na', '/q/cell-join-check', '', 'RustSandbox', false, 1440
where not exists (select 1 from rppd_function where schema_table = '/q/cell-join-check');
