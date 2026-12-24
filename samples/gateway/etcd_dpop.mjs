// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
// An app's etcd client through a YT global gateway (ytserv-gw), in JavaScript: mutual TLS with the
// cell's own identity and a DPoP proof on every call (RFC 9449).
//
//   npm install @grpc/grpc-js
//   GATEWAY=<host:port> GATEWAY_UUID=<its uuid> KEY_DIR=<the node's key directory> \
//   TENANT=<t> CELL_USER=<the user's id> ACCESS_TOKEN=<the user's session> node etcd_dpop.mjs
//
// KEY_DIR as for etcd_dpop.py: cell.key, cell.crt (yt_cell_identity()) and roots.pem.
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import grpc from '@grpc/grpc-js';

const env = process.env;
const b64 = (b) => Buffer.from(b).toString('base64url');
const keyPem = fs.readFileSync(path.join(env.KEY_DIR, 'cell.key'));
const key = crypto.createPrivateKey(keyPem);
const { kty, crv, x, y } = crypto.createPublicKey(key).export({ format: 'jwk' });
const token = env.ACCESS_TOKEN.trim();

// a proof for one call of `p`, signed by the cell's key
function proof(p) {
  const header = { typ: 'dpop+jwt', alg: 'ES256', jwk: { kty, crv, x, y } };
  const claims = {
    jti: b64(crypto.randomBytes(16)), htm: 'POST', htu: p, iat: Math.floor(Date.now() / 1000),
    ath: b64(crypto.createHash('sha256').update(token).digest()),
  };
  const signing = `${b64(JSON.stringify(header))}.${b64(JSON.stringify(claims))}`;
  const sig = crypto.sign('sha256', Buffer.from(signing), { key, dsaEncoding: 'ieee-p1363' });
  return `${signing}.${b64(sig)}`;
}

// protobuf by hand: the two etcd messages used
const varint = (n) => { const o = []; do { let b = n & 0x7f; n >>>= 7; if (n) b |= 0x80; o.push(b); } while (n); return Buffer.from(o); };
const field = (tag, data) => Buffer.concat([varint((tag << 3) | 2), varint(data.length), data]);
function* fields(m) {
  let i = 0;
  const rv = () => { let n = 0, s = 0, c; do { c = m[i++]; n += (c & 0x7f) * 2 ** s; s += 7; } while (c >= 0x80); return n; };
  while (i < m.length) {
    const k = rv();
    if ((k & 7) === 0) { yield [k >>> 3, rv()]; continue; }
    const n = rv(); yield [k >>> 3, m.subarray(i, i + n)]; i += n;
  }
}
const prefixEnd = (p) => { const b = Buffer.from(p); for (let i = b.length - 1; i >= 0; i--) { if (b[i] < 0xff) { b[i]++; return b.subarray(0, i + 1); } } return Buffer.from([0]); };

const creds = grpc.credentials.createSsl(fs.readFileSync(path.join(env.KEY_DIR, 'roots.pem')), keyPem,
  fs.readFileSync(path.join(env.KEY_DIR, 'cell.crt')));
// the gateway's certificate names its uuid: <uuid>.yt-cluster
const client = new grpc.Client(env.GATEWAY, creds, { 'grpc.ssl_target_name_override': `${env.GATEWAY_UUID}.yt-cluster` });
const call = (p, body) => new Promise((ok, no) => {
  const md = new grpc.Metadata();
  md.set('authorization', `DPoP ${token}`);
  md.set('dpop', proof(p));
  client.makeUnaryRequest(p, (b) => b, (b) => b, body, md, { deadline: Date.now() + 10000 }, (e, r) => (e ? no(e) : ok(r)));
});

const out = Buffer.from(`/a/${env.TENANT}/o/${env.CELL_USER}/hello`);
await call('/etcdserverpb.KV/Put', Buffer.concat([field(1, out), field(2, Buffer.from('from the app'))]));
console.log('put', out.toString());
const d = Buffer.from(`/a/${env.TENANT}/d/${env.CELL_USER}/`);
const r = await call('/etcdserverpb.KV/Range', Buffer.concat([field(1, d), field(2, prefixEnd(d))]));
for (const [tag, kv] of fields(r)) {
  if (tag !== 2) continue;
  const f = Object.fromEntries(fields(kv));
  console.log(String(f[1] ?? ''), '=', String(f[5] ?? ''));
}
client.close();
