// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
// The Worker as Cloudflare runs it (wrangler dev: workerd and a D1 of the test's own, on this machine): its set-up,
// a user registering and signing in through the app's request, the token a cell's gateway gets - checked as the
// gateway checks it - and what is refused. `npm test`; no Cloudflare account needed.
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import { createHash, createPublicKey, generateKeyPairSync, randomBytes, sign, verify } from "node:crypto";
import { mkdtempSync, rmSync } from "node:fs";
import { createServer } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";

const HERE = new URL("..", import.meta.url).pathname;
const WRANGLER = join(HERE, "node_modules/.bin/wrangler");
const DOOR = "https://gateway.example.com:7443", REDIRECT = "http://127.0.0.1:7777/callback";
const b64 = (b) => Buffer.from(b).toString("base64url");
const key = b64(randomBytes(24));
const env = { ...process.env, WRANGLER_SEND_METRICS: "false", CI: "1" };
let base, dev, dir;

const post = (path, body, headers = {}) => fetch(base + path, { method: "POST", redirect: "manual",
  headers: { "content-type": "application/json", origin: base, ...headers }, body: JSON.stringify(body) });
const cookies = (r) => r.headers.getSetCookie().map((c) => c.split(";")[0]).join("; ");
const setup = (k) => fetch(base + "/setup", { method: "POST", headers: { authorization: `Bearer ${k}` } });

before(async () => {
  dir = mkdtempSync(join(tmpdir(), "app-sign-in-"));
  const s = createServer(); await new Promise((r) => s.listen(0, "127.0.0.1", r));
  const { port } = s.address(); await new Promise((r) => s.close(r));
  base = `http://127.0.0.1:${port}`;
  const m = spawnSync(WRANGLER, ["d1", "migrations", "apply", "DB", "--local", "--persist-to", dir], { cwd: HERE, env, encoding: "utf8" });
  assert.equal(m.status, 0, m.stdout + m.stderr);
  const vars = { BASE_URL: base, DOOR, APP_REDIRECTS: REDIRECT, BETTER_AUTH_SECRET: b64(randomBytes(32)), SETUP_KEY: key };
  dev = spawn(WRANGLER, ["dev", "--ip", "127.0.0.1", "--port", String(port), "--persist-to", dir,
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
  if (dir) rmSync(dir, { recursive: true, force: true });
});

/** The app's request for a code: where its user is sent, and the verifier kept for the exchange */
async function authorize(client_id, cookie) {
  const verifier = b64(randomBytes(32));
  const q = new URLSearchParams({ response_type: "code", client_id, redirect_uri: REDIRECT, scope: "openid email offline_access", state: "s1",
    code_challenge: b64(createHash("sha256").update(verifier).digest()), code_challenge_method: "S256", resource: DOOR });
  const r = await fetch(`${base}/api/auth/oauth2/authorize?${q}`, { redirect: "manual", headers: cookie ? { cookie } : {} });
  // a browser is redirected; a fetch, as here, gets the address in the answer
  return { verifier, to: new URL(r.headers.get("location") ?? (await r.json()).url, base) };
}
const exchange = (form, headers = {}) => fetch(base + "/api/auth/oauth2/token", { method: "POST", headers, body: new URLSearchParams({ ...form, resource: DOOR }) });
const claims = (t) => JSON.parse(Buffer.from(t.split(".")[1], "base64url"));

test("the pages answer, each with its own form", async () => {
  for (const [path, form] of [["/sign-in", "/sign-in/email"], ["/register", "/sign-up/email"], ["/account", "/sign-out"], ["/consent", "/oauth2/consent"]]) {
    const r = await fetch(base + path);
    assert.equal(r.status, 200, path);
    assert.ok((await r.text()).includes(`data-path="${form}"`), path);
  }
  assert.equal((await fetch(base + "/forgot")).status, 404, "no mail set: no forgotten password");
});

test("a user registers from the app, signs in again, and the gateway's token is as the gateway checks it", async () => {
  assert.equal((await setup("wrong")).status, 403);
  const app = await (await setup(key)).json();
  assert.equal(app.issuer, `${base}/api/auth`);
  assert.equal((await (await setup(key)).json()).client_id, app.client_id, "run again: the same client");
  const jwks = await (await fetch(app.jwks_url)).json();
  assert.equal(jwks.keys.length, 1);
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

  const [h, p, s] = first.access_token.split(".");
  assert.ok(verify(null, Buffer.from(`${h}.${p}`), createPublicKey({ key: jwks.keys[0], format: "jwk" }), Buffer.from(s, "base64url")), "signed by the published key");
  const c = claims(first.access_token);
  assert.equal(c.iss, app.issuer);
  assert.ok([c.aud].flat().includes(DOOR), "for the gateway");
  assert.match(c.sub, /^[A-Za-z0-9_-]{16,64}$/);

  // signed in again, the token bound to the cell's key by a DPoP proof
  a = await authorize(app.client_id);
  r = await post("/api/auth/sign-in/email", { ...user, oauth_query: a.to.search.slice(1) });
  const cookie = cookies(r);
  went = new URL((await r.json()).url);
  const { privateKey } = generateKeyPairSync("ec", { namedCurve: "P-256" });
  const { kty, crv, x, y } = privateKey.export({ format: "jwk" });
  const signing = [{ typ: "dpop+jwt", alg: "ES256", jwk: { kty, crv, x, y } },
    { jti: b64(randomBytes(12)), htm: "POST", htu: base + "/api/auth/oauth2/token", iat: Math.floor(Date.now() / 1000) }].map((v) => b64(JSON.stringify(v))).join(".");
  const dpop = `${signing}.${b64(sign("sha256", Buffer.from(signing), { key: privateKey, dsaEncoding: "ieee-p1363" }))}`;
  r = await exchange({ grant_type: "authorization_code", code: went.searchParams.get("code"), redirect_uri: REDIRECT, client_id: app.client_id, code_verifier: a.verifier }, { dpop });
  const bound = await r.json();
  assert.equal(r.status, 200, JSON.stringify(bound));
  assert.equal(claims(bound.access_token).cnf.jkt, b64(createHash("sha256").update(JSON.stringify({ crv, kty, x, y })).digest()));
  assert.equal(claims(bound.access_token).sub, c.sub, "the same user");

  // the token renewed without the user
  r = await exchange({ grant_type: "refresh_token", refresh_token: first.refresh_token, client_id: app.client_id });
  const next = await r.json();
  assert.equal(r.status, 200, JSON.stringify(next));
  assert.equal(claims(next.access_token).sub, c.sub);

  // signed in already: straight to the app
  assert.ok((await authorize(app.client_id, cookie)).to.searchParams.get("code"));
  // refused: a wrong password, a request not signed here, a client of the user's own
  assert.equal((await post("/api/auth/sign-in/email", { ...user, password: "not the password" })).status, 401);
  assert.equal((await post("/api/auth/sign-in/email", { ...user, oauth_query: "client_id=x&sig=y&exp=9999999999" })).status, 400);
  assert.equal((await post("/api/auth/oauth2/create-client", { redirect_uris: ["https://elsewhere.example/cb"] }, { cookie })).status, 401);
  // its account deleted by itself
  assert.equal((await post("/api/auth/delete-user", { password: user.password }, { cookie })).status, 200);
  // three sign-ins in 10 s from one address, the next refused; later: no such user
  assert.equal((await post("/api/auth/sign-in/email", user)).status, 429);
  await new Promise((r) => setTimeout(r, 11000));
  assert.equal((await post("/api/auth/sign-in/email", user)).status, 401);
});
