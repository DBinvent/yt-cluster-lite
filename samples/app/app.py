#!/usr/bin/env python3
# SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
"""The smallest app on YT global: its notes in a SQLite file on the user's device, the same rows in your database.

  export YT_EXT=./yt.so                              # yt-sqlite, from this repository's releases
  export SIGN_IN=https://id.your-app.com/session     # your own sign-in (samples/sign-in)
  export ACCESS_TOKEN=...                            # the signed-in user's, for that address
  python3 app.py notes.db add "a first note"
  python3 app.py notes.db list
  python3 app.py notes.db run                        # stays linked, says what changes

The tables are those of schema/S1__schema.yaml. A notes.db with rows of before is taken with them (yt_attach).
"""
import json
import os
import sqlite3
import sys
import time
import urllib.request
import uuid

HERE = os.path.dirname(os.path.abspath(__file__))
SCHEMA = os.environ.get("YT_SCHEMA", os.path.join(HERE, "schema"))
TABLES = ["notes"]


def ask_session(jkt: str) -> dict:
    """a session for this device, from your sign-in: {session, user, db, door, root, expires_in}"""
    r = urllib.request.Request(os.environ["SIGN_IN"], json.dumps({"jkt": jkt}).encode(),
        {"content-type": "application/json", "authorization": "Bearer " + os.environ.get("ACCESS_TOKEN", "")})
    return json.load(urllib.request.urlopen(r, timeout=20))


def open_db(path: str) -> sqlite3.Connection:
    c = sqlite3.connect(path, isolation_level=None, timeout=10)
    c.enable_load_extension(True)
    c.load_extension(os.environ.get("YT_EXT", "./yt.so"))
    return c


def put(c: sqlite3.Connection, name: str, value: str) -> None:
    c.execute("INSERT INTO yt_config (name, module, value) VALUES (?, 'L', ?) "
              "ON CONFLICT (name, module) DO UPDATE SET value = excluded.value", (name, value))


def link(c: sqlite3.Connection) -> dict:
    """the tables made and set up, the rows of before sent, the file joined to your database"""
    jkt = c.execute("SELECT yt_cell_key()").fetchone()[0]
    s = ask_session(jkt)
    # a file of before this app was on YT global: its rows are this user's
    for t in TABLES:
        if c.execute("SELECT 1 FROM pragma_table_info(?) WHERE name = 'user_id'", (t,)).fetchone():
            c.execute(f'UPDATE "{t}" SET user_id = ? WHERE user_id IS NULL', (s["user"],))
    said = c.execute("SELECT yt_migrate(?)", (SCHEMA,)).fetchone()[0]
    if said:
        print(said)
    for t in TABLES:
        n = c.execute("SELECT yt_attach(?)", (t,)).fetchone()[0]
        if n:
            print(f"{t}: {n} row(s) of before go up")
    put(c, "cluster_db", s["db"])
    c.execute("SELECT yt_link(?, ?, ?)", ("http://" + s["door"], s["root"], s["session"]))
    return s


def info(c: sqlite3.Connection) -> dict:
    return json.loads(c.execute("SELECT yt_info()").fetchone()[0])


def settle(c: sqlite3.Connection, secs: float) -> dict:
    """the link in, and everything written here above"""
    end = time.time() + secs
    while True:
        i = info(c)
        if i.get("granted") and i.get("caught_up") and not i.get("waiting"):
            return i
        if time.time() > end:
            raise SystemExit(f"not linked yet: {i.get('problem') or i.get('apply_error') or i.get('said')}")
        time.sleep(0.5)


def main() -> None:
    path, op, *a = sys.argv[1:]
    c = open_db(path)
    s = link(c)
    if op == "add":
        c.execute("INSERT INTO notes (id, user_id, body, created_at) VALUES (?, ?, ?, ?)",
                  (str(uuid.uuid4()), s["user"], a[0], time.strftime("%Y-%m-%d %H:%M:%S+00", time.gmtime())))
    settle(c, 120)
    if op in ("add", "list"):
        for id_, body, at in c.execute("SELECT id, body, created_at FROM notes ORDER BY created_at, id"):
            print(id_, at, body)
    if op == "run":
        renew, before = time.time() + s["expires_in"] * 2 / 3, None
        while True:
            now = c.execute("SELECT count(*), max(created_at) FROM notes").fetchone()
            if now != before:
                before = now
                print(f"{now[0]} note(s)", flush=True)
            if time.time() > renew:  # the next session, well before this one ends
                s = ask_session(c.execute("SELECT yt_cell_key()").fetchone()[0])
                c.execute("SELECT yt_access_token(?)", (s["session"],))
                renew = time.time() + s["expires_in"] * 2 / 3
            time.sleep(1)


if __name__ == "__main__":
    if len(sys.argv) < 3 or sys.argv[2] not in ("add", "list", "run") or (sys.argv[2] == "add" and len(sys.argv) != 4):
        raise SystemExit(__doc__)
    main()
