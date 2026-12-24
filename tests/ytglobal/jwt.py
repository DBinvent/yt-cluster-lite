#!/usr/bin/env python3
# SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
"""[ytglobal] A token that is no session, an identity service's: an Ed25519 key, its JWKS, and EdDSA tokens (Better Auth's JWT
plugin signs with EdDSA by default).

  jwt.py keys <dir>                                   # <dir>/issuer.pem and <dir>/jwks.json
  jwt.py token <dir> <iss> <aud> <sub> <org> [<secs>] # a token, valid <secs> (600; negative: expired)
"""
import base64
import json
import sys
import time
from pathlib import Path

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

KID = "ytg-test-1"


def b64(b: bytes) -> str:
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()


def keys(d: Path) -> None:
    d.mkdir(parents=True, exist_ok=True)
    k = Ed25519PrivateKey.generate()
    (d / "issuer.pem").write_bytes(k.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                                                   serialization.NoEncryption()))
    x = k.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)
    (d / "jwks.json").write_text(json.dumps({"keys": [{"kty": "OKP", "crv": "Ed25519", "x": b64(x), "kid": KID,
                                                       "use": "sig", "alg": "EdDSA"}]}))


def token(d: Path, iss: str, aud: str, sub: str, org: str, secs: int) -> str:
    k = serialization.load_pem_private_key((d / "issuer.pem").read_bytes(), None)
    now = int(time.time())
    head = b64(json.dumps({"alg": "EdDSA", "typ": "JWT", "kid": KID}).encode())
    body = b64(json.dumps({"iss": iss, "aud": aud, "sub": sub, "org": org, "iat": now - 5,
                           "exp": now + secs}).encode())
    return f"{head}.{body}.{b64(k.sign(f'{head}.{body}'.encode()))}"


if __name__ == "__main__":
    a = sys.argv[1:]
    if a[:1] == ["keys"] and len(a) == 2:
        keys(Path(a[1]))
    elif a[:1] == ["token"] and len(a) in (6, 7):
        print(token(Path(a[1]), a[2], a[3], a[4], a[5], int(a[6]) if len(a) == 7 else 600))
    else:
        sys.exit(__doc__)
