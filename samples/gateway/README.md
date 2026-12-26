# An app behind a YT global gateway

An app with its own SQLite database, a cell of its tenant's cluster, and its etcd client - both
through the cluster's door, `ytserv-gw` ([gateway.md](../../yt-core/gateway.md)). No host names
here: put yours in place of the `<...>`.

What the app holds, from its developer's own sign-in ([samples/sign-in](../sign-in/README.md)): its user's
session, made for this device's key and good for an hour at most, with the gateway's address, the
cluster's root (`upper_root`) and the database's name.

## 1. The database: yt-sqlite

```sql
.load ./libyt sqlite3_yt_init
SELECT yt_setup('notes');                      -- a table of the app's, its rows synced
SELECT yt_cell_key();                           -- this device's key: the sign-in makes the session for it
INSERT OR REPLACE INTO yt_config (name, module, value) VALUES ('cluster_db', 'L', '<db>');
-- the join: the session rides the first sign-in, and the device is let in when it checks - no
-- operator; every link call from then on carries it and a proof by the device's key (DPoP)
SELECT yt_link('http://<gateway host:port>', 'SHA256:<root>', '<session>');
SELECT yt_info();                               -- linked, its state
SELECT yt_access_token('<a newer session>');    -- before the last one expires
```

`yt_access_token(NULL)` takes it away.

## 2. Its etcd client

The same identity as the node - its certificate, its CA countersigned at the join - and a proof
for every call. After the join, and after every start - the key stays, its certificate is a new one:

```sql
SELECT yt_cell_identity();   -- <key dir>/cell.key and <key dir>/cell.crt
```

Then any of these, with `GATEWAY`, `GATEWAY_UUID`, `KEY_DIR`, `TENANT`, `CELL_USER` and
`ACCESS_TOKEN` (the session) set:

| | |
|---|---|
| Python | `pip install grpcio cryptography`, then `python3 etcd_dpop.py` |
| JavaScript | `npm install @grpc/grpc-js`, then `node etcd_dpop.mjs` |
| Rust, beside the node | `cargo run -p yt-core --features gateway --example gateway_etcd` (also `NODE_UUID`, `ROOT`) |

Each writes `/a/<t>/o/<user>/hello` - the user's outbox, the one range a cell writes - and reads
`/a/<t>/d/<user>/`, what reaches the user. The tenant's `g/` is readable too; nothing else is.

`/a/<t>/d/<user>/secret/<name>` is the user's own secret of that name, sealed: a client can watch it to hear of a change,
and reads the value with `yt_secret(name)` on the node's side.

## What the gateway refuses

A call with no session, another user's, one for another database or another device's key, an expired
one, one under a certificate its developer replaced, any of a blocked developer's; a proof by another
key than the device's, a proof used twice, a cell past its tenant's client limit - each at the door,
with its gRPC status (gateway.md).
