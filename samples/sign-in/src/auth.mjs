// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
// An app's own registration and sign-in, for its users' devices behind a YT global gateway: Better Auth with
//  - accounts: email and password, GitHub, Google - anyone may register, no filter; a user's id is a uuid;
//  - the OAuth provider: the app is one public client (PKCE, no secret), its access tokens for this Worker's
//    /session (their audience), which gives a device its session (worker.mjs).
import { betterAuth } from "better-auth";
import { APIError } from "better-auth/api";
import { makeSignature } from "better-auth/crypto";
import { jwt } from "better-auth/plugins";
import { oauthProvider } from "@better-auth/oauth-provider";

/** Whose the app's client is (/setup): an account made there alone, which nobody signs in to */
const OPERATOR = "setup@app-sign-in.invalid";
const CLIENT = "app";
/** The sessions of the /setup that runs now: they alone register a client, whatever an account's address is */
const running = new Set();
/** The name of the account that /setup makes now: any other with its address is refused */
let making = null;

/**
 * @param {{database: any, baseURL: string, secret: string, appName?: string, passwords?: boolean,
 *   social?: Record<string, {clientId: string, clientSecret: string}>,
 *   mail?: (m: {to: string, subject: string, text: string}) => Promise<void>}} o
 */
export function makeAuth(o) {
  const operator = ({ session }) => running.has(session?.token);
  return betterAuth({
    appName: o.appName,
    database: o.database,
    baseURL: o.baseURL,
    secret: o.secret,
    emailAndPassword: {
      enabled: o.passwords !== false,
      minPasswordLength: 10,
      requireEmailVerification: Boolean(o.mail),
      ...(o.mail && { sendResetPassword: ({ user, url }) => o.mail({ to: user.email, subject: `${o.appName}: a new password`,
        text: `Set a new password: ${url}\n\nYou did not ask for it: leave this mail, nothing changes.` }) }),
    },
    ...(o.mail && { emailVerification: { sendOnSignUp: true, sendOnSignIn: true, autoSignInAfterVerification: true,
      sendVerificationEmail: ({ user, url }) => o.mail({ to: user.email, subject: `${o.appName}: your address`,
        text: `Confirm that this address is yours: ${url}` }) } }),
    socialProviders: o.social ?? {},
    user: { deleteUser: { enabled: true } },
    databaseHooks: { user: { create: { before: async (user) => {
      if (user.email?.trim().toLowerCase() === OPERATOR && !(making && user.name === making)) throw new APIError("UNPROCESSABLE_ENTITY", { message: "not an address" });
    } } } },
    // counted in the database: a Worker's memory is one of many
    rateLimit: { enabled: true, storage: "database" },
    advanced: { ipAddress: { ipAddressHeaders: ["cf-connecting-ip"] }, database: { generateId: () => crypto.randomUUID() } },
    // the JWT plugin's session token: the OAuth provider's tokens are the ones /session takes
    disabledPaths: ["/token"],
    plugins: [
      jwt({ jwks: { keyPairConfig: { alg: "EdDSA", crv: "Ed25519" } } }),
      oauthProvider({
        loginPage: "/sign-in",
        consentPage: "/consent",
        // the provider's default lets any signed-in user register a client of its own
        clientPrivileges: operator,
        resourcePrivileges: operator,
      }),
    ],
  });
}

/** The operator's session, as its request's headers */
async function operatorHeaders(ctx) {
  const db = ctx.internalAdapter;
  const found = await db.findUserByEmail(OPERATOR, { includeAccounts: true });
  // one with a password or a provider is somebody's, registered before this was refused
  if (found?.accounts?.length) throw new Error(`somebody registered ${OPERATOR}: delete that user and its clients, then run it again`);
  making = `setup ${crypto.randomUUID()}`;
  const user = found?.user ?? await db.createUser({ email: OPERATOR, name: making, emailVerified: false }).finally(() => { making = null; });
  const session = await db.createSession(user.id);
  running.add(session.token);
  const value = encodeURIComponent(`${session.token}.${await makeSignature(session.token, ctx.secret)}`);
  return { headers: new Headers({ cookie: `${ctx.authCookies.sessionToken.name}=${value}` }), end: () => { running.delete(session.token); return db.deleteSession(session.token); } };
}

/**
 * The app's client and what it asks tokens for; run again, the same client with the redirects given now.
 * @param {{resource: string, redirects: string[]}} o
 * @returns {Promise<{client_id: string}>}
 */
export async function setUp(auth, { resource, redirects }) {
  const ctx = await auth.$context;
  const byName = [{ field: "name", value: CLIENT }];
  const { headers, end } = await operatorHeaders(ctx);
  try {
    let client_id = (await ctx.adapter.findOne({ model: "oauthClient", where: byName }))?.clientId;
    if (client_id) {
      await ctx.adapter.update({ model: "oauthClient", where: byName, update: { redirectUris: redirects } });
    } else {
      ({ client_id } = await auth.api.adminCreateOAuthClient({ headers, body: {
        client_name: CLIENT, redirect_uris: redirects, application_type: "native", token_endpoint_auth_method: "none",
        grant_types: ["authorization_code", "refresh_token"], response_types: ["code"], skip_consent: true,
        dpop_bound_access_tokens: false,
      } }));
    }
    if (!await ctx.adapter.findOne({ model: "oauthResource", where: [{ field: "identifier", value: resource }] })) {
      await auth.api.adminCreateOAuthResource({ headers, body: { identifier: resource, name: "the devices' sessions" } });
      await auth.api.adminLinkClientResource({ headers, params: { identifier: resource, client_id } });
    }
    return { client_id };
  } finally {
    await end();
  }
}
