# SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
"""An app's etcd client through a YT global gateway (ytserv-gw): mutual TLS with the cell's own
identity and a DPoP proof on every call (RFC 9449).

    pip install grpcio cryptography
    GATEWAY=<host:port> GATEWAY_UUID=<its uuid> KEY_DIR=<the node's key directory> \
    TENANT=<t> CELL_USER=<the user's id> ACCESS_TOKEN=<the user's session> python3 etcd_dpop.py

KEY_DIR holds cell.key and cell.crt - written by `SELECT yt_cell_identity()` (yt-sqlite) once the
node's CA is countersigned - and roots.pem, the cluster's roots the node took at its sign-in.
No protobuf stubs: the two etcd messages used are written and read by hand below.
"""
import base64
import hashlib
import json
import os
import sys
import time

import grpc
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec, utils


def b64(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def proof(key, path: str, token: str) -> str:
    """A DPoP proof for one call of `path`, signed by the cell's key"""
    n = key.public_key().public_numbers()
    jwk = {"kty": "EC", "crv": "P-256", "x": b64(n.x.to_bytes(32, "big")), "y": b64(n.y.to_bytes(32, "big"))}
    header = {"typ": "dpop+jwt", "alg": "ES256", "jwk": jwk}
    claims = {"jti": b64(os.urandom(16)), "htm": "POST", "htu": path, "iat": int(time.time()),
              "ath": b64(hashlib.sha256(token.encode()).digest())}
    signing = b64(json.dumps(header, separators=(",", ":")).encode()) + "." + \
        b64(json.dumps(claims, separators=(",", ":")).encode())
    r, s = utils.decode_dss_signature(key.sign(signing.encode(), ec.ECDSA(hashes.SHA256())))
    return signing + "." + b64(r.to_bytes(32, "big") + s.to_bytes(32, "big"))


def varint(n: int) -> bytes:
    out = bytearray()
    while True:
        b, n = n & 0x7F, n >> 7
        out.append(b | (0x80 if n else 0))
        if not n:
            return bytes(out)


def field(tag: int, data: bytes) -> bytes:
    return varint(tag << 3 | 2) + varint(len(data)) + data


def fields(msg: bytes):
    """(tag, bytes or int) of a message's fields"""
    i = 0
    while i < len(msg):
        key, i = read_varint(msg, i)
        tag, kind = key >> 3, key & 7
        if kind == 0:
            v, i = read_varint(msg, i)
        elif kind == 2:
            n, i = read_varint(msg, i)
            v, i = msg[i:i + n], i + n
        else:
            raise ValueError(f"wire type {kind}")
        yield tag, v


def read_varint(b: bytes, i: int):
    n, shift = 0, 0
    while True:
        c = b[i]
        i += 1
        n |= (c & 0x7F) << shift
        shift += 7
        if c < 0x80:
            return n, i


def prefix_end(p: bytes) -> bytes:
    b = bytearray(p)
    while b:
        if b[-1] < 0xFF:
            b[-1] += 1
            return bytes(b)
        b.pop()
    return b"\0"


def main() -> int:
    env = os.environ
    key_dir, token = env["KEY_DIR"], env["ACCESS_TOKEN"].strip()
    key_pem = open(os.path.join(key_dir, "cell.key"), "rb").read()
    key = serialization.load_pem_private_key(key_pem, None)
    creds = grpc.ssl_channel_credentials(root_certificates=open(os.path.join(key_dir, "roots.pem"), "rb").read(),
                                         private_key=key_pem,
                                         certificate_chain=open(os.path.join(key_dir, "cell.crt"), "rb").read())
    # the gateway's certificate names its uuid: <uuid>.yt-cluster
    ch = grpc.secure_channel(env["GATEWAY"], creds,
                             options=[("grpc.ssl_target_name_override", f"{env['GATEWAY_UUID']}.yt-cluster")])
    t, user = env["TENANT"], env["CELL_USER"]

    def call(path: str, body: bytes) -> bytes:
        md = (("authorization", f"DPoP {token}"), ("dpop", proof(key, path, token)))
        return ch.unary_unary(path, request_serializer=lambda b: b, response_deserializer=lambda b: b)(
            body, metadata=md, timeout=10)

    # its outbox: the one range it writes
    out = f"/a/{t}/o/{user}/hello".encode()
    call("/etcdserverpb.KV/Put", field(1, out) + field(2, b"from the app"))
    print("put", out.decode())
    # what reaches it: its d/ range
    d = f"/a/{t}/d/{user}/".encode()
    r = call("/etcdserverpb.KV/Range", field(1, d) + field(2, prefix_end(d)))
    for tag, kv in fields(r):
        if tag == 2:
            f = dict(fields(kv))
            print(f.get(1, b"").decode(), "=", f.get(5, b"").decode(errors="replace"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
