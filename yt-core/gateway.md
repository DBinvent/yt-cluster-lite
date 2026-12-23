# ytserv-gw - a YT global cluster's door (feature `gateway`)

The cells' only port on a `yt-mt`, a YT global node: it ends the cells' mutual TLS, checks each
call's DPoP header (RFC 9449), and passes the call to ytserv on loopback over its own mutual TLS,
naming the cell in `x-yt-cell` - which ytserv takes only from a gateway's certificate (the C row
`link_gateways`). Calls pass through by path, undecoded: the link (`/link.Link/*`) and etcd
(`/etcdserverpb.*`, `/v3electionpb.*`, `/v3lockpb.*`).

```
ytserv-gw --listen 0.0.0.0:7443 --upstream 127.0.0.1:7421 --uuid <gateway uuid> --root SHA256:...
          --jwks <file> --issuer <url> --audience <this yt-mt> [--key-dir <dir>] [--org-claim org]
          [--clients-per-tenant 100]
```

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
   - `/yt/gw/cell/<uuid>` = `<db>:<user>` - its database and end user (the K row `db:<uuid>`);
   - `/yt/gw/ban/<db>:<user>` - a user banned now: its cells' calls are refused, the ones open are ended;
   - `/yt/gw/crl/<fp>` - a revoked CA's or node key's fingerprint: its certificate is refused;
   - `/yt/gw/db/<db>` = `<organization>` - who owns a tenant's database: its Database-scope row
     `tenant_org`, which the back office sets at provisioning;
   - `/yt/gw/ca/<fp>` = PEM - a CA ytserv trusts: a cell's chain is checked against these and the
     roots the gateway took at its sign-in;
   - `/yt/gw/iss/<db>` = `<issuer> <JWKS, compact JSON>` - a tenant's own sign-in (the developer's own
     identity service), from its database's Database-scope row `tenant_issuer`: a call for that database is
     checked against this issuer and its keys alone, never `--issuer`'s; keys that do not read refuse its
     tokens.
   A leaf naming the gateway's own uuid names no cell.
3. **The token:** `authorization: DPoP <token>` - the user's access token from `yt-global-id`, or from the
   tenant's own sign-in when its database names one (`iss/<db>` above, its `aud` the same `--audience`):
   its signature by a key of `--jwks` (ES256, RS256 or EdDSA - Better Auth's JWT plugin signs with EdDSA by default), `iss` `--issuer`, `aud` `--audience`,
   `exp` ahead. Its `sub` must be the cell's user and its organization (claim `--org-claim`) the
   owner of the cell's database; for the join, with no pair yet, the organization must own the
   database the sign-in names, and the `sub` be a user's id: printable ASCII, 255 at most, none of `:`, `/`
   and `*`. Its `cnf.jkt`, when set, must be the certificate key's thumbprint.
4. **The proof:** `dpop: <proof>` signed by the key of the cell's certificate (its `jwk`'s
   thumbprint the certificate key's), `htm` POST, `htu` the call's path, `iat` within a minute,
   `ath` the token's hash, a `jti` not seen in that minute (kept per cell).
5. **Limits:** clients per tenant - live connections of one database's cells - `--clients-per-tenant`
   (100 unless set).
6. **Upstream:** the headers `authorization`, `dpop`, `x-yt-cell`, `x-yt-tls` and `x-yt-refused` taken
   away, `x-yt-cell: <cell uuid>` put in; a stream (a watch, a long fetch) ends when the token expires, and, looked at every
   5 s, when its user is banned, its cell taken away or its certificate revoked.

A call that fails any of it is answered at the door with its gRPC status (16 unauthenticated, 7
permission denied, 8 resource exhausted), and does not reach ytserv - but one is told to it: a joined
cell's call of a path that is none of the door's, by an empty fetch in the cell's name with
`x-yt-refused: <path>`. ytserv counts it as the cell's user's attempt (its bans). A token expired or
another's, a proof that does not check: refused here and not told, a clock off or a user signed in anew
looks the same.

## The cell's side

- A lite node sends `authorization` and `dpop` on every link call once it holds the user's access
  token: `Node::use_access_token` (Rust), `yt_access_token(token)` (yt-sqlite),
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
- `--jwks` is a file, read again when it changes: fetching `yt-global-id`'s published keys is the
  host's (yt-mt's) - that service is not built yet.
