// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
// An app's own registration and sign-in, for its users' cells behind a YT global gateway: Better Auth with
//  - accounts: email and password, GitHub, Google - anyone may register, no filter;
//  - the JWT plugin, EdDSA (Ed25519): the keys at /api/auth/jwks, which your tenant's gateway checks tokens by;
//  - the OAuth provider: the app is one public client (PKCE, no secret), its access tokens for the gateway (their
//    audience), bound to the cell's key when the app sends a DPoP proof.
import { betterAuth } from "better-auth";
import { makeSignature } from "better-auth/crypto";
import { jwt } from "better-auth/plugins";
import { oauthProvider } from "@better-auth/oauth-provider";

/** Who registers the app's client (/setup): an account nobody signs in to - no password, no such domain */
const OPERATOR = "setup@app-sign-in.invalid";
const CLIENT = "app";

/**
 * @param {{database: any, baseURL: string, secret: string, appName?: string, passwords?: boolean,
 *   social?: Record<string, {clientId: string, clientSecret: string}>,
 *   mail?: (m: {to: string, subject: string, text: string}) => Promise<void>}} o
 */
export function makeAuth(o) {
  const operator = ({ user }) => user?.email === OPERATOR;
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
    // counted in the database: a Worker's memory is one of many
    rateLimit: { enabled: true, storage: "database" },
    advanced: { ipAddress: { ipAddressHeaders: ["cf-connecting-ip"] } },
    // the JWT plugin's session token: the OAuth provider's tokens are the ones the gateway takes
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
  const user = (await db.findUserByEmail(OPERATOR))?.user ?? await db.createUser({ email: OPERATOR, name: "setup", emailVerified: false });
  const session = await db.createSession(user.id);
  const value = encodeURIComponent(`${session.token}.${await makeSignature(session.token, ctx.secret)}`);
  return { headers: new Headers({ cookie: `${ctx.authCookies.sessionToken.name}=${value}` }), end: () => db.deleteSession(session.token) };
}

/**
 * The app's client and the gateway it asks tokens for; run again, the same client with the redirects given now.
 * @param {{door: string, redirects: string[]}} o
 * @returns {Promise<{client_id: string}>}
 */
export async function setUp(auth, { door, redirects }) {
  const ctx = await auth.$context;
  await auth.api.getJwks(); // the signing key made now: its public half is what you give YT global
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
        // the token a cell joins with is bound to no key yet: the cell makes its key at the join
        dpop_bound_access_tokens: false,
      } }));
    }
    if (!await ctx.adapter.findOne({ model: "oauthResource", where: [{ field: "identifier", value: door }] })) {
      await auth.api.adminCreateOAuthResource({ headers, body: { identifier: door, name: "the gateway" } });
      await auth.api.adminLinkClientResource({ headers, params: { identifier: door, client_id } });
    }
    return { client_id };
  } finally {
    await end();
  }
}
