# tests/ytglobal - YT global end to end

The suites that run YT global's node for tenants (`yt-mt`) the way its developers and their users meet it, and
try to break it. How it is put together, its configuration samples and its terms:
[samples/ytglobal](../../samples/ytglobal/README.md).

| Suite | What it proves | Needs |
|---|---|---|
| `10_mt.sh` (M lines) | a node sets itself up; a tenant provisioned; SQLite cells linked through the gateway with a session of its developer's, and the app's etcd client with a DPoP proof per call | the node's image |
| `20_mysql_tls.sh` (T lines) | yt-lite-mysql deploys a schema to MySQL 8 over TLS, each ssl-mode | MySQL 8.4's image, yt-lite-mysql |
| `30_sizing.sh` (Z lines) | how many tenants one node takes on the docker host: connections, memory, disk per step | the node's image |
| `40_attack.sh` (A lines, `attack.sh`) | cross access, by attack: another user's row from a cell, a stolen token, a replayed proof, a guessed secret, SQL injection, another database, a config table | the node's image |
| `45_secret.sh` (K lines, `secret.sh`) | a user's own secrets beside MySQL and PostgreSQL: `yt-lite-mysql --secret` and `yt-lite --secret`, the same ones as the user's SQLite cell reads by SQL | the node's image, MySQL 8.4's image, yt-lite and yt-lite-mysql |
| `47_functions.sh` (F lines, `functions.sh`) | the developer's functions and secrets (SKV), and its queues: a user's row on a device calls a function, which reads a secret and answers; the secret replaced and deleted; one function calling another by a queue; a value's most size; a queue and a form deleted; a table, a form, a key and a queue working together; a row on one device of a user reaching the other | the node's image, the back office (as `50_e2e.sh`) |
| `50_e2e.sh` (E, W, B, D, F, N, O, P and S lines) | the free tier from sign-up to wipe: sign-up and eligibility, the project's website read by Claude (a stand-in) or let through by an operator, one account's alone, the tenant made once it passed, the developer's certificate, its own sign-in, a user and its cell, sge on both sides, rows both ways, the app's direct calls (`direct.py`), a cell's configuration changed to pull, the etcd's separation, a developer's break-ins, bans and lifts with their notices, env keys and functions in the sandbox, the wipe; the ways round the free tier's rules, each closed (B1-B11: another's rows, the disk, one user's share, a banned person again, ...); the developer's screens for devices and banned users (D); the operators' page: bans, license reviews, tiers (O) | the node's image, the back office |

Each suite's header lists every line it asserts, with its settings.

`50_e2e.sh` is a suite of the nightly (`ytglobal` in [nightly.sh](../nightly/nightly.sh)), against the build it is
about to publish: the node's image is built, these lines run on it, and it takes over the data of the build that serves on
that host, when one does; a line that fails holds the release. By hand it also runs on GitHub: the workflow
[ytglobal](../../.github/workflows/ytglobal.yml). Both go through `e2e_image.sh`. The node and the back office come
out of one private image of DBinvent's there; in a fork, which has no login for it, the job
is skipped.

## What they need

- **A docker host** (`YX_HOST` in `tests/.env`: `local` or `user@host` reached by ssh) holding the node's image,
  `YTG_IMAGE` (`dbinvent/yt-mt:local`). The image is built by DBinvent from the YT Cluster package and its
  `tenants` build of ytserv; it is not on Docker Hub. To run against a node of your own instead, build one from
  [samples/ytglobal](../../samples/ytglobal/README.md) and point the suites' container steps at it.
- **This repository built:** yt-sqlite's extension (`cargo build --release` in `yt-sqlite`: `YT_SQLITE_EXT`), and
  for `20_mysql_tls.sh` yt-lite-mysql (`cargo build --release -p yt-core --features mysql --bin yt-lite-mysql`).
- **Node 22** and `openssl`: the developer and its sign-in, `developer.mjs` - its key, its certificate, its users'
  sessions by the code a developer takes ([samples/sign-in](../../samples/sign-in/README.md)); a cell asks it for its
  user's sessions as an application does.
- **Python 3** with `cryptography` and `venv` (the cells, `cell.py`; `attack.py`; `jwt.py`, a token that is no session; the
  direct calls' `grpcio` goes into a venv of the run).
- **For `50_e2e.sh`** also the back office (DBinvent's, not published: `YT_BO_BIN`), and `YTG_E2E_ADDR`: this host's address as the docker host's containers reach it. Everything
  outward is a stand-in of the run's own: the developer's sign-in, Cloudflare's API, Claude's, Telegram and a DNS resolver
  (`cf_stub.py`) - nothing leaves the test.

## Settings (tests/.env)

| Setting | Default | |
|---|---|---|
| `YX_HOST` | `local` | the docker host |
| `YTG_IMAGE` | `dbinvent/yt-mt:local` | the node's image |
| `YTG_DOOR_HOST` | `YX_HOST`'s address | the docker host's address as this host reaches it |
| `YTG_DOOR_PORT`, `YTG_E2E_PORT` | `17449`, `17451` | the gateway's published port (10/40, 50) |
| `YTG_E2E_ADDR` | - | (50) this host's address from the containers: the stub listens on `YTG_STUB_PORT` (17461); the developer's sign-in on this host's loopback, `YTG_DEV_PORT` (17462) |
| `YTG_SKIP` | - | (50) `functions.sh`: the F lines left to a run of `47_functions.sh` beside it, with a name (`YTG_E2E_NAME`) and ports of its own |
| `YTG_SIGN_PORT` | `17463` | (10/40) the developer's sign-in, on this host's loopback |
| `YT_BO_BIN` | - | (50) the back office server's release binary |
| `YTG_SIZING_STEPS`, `YTG_SIZING_MEM`, `YTG_SIZING_CPUS`, `YTG_SIZING_WRITES` | `10 20 40`, `4g`, `2`, `60` | (30) the steps and the container's limits |
| `YTG_MYSQL_IMAGE`, `YTG_MYSQL_PORT` | `mysql:8.4`, `13306` | (20) |
| `YTG_KEEP` | `0` | `1` keeps the container after a passed run; a failed one is always kept, for its logs |

## Run

From `tests/`, one suite at a time, under the suites' lock (one run on the docker host at a time):

```
nightly/locked.sh ytglobal/10_mt.sh
nightly/locked.sh ytglobal/40_attack.sh
nightly/locked.sh ytglobal/45_secret.sh
YT_BO_BIN=<binary> YTG_E2E_ADDR=<this host's address> nightly/locked.sh ytglobal/47_functions.sh
YT_BO_BIN=<binary> YTG_E2E_ADDR=<this host's address> timeout 3600 nightly/locked.sh ytglobal/50_e2e.sh
```

Each line prints `OK` or `FAIL` with what it saw; the run ends with the counts and exits non-zero on a failure.
With an image that holds the closed parts, `50_e2e.sh` needs no settings: `ytglobal/e2e_image.sh <image>` takes them
out of it and runs the suite on this machine's own docker (`YTG_LOGS=<directory>` for a failed run's logs).

A failed run keeps its container: `docker logs <name>` holds the node's log and its services' (ytserv, the SQL
proxy, the gateway).
