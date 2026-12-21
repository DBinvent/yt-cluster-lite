#!/usr/bin/env python3
# SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
"""[ytglobal] Attacks on the door (ytserv-gw) with a cell's identity: each a call that must be refused.

  attack.py <name>    # environment as samples/gateway/etcd_dpop.py's, plus ISSUER_DIR, ISS, AUD, ORG,
                      # OTHER_USER (a user of the same tenant), OTHER_TENANT

Prints one line `<name>: refused <grpc code>` or `<name>: ALLOWED <what came back>`; exit 0 either way.

- stolen-token: the cell's token with a DPoP proof of another key (a token taken off the wire)
- replayed-proof: one proof sent twice - the second refused
- forged-token: a token signed by a key of the attacker's own, the issuer's key id named
- alg-none: a token with no signature at all
- other-user-token: a valid token of another user of the tenant, on this cell's identity
- other-user-outbox: the cell's own token, a write into another user's outbox
- other-user-range: the cell's own token, a read of another user's range
- other-tenant: the cell's own token, a write into another tenant's range
"""
import base64
import importlib.util
import json
import os
import sys
import time

import grpc
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

HERE = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location("etcd_dpop", os.path.join(HERE, "..", "..", "samples", "gateway", "etcd_dpop.py"))
sample = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(sample)
_jspec = importlib.util.spec_from_file_location("jwt_issuer", os.path.join(HERE, "jwt.py"))
issuer = importlib.util.module_from_spec(_jspec)
_jspec.loader.exec_module(issuer)


def b64(b: bytes) -> str:
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()


def claims(sub: str) -> dict:
    now = int(time.time())
    e = os.environ
    return {"iss": e["ISS"], "aud": e["AUD"], "sub": sub, "org": e["ORG"], "iat": now - 5, "exp": now + 600}


def forged(sub: str) -> str:
    k = Ed25519PrivateKey.generate()
    head = b64(json.dumps({"alg": "EdDSA", "typ": "JWT", "kid": issuer.KID}).encode())
    body = b64(json.dumps(claims(sub)).encode())
    return f"{head}.{body}.{b64(k.sign(f'{head}.{body}'.encode()))}"


def unsigned(sub: str) -> str:
    head = b64(json.dumps({"alg": "none", "typ": "JWT"}).encode())
    return f"{head}.{b64(json.dumps(claims(sub)).encode())}."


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
    other_tok = issuer.token(__import__("pathlib").Path(e["ISSUER_DIR"]), e["ISS"], e["AUD"], other, e["ORG"], 600)
    steps = {
        "stolen-token": lambda: call(put, mine, token, sample.proof(ec.generate_private_key(ec.SECP256R1()), put, token)),
        "forged-token": lambda: call(put, mine, forged(user), sample.proof(key, put, forged(user))),
        "alg-none": lambda: call(put, mine, unsigned(user), sample.proof(key, put, unsigned(user))),
        "other-user-token": lambda: call(put, mine, other_tok, sample.proof(key, put, other_tok)),
        "other-user-outbox": lambda: call(put, sample.field(1, f"/a/{t}/o/{other}/attack".encode()) + sample.field(2, b"x"),
                                          token, sample.proof(key, put, token)),
        "other-user-range": lambda: call(rng, sample.field(1, f"/a/{t}/d/{other}/".encode())
                                         + sample.field(2, sample.prefix_end(f"/a/{t}/d/{other}/".encode())),
                                         token, sample.proof(key, rng, token)),
        "other-tenant": lambda: call(put, sample.field(1, f"/a/{e['OTHER_TENANT']}/o/{user}/attack".encode()) + sample.field(2, b"x"),
                                     token, sample.proof(key, put, token)),
    }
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
        print(f"{name}: refused {x.code().name}")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    main(sys.argv[1])
