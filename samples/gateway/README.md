# An app behind a YT global gateway

An app with its own SQLite database, a cell of its tenant's cluster, and its etcd client - both
through the cluster's door, `ytserv-gw` ([gateway.md](../../yt-core/gateway.md)). No host names
here: put yours in place of the `<...>`.

What the app holds, from `yt-global-id` (its user signed in, an authorization code with PKCE):
the user's access token. The cluster gives the rest - its root's fingerprint (`upper_root`) and
the gateway's address.

## 1. The database: yt-sqlite

```sql
.load ./libyt sqlite3_yt_init
SELECT yt_setup('notes');                      -- a table of the app's, its rows synced
-- the join: the user's token rides the first sign-in; the cell is approved when the token
-- checks - no operator
SELECT yt_link('<gateway host:port>', 'SHA256:<root>', '<access token>');
-- every link call from now carries the token and a proof by the node's key (DPoP)
SELECT yt_access_token('<access token>');
SELECT yt_info();                               -- linked, its state
```

`yt_access_token` again with a new token before the old one expires; `NULL` takes it away.

## 2. Its etcd client

The same identity as the node - its certificate, its CA countersigned at the join - and a proof
for every call. After the join (and after every start: the node's key is new each time):

```sql
SELECT yt_cell_identity();   -- <key dir>/cell.key and <key dir>/cell.crt
```

Then any of these, with `GATEWAY`, `GATEWAY_UUID`, `KEY_DIR`, `TENANT`, `CELL_USER` and
`ACCESS_TOKEN` set:

| | |
|---|---|
| Python | `pip install grpcio cryptography`, then `python3 etcd_dpop.py` |
| JavaScript | `npm install @grpc/grpc-js`, then `node etcd_dpop.mjs` |
| Rust, beside the node | `cargo run -p yt-core --features gateway --example gateway_etcd` (also `NODE_UUID`, `ROOT`) |

Each writes `/a/<t>/o/<user>/hello` - the user's outbox, the one range a cell writes - and reads
`/a/<t>/d/<user>/`, what reaches the user. The tenant's `g/` is readable too; nothing else is.

## What the gateway refuses

A call with no token, another user's token, another organization's, an expired one, a proof
by another key than the certificate's, a proof used twice, a cell past its tenant's client limit -
each at the door, with its gRPC status (gateway.md).
