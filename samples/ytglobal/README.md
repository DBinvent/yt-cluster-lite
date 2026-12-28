# YT global - the hosted free tier, and how to rebuild it yourself

YT global is a hosted YT Cluster with free, limited accounts: a developer's application keeps its rows in
SQLite (or MySQL) on its users' devices - the cells - and YT global keeps the same rows in the developer's own
PostgreSQL database, both ways. It is a place to try YT Cluster, not a cloud to run on.

This folder is the part of YT global anyone may read and reuse: how it is put together
([architecture.md](architecture.md)) and the configuration of its open parts, as deployment samples. The
tests that run it end to end, and how to run them, are in [tests/ytglobal](../../tests/ytglobal/README.md).
The gateway's code and its own page are in [yt-core](../../yt-core/gateway.md); an application's etcd client
through it in [samples/gateway](../gateway/README.md); a developer's own registration and sign-in for its users - which
signs their devices' sessions -, on Cloudflare, in [samples/sign-in](../sign-in/README.md); and the app itself, step by
step, with the smallest one to start from: [samples/app](../app/agent.md).

## The terms of YT global

1. **No guarantee.** The free tier comes with no guarantee on its data or its availability. Keep your own copy
   of what matters: an account, its database and its cells' rows may be gone at any time.
2. **Free for evaluation, education and hobby projects only.** DBinvent may revoke a free account at any time
   when it finds commercial use.
3. **The configuration of its proxy, its gateway and the code beside them is public** - here, in yt-cluster-lite.
   The back office, the web UI (yui) and ytserv's own configuration are DBinvent's and not published.
4. **Its end-to-end tests, their instructions and deployment samples are next to the code**: this folder,
   [tests/ytglobal](../../tests/ytglobal/README.md), [yt-core/gateway.md](../../yt-core/gateway.md).
5. **Re-making YT global, or reproducing it on another platform, still needs a business YT Cluster license**
   from DBinvent. What is public here stays MIT; the license is for ytserv, the cluster's server every YT global
   node runs (dual-licensed: PolyForm Noncommercial or the DBinvent Commercial License), when it runs such a
   service.
6. **The paid tier needs no extra business YT Cluster license**: its YT Cluster license is part of it.

Who gets the free tier: a person with a project of their own, for as long as the free tier lasts. A company's email
address gets none; an account whose website looks like a business's is free for a month. A domain on a Business or
Enterprise plan of Cloudflare's, as its public DNS shows it, is not free: a person at DBinvent looks at it. No account of
yours elsewhere, and no key to one, is asked for. The account has a confirmed email address, and names the website of the project the database is for by
its host name alone (`myapp.dev`, 20 characters at most): a public page that says what is being built, an early one is
fine. An AI model reads the page and lets a game or a project of your own in at once;
anything else a person at DBinvent looks at, and the answer comes by mail.

The full licensing page: https://www.dbinvent.com/cluster/guide/licensing

## What is public, what is not

| Part | Here | License |
|---|---|---|
| The PostgreSQL extension, yt-lite, yt-sqlite, the protocol | this repository | MIT |
| ytserv-gw, the gateway: the cells' only port (mutual TLS, DPoP) | `yt-core`, feature `gateway` | MIT |
| The configuration samples below, the join check, the backup | this folder | MIT |
| The end-to-end and attack suites | `tests/ytglobal` | MIT |
| ytserv (with its `tenants` build), ytctl | the YT Cluster package | PolyForm Noncommercial or commercial |
| ytproxy, the tenants' SQL proxy | its own package | its own |
| The back office, the web UI (yui) | DBinvent's | not published |

## The samples

| File | What it sets up |
|---|---|
| [pg_hba.conf](pg_hba.conf) | who may reach the node's PostgreSQL: each tenant's role into its own database only |
| [ytproxy.toml](ytproxy.toml) | the tenants' SQL: row security by PostgreSQL (rls), entered per database; a frozen tenant's writes refused |
| [ytserv-gw.service](ytserv-gw.service) | the gateway as a systemd service, beside ytserv on the same host |
| [cloudflared.yml](cloudflared.yml) | the node's Cloudflare Tunnel: outbound only; the SQL proxy behind Access on the paid tier only |
| [yt-global.sql](yt-global.sql) | the `yt_global` database: the tenants' users, their cells and the join check (an rppd function) |
| [tenant.sql](tenant.sql) | one tenant: its database, its owner role, what PUBLIC loses, what the proxy may do |
| [tenant-backup.sh](tenant-backup.sh) | each tenant's database dumped and encrypted, daily |
| [../sign-in](../sign-in/README.md) | the developer's side: its users' own registration and sign-in on Cloudflare (a Worker, D1), its certificate, its users' sessions, their nicks |

Every value in angle brackets (`<audience>`, `<gateway uuid>`, ...) is yours to fill in. Nothing here holds a
secret: each one is read from a file only its service may read.

## Rebuild it yourself, in order

1. **PostgreSQL 18 with the extension and ytserv** - the YT Cluster package (`apt install yt-cluster`), one node
   or more; the secret store, its genesis and TLS between members (the catalog's C rows `skv`, `skv_secrets`,
   `peer_tls`; `ytctl --skv-genesis`), etcd served (`serve_etcd`). ytserv's `tenants` build is DBinvent's: with
   the package's ytserv each database is still its own, but the per-tenant pieces marked *tenants* below are not
   there (the gateway's cell keys, a developer's certificates, its bans, its sandboxed functions, a cell let in at its sign-in).
2. **The `yt_global` database** (`yt-global.sql`): made by `ytctl --users-db yt_global --create`, rppd served in it
   (C rows `serve_rppd`, `rppd_db yt_global`), then the file run in it as `postgres`. Its join check, an rppd function in
   the sandbox (Monty), is for tokens of an identity service of your own (`rppd_jwt_issuers "<issuer> <audience> <JWKS
   file>"`); a device with a developer's session is decided by ytserv (*tenants*).
3. **pg_hba** (`pg_hba.conf`), then a reload.
4. **The gateway** (`ytserv-gw.service`), with the certificate of a CA you make for your developers - `openssl` does:
   a P-256 key and a self-signed certificate, the key kept where you sign, never on the node: `ytserv-gw --fingerprint` prints its CA's fingerprint; approve it once
   with `ytctl --skv-approve <gateway uuid> --fingerprint <fp>` and list its uuid in the C row `link_gateways`.
5. **The SQL proxy** (`ytproxy.toml`), listening on loopback only.
6. **The Tunnel** (`cloudflared.yml`): the developers' SQL reaches the node through it; the gateway's port is the
   one the node publishes.
7. **A tenant** (`tenant.sql`, as `postgres`): its database through ytserv (`yt_info('U+create:<db>')`, made on
   every node), its role, its limits; then its developer's certificate: signed by that CA for the developer's key, one
   URI in it, `urn:yt:db:<db>`, its serial number in the database's Database-scope row `tenant_dev` (`tenant.sql`).
   A later certificate with a higher number is taken too; raise the row to end the ones before it, `blocked` ends all.
8. **The backup** (`tenant-backup.sh`), daily, with a key file kept outside every database.
9. **The tests**: `tests/ytglobal` (its README) against your node.

[architecture.md](architecture.md) says what each part does and why.
