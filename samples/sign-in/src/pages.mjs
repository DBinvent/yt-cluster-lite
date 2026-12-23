// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
// The pages: register, sign in, the account, a forgotten password. The app sends its user to /api/auth/oauth2/authorize;
// Better Auth sends one who is not signed in here with the app's request signed in the address - each call hands it
// back (`oauth_query`), and the answer names where to go on: the app, with its code.
const NAMES = { github: "GitHub", google: "Google" };
const esc = (s) => s.replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);

const STYLE = `:root{color-scheme:light dark}body{font:16px/1.5 system-ui,sans-serif;max-width:22rem;margin:12vh auto;padding:0 1rem}
label{display:block;margin:.8rem 0}input,button{font:inherit;width:100%;box-sizing:border-box;padding:.55rem;margin-top:.25rem}#said{min-height:1.5em}`;

const SCRIPT = `
const q = location.search.slice(1), app = new URLSearchParams(q).has("sig");
const said = document.getElementById("said");
async function call(path, body, done) {
  said.textContent = "";
  const r = await fetch("/api/auth" + path, { method: "POST", headers: { "content-type": "application/json" },
    body: JSON.stringify(app ? { ...body, oauth_query: q } : body) });
  const d = await r.json().catch(() => ({}));
  if (!r.ok) { said.textContent = d.message || d.error_description || "Refused (" + r.status + ")"; return; }
  if (d?.url) location.href = d.url; else if (done) said.textContent = done; else location.href = "/account";
}
for (const a of document.querySelectorAll("a[data-keep]")) a.search = location.search;
for (const f of document.querySelectorAll("form")) f.addEventListener("submit", (e) => {
  e.preventDefault();
  const body = Object.fromEntries(new FormData(f));
  if ("name" in f.dataset) body.name = body.email;
  if ("accept" in f.dataset) body.accept = e.submitter.value === "yes";
  if ("token" in f.dataset) body.token = new URLSearchParams(q).get("token");
  call(f.dataset.path, body, f.dataset.done);
});
for (const b of document.querySelectorAll("button[data-social]")) b.addEventListener("click", () =>
  call("/sign-in/social", { provider: b.dataset.social, callbackURL: "/account", errorCallbackURL: "/sign-in" }));
const who = document.getElementById("who");
if (who) fetch("/api/auth/get-session").then((r) => r.json()).then((s) => {
  if (s?.user) who.textContent = s.user.email; else location.href = "/sign-in";
});`;

const EMAIL = `<label>Email<input name="email" type="email" autocomplete="email" required></label>`;
const password = (use) => `<label>Password<input name="password" type="password" autocomplete="${use}" minlength="10" required></label>`;

function body(path, o) {
  const social = o.social.map((s) => `<p><button data-social="${s}">Continue with ${NAMES[s]}</button></p>`).join("");
  const check = o.mail ? ` data-done="Open the link in the mail we sent you."` : "";
  switch (path) {
    case "/sign-in": return ["Sign in", (o.passwords ? `<form data-path="/sign-in/email">${EMAIL}${password("current-password")}<button>Sign in</button></form>` : "")
      + social + (o.passwords ? `<p><a data-keep href="/register">Register</a>${o.mail ? ` · <a href="/forgot">Forgotten password</a>` : ""}</p>` : "")];
    case "/register": return ["Register", (o.passwords ? `<form data-path="/sign-up/email" data-name${check}>${EMAIL}${password("new-password")}<button>Register</button></form>` : "")
      + social + `<p><a data-keep href="/sign-in">Sign in</a></p>`];
    case "/account": return ["Your account", `<p id="who"></p><form data-path="/sign-out" data-done="Signed out."><button>Sign out</button></form>
      <form data-path="/delete-user" data-done="Deleted.">${o.passwords ? password("current-password") : ""}<button>Delete the account</button></form>`];
    case "/consent": return ["Allow the app?", `<form data-path="/oauth2/consent" data-accept><button value="yes">Allow</button><button value="no">Refuse</button></form>`];
    case "/forgot": return o.mail && ["Forgotten password", `<form data-path="/request-password-reset" data-done="Open the link in the mail we sent you.">${EMAIL}
      <input type="hidden" name="redirectTo" value="/reset"><button>Send the link</button></form>`];
    case "/reset": return o.mail && ["A new password", `<form data-path="/reset-password" data-token data-done="Set: sign in with it.">
      ${password("new-password").replace('name="password"', 'name="newPassword"')}<button>Set it</button></form><p><a href="/sign-in">Sign in</a></p>`];
    case "/": return body("/account", o);
  }
}

/** The page at `path`, or nothing: `o` {appName, passwords, mail, social} */
export function page(path, o) {
  const b = body(path, o);
  if (!b) return undefined;
  const nonce = crypto.randomUUID();
  const html = `<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<title>${esc(o.appName)}: ${b[0]}</title><style nonce="${nonce}">${STYLE}</style>
<h1>${esc(o.appName)}</h1><h2>${b[0]}</h2>${b[1]}<p id="said" role="status"></p><script nonce="${nonce}">${SCRIPT}</script></html>`;
  return new Response(html, { headers: { "content-type": "text/html; charset=utf-8", "cache-control": "no-store", "referrer-policy": "no-referrer",
    "content-security-policy": `default-src 'none'; style-src 'nonce-${nonce}'; script-src 'nonce-${nonce}'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'` } });
}
