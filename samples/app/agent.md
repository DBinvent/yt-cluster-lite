# agent.md - an app on YT global

For a coding agent, and for people: how to build an app whose rows live in a database on its user's device - SQLite,
MySQL or PostgreSQL - and in your own PostgreSQL database on YT global, the same rows both ways. Give this file to your
agent together with your app's code.

## What there is

| Part | Where | Whose |
|---|---|---|
| Your database on YT global | made for you, `a_<id>`; its control panel is yui | the developer's |
| Your sign-in | yours: [samples/sign-in](https://github.com/DBinvent/yt-cluster-lite/tree/main/samples/sign-in) on Cloudflare, or the one you have | the developer's |
| The app's database, one a device | a SQLite file, or a MySQL or PostgreSQL database, with a YT lite node | the user's |

A device writes its own database, with or without a network. Its rows go up when it is linked; rows written on the server
or on the user's other devices come down.

It fits IoT and autonomous devices too: a robot, a vehicle or a sensor gateway keeps its own SQLite and works with no
link. YT lite sends its readings up and brings settings and tasks down when the link is back. Why it is built so:
[Beyond client-server](https://www.dbinvent.com/cluster/articles/30-pillars#local-first).

## The order of the steps

1. **The tables, on the server.** [The dash](https://dash.dbinvent.com/databases), "Open the schema editor": make them
   there with "New table", or with "From a database you have" paste the `CREATE TABLE` statements of a SQLite, MySQL or
   PostgreSQL database, or a schema file. "Check" says what would run, "Apply" runs it.
2. **How each table syncs**: "Sync" beside it:
   - *both ways, each user's own rows*: an owner column (`user_id uuid NOT NULL`) holds the user's uuid; what a user writes
     on a device goes to the server and to that user's other devices, and to no other user;
   - *both ways, every row to every user*: any user changes any of them;
   - *from the server to the devices only*: the server writes, the devices read;
   - *no sync, on the server only*: a new table is so until you say otherwise.

   A table that stays on the device alone is not made there: create it in the app's own database, with no `yt_setup`.
3. **The schema file for the app**: "Schema file for your app" there gives `S1__schema.yaml`, the tables that come to devices. Put it in
   the app, in a directory of its own, and never edit a version that is out: a change is applied on the server first,
   then the new file goes into the app.
4. **The certificate**: the dash, "Make the certificate": the file for your sign-in. It is a secret: never in the app.
5. **Your sign-in** answers a signed-in user's device with a session: `POST /session {"jkt": "<the device's key>"}` gives
   `{session, user, db, door, root, expires_in}`. `door`, `root` and `db` are in the certificate's file.
6. **The app**, below. Then sign in with a user of your own and look at the control panel: "Users' devices" and the table.

## The app, with SQLite

The extension `yt` is `yt-sqlite-<version>-<platform>.zip` of
[the releases](https://github.com/DBinvent/yt-cluster-lite/releases). A whole app in one file:
[app.py](https://github.com/DBinvent/yt-cluster-lite/blob/main/samples/app/app.py). At each start, in this order:

```sql
SELECT yt_cell_key();              -- this device's key: send it to your sign-in, it answers the session
SELECT yt_migrate('schema');       -- the directory of S1__schema.yaml: makes the tables, sets them up
SELECT yt_attach('notes');         -- each table that had rows before: they go up, once
INSERT INTO yt_config (name, module, value) VALUES ('cluster_db', 'L', '<db>')
  ON CONFLICT (name, module) DO UPDATE SET value = excluded.value;
SELECT yt_link('http://<door>', '<root>', '<session>');
```

Then the app reads and writes its tables as ever. `SELECT yt_info()` answers JSON: `granted` (let in), `caught_up`,
`waiting` (rows not above yet), `problem` (what to show in a log). Before a session ends (an hour at most), ask your
sign-in for the next one and hand it over: `SELECT yt_access_token('<session>')`.

A table that is read only on devices comes down as the others do; the app does not write it - the server takes no row of it
from a device.

## A secret of the user

A token the user gave the app, a key it keeps for them: not a row of a table, for you and your server's SQL read those.
A user's secret is sealed on the device, and only that user's devices open it:

```sql
SELECT yt_secret_put('mail-token', '<value>');   -- on one device
SELECT yt_secret('mail-token');                  -- on each device of that user; NULL: there is none
SELECT yt_secrets();                             -- the names, a JSON array
SELECT yt_secret_remove('mail-token');
```

It needs the link: nothing of it is kept in the file. The call waits for the cluster, 15 seconds at most: outside a
transaction, off the UI thread. 32 a user, 4096 bytes each. Beside MySQL and PostgreSQL run the
node's own command once more with `--secret get:mail-token` (`put:` takes the value from the standard input): the value
goes to the standard output, not through SQL, which a server may log.

## An app that has a database already

Rows are matched by their key across all your users, so:

1. **Keys.** A key must be one over all users: a uuid. A table with `id INTEGER PRIMARY KEY` has the same 1, 2, 3 on every
   device, and the second user's rows would be refused. Make a new table with `id uuid`, copy the rows with a new uuid
   each (and the uuid into the columns that name them), then use that one. A key of two columns, `(user_id, id)`, does
   too when a user has one device.
2. **The owner column.** Add `user_id`, and fill it with the user's uuid from the session on every row, before the attach.
   A row in another user's name is refused at the server.
3. **The server's table first.** Paste the app's `CREATE TABLE` into "Schema", then open the table.
4. **`yt_attach`, before the first `yt_link`.** `yt_setup` captures only what is written after it. The first join gives a
   device the server's rows in place of its own, so a table with rows the server never got is refused (YT-E090) and
   nothing is taken until it is attached: no row is lost.
5. Keep a copy of the file before the first run.

## MySQL on the device or at a customer

`cargo install yt-core --features mysql --bin yt-lite-mysql`, a service beside the database:

```sh
yt-lite-mysql mysql://user:pw@127.0.0.1:3306/app --uuid <a uuid of this node, always the same> \
  --upper http://<door> --root <root> --cluster-db <db> --migrate ./schema --attach notes \
  --token @session.txt --access-token @session.txt
```

`session.txt` holds the session; write each new one there before the last ends. The device's key, which your sign-in is
asked with (`jkt`), is in `cell.jkt` of the node's key directory (`--key-dir`, else `~/.yt-lite/<uuid>`) from the first
start on: start it, ask for the session, write the file, start it again.

## PostgreSQL on the device or at a customer

The [YT Cluster package](https://www.dbinvent.com/cluster) has the extension and `yt-lite`:

```sh
yt-lite 'postgresql://postgres@localhost/app?host=/var/run/postgresql' --file yt-lite.conf
```

```
upper=http://<door>
upper_root=<root>
cluster_db=<db>
migrate=/path/to/schema
attach=public.notes
token=@/path/to/session.txt
access_token=@/path/to/session.txt
```

The session's file and the device's key (`cell.jkt`) are as with MySQL.

## Rules to keep

- A session is one user's and one device's. Never put the developer's file, or a database password, in an app.
- After a schema change on the server: download the file, put it in the app, `yt_migrate` again. Add columns; do not
  rename or drop one that an older app still writes. A table that an update brings comes with the rows the server has in
  it already, on devices that joined long before too - open it on the server before the update is out.
- Insert with an upsert (`ON CONFLICT DO UPDATE`), never `INSERT OR REPLACE`.
- Dates are UTC with their offset: `2026-12-24 10:00:00+00`.
- A free database holds 500 MB and is made for a time; what matters needs a copy of your own.
- A user who tries what is not its own is banned on your database: the control panel, "Users' devices", lifts it.

## When it does not work

| Said | Do |
|---|---|
| `YT-E090 ... never got` | rows of before: `yt_attach` the table |
| `YT-E085`, `YT-E080` | the table has no primary key |
| "waits for its developer" | the user's fourth device: let it in, "Users' devices" |
| rows stay in `waiting` | read `problem` of `yt_info()`: no session, or the free tier's writes of the day are used |
| a row never reaches the server | the table is not open to devices, or `user_id` is not the session's user |
