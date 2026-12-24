// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
// The Worker: Better Auth at /api/auth/*, the pages a user sees (pages.mjs), POST /session - a session for a signed-in
// user's device, under your certificate - and POST /setup - the app's client, for whoever holds SETUP_KEY. Every day
// it looks whether the certificate is to be renewed. Settings: wrangler.toml; the tables: migrations/*.sql.
import { constantTimeEqual } from "better-auth/crypto";
import { oauthProviderOpenIdConfigMetadata } from "@better-auth/oauth-provider";
import { createLocalJWKSet, jwtVerify } from "jose";
import { makeAuth, setUp } from "./auth.mjs";
import { developer, renew } from "./developer.mjs";
import { LONGEST, nickOk, session } from "./session.mjs";
import { page } from "./pages.mjs";

const json = (status, v) => Response.json(v, { status, headers: { "cache-control": "no-store" } });
const list = (s) => (s ?? "").split(",").map((v) => v.trim()).filter(Boolean);

function optionsOf(env) {
  const social = {};
  for (const [name, id, secret] of [["github", env.GITHUB_CLIENT_ID, env.GITHUB_CLIENT_SECRET], ["google", env.GOOGLE_CLIENT_ID, env.GOOGLE_CLIENT_SECRET]]) {
    if (id && secret) social[name] = { clientId: id, clientSecret: secret };
  }
  const mail = env.EMAIL && env.MAIL_FROM ? (m) => env.EMAIL.send({ from: env.MAIL_FROM, ...m }) : undefined;
  return { appName: env.APP_NAME ?? "The app", passwords: env.PASSWORDS !== "0", social, mail };
}

/** POST /session {"jkt"}, the app's access token as its bearer: a session for the device whose key it names */
async function deviceSession(request, env, auth) {
  const token = (request.headers.get("authorization") ?? "").replace(/^Bearer /, "");
  const user = await jwtVerify(token, createLocalJWKSet(await auth.api.getJwks()), { issuer: `${env.BASE_URL}/api/auth`, audience: `${env.BASE_URL}/session` })
    .then(async ({ payload }) => (await auth.$context).internalAdapter.findUserById(payload.sub), () => null);
  if (!user) return json(401, { error: "sign in first" }); // no such token, or its account is gone
  const { jkt } = await request.json().catch(() => ({}));
  const dev = await developer(env);
  try {
    // a name the user gave is shown as its nick; its address never is
    const nick = user.name !== user.email && nickOk(user.name ?? "") ? user.name : undefined;
    const t = await session(dev, { user: user.id, jkt, nick });
    return json(200, { session: t, user: user.id, expires_in: LONGEST, db: dev.db, door: dev.door, root: dev.root });
  } catch (e) {
    if (e instanceof TypeError) return json(400, { error: e.message });
    throw e;
  }
}

let made; // the auth of this isolate: its settings are the deployment's

export default {
  async fetch(request, env) {
    if (!env.BETTER_AUTH_SECRET || !env.BASE_URL || !env.DB || !env.YTG_DEVELOPER) return new Response("not configured", { status: 503 });
    made ??= { options: optionsOf(env) };
    made.auth ??= makeAuth({ ...made.options, database: env.DB, baseURL: env.BASE_URL, secret: env.BETTER_AUTH_SECRET });
    const { auth, options } = made;
    const { pathname } = new URL(request.url);

    if (pathname === "/api/auth/.well-known/openid-configuration") return oauthProviderOpenIdConfigMetadata(auth)(request);
    if (pathname.startsWith("/api/auth/")) return auth.handler(request);
    if (pathname === "/session" && request.method === "POST") return deviceSession(request, env, auth);
    if (pathname === "/setup" && request.method === "POST") {
      const key = (request.headers.get("authorization") ?? "").replace(/^Bearer /, "");
      if (!env.SETUP_KEY || !constantTimeEqual(key, env.SETUP_KEY)) return json(403, { error: "not the setup key" });
      const redirects = list(env.APP_REDIRECTS);
      if (!redirects.length) return json(400, { error: "APP_REDIRECTS is not set (wrangler.toml)" });
      const resource = `${env.BASE_URL}/session`;
      const { client_id } = await setUp(auth, { resource, redirects });
      const { db, serial, not_after } = await developer(env);
      return json(200, { issuer: `${env.BASE_URL}/api/auth`, client_id, resource, certificate: { db, serial, not_after } });
    }
    return page(pathname, { ...options, mail: Boolean(options.mail), social: Object.keys(options.social) }) ?? new Response("no such page", { status: 404 });
  },
  async scheduled(_event, env) {
    if (await renew(env)) console.log("the developer's certificate was renewed");
  },
};
