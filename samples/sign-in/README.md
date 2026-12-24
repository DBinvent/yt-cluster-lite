# An app's own registration and sign-in, on Cloudflare

At [YT global](../ytglobal/README.md) a developer's users are the developer's: they register and sign in at the
developer's own sign-in, and YT global is told nothing of them. What it knows is the developer, by a certificate it made
for the developer's key. The developer signs each user's device a **session** under that certificate - a user's uuid, the
device's key, an hour at most - and the device joins and connects with it. This sample is such a sign-in:
[Better Auth](https://better-auth.com) (MIT) on one Cloudflare Worker, its accounts in a D1 database.

- **Anyone may register**: email and password, GitHub, Google. Who may use your app is yours to decide; YT global
  filters its developers, never your users.
- **The app is one public client** (the code flow with PKCE, no secret). Its access token is for this Worker's
  `/session` alone, which gives the user's device its session.
- **The certificate renews itself**: it lasts 90 days, and a month before its end the Worker asks for the next one with
  its key alone.
- **Nobody else registers a client** there, and sign-in and registration calls are limited per address.

| File | |
|---|---|
| [src/session.mjs](src/session.mjs) | your key, its certificate's request and renewal, the sessions: WebCrypto alone, to take into a sign-in you have already |
| [src/developer.mjs](src/developer.mjs) | your developer's file, its certificate renewed |
| [wrangler.toml](wrangler.toml) | the settings: your domain, where the app takes its code back |
| [src/auth.mjs](src/auth.mjs) | the accounts, the app's client |
| [src/worker.mjs](src/worker.mjs) | the Worker: `/api/auth/*`, the pages, `/session`, `/setup` |
| [src/pages.mjs](src/pages.mjs) | register, sign in, the account (sign out, delete it), a forgotten password |
| [migrations/](migrations/) | the tables |
| [nick.sql](nick.sql), [nick.py](nick.py) | nicks approved by your own Python function in the database |
| [test/flow.test.mjs](test/flow.test.mjs) | the whole flow on your machine, no Cloudflare account needed |

## Try it here

Node 22 or later, and `openssl`.

```sh
npm install
npm test                # registers a user, signs in, checks its device's session as the gateway does
npm run dev             # http://localhost:8787/register (.dev.vars: BETTER_AUTH_SECRET=..., SETUP_KEY=..., YTG_DEVELOPER=...)
```

## Put it on Cloudflare

Every `<...>` is yours.

1. **Your developer's file**: in YT global's dash, on your database, "Certificate". Your browser makes the key and sends
   its public half alone; the file it hands you holds the key, the certificate, your door's address and its root. Keep
   it as you keep a password: whoever has it signs in as any of your users. Lost or stolen: "Replace" there, and
   nothing signed with the old key is taken any more.
2. **The database**: `npx wrangler login`, then `npx wrangler d1 create app-sign-in`; the id it prints goes into
   `wrangler.toml`.
3. **The settings**, in `wrangler.toml`: `BASE_URL` and `routes` (`https://<id.your-app.com>`), `APP_REDIRECTS`,
   `APP_NAME`.
4. **The secrets**: `npx wrangler secret put YTG_DEVELOPER < <the file>`, `npx wrangler secret put BETTER_AUTH_SECRET`
   (`openssl rand -base64 32`) and `npx wrangler secret put SETUP_KEY` (`openssl rand -hex 32`). For GitHub or Google
   also their client id and secret, the callback registered there being
   `https://<id.your-app.com>/api/auth/callback/github` (or `/google`).
5. **Up**: `npm run deploy` (the tables, then the Worker).
6. **The app's client**, once - and again after a change of `APP_REDIRECTS`:

   ```sh
   curl -X POST -H "authorization: Bearer <SETUP_KEY>" https://<id.your-app.com>/setup
   ```

   It answers `issuer`, `client_id`, `resource` and the certificate in use.
7. **Your tables opened to the devices**, in the dash, each once: say whose the rows are. With an owner column
   (`user_id`), each user's devices get and write the rows that hold their user's uuid there and no others; shared,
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
   `code_challenge_method=S256` and `resource=https://<id.your-app.com>/session`. A user who is not signed in registers
   or signs in there and comes back to the app with a `code`.
2. Exchange it at `/api/auth/oauth2/token` (`grant_type=authorization_code`, the same `resource`) for the access
   token and the refresh token.
3. Ask the device's key, and a session for it. The key is made on the first call and stays on the device:

   ```sql
   SELECT yt_cell_key();   -- the key's thumbprint, 43 characters
   ```

   `POST https://<id.your-app.com>/session` with `authorization: Bearer <access token>` and `{"jkt": "<it>"}` answers
   `session`, `door`, `root`, `db`, `user` and `expires_in`.
4. Join with it, and hand over each new one before the last expires. A user's first three devices join with nobody
   asked; one more waits until you let it in, on the page "Users' devices" of YT global's control panel:

   ```sql
   INSERT OR REPLACE INTO yt_config (name, module, value) VALUES ('cluster_db', 'L', '<db>');
   SELECT yt_link('http://<door>', '<root>', '<session>');
   SELECT yt_access_token('<a newer one>');
   ```

The app's own etcd calls through the same gateway: [samples/gateway](../gateway/README.md).

## Your own sign-in instead

Keep the one you have, and give its signed-in users sessions with [src/session.mjs](src/session.mjs):
`session(dev, {user, jkt, nick})`. The user is a uuid of yours, always the same for one user: YT global tells users apart
by it, and your owner columns hold it. In another language, the session is a JWS (`ES256`):

```
header  {"alg": "ES256", "typ": "yt-session+jwt", "x5c": ["<your certificate, DER in base64>"]}
claims  {"aud": "<audience of your file>", "sub": "<the user's uuid>", "nick": "<if any>",
         "cnf": {"jkt": "<the device's key>"}, "iat": <now>, "exp": <iat + 3600 at most>}
```

## Nicks

A nick in the session is a name beside the device, for you to read, and nothing goes by it. Nicks your users choose
themselves are a table's: [nick.sql](nick.sql) makes it, opened to the devices by its owner column, and
[nick.py](nick.py) - your function, kept in the control panel for `public.profile` - approves each one: one user a nick,
and any rule of yours. Its answer comes down to the user's own row. A function you keep is in force within a minute; a
nick asked for before that is answered with the next one that anybody asks for.

## A user who misbehaves

A user whose device or app tries what is not its own is banned on your database: its calls are refused, its rows held.
You see it in your database and lift it there, as its owner:

```sql
SELECT * FROM yt_sec.attempt ORDER BY id DESC;
SELECT yt_sec.state('<user id>');      -- none, watch, banned, lifted
SELECT yt_sec.unban('<user id>');
```

The user id is the account's `id` here, the session's `sub`.
