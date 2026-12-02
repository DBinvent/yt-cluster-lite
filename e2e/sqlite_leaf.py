#!/usr/bin/env python3
# SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
"""e2e/run.sh's SQLite lite node: the yt-sqlite extension loaded into a SQLite file, linked to
the cluster. The link lives in the process that loaded the extension, so this one holds it, and
run.sh talks to it by files in <dir>:

    linked   written here: "<uuid> <fingerprint>", for the operator's approval
    tls      written here once the link is TLS
    down     written here once the cluster's row t_lite 21 'to-sqlite' is in the file; the row
             22 'from-sqlite' is committed here then, to go up
    status   yt_info(), rewritten each half second
    stop     made by run.sh: unlinked, and the end

    sqlite_leaf.py <extension> <dir> <upper hosts> <upper root>
"""
import json
import os
import sqlite3
import sys
import time

ext, d, upper, root = sys.argv[1:5]
# the cluster's database is `postgres`: the file's name without its extension is cluster_db
c = sqlite3.connect(os.path.join(d, "postgres.db"), isolation_level=None)
c.execute("PRAGMA busy_timeout = 10000")
c.enable_load_extension(True)
c.load_extension(ext)
c.enable_load_extension(False)
c.execute("CREATE TABLE IF NOT EXISTS t_lite (id bigint PRIMARY KEY, v text)")
c.execute("SELECT yt_setup('t_lite')").fetchall()
fp = c.execute("SELECT yt_link(?, ?)", (upper, root)).fetchone()[0]


def info():
    try:
        return json.loads(c.execute("SELECT yt_info()").fetchone()[0])
    except Exception as e:
        return {"error": str(e)}


def put(name, text):
    with open(os.path.join(d, name + ".tmp"), "w") as f:
        f.write(text)
    os.replace(os.path.join(d, name + ".tmp"), os.path.join(d, name))


i = info()
uuid = i.get("uuid") or (c.execute("SELECT value FROM yt_config WHERE module = 'L' AND name = 'uuid'").fetchone() or [""])[0]
put("linked", f"{uuid} {fp}\n")
print(f"linked: uuid {uuid}, fingerprint {fp}", flush=True)
sent = False
while not os.path.exists(os.path.join(d, "stop")):
    i = info()
    put("status", json.dumps(i) + "\n")
    if i.get("tls") and not os.path.exists(os.path.join(d, "tls")):
        put("tls", "1\n")
    if not sent and c.execute("SELECT 1 FROM t_lite WHERE id = 21 AND v = 'to-sqlite'").fetchone():
        put("down", "1\n")
        c.execute("BEGIN IMMEDIATE")
        c.execute("INSERT INTO t_lite VALUES (22, 'from-sqlite')")
        c.execute("COMMIT")
        sent = True
    time.sleep(0.5)
c.execute("SELECT yt_unlink()").fetchall()
print("stopped", flush=True)
