// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
// The Worker as Cloudflare runs it (wrangler dev: workerd and a D1 of the test's own, on this machine): its set-up,
// a user registering and signing in through the app's request, the session its device gets - checked as the gateway
// checks it - the certificate renewed, and what is refused. `npm test`; no Cloudflare account needed. The CA and the
// certificate YT global makes are the test's own (openssl).
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import { createHash, createPrivateKey, randomBytes, verify, X509Certificate } from "node:crypto";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { createServer as httpServer } from "node:http";
import { createServer } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { certificateRequest, newKey, session, thumbprint } from "../src/session.mjs";

const HERE = new URL("..", import.meta.url).pathname;
const WRANGLER = join(HERE, "node_modules/.bin/wrangler");
const DOOR = "gateway.example.com:7443", DB = "a_abcdefghijkl", REDIRECT = "http://127.0.0.1:7777/callback";
const b64 = (b) => Buffer.from(b).toString("base64url");
const setupKey = b64(randomBytes(24));
const env = { ...process.env, WRANGLER_SEND_METRICS: "false", CI: "1" };
let base, dev, dir, mine, api;
const renewals = [];

const openssl = (...a) => { const r = spawnSync("openssl", a, { cwd: dir, encoding: "utf8" }); assert.equal(r.status, 0, r.stderr); };
/** YT global's part: a certificate of `key` for DB, by the test's CA */
function certify(key, serial, days) {
  writeFileSync(join(dir, "dev.pem"), createPrivateKey({ key, format: "jwk" }).export({ type: "pkcs8", format: "pem" }));
  writeFileSync(join(dir, "san"), `subjectAltName=URI:urn:yt:db:${DB}`);
  openssl("req", "-new", "-key", "dev.pem", "-subj", `/CN=developer of ${DB}`, "-out", "dev.csr");
  openssl("x509", "-req", "-in", "dev.csr", "-CA", "ca.crt", "-CAkey", "ca.key", "-set_serial", String(serial), "-days", String(days), "-extfile", "san", "-out", "dev.crt");
  return { certificate: readFileSync(join(dir, "dev.crt"), "utf8"), serial, not_after: new Date(Date.now() + days * 86400e3).toISOString(),
    db: DB, audience: "ytg-door", door: DOOR, root: "SHA256:" + "A".repeat(43) };
}
const jwsOf = (t) => { const [h, c, s] = t.split("."); return { header: JSON.parse(Buffer.from(h, "base64url")), claims: JSON.parse(Buffer.from(c, "base64url")),
  by: (k) => verify("sha256", Buffer.from(`${h}.${c}`), { key: k, dsaEncoding: "ieee-p1363" }, Buffer.from(s, "base64url")) }; };

const post = (path, body, headers = {}) => fetch(base + path, { method: "POST", redirect: "manual",
  headers: { "content-type": "application/json", origin: base, ...headers }, body: JSON.stringify(body) });
const cookies = (r) => r.headers.getSetCookie().map((c) => c.split(";")[0]).join("; ");
const setup = (k) => fetch(base + "/setup", { method: "POST", headers: { authorization: `Bearer ${k}` } });

before(async () => {
  dir = mkdtempSync(join(tmpdir(), "app-sign-in-"));
  openssl("req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:P-256", "-nodes", "-keyout", "ca.key", "-out", "ca.crt", "-days", "2", "-subj", "/CN=test CA");
  const key = await newKey();
  mine = { key, ...certify(key, 7, 10) }; // ten days left: renewed on the first look
  api = httpServer((req, res) => {
    let b = ""; req.on("data", (d) => { b += d; }).on("end", () => {
      renewals.push({ path: req.url, renewal: jwsOf(JSON.parse(b).renewal) });
      res.setHeader("content-type", "application/json").end(JSON.stringify(certify(key, 8, 90)));
    });
  });
  await new Promise((r) => api.listen(0, "127.0.0.1", r));
  mine.api = `http://127.0.0.1:${api.address().port}`;
  const s = createServer(); await new Promise((r) => s.listen(0, "127.0.0.1", r));
  const { port } = s.address(); await new Promise((r) => s.close(r));
  base = `http://127.0.0.1:${port}`;
  const m = spawnSync(WRANGLER, ["d1", "migrations", "apply", "DB", "--local", "--persist-to", dir], { cwd: HERE, env, encoding: "utf8" });
  assert.equal(m.status, 0, m.stdout + m.stderr);
  const vars = { BASE_URL: base, YTG_DEVELOPER: JSON.stringify(mine), APP_REDIRECTS: REDIRECT, BETTER_AUTH_SECRET: b64(randomBytes(32)), SETUP_KEY: setupKey };
  dev = spawn(WRANGLER, ["dev", "--test-scheduled", "--ip", "127.0.0.1", "--port", String(port), "--persist-to", dir,
    ...Object.entries(vars).flatMap(([k, v]) => ["--var", `${k}:${v}`])], { cwd: HERE, env, detached: true, stdio: ["ignore", "pipe", "pipe"] });
  let out = ""; for (const o of [dev.stdout, dev.stderr]) o.on("data", (d) => { out += d; });
  for (let i = 0; ; i++) {
    if (await fetch(base + "/sign-in").then((r) => r.ok, () => false)) break;
    assert.ok(i < 120 && dev.exitCode === null, `wrangler dev did not start: ${out}`);
    await new Promise((r) => setTimeout(r, 500));
  }
});
after(() => {
  if (dev?.pid) try { process.kill(-dev.pid); } catch { /* gone already */ }
  api?.close();
  if (dir) rmSync(dir, { recursive: true, force: true });
});

/** The app's request for a code: where its user is sent, and the verifier kept for the exchange */
async function authorize(client_id, cookie) {
  const verifier = b64(randomBytes(32));
  const q = new URLSearchParams({ response_type: "code", client_id, redirect_uri: REDIRECT, scope: "openid email offline_access", state: "s1",
    code_challenge: b64(createHash("sha256").update(verifier).digest()), code_challenge_method: "S256", resource: `${base}/session` });
  const r = await fetch(`${base}/api/auth/oauth2/authorize?${q}`, { redirect: "manual", headers: cookie ? { cookie } : {} });
  // a browser is redirected; a fetch, as here, gets the address in the answer
  return { verifier, to: new URL(r.headers.get("location") ?? (await r.json()).url, base) };
}
const exchange = (form, headers = {}) => fetch(base + "/api/auth/oauth2/token", { method: "POST", headers, body: new URLSearchParams({ ...form, resource: `${base}/session` }) });
const sessionOf = (token, body) => post("/session", body, { authorization: `Bearer ${token}` });
/** A session checked as the gateway checks it: its certificate by the CA for DB, its signature, its claims */
function checked(t, jkt, serial) {
  const j = jwsOf(t), { header: h, claims: c } = j;
  assert.deepEqual([h.alg, h.typ, h.x5c.length], ["ES256", "yt-session+jwt", 1]);
  const cert = new X509Certificate(Buffer.from(h.x5c[0], "base64"));
  assert.ok(cert.verify(new X509Certificate(readFileSync(join(dir, "ca.crt"))).publicKey), "YT global's certificate");
  assert.equal(cert.subjectAltName, `URI:urn:yt:db:${DB}`);
  assert.equal(Number(`0x${cert.serialNumber}`), serial);
  assert.ok(j.by(cert.publicKey), "signed by the certificate's key");
  assert.deepEqual([c.aud, c.cnf, c.exp - c.iat], ["ytg-door", { jkt }, 3600]);
  assert.match(c.sub, /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/);
  return c;
}

test("the pages answer, each with its own form", async () => {
  for (const [path, form] of [["/sign-in", "/sign-in/email"], ["/register", "/sign-up/email"], ["/account", "/sign-out"], ["/consent", "/oauth2/consent"]]) {
    const r = await fetch(base + path);
    assert.equal(r.status, 200, path);
    assert.ok((await r.text()).includes(`data-path="${form}"`), path);
  }
  assert.equal((await fetch(base + "/forgot")).status, 404, "no mail set: no forgotten password");
});

test("your key asks for its certificate, and signs a session only for a user's uuid and a device's key", async () => {
  const key = await newKey(), r = jwsOf(await certificateRequest(key, DB));
  assert.deepEqual([r.header.typ, r.header.jwk, r.claims.aud], ["yt-cert+jwt", { kty: "EC", crv: "P-256", x: key.x, y: key.y }, DB]);
  assert.ok(r.by(createPrivateKey({ key, format: "jwk" })));
  const user = crypto.randomUUID(), jkt = await thumbprint(key);
  assert.equal(jwsOf(await session(mine, { user, jkt, nick: "una", seconds: 9e9 })).claims.exp - Math.floor(Date.now() / 1000) <= 3600, true, "an hour at most");
  for (const s of [{ user: "una", jkt }, { user: user.toUpperCase(), jkt }, { user, jkt: "x" }, { user, jkt, nick: " una" }, { user, jkt, nick: "x".repeat(65) }]) {
    assert.throws(() => session(mine, s), TypeError, JSON.stringify(s));
  }
});

test("the set-up's own account cannot be registered: whoever had it would register clients of its own", async () => {
  for (const email of ["setup@app-sign-in.invalid", "Setup@App-Sign-In.invalid"]) {
    const r = await post("/api/auth/sign-up/email", { email, password: b64(randomBytes(12)), name: "setup" });
    assert.equal(r.status, 422, await r.text());
    assert.equal(r.headers.getSetCookie().length, 0);
  }
});

test("a user registers from the app, signs in again, and its device's session is as the gateway checks it", async () => {
  assert.equal((await setup("wrong")).status, 403);
  const app = await (await setup(setupKey)).json();
  assert.deepEqual([app.issuer, app.resource, app.certificate.db, app.certificate.serial], [`${base}/api/auth`, `${base}/session`, DB, 7]);
  assert.equal((await (await setup(setupKey)).json()).client_id, app.client_id, "run again: the same client");
  assert.equal((await (await fetch(`${app.issuer}/.well-known/openid-configuration`)).json()).issuer, app.issuer);

  // not signed in: to the page, the app's request in its address; registered there: on to the app with a code
  const user = { email: `u${Date.now()}@some-company.example`, password: b64(randomBytes(12)) };
  let a = await authorize(app.client_id);
  assert.equal(a.to.pathname, "/sign-in");
  let r = await post("/api/auth/sign-up/email", { ...user, name: user.email, oauth_query: a.to.search.slice(1) });
  let went = new URL((await r.json()).url);
  assert.equal(went.origin + went.pathname, REDIRECT);
  assert.equal(went.searchParams.get("state"), "s1");
  r = await exchange({ grant_type: "authorization_code", code: went.searchParams.get("code"), redirect_uri: REDIRECT, client_id: app.client_id, code_verifier: a.verifier });
  const first = await r.json();
  assert.equal(r.status, 200, JSON.stringify(first));

  // the device's key named (SELECT yt_cell_key() there): its session
  const jkt = await thumbprint(await newKey());
  r = await sessionOf(first.access_token, { jkt });
  const given = await r.json();
  assert.equal(r.status, 200, JSON.stringify(given));
  assert.deepEqual([given.db, given.door, given.root, given.expires_in], [DB, DOOR, mine.root, 3600]);
  const c = checked(given.session, jkt, 7);
  assert.deepEqual([c.sub, "nick" in c], [given.user, false], "its address is told to nobody");
  // no key, no token, the sign-in's own cookie, another token of its key: no session
  assert.equal((await sessionOf(first.access_token, {})).status, 400);
  assert.equal((await sessionOf(first.access_token, { jkt: "me" })).status, 400);
  assert.equal((await sessionOf("a.b.c", { jkt })).status, 401);
  assert.equal((await sessionOf(first.id_token, { jkt })).status, 401);
  assert.equal((await post("/session", { jkt }, { cookie: cookies(r) })).status, 401);

  // the certificate renewed by the daily look, once: sessions go on under the new one
  for (let i = 0; i < 2; i++) assert.equal((await fetch(`${base}/__scheduled?cron=17+3+*+*+*`)).status, 200);
  assert.equal(renewals.length, 1, "ninety days left: nothing more to do");
  assert.equal(renewals[0].path, "/v1/ytg/certificate/renew");
  const was = new X509Certificate(mine.certificate), w = renewals[0].renewal;
  assert.deepEqual([w.header.typ, w.header["x5t#S256"], w.claims.aud], ["yt-renew+jwt", b64(createHash("sha256").update(was.raw).digest()), DB]);
  assert.ok(w.by(was.publicKey), "signed by the certificate's key");
  assert.equal(checked((await (await sessionOf(first.access_token, { jkt })).json()).session, jkt, 8).sub, c.sub);

  // signed in again: the same user
  a = await authorize(app.client_id);
  r = await post("/api/auth/sign-in/email", { ...user, oauth_query: a.to.search.slice(1) });
  const cookie = cookies(r);
  went = new URL((await r.json()).url);
  r = await exchange({ grant_type: "authorization_code", code: went.searchParams.get("code"), redirect_uri: REDIRECT, client_id: app.client_id, code_verifier: a.verifier });
  const second = await r.json();
  assert.equal(r.status, 200, JSON.stringify(second));
  assert.equal((await (await sessionOf(second.access_token, { jkt })).json()).user, c.sub);

  // the token renewed without the user
  r = await exchange({ grant_type: "refresh_token", refresh_token: first.refresh_token, client_id: app.client_id });
  const next = await r.json();
  assert.equal(r.status, 200, JSON.stringify(next));
  assert.equal((await (await sessionOf(next.access_token, { jkt })).json()).user, c.sub);

  // signed in already: straight to the app
  assert.ok((await authorize(app.client_id, cookie)).to.searchParams.get("code"));
  // refused: a wrong password, a request not signed here, a client of the user's own
  assert.equal((await post("/api/auth/sign-in/email", { ...user, password: "not the password" })).status, 401);
  assert.equal((await post("/api/auth/sign-in/email", { ...user, oauth_query: "client_id=x&sig=y&exp=9999999999" })).status, 400);
  assert.equal((await post("/api/auth/oauth2/create-client", { redirect_uris: ["https://elsewhere.example/cb"] }, { cookie })).status, 401);
  // its account deleted by itself
  assert.equal((await post("/api/auth/delete-user", { password: user.password }, { cookie })).status, 200);
  assert.equal((await sessionOf(next.access_token, { jkt })).status, 401, "no account, no session - whatever its token says");
  // three sign-ins in 10 s from one address, the next refused; later: no such user
  assert.equal((await post("/api/auth/sign-in/email", user)).status, 429);
  await new Promise((r) => setTimeout(r, 11000));
  assert.equal((await post("/api/auth/sign-in/email", user)).status, 401);
});
