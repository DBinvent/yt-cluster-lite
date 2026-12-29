# yt-sqlite: a SQLite database as a lite node of a YT cluster

A SQLite loadable extension, `yt`. Load it into SQLite, set up the tables to sync, and link
the database file to a YT cluster. The rows written to those tables go up to the cluster.
What the cluster holds of them comes down, and for a device of a YT global database so does what
the user's other devices write, while they are linked. It syncs both ways, as
[yt-lite](../yt-core/README.md#yt-lite) does beside PostgreSQL and the
[Turso form](../yt-core/README.md#inside-an-application-turso) does inside an application.
All three use one store: `yt-core/src/lite.rs`.

## Install

With [sqlpkg](https://github.com/nalgeon/sqlpkg-cli), from this repository's `sqlpkg.json`:

```
sqlpkg install github.com/DBinvent/yt-cluster-lite
```

Or take the release asset for your platform, `yt-sqlite-<version>-<platform>.zip`
(linux-x64, linux-arm64, macos-x64, macos-arm64, win-x64). It holds `yt.so`, `yt.dylib` or
`yt.dll`.

It needs SQLite 3.34.1 or later, built thread-safe (the default). On Linux it needs
glibc 2.28 or later. OpenSSL is built in.

## Use

```sql
.load ./yt
CREATE TABLE accounts (aid bigint PRIMARY KEY, abalance int NOT NULL DEFAULT 0);
SELECT yt_setup('accounts');                      -- capture it, sync it both ways
SELECT yt_link('http://node1:7421', 'SHA256:...'); -- the cluster above, and its root CA
SELECT yt_info();
```

From Python:

```python
c = sqlite3.connect("app.db")
c.enable_load_extension(True)
c.load_extension("./yt")
```

| Function | What it does |
|---|---|
| `yt_setup(table)` | Captures the table's writes (three triggers into `yt_outbox`) and syncs it both ways (its A row in `yt_config`). Run it again after a schema change. |
| `yt_attach(table)` | The same for a table the application had before, its rows with it: `yt_setup` captures what is written after it only, `yt_attach` also sends up every row there now, once. How many; 0 when the table was attached before, so an application may call it at each start. Call it before the first link: a device's first join puts the cluster's rows in place of its own, and one with rows the cluster never got is refused until then (YT-E090), nothing lost. A table set up without it and filled from the cluster since is refused (YT-E091). |
| `yt_sync(table [, value])` | Syncs a table with no capture: only its rows from the cluster come down. The value is the cluster's encoding of which ways, `ytctl --encode-table-cfg`. Leave it empty for both. A value it cannot read is refused (YT-E085). |
| `yt_unsync(table)` | Stops syncing a table: its A row and its triggers are removed. |
| `yt_link()`, `yt_link(upper, upper_root)` | Links the database file to the cluster above, from its settings. The two given are written to the settings first, and a link already running is made again with them. It returns the node's CA fingerprint, for the cluster's operator to approve. Not inside a transaction (YT-E084): a rollback would take the settings and the node's uuid while the link runs. |
| `yt_link(upper, upper_root, token)` | The same, joining as a cell of the cluster's database (the file's `cluster_db`) with the user's token - its signed-in session's, on a YT global cluster. The join waits for the token's checks there, not for an operator. The token is held in memory only, never written to the file, and sent with each sign-in until one is granted: after a restart before that, link with it again. |
| `yt_cell_key()` | The thumbprint of this device's key (RFC 7638, 43 characters), before the file links or after. An application whose users are its own (YT global) sends it to its sign-in and gets a session made for this device alone (`cnf.jkt`), then links with that. The key is made on the first call and kept in the key directory (`cell.key`): the same after a restart. |
| `yt_access_token(token)` | A YT global cell behind a gateway: every link call from now carries the user's access token and a proof by the node's TLS key (DPoP). Give a new one before it expires; `NULL` or `''` takes it away. A join's token (`yt_link(upper, upper_root, token)`) is that token too until another is given. False: not linked. Held in memory only. |
| `yt_cell_identity()` | The node's TLS identity for the application's own etcd client through the gateway: `cell.key` and `cell.crt` written in its key directory, their paths returned, one a line. Again after every start - the certificate is new each time, the key stays. Refused before the link (YT-E088) or before the node's CA is countersigned. See [samples/gateway](../samples/gateway/README.md). |
| `yt_secret(name)` | The value of a secret of the user this file is a cell of (YT global), the same on each of that user's devices and read by no other user; `NULL` when there is none. Text, or a blob when it is not UTF-8. It is asked of the cluster each time and kept in no file here, so it needs the link: the call waits for the answer on its own thread, 15 seconds at most (YT-E095). Call it outside a transaction, which would hold the file meanwhile, and in an async application where blocking is allowed. |
| `yt_secret_put(name, value)` | Sets it: the value is sealed here, under a key of that user alone, before it leaves the device. A name is 1 to 64 of `A-Z a-z 0-9 _ . -`, a value 4096 bytes at most, a user has 32 at most and changes 30 a minute. Returns the name; a `NULL` value is refused (YT-E097). |
| `yt_secret_remove(name)` | Removes it from every device; false when there was none. |
| `yt_secrets()` | The names of the user's secrets, a JSON array. |
| `yt_unlink()` | Stops the link of this database file, once its turn ends: the call waits up to a second. It returns false when the file was not linked. |
| `yt_migrate(dir)` | Deploys a directory of sge's files here - `S<version>__name.yaml` schemas (the cluster's PostgreSQL ones, mapped for SQLite, each column's PostgreSQL type kept in `yt_columns`), `V<version>__name.sql` scripts once, `R__name.sql` again when changed, each kept in `yt_migrations` - then sets up each table they name with a primary key as `yt_setup` does. Says what it did, one line a file; empty when nothing changed. Run it again after a schema change. When the application's environment sets `YT_MIGRATE_DIRS` (directories apart by `:`), only a directory under one of them is read, and no file of it that links out; unset, any. |
| `yt_info()` | Where the link is, as JSON: `linked`, `granted`, `tls`, `caught_up`, `waiting` (rows not yet passed by the cluster), `problem`, the counts of rows not held or not synced, the last batch from above that failed (`apply_error`) and the link's last messages (`said`). |

The functions can be called only from SQL you run yourself, not from a trigger or a view.

### Settings

The settings are rows of `yt_config` in module L, as yt-lite has them:

| Name | What it is |
|---|---|
| `upper` | the nodes of the cluster above, as `http://host:port`, comma separated and tried in turn |
| `upper_root` | the root of the cluster above, `SHA256:` and 43 characters: its CA, as `ytctl --skv-status` prints it there. Needed: without it there is no link (YT-E042). Only what chains to it is taken. Another form is refused (YT-E086). |
| `cluster_db` | this database's name in the cluster above (default: the file's name without its extension) |
| `key_dir` | where this node keeps its CA (default: `~/.yt-lite/<uuid>`) |
| `uuid` | this node's id: made at the first link and kept here |
| `lang` | the language of its messages: `en`, `ru`, `fr`, `de`, `zh` or `ja` |

### Linking

1. On the cluster, `ytctl --skv-status` prints its CA, `SHA256:...`: that is `upper_root`.
2. `SELECT yt_link('http://node1:7421', 'SHA256:...');` returns this node's fingerprint.
   `yt_info()` shows it with the node's `uuid`.
3. On the cluster: `ytctl --skv-approve <uuid> --fingerprint <fingerprint>`. The link turns
   TLS (`"tls": true`), mutual: each side shows a certificate, and checks the other's.

Until then the extension sends its sign-in and nothing else: no row goes to the cluster, and none is taken from
it, without TLS (YT-E099).

The link runs on a thread of its own, with a connection of its own to the file: one link per
file in each process. It keeps running after the connection that started it closes, until
`yt_unlink()` or the process ends. Link again after a restart: `SELECT yt_link();` takes the
settings as they are.

A database in memory, or a temporary one, has no file and cannot link (YT-E082).

### Tables and names

A cluster table `schema.table` is the table named `schema.table` here (quoted, since SQLite
has no schemas); `public`'s tables go by their name alone. Columns are matched by name, and a
table needs a primary key (YT-E080). Declare each column with its PostgreSQL type (`int`,
`bigint`, `text`, `timestamptz`...): the value goes up as that type. A table syncs when it
has an A row, the ways that row says. What comes down for a table with none is not applied,
and its captured rows are not sent; `yt_info()` counts both.

`yt_link` sets the file to WAL (`journal_mode=WAL`), so the application reads while the link
writes. A file that cannot switch right then (another connection is in a transaction) keeps
its mode. The link's applies take the write lock (BEGIN IMMEDIATE): set a `busy_timeout` on
the application's connection too.

### Limits

As in the Turso form:

- A schema change is followed by `yt_migrate` again, or by `yt_setup` again.
- `INSERT OR REPLACE` of a row that is there goes up as an insert, which the cluster refuses
  on its key: write an upsert (`ON CONFLICT DO UPDATE`).
- The tables that come down have no read-only guard.

## Building

The extension needs perl for the OpenSSL it builds in (NASM too, on Windows); diff_doc comes
from crates.io (see [yt-core-proto](../yt-core-proto/README.md#building)).

```
cargo build --release      # target/release/libyt.so (.dylib, yt.dll)
```

It is a workspace of its own: its rusqlite is built for a loadable extension, where every call
goes through the host's SQLite, and no other crate of the repository can share that build.
rusqlite is held at 0.40: its bindings take a host SQLite from 3.34.1 on, while 0.41 and later
want 3.45.3.

## Tests

```
cargo build
YT_SQLITE_EXT=$PWD/target/debug/libyt.so cargo test -p yt-core --test sqlite_ext   # from the repository's root
```

`yt-core/tests/sqlite_ext.rs` loads the extension into a SQLite of its own, on a database
file, and links it to a node above served in the same process. It checks that a row goes up,
that one comes down and does not go back up, and that `yt_info()` and `yt_unlink()` work.
The store itself is tested with the Turso form's tests (`cargo test --features turso`).
`.github/workflows/sqlite.yml` runs the test on every push. On a tag `v<version>`, it builds
the five platforms and attaches them to the release.
