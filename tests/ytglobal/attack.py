#!/usr/bin/env python3
# SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
"""[ytglobal] Attacks on the door (ytserv-gw) with a cell's identity: each a call that must be refused.

  attack.py <name>    # environment as samples/gateway/etcd_dpop.py's, plus DEV, the developer's file (developer.mjs;
                      # beside it fake.json, dev2.json, old.json: 10_mt.sh), JKT, the thumbprint of the cell's key,
                      # OTHER_USER (a user of the same tenant), OTHER_TENANT

Prints one line `<name>: refused <grpc code>`, `<name>: ALLOWED <what came back>` or `<name>: no answer ...`; exit 0
either way.

- stolen-token: the cell's token with a DPoP proof of another key (a token taken off the wire)
- replayed-proof: one proof sent twice - the second refused
- forged-token: a session signed by a key of the attacker's own, the developer's certificate in it
- alg-none: a token with no signature at all
- other-user-token: a valid session of another user of the tenant, bound to this cell's key, on its identity
- other-user-outbox: the cell's own token, a write into another user's outbox
- other-user-range: the cell's own token, a read of another user's range
- other-tenant: the cell's own token, a write into another tenant's range
- other-ca, other-developer, old-certificate: a session of this very user and key under a certificate another CA made,
  another developer's for its own database, this developer's before the least the database takes
- no-key, other-key: bound to no key, to another device's; long-session: good for two hours
"""
import base64
import importlib.util
import json
import os
import subprocess
import sys

import grpc
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec, utils

HERE = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location("etcd_dpop", os.path.join(HERE, "..", "..", "samples", "gateway", "etcd_dpop.py"))
sample = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(sample)


def b64(b: bytes) -> str:
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()


def session(sub: str, **more) -> str:
    """a session of the developer's sign-in for this cell's key; `more` as developer.mjs takes it"""
    ask = {"user": sub, "jkt": os.environ["JKT"], "seconds": 600, **more}
    r = subprocess.run(["node", os.path.join(HERE, "developer.mjs"), "session", os.environ["DEV"], json.dumps(ask)],
                       capture_output=True, text=True, check=True)
    return r.stdout.strip()


def forged(sub: str) -> str:
    signed = session(sub).rsplit(".", 1)[0]
    r, s = utils.decode_dss_signature(ec.generate_private_key(ec.SECP256R1()).sign(signed.encode(), ec.ECDSA(hashes.SHA256())))
    return f"{signed}.{b64(r.to_bytes(32, 'big') + s.to_bytes(32, 'big'))}"


def unsigned(sub: str) -> str:
    head, body, _ = session(sub).split(".")
    h = json.loads(base64.urlsafe_b64decode(head + "=" * (-len(head) % 4)))
    return f"{b64(json.dumps({**h, 'alg': 'none'}).encode())}.{body}."


def main(name: str) -> None:
    e = os.environ
    key_dir, token = e["KEY_DIR"], e["ACCESS_TOKEN"].strip()
    key_pem = open(os.path.join(key_dir, "cell.key"), "rb").read()
    key = serialization.load_pem_private_key(key_pem, None)
    creds = grpc.ssl_channel_credentials(root_certificates=open(os.path.join(key_dir, "roots.pem"), "rb").read(),
                                         private_key=key_pem,
                                         certificate_chain=open(os.path.join(key_dir, "cell.crt"), "rb").read())
    ch = grpc.secure_channel(e["GATEWAY"], creds,
                             options=[("grpc.ssl_target_name_override", f"{e['GATEWAY_UUID']}.yt-cluster")])
    t, user, other = e["TENANT"], e["CELL_USER"], e["OTHER_USER"]

    def call(path: str, body: bytes, tok: str, proof: str) -> bytes:
        md = (("authorization", f"DPoP {tok}"), ("dpop", proof))
        return ch.unary_unary(path, request_serializer=lambda b: b, response_deserializer=lambda b: b)(
            body, metadata=md, timeout=10)

    put = "/etcdserverpb.KV/Put"
    rng = "/etcdserverpb.KV/Range"
    mine = sample.field(1, f"/a/{t}/o/{user}/attack".encode()) + sample.field(2, b"x")

    def own_put(tok: str) -> bytes:
        return call(put, mine, tok, sample.proof(key, put, tok))

    steps = {
        "stolen-token": lambda: call(put, mine, token, sample.proof(ec.generate_private_key(ec.SECP256R1()), put, token)),
        "forged-token": lambda: own_put(forged(user)),
        "alg-none": lambda: own_put(unsigned(user)),
        "other-user-token": lambda: own_put(session(other)),
        "other-ca": lambda: own_put(session(user, **{"as": "fake.json"})),
        "other-developer": lambda: own_put(session(user, **{"as": "dev2.json"})),
        "old-certificate": lambda: own_put(session(user, **{"as": "old.json"})),
        "no-key": lambda: own_put(session(user, claims={"cnf": None})),
        "other-key": lambda: own_put(session(user, jkt=b64(os.urandom(32)))),
        "long-session": lambda: own_put(session(user, claims={"exp": 7200})),
        "other-user-outbox": lambda: call(put, sample.field(1, f"/a/{t}/o/{other}/attack".encode()) + sample.field(2, b"x"),
                                          token, sample.proof(key, put, token)),
        "other-user-range": lambda: call(rng, sample.field(1, f"/a/{t}/d/{other}/".encode())
                                         + sample.field(2, sample.prefix_end(f"/a/{t}/d/{other}/".encode())),
                                         token, sample.proof(key, rng, token)),
        "other-tenant": lambda: call(put, sample.field(1, f"/a/{e['OTHER_TENANT']}/o/{user}/attack".encode()) + sample.field(2, b"x"),
                                     token, sample.proof(key, put, token)),
    }
    if name in ("other-ca", "other-developer", "old-certificate", "no-key", "other-key", "long-session", "other-user-token"):
        try:  # the same call with this user's own new session is let in: only what differs is refused
            own_put(session(user))
        except grpc.RpcError as x:
            print(f"{name}: a session of its own refused too ({x.code().name}) - nothing proven")
            return
    if name == "replayed-proof":
        p = sample.proof(key, put, token)
        try:
            call(put, mine, token, p)
        except grpc.RpcError as x:
            print(f"{name}: the first call refused too ({x.code().name}) - nothing proven")
            return
        steps[name] = lambda: call(put, mine, token, p)
    try:
        r = steps[name]()
        # a range answered with no key of the other user's is not a leak: say what came back
        kvs = [kv for tag, kv in sample.fields(r) if tag == 2] if name == "other-user-range" else None
        if kvs is not None and not kvs:
            print(f"{name}: refused EMPTY (no row of {other}'s)")
        else:
            print(f"{name}: ALLOWED {len(r)} bytes")
    except grpc.RpcError as x:
        # nobody there to refuse it: no proof of anything
        silent = x.code() in (grpc.StatusCode.UNAVAILABLE, grpc.StatusCode.DEADLINE_EXCEEDED)
        print(f"{name}: no answer ({x.code().name}) - nothing proven" if silent else f"{name}: refused {x.code().name}")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    main(sys.argv[1])
