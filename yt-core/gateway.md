# ytserv-gw - a YT global cluster's door (feature `gateway`)

The cells' only port on a `yt-mt`, a YT global node: it ends the cells' mutual TLS, checks each
call's DPoP header (RFC 9449), and passes the call to ytserv on loopback over its own mutual TLS,
naming the cell in `x-yt-cell` - which ytserv takes only from a gateway's certificate (the C row
`link_gateways`). Calls pass through by path, undecoded: the link (`/link.Link/*`) and etcd
(`/etcdserverpb.*`, `/v3electionpb.*`, `/v3lockpb.*`).

```
ytserv-gw --listen 0.0.0.0:7443 --upstream 127.0.0.1:7421 --uuid <gateway uuid> --root SHA256:...
          --dev-ca <file> --audience <this yt-mt> [--key-dir <dir>] [--clients-per-tenant 100]
```

## The developers' sessions

The door knows developers, not their users. Each developer has a certificate, made by the CA in `--dev-ca` for the
key it signs with, and for one database: the URI `urn:yt:db:<database>` in it. The developer signs its users in
however it likes, and gives each device of a user a session: a JWS under that certificate.

| header | |
|---|---|
| `alg` | `ES256` (P-256) or `EdDSA` (Ed25519): the certificate's key |
| `typ` | `yt-session+jwt` |
| `x5c` | the certificate alone, DER in base64 |

| claim | |
|---|---|
| `aud` | this door, `--audience` |
| `sub` | the user: a uuid, lower case; whose it is, the developer alone knows |
| `nick` | optional: a name to show, 1 to 64 characters |
| `cnf.jkt` | the thumbprint (RFC 7638) of the device's key: the session is of no use to another |
| `iat`, `exp` | an hour apart at most |

- **One certificate replaced by the next:** the least serial number a database takes is its Database-scope row
  `tenant_dev`. A renewal's number is higher, and both are taken until the row is raised; then the ones before are not.
- **A developer blocked:** `tenant_dev` = `blocked`. Every call of its users is refused, and the open ones end.
- **The CA replaced:** `--dev-ca` is read again when it changes, and may hold two certificates meanwhile. Its key is
  never on the door's host.
- A session signer in JavaScript: `samples/sign-in/src/session.mjs`.

## Its own certificate

The gateway is a lite node with no store: its own CA in `--key-dir`, countersigned by the cluster
at its sign-in once approved (`ytctl --skv-approve <gateway uuid> --fingerprint <fp>`, its
fingerprint said at the start), as a lite node's (`src/tls.rs`). Its uuid is listed in the C row
`link_gateways`. From then it serves with a certificate of that CA - which chains to the cluster's
CA through the countersignature, so a cell's pin (`upper_root`) holds; it sends the countersigned
CA and the cluster's roots with it, so a cell that holds no roots yet checks the chain by its pin -
and dials ytserv with the same.

## A call, in order

1. **TLS 1.3, a client certificate asked.** Its leaf names the cell (a uuid as its CN). One that
   chains to the cluster's roots (its CA countersigned at its join) may make any call; one that does
   not - a cell not joined yet - the sign-in only (`/link.Link/signin`): the join.
2. **The cell's state**, from etcd keys ytserv keeps (feature `tenants`, on every databases pass),
   read every 30 s - the gateway names itself in `x-yt-cell`, and ytserv's etcd lets it read
   `/yt/gw/` and nothing else:
   - `/yt/gw/cell/<uuid>` = `<db>:<user>` - its database and end user (the K row `db:<uuid>`). A cell whose sign-in
     through this door was just granted is known at once, for the two minutes its key may take;
   - `/yt/gw/ban/<db>:<user>` - a user banned now: its cells' calls are refused, the ones open are ended;
   - `/yt/gw/crl/<fp>` - a revoked CA's or node key's fingerprint: its certificate is refused;
   - `/yt/gw/db/<db>` = `<organization>` - who owns a tenant's database: its Database-scope row
     `tenant_org`, which the back office sets at provisioning;
   - `/yt/gw/ca/<fp>` = PEM - a CA ytserv trusts: a cell's chain is checked against these and the
     roots the gateway took at its sign-in;
   - `/yt/gw/dev/<db>` = the least serial number its developer's certificates are taken from, or `blocked`: its
     Database-scope row `tenant_dev`. A database with none takes no session.
   A leaf naming the gateway's own uuid names no cell.
3. **The session** (above): `authorization: DPoP <session>`. Its certificate made by `--dev-ca`'s CA and in its dates, its
   signature by that certificate's key, `aud` this door's, `exp` ahead. Its database is the certificate's: the one the
   join names, or the cell's own; its `sub` is the cell's user; its `cnf.jkt` the thumbprint of the TLS certificate's key.
4. **The proof:** `dpop: <proof>` signed by the key of the cell's certificate (its `jwk`'s
   thumbprint the certificate key's), `htm` POST, `htu` the call's path, `iat` within a minute,
   `ath` the session's hash, a `jti` not seen in that minute (kept per cell).
5. **Limits:** clients per tenant - live connections of one database's cells - `--clients-per-tenant`
   (100 unless set).
6. **Upstream:** the headers `authorization`, `dpop` and the door's own (`x-yt-*`) taken away, `x-yt-cell: <cell uuid>`
   put in; a stream (a watch, a long fetch) ends when the session expires, and, looked at every 5 s, when its user is
   banned, its developer blocked or its certificate replaced, its cell taken away or its own certificate revoked.

A call that fails any of it is answered at the door with its gRPC status (16 unauthenticated, 7
permission denied, 8 resource exhausted), and does not reach ytserv - but one is told to it: a joined
cell's call of a path that is none of the door's, by an empty fetch in the cell's name with
`x-yt-refused: <path>`. ytserv counts it as the cell's user's attempt (its bans). A session expired or
another's, a proof that does not check: refused here and not told, a clock off or a user signed in anew
looks the same.

## The cell's side

- The session is made for the device's key: its thumbprint is `yt_cell_key()` in yt-sqlite, `Tls::device_key` in Rust.
- A lite node sends `authorization` and `dpop` on every link call once it holds the user's session,
  the token below: `Node::use_access_token` (Rust), `yt_access_token(token)` (yt-sqlite),
  `--access-token <token|@file>` (yt-lite-mysql; a file read again every minute). A join's token
  (`yt_link(upper, root, token)`, `--token`) is that token too unless one was given. With a token
  and a pinned root, every call is TLS - the first sign-in too.
- The app's own etcd client presents the node's identity - `Tls::export_identity`, or
  `yt_cell_identity()` in yt-sqlite: `cell.key` and `cell.crt` in the key directory - and signs a
  proof per call with that key (`Tls::dpop_headers` in Rust). Samples in Python, JavaScript and
  Rust: `samples/gateway/`.

## Not built yet

- Coalescing a tenant's fetches at one position, one upstream etcd watch per tenant fanned out by
  ranges: each call passes on its own.

## An identity service's tokens instead

Without `--dev-ca` the door takes the access tokens of an identity service of your own: `--jwks <file> --issuer <url>
[--org-claim org]`. The token's signature is by a key of `--jwks` (ES256, RS256 or EdDSA; a file, read again when it
changes: fetching the published keys is the host's), `iss` is `--issuer`, `aud` `--audience`; its organization owns the
cell's database (`/yt/gw/db/<db>`), its `sub` is the cell's user, its `cnf.jkt`, when set, the cell's key. A database's
own service instead: its row `tenant_issuer`, `<issuer> <JWKS, compact JSON>` (`/yt/gw/iss/<db>`). With `--dev-ca` given,
neither is taken.
