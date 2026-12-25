#!/usr/bin/env node
// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
// [ytglobal] A developer of YT global and its sign-in, a stand-in: its key, its certificate, its users' sessions - by the
// same code a developer takes (samples/sign-in/src/session.mjs). Its file is the one the dash hands out.
//
//   developer.mjs key <file>                       a new key, in a file of its own
//   developer.mjs request <file> <db>              what asks for the key's certificate
//   developer.mjs renewal <file> [<next file>]     what renews the certificate, for the key of <next file> when named
//   developer.mjs take <file>                      stdin, the back office's answer, put into the file
//   developer.mjs ca <dir>                         a CA of the test's own: <dir>/ca.crt, <dir>/ca.key (openssl)
//   developer.mjs certify <file> <ca dir> <db> <serial> <audience> [<days>]   a certificate by it, put into the file
//   developer.mjs session <file> <json>            a session: {"user", "jkt", "nick"}
//   developer.mjs serve <port> <file>              the sign-in: POST /account {"email"} -> {"user"}, a uuid the first
//                                                  time and the same after; POST /session <json> -> {"session"}
//                                                  and what a device needs beside it (samples/sign-in); {"jkt"} alone with
//                                                  authorization: Bearer <user>, as samples/app asks
//
// In <json> also, for what the door must refuse: "as", another developer's file; "claims", put over the session's own
// (iat and exp in seconds from now; null takes one away).
import { spawnSync } from "node:child_process";
import { createPrivateKey, randomUUID, sign } from "node:crypto";
import { mkdirSync, mkdtempSync, readFileSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { certificateRenewal, certificateRequest, newKey, session } from "../../samples/sign-in/src/session.mjs";

const [op, first, ...a] = process.argv.slice(2);
const read = (f) => JSON.parse(readFileSync(f, "utf8"));
const write = (f, v) => { writeFileSync(`${f}.new`, JSON.stringify(v), { mode: 0o600 }); renameSync(`${f}.new`, f); };
const openssl = (cwd, ...args) => {
  const r = spawnSync("openssl", args, { cwd, encoding: "utf8" });
  if (r.status !== 0) throw new Error(r.stderr);
};

async function make(file, { as, claims, ...s }) {
  const dev = read(as ? (as.includes("/") ? as : join(dirname(file), as)) : file);
  if (!claims) return session(dev, s);
  // signed past the code's own checks
  const [h, c] = (await session(dev, { ...s, user: randomUUID() })).split(".");
  const own = JSON.parse(Buffer.from(c, "base64url")), now = Math.floor(Date.now() / 1000);
  const v = { ...own, sub: s.user, ...claims };
  for (const k of ["iat", "exp"]) if (typeof claims[k] === "number") v[k] = now + claims[k];
  for (const k of Object.keys(v)) if (v[k] === null) delete v[k];
  const signed = `${h}.${Buffer.from(JSON.stringify(v)).toString("base64url")}`;
  const key = createPrivateKey({ key: { ...dev.key }, format: "jwk" });
  return `${signed}.${sign("sha256", Buffer.from(signed), { key, dsaEncoding: "ieee-p1363" }).toString("base64url")}`;
}

function certify(file, ca, db, serial, audience, days = "90") {
  const d = mkdtempSync(join(tmpdir(), "ytg-dev-")), dev = read(file);
  try {
    writeFileSync(join(d, "k"), createPrivateKey({ key: dev.key, format: "jwk" }).export({ type: "pkcs8", format: "pem" }), { mode: 0o600 });
    writeFileSync(join(d, "san"), `subjectAltName=URI:urn:yt:db:${db}`);
    openssl(d, "req", "-new", "-key", "k", "-subj", `/CN=developer of ${db}`, "-out", "csr");
    openssl(d, "x509", "-req", "-in", "csr", "-CA", join(ca, "ca.crt"), "-CAkey", join(ca, "ca.key"), "-set_serial", serial, "-days", days, "-extfile", "san", "-out", "crt");
    write(file, { ...dev, certificate: readFileSync(join(d, "crt"), "utf8"), serial: Number(serial), db, audience });
  } finally {
    rmSync(d, { recursive: true });
  }
}

function serve(port, file) {
  const users = new Map();
  createServer((req, res) => {
    let b = "";
    req.on("data", (d) => { b += d; }).on("end", async () => {
      const answer = (status, v) => res.writeHead(status, { "content-type": "application/json" }).end(JSON.stringify(v));
      try {
        const v = JSON.parse(b);
        if (req.url === "/account") {
          if (!users.has(v.email)) users.set(v.email, randomUUID());
          return answer(200, { user: users.get(v.email) });
        }
        if (req.url === "/session") {
          // an application's own call (samples/app): its user is who signed in, here the bearer itself
          const user = v.user ?? (req.headers.authorization ?? "").replace(/^Bearer /, "");
          const t = await make(file, { ...v, user }), dev = read(file);
          return answer(200, { session: t, user, expires_in: v.seconds ?? 3600, db: dev.db, door: dev.door, root: dev.root });
        }
        answer(404, {});
      } catch (e) {
        answer(400, { error: String(e.message ?? e) });
      }
    });
  }).listen(Number(port), "127.0.0.1", () => console.log("up"));
}

const ops = {
  key: async () => write(first, { key: await newKey() }),
  request: async () => console.log(await certificateRequest(read(first).key, a[0])),
  renewal: async () => console.log(await certificateRenewal(read(first), a[0] && read(a[0]).key)),
  take: () => write(first, { ...read(first), ...JSON.parse(readFileSync(0, "utf8")) }),
  ca: () => {
    mkdirSync(first, { recursive: true });
    openssl(first, "req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:P-256", "-nodes", "-keyout", "ca.key", "-out", "ca.crt", "-days", "30", "-subj", "/O=test/CN=developers' CA");
  },
  certify: () => certify(first, ...a),
  session: async () => console.log(await make(first, JSON.parse(a[0]))),
  serve: () => serve(first, a[0]),
};
if (!ops[op] || !first) {
  console.error(readFileSync(new URL(import.meta.url), "utf8").split("\n").filter((l) => l.startsWith("//")).join("\n"));
  process.exit(2);
}
await ops[op]();
