# An app's own registration and sign-in, on Cloudflare

At [YT global](../ytglobal/README.md) a developer's users are the developer's: they register and sign in at the
developer's own sign-in, not at DBinvent's, and their cells join with its token. This sample is such a sign-in:
[Better Auth](https://better-auth.com) (MIT) on one Cloudflare Worker, its accounts in a D1 database.

- **Anyone may register**: email and password, GitHub, Google. Who may use your app is yours to decide; YT global
  filters its developers, never your users.
- **The app is one public client** (the code flow with PKCE, no secret). Its access tokens are for your tenant's
  gateway, live an hour and are renewed with a refresh token; asked for with a DPoP proof, a token is bound to the
  cell's key.
- **Nobody else registers a client** there, and sign-in and registration calls are limited per address.

| File | |
|---|---|
| [wrangler.toml](wrangler.toml) | the settings: your domain, the gateway, where the app takes its code back |
| [src/auth.mjs](src/auth.mjs) | the accounts, the signing key, the app's client |
| [src/worker.mjs](src/worker.mjs) | the Worker: `/api/auth/*`, the pages, `/setup` |
| [src/pages.mjs](src/pages.mjs) | register, sign in, the account (sign out, delete it), a forgotten password |
| [migrations/](migrations/) | the tables |
| [test/flow.test.mjs](test/flow.test.mjs) | the whole flow on your machine, no Cloudflare account needed |

## Try it here

Node 22 or later.

```sh
npm install
npm test                # registers a user, signs in, checks the token as the gateway does
npm run dev             # http://localhost:8787/register (.dev.vars: BETTER_AUTH_SECRET=..., SETUP_KEY=...)
```

## Put it on Cloudflare

Every `<...>` is yours. The address has to be on the domain of the Cloudflare account you linked at YT global
(`POST /v1/ytg/cloudflare`): a sign-in elsewhere, `workers.dev` included, is not taken.

1. **The database**: `npx wrangler login`, then `npx wrangler d1 create app-sign-in`; the id it prints goes into
   `wrangler.toml`.
2. **The settings**, in `wrangler.toml`: `BASE_URL` and `routes` (`https://<id.your-app.com>`), `DOOR` (your
   tenant's gateway, `https://<gateway host:port>`), `APP_REDIRECTS`, `APP_NAME`.
3. **The secrets**: `npx wrangler secret put BETTER_AUTH_SECRET` (`openssl rand -base64 32`) and
   `npx wrangler secret put SETUP_KEY` (`openssl rand -hex 32`). For GitHub or Google also their client id and
   secret, the callback registered there being `https://<id.your-app.com>/api/auth/callback/github` (or `/google`).
4. **Up**: `npm run deploy` (the tables, then the Worker).
5. **The app's client**, once - and again after a change of `APP_REDIRECTS`:

   ```sh
   curl -X POST -H "authorization: Bearer <SETUP_KEY>" https://<id.your-app.com>/setup
   ```

   It answers `issuer`, `jwks_url`, `client_id` and `resource`.
6. **Named at YT global**, for your tenant, with your developer's token:

   ```sh
   curl -X POST -H "authorization: Bearer <your token>" -H "content-type: application/json" \
     -d '{"issuer": "<issuer>", "jwks_url": "<jwks_url>"}' <YT global's API>/v1/ytg/tenants/<tenant id>/issuer
   ```

   From then on the gateway lets this sign-in's users into your database's cells, and nobody else's. The keys are
   read at that moment and again every five minutes: a changed signing key needs no call.
7. **Your tables opened to the cells**, one call each (`POST /v1/ytg/tenants/<tenant id>/tables`, the same token): say
   whose the rows are - `{"table": "public.notes", "owner_column": "user_id"}`, each user's cells get and write the rows
   that hold their user's id there (the token's `sub`) and no others; or `{"table": "public.prices", "shared": true}`,
   every user reads and writes all of them. A table named with neither is refused.

## The plan: Free or Paid

Cloudflare's Workers Free plan gives a request [10 ms of CPU](https://developers.cloudflare.com/workers/platform/limits/).
Hashing a password safely takes several times that, so on Free a registration by password may fail with Cloudflare's
error 1102. Two ways:

- **Free**: `PASSWORDS = "0"`, and GitHub, Google or both - their sign-in hashes nothing here.
- **Workers Paid**: passwords as they are. The mails (an address checked, a forgotten password) need it too:
  [Cloudflare Email Sending](https://developers.cloudflare.com/email-service/), the `send_email` part of
  `wrangler.toml`. Without them an address is taken as it is typed, and a forgotten password is not reset.

A paid Cloudflare account is one of the signs YT global takes for a company's, whose free tier is a month
([its terms](../ytglobal/README.md#the-terms-of-yt-global)).

## In the app

1. Open `https://<id.your-app.com>/api/auth/oauth2/authorize` in the user's browser with `response_type=code`,
   `client_id`, `redirect_uri` (one of `APP_REDIRECTS`), `scope=openid offline_access`, `state`, `code_challenge`,
   `code_challenge_method=S256` and `resource=https://<gateway host:port>`. A user who is not signed in registers or
   signs in there and comes back to the app with a `code`.
2. Exchange it at `/api/auth/oauth2/token` (`grant_type=authorization_code`, the same `resource`) for the access
   token and the refresh token.
3. Join the cell with it, and hand over each new one before the last expires. A user's first three devices join with
   nobody asked (another number: `cells_max` in `POST /v1/ytg/tenants/<tenant id>/users`); one more waits until you let
   it in, on the page "Users' devices" of YT global's control panel:

   ```sql
   SELECT yt_link('<gateway host:port>', 'SHA256:<root>', '<access token>');
   SELECT yt_access_token('<a newer one>');
   ```

The app's own etcd calls through the same gateway: [samples/gateway](../gateway/README.md).

## A user who misbehaves

A user whose cell or app tries what is not its own is banned on your tenant: its calls are refused, its rows held.
You see it in your database and lift it there, as its owner:

```sql
SELECT * FROM yt_sec.attempt ORDER BY id DESC;
SELECT yt_sec.state('<user id>');      -- none, watch, banned, lifted
SELECT yt_sec.unban('<user id>');
```

The user id is the account's `id` here, the token's `sub`.
