# mpp - statements over the nodes that hold the tables

YT Cluster answers a statement over tables no single node holds whole by MPP
(the feature `mpp` of ytserv): the asking node plans it with DataFusion, cuts the
plan into parts, and each node that holds a table reads its part - in a snapshot
of its own, as the caller - and streams it back; the asking node puts the parts
together. A whole (replicated) table is read in ranges over the nodes up; a
pinned shard on every holder, each counting only its own rows; a ring-hash shard
is refused (its owners follow the live ring: no stable split).

This suite runs three YT Cluster nodes in docker (the llm suite's node image,
`../llm/node`, tagged `ytmpp-node`) and checks every answer row for row against
the same statement over the whole tables on yt1 (schema `ref`, local, never
synced: `data/ref.sql`).

## Two rounds

| round | model service | what |
|---|---|---|
| 1 (`MPP_MODEL=0`) | none configured | statements as written, `yt_llm_query('sql: <statement>')`: pinned shards, whole tables, joins across holders, top-N, CTEs; numeric, dates, timestamps, booleans, doubles, NULL vs `''` vs the text `\N`, quotes and newlines; `yt_llm()` typed by the caller. Refused: a ring-hash shard, DML, a table or a column not there. A role: the nodes read as the caller. A statement cancelled: no part held on any node, the asking node stops working on it, the snapshots it kept ended, the node answers again. A holder down: its shard refused (never a partial number), a whole table read on the nodes left; back up: answered again |
| 2 (`MPP_MODEL=1`) | the llm suite's (`../llm/.env`) | questions: a shard's answered by the nodes - whatever statement the model wrote, its rows are that statement's over `ref`; a question on whole tables by the asking node's PostgreSQL; a statement as written still asks no model |

Round 2 runs only when the model service answers (`probe.sh`); otherwise it is
skipped and round 1 stands alone. After a failed round 2 the service is asked again:
not answering by then, that round says nothing about the cluster - `run.sh` exits 77
(skipped, as the llm suite) when round 1 passed. A round 2 not run at all leaves round 1's
result, and the nightly's report says the round was not run (the `SKIP` line).

## Run

```bash
YT_CLUSTER_DEB=<yt-cluster deb with mpp> ./run.sh    # both rounds, the cluster removed after
# or step by step
./build.sh
MPP_MODEL=0 ./up.sh && ./test.sh
./probe.sh && MPP_MODEL=1 ./up.sh && ./test.sh
./down.sh
```

Settings: `.env` (see `env.example`); the model service's from `../llm/.env`.
Each `test.sh` writes `results/run-<time>.log`. The nightly runs it as the suite
`mpp` (`nightly/nightly.sh` `s_mpp`), on the llm suite's host.

## Data

`data/pg.sql`, loaded on every node before ytserv starts:

| table | kind | for |
|---|---|---|
| `shop.customers` (300) | whole | text edge cases, dates, booleans |
| `shop.orders` (3000) | whole | `numeric(10,2)`, dates |
| `shop.big` (1,000,000 wide rows) | whole | the cancel: a join that never ends by itself |
| `shop.clicks` (6000, a third a node) | pinned shard | `timestamptz`, integers |
| `shop.events` (9000, a third a node) | pinned shard | `numeric(12,2)`, `timestamp`, `boolean`, `double precision` |
| `shop.refunds` (300, a third a node) | ring-hash shard | refused |

The role `mpp_reader` reads `customers` and `clicks` only.
