// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
// The Worker: Better Auth at /api/auth/*, the pages a user sees (pages.mjs), and POST /setup - the app's client,
// for whoever holds SETUP_KEY. Settings: wrangler.toml; the tables: migrations/*.sql.
import { constantTimeEqual } from "better-auth/crypto";
import { oauthProviderOpenIdConfigMetadata } from "@better-auth/oauth-provider";
import { makeAuth, setUp } from "./auth.mjs";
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

let made; // the auth of this isolate: its settings are the deployment's

export default {
  async fetch(request, env) {
    if (!env.BETTER_AUTH_SECRET || !env.BASE_URL || !env.DB) return new Response("not configured", { status: 503 });
    made ??= { options: optionsOf(env) };
    made.auth ??= makeAuth({ ...made.options, database: env.DB, baseURL: env.BASE_URL, secret: env.BETTER_AUTH_SECRET });
    const { auth, options } = made;
    const { pathname } = new URL(request.url);

    if (pathname === "/api/auth/.well-known/openid-configuration") return oauthProviderOpenIdConfigMetadata(auth)(request);
    if (pathname.startsWith("/api/auth/")) return auth.handler(request);
    if (pathname === "/setup" && request.method === "POST") {
      const key = (request.headers.get("authorization") ?? "").replace(/^Bearer /, "");
      if (!env.SETUP_KEY || !constantTimeEqual(key, env.SETUP_KEY)) return json(403, { error: "not the setup key" });
      const redirects = list(env.APP_REDIRECTS);
      if (!URL.canParse(env.DOOR ?? "") || !redirects.length) return json(400, { error: "DOOR and APP_REDIRECTS are not set (wrangler.toml)" });
      const { client_id } = await setUp(auth, { door: env.DOOR, redirects });
      return json(200, { issuer: `${env.BASE_URL}/api/auth`, jwks_url: `${env.BASE_URL}/api/auth/jwks`, client_id, resource: env.DOOR });
    }
    return page(pathname, { ...options, mail: Boolean(options.mail), social: Object.keys(options.social) }) ?? new Response("no such page", { status: 404 });
  },
};
