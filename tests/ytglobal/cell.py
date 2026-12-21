#!/usr/bin/env python3
# SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
"""[ytglobal] A cell: a SQLite file with yt-sqlite's extension, linked to a yt-mt's door for <secs>. Its link
lives in this process, so the suite drives it through files in <dir>:

  cell.py <dir> <libyt.so> <upper> <upper_root> <cluster_db> <token> <secs>

- <dir>/cell.db the file, table t (id bigint primary key, v text) synced both ways;
- <dir>/info.json yt_info() every second; <dir>/identity the key and certificate files, once granted;
- <dir>/in/<n>.sql run in turn (one statement a file), its rows in <n>.out, then renamed <n>.done;
- <dir>/link.out what yt_link answered, or its error.
"""
import json
import os
import sqlite3
import sys
import time
from pathlib import Path


def main(d: Path, ext: str, upper: str, root: str, db: str, token: str, secs: int) -> None:
    (d / "in").mkdir(parents=True, exist_ok=True)
    c = sqlite3.connect(str(d / "cell.db"), isolation_level=None, check_same_thread=False)
    c.enable_load_extension(True)
    c.load_extension(ext)  # libyt.so: its entry point by SQLite's rule, sqlite3_yt_init
    c.execute("create table if not exists t (id bigint primary key, v text)")
    c.execute("select yt_setup('t')")
    for k, v in (("key_dir", str(d / "key")), ("cluster_db", db)):
        c.execute("insert or replace into yt_config (name, module, value) values (?, 'L', ?)", (k, v))
    # a backlog written before the link (prelink.sql, statements apart on lines of ";;"): the first batch
    pre = d / "prelink.sql"
    if pre.exists():
        for stmt in pre.read_text().split("\n;;\n"):
            c.execute(stmt)
    try:
        (d / "link.out").write_text(str(c.execute("select yt_link(?, ?, ?)", (upper, root, token)).fetchone()[0]))
    except sqlite3.Error as e:
        (d / "link.out").write_text(f"error: {e}")
    end = time.time() + secs
    while time.time() < end:
        info = json.loads(c.execute("select yt_info()").fetchone()[0])
        (d / "info.json").write_text(json.dumps(info))
        if info.get("granted") and not (d / "identity").exists():
            try:
                (d / "identity").write_text(c.execute("select yt_cell_identity()").fetchone()[0])
            except sqlite3.Error as e:
                (d / "identity.err").write_text(str(e))
        for f in sorted((d / "in").glob("*.sql")):
            try:
                # statements apart on lines of ";;" - each its own transaction (autocommit); the last one's rows
                for stmt in f.read_text().split("\n;;\n"):
                    rows = c.execute(stmt).fetchall()
                out = "\n".join("|".join("" if x is None else str(x) for x in r) for r in rows)
            except sqlite3.Error as e:
                out = f"error: {e}"
            f.with_suffix(".out").write_text(out)
            os.replace(f, f.with_suffix(".done"))
        time.sleep(1)


if __name__ == "__main__":
    if len(sys.argv) != 8:
        sys.exit(__doc__)
    a = sys.argv[1:]
    main(Path(a[0]), a[1], a[2], a[3], a[4], a[5], int(a[6]))
