#!/usr/bin/env python3
# SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
"""[e2e] One direct call of the application that embeds a cell, past its SQLite: through the door with the cell's
own identity and a DPoP proof (samples/gateway/etcd_dpop.py), to etcd or to the cell's link.

  direct.py <op> [<arg>...]     # environment as etcd_dpop.py's

  put <key> <value>             a key written
  get <key>                     a key read: its value
  range <from> <to>             a range read: its keys (\\0 as either: from the first key, to the last)
  prefix <p>                    every key that starts so
  watch <p> <secs>              a watch of every key that starts so, held open: when it ended, or that it did not in <secs>
  call </package.Service/Method> an empty message to that path
  deliver <db> <schema.table> <id> <name> <qty>   a row (id bigint, name varchar, qty int) sent up, after the
                                cell's own cursor - its link stopped (yt_unlink), or its next row is taken for this one
  fetch                         the rows that come down to the cell, from the oldest: <db>.<schema>.<table> <column>=<value>...

Prints one line `ok ...`, or `refused <gRPC code> <message>`; exit 0 either way.
"""
import importlib.util
import os
import queue
import sys
import time

import grpc
from cryptography.hazmat.primitives import serialization

HERE = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location("etcd_dpop", os.path.join(HERE, "..", "..", "samples", "gateway", "etcd_dpop.py"))
app = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(app)
field, fields = app.field, app.fields


def num(tag: int, n: int) -> bytes:
    return app.varint(tag << 3) + app.varint(n) if n else b""


def key(s: str) -> bytes:
    return b"\0" if s == "\\0" else s.encode()


def item(pos, db: str, table: str, row) -> bytes:
    """link.RelayItem at `pos`: one inserted row of a table (id bigint, name varchar, qty int)"""
    schema, name = table.split(".", 1)
    cols = [(1, "id", 20), (2, "name", 1043), (3, "qty", 23)]
    ref = field(2, db.encode()) + field(3, schema.encode()) + field(4, name.encode()) + b"".join(
        field(5, num(1, n) + field(3, c.encode()) + num(4, int(n == 1)) + num(5, t)) for n, c, t in cols)
    values = [num(1, int(row[0])), field(5, row[1].encode()), num(1, int(row[2]))]
    data = field(2, ref) + b"".join(field(5, num(1, n) + field(2, v)) for n, v in enumerate(values, 1)) + num(6, 1)
    return field(3, num(1, pos[0]) + num(2, pos[1]) + field(3, data))


def text(var: bytes) -> str:
    """a base.VarType as text"""
    for tag, v in fields(var):
        return v.decode(errors="replace") if isinstance(v, bytes) else str(v)
    return "null"


def rows(batch: bytes):
    """the rows of a link.RelayBatch, a line each"""
    for tag, it in fields(batch):
        for t, data in fields(it) if tag == 3 else ():
            if t != 3:
                continue
            f = list(fields(data))
            ref = list(fields(next(v for k, v in f if k == 2)))
            names = {}
            for k, c in ref:
                if k == 5:
                    c = dict(fields(c))
                    names[c.get(1, 0)] = c.get(3, b"").decode()
            vals = [dict(fields(v)) for k, v in f if k == 5]
            at = {k: v.decode() for k, v in ref if k in (2, 3, 4)}
            yield f"{at.get(2, '')}.{at.get(3, '')}.{at.get(4, '')} " + " ".join(
                f"{names.get(v.get(1, 0), '?')}={text(v.get(2, b''))}" for v in sorted(vals, key=lambda v: v.get(1, 0)))


def main(op: str, a: list) -> str:
    e = os.environ
    d, token = e["KEY_DIR"], e["ACCESS_TOKEN"].strip()
    read = lambda n: open(os.path.join(d, n), "rb").read()
    pem = read("cell.key")
    own = serialization.load_pem_private_key(pem, None)
    ch = grpc.secure_channel(e["GATEWAY"], grpc.ssl_channel_credentials(read("roots.pem"), pem, read("cell.crt")),
                             options=[("grpc.ssl_target_name_override", f"{e['GATEWAY_UUID']}.yt-cluster")])

    def call(path: str, body: bytes = b"") -> bytes:
        md = (("authorization", f"DPoP {token}"), ("dpop", app.proof(own, path, token)))
        return ch.unary_unary(path, request_serializer=lambda b: b, response_deserializer=lambda b: b)(body, metadata=md, timeout=20)

    kv = lambda r: [dict(fields(v)) for t, v in fields(r) if t == 2]
    if op == "put":
        call("/etcdserverpb.KV/Put", field(1, key(a[0])) + field(2, a[1].encode()))
        return "put"
    if op == "get":
        vals = (k.get(5, b"").decode(errors="replace") for k in kv(call("/etcdserverpb.KV/Range", field(1, key(a[0])))))
        return " ".join(" ".join(v.replace("\0", " ").splitlines()) for v in vals)  # a sealed value too: one line
    if op in ("range", "prefix"):
        end = key(a[1]) if op == "range" else app.prefix_end(key(a[0]))
        return " ".join(k.get(1, b"").decode(errors="replace") for k in kv(call("/etcdserverpb.KV/Range", field(1, key(a[0])) + field(2, end))))
    if op == "watch":
        path, asks, began, opened = "/etcdserverpb.Watch/Watch", queue.Queue(), time.time(), False
        asks.put(field(1, field(1, key(a[0])) + field(2, app.prefix_end(key(a[0])))))
        md = (("authorization", f"DPoP {token}"), ("dpop", app.proof(own, path, token)))
        st = ch.stream_stream(path, request_serializer=lambda b: b, response_deserializer=lambda b: b)(
            iter(asks.get, None), metadata=md, timeout=int(a[1]))
        try:
            for _ in st:
                opened = True
            how = "OK"
        except grpc.RpcError as x:
            how = x.code().name
        asks.put(None)
        if not opened:
            return f"never opened {how}"
        return "open to its end" if how == "DEADLINE_EXCEEDED" else f"ended {how} after {int(time.time() - began)} s"
    if op == "call":
        return f"{len(call(a[0]))} bytes"
    if op == "fetch":
        return "; ".join(rows(call("/link.Link/fetch")))
    if op == "deliver":
        ack = lambda r: dict(fields(r))
        at = dict(fields(ack(call("/link.Link/deliver")).get(2, b"")))
        pos = (at.get(1, 0) or 1, at.get(2, 0) + 1)
        r = ack(call("/link.Link/deliver", item(pos, a[0], a[1], a[2:]) + field(4, num(1, pos[0]) + num(2, pos[1]))))
        return f"at {pos[0]}.{pos[1]} {r.get(3, b'').decode(errors='replace')}".rstrip()
    sys.exit(__doc__)


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    try:
        print(f"ok {main(sys.argv[1], sys.argv[2:])}".rstrip())
    except grpc.RpcError as x:
        print(f"refused {x.code().name} {x.details()}")
