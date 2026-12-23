# YT global - architecture

The idea: one connection of many tenants, carried into each end user's connection. Every connection - the
link, etcd, SQL, the offices - carries who it is for (the tenant, a database `a_<12>`, and the end user), set
where it enters, never taken from the client.

The decisions below are of 2026-12-20 and 2026-12-21; what is not built yet says so.

## Who is who

| Who | What it is | What isolates it |
|---|---|---|
| DBinvent | runs the nodes and the back office; its operators lift a developer's ban | - |
| A developer (a tenant) | an account: an organization at DBinvent's sign-in | its own database `a_<12>` on one node, owned by a role of its own; its etcd prefixes |
| The developer's users | sign in at the developer's own sign-in (on its own Cloudflare account), not DBinvent's | their rows on their cells; per table, their own rows only (below) |
| A cell | a user's device: SQLite with the `yt` extension (or MySQL with yt-lite-mysql), a lite node | its key and certificate, approved for one database and one user |

## The parts

```
 developer --browser--> back office (DBinvent's): sign-up, tenants, limits, bans, wipe
     |                       |  its role on a node: postgres's provisioning functions alone
     |                       v
     +--browser--> Tunnel --> web console --> SQL proxy --(the tenant's role, rls)--+
     |             (Cloudflare)  (DBinvent's)   (ytproxy, loopback)                   |
     +-- paid tier: backend --> Hyperdrive / Access --> Tunnel --> SQL proxy -------+
                                                                                     v
 user --> the developer's own sign-in --token--> cell                  PostgreSQL 18 + extension
                                                  |                    a database per tenant
                                                  | the link: gRPC,           ^
                                                  | mutual TLS + DPoP         |
                                                  v                           |
                                   gateway (ytserv-gw, 7443) --loopback--> ytserv (7421) + etcd + rppd
```

One node per host: PostgreSQL 18 with the extension, ytserv (its `tenants` build) with its etcd and rppd, the SQL
proxy, the gateway, DBinvent's web console and cloudflared; its own single-node cluster and CA. A second node
only when the first is full; a tenant never moves between nodes (a re-linked cell keeps its cursor, so there is
no path to move its database). The gateway is the only port the node publishes; ytserv and the SQL proxy stay on
loopback; the Tunnel is outbound only.

## Isolation, layer by layer

| Layer | The boundary |
|---|---|
| PostgreSQL | a database per tenant, owned by its role (no login); PUBLIC may not connect; `pg_hba` lets a role into its own database only (`sameuser`); `yt_info` is no PUBLIC's (its orders make and drop databases) |
| SQL | through the SQL proxy alone: row security by PostgreSQL (rls), a person entered with the extension's session lock; a frozen tenant's writes refused. The free tier's SQL is the web console's alone: its node gives the proxy no public name |
| The link | the gateway: a cell's certificate chains to the cluster's CA; its token from the tenant's own sign-in (else DBinvent's, its organization owning the database); a DPoP proof per call by the cell's key, the token bound to that key (`cnf.jkt`); clients per tenant capped. ytserv takes a cell's name from the gateway's certificate alone |
| A cell's rows | per table, its A row names the row's owner: `owner_column` (the row's user is the token's `sub`) or `owner_group` (a labac group); neither: shared. A cell's write of another user's row is refused at sync |
| etcd | a tenant's prefixes only (its range `/a/<t>/`, its queues `/q/<db>/`, its cells' joins); keys, bytes and watchers capped per tenant |
| Python | the developer's functions run in rppd's sandbox (Monty) only: any other runtime is held back for a tenant (RPPD-E209); their SQL runs as the database's owner role, their etcd within the tenant's prefixes; no host file, network or environment; time, memory, rate and calls a day capped |
| Secrets | no plain secret in a database: env keys and notice routes' keys sealed by ytserv under the node's key, bound to the database and the name; the owner role sees a key's name and time alone |

## The flows, as the end-to-end test runs them

1. **Sign-up.** The developer signs up at DBinvent's sign-in (Better Auth); its organization is made. The free tier
   checks the account: a personal (non-company) email, its own non-company domain, a Cloudflare account that looks
   free - the tier's whole lifetime; anything else, a month. Its Cloudflare token is read once and kept nowhere.
2. **The tenant.** The back office places it on a node and provisions it there through postgres's functions
   (`tenant.sql` shows the same steps): the database on every node, its role, its limits, its organization.
3. **The developer's own sign-in.** Named for its tenant, on its own domain: its issuer and keys go into the
   tenant's own row; the gateway checks that tenant's users against it alone.
4. **A user and a cell.** The user registers there and gets an access token; its cell joins through the gateway
   with it; the join check in `yt_global` (`yt-global.sql`) approves a registered user under its cells' cap.
5. **The schema, on both sides.** The developer's sge schema files: into its database by sge through the SQL
   proxy, as its database administrator; into the cell by `yt_migrate` (directories the application allows only).
6. **Rows both ways.** Insert, update, delete from a cell reach the database; the developer's reach the cell.
7. **Bans.** Every attempt to break out is audited. A hostile one (SQL injection, another database - in a row, in
   the cell's own configuration or in an etcd call - a config table, the cluster's own keys) bans at once; other
   refusals (another user's keys, a path that is none of the gateway's) are counted - five in ten minutes put the
   caller under watch, five more while watched ban it. A banned user's cells and direct calls are refused, etcd
   and link alike; its ban is kept in the developer's database (never synced to a cell) and lifted by the
   developer, who is told of it over the routes it set, if any. A developer's ban is for a statement in the web
   UI or calls at the back office that are not its own: kept in the node's `yt_global` and the back office, told
   to DBinvent, both refuse the developer until DBinvent alone lifts it.
8. **Notices, by audience.** A user's ban and its lift: a row in the tenant's `yt_sec.notice`, sent by ytserv
   over the developer's own routes - Telegram (its bot, its chat) and email through Cloudflare Email Sending
   with the developer's own account and token, sealed. A developer's ban: the back office notices DBinvent.
9. **Python.** The developer writes its functions and env keys from the web console; a function fires on its
   table's commits or its own queue (`/q/<name>`), reads its own database's keys alone.
10. **The wipe.** By the developer (its organization named again to confirm) or by DBinvent's operators: the
    database on every node, its role, its etcd keys, its cells' rows and pending joins in the catalog, its sign-in
    rows at the web console, its users' and cells' rows in `yt_global`, the back office's records. Kept: the
    developers' audit history. The identity account is the developer's to delete at the sign-in; its
    organization goes when no member is left. A wipe cut short is run again: what is gone counts as done.

## Decisions of 2026-12-20 and 2026-12-21

- A node per host is a complete set: its own cluster, CA, SQL proxy, gateway and `yt_global`.
- The gateway (ytserv-gw) is public, MIT, in yt-core (feature `gateway`): it ends the cells' mutual TLS, checks
  DPoP (RFC 9449) per call, and passes calls through undecoded.
- Developers bring their own sign-in for their users (their own Cloudflare account): an issuer per tenant.
- sge on both sides: the tenant's database and the cell's SQLite.
- The free tier's SQL is the web console's alone; the SQL proxy (through Hyperdrive) is the paid tier's.
- Bans as above; the developers' audit and bans in the back office, the users' in the developer's own database.
- The test account is DBinvent's: a fixed email and DBinvent's organization; refused to everyone else.
- A wipe takes everything but the audit history.
- A developer's functions: the sandbox only, sealed keys per database, SQL as the database's owner.
- Free tier eligibility: a non-company email and domain, a Cloudflare account that looks free; else one month.
- Terms of the free tier: [README.md](README.md#the-terms-of-yt-global).

## Not built yet

- The user and tenant key hierarchy: a user's master and session keys for its encrypted columns and its own secret
  entries in etcd, kept by the tenant's master key (designed, a feature of etcd's client and yt-core).
- The gateway: one upstream etcd watch per tenant fanned out by ranges, and fetching the sign-in's published keys
  (a file, refreshed by the host, today).
- The free tier's figures (writes a day, etcd and rppd ceilings) are not settled.
