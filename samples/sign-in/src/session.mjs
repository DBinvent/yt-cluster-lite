// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
// Your side of YT global in one file: your key, the certificate YT global makes for it, and the sessions you sign
// for your users' devices. WebCrypto alone, no package: a Worker, Node 22 and a browser run it as it is.
//
// `dev`, a developer's file, as YT global's dash hands it to you:
//   {"key": <your private key, a P-256 JWK>, "certificate": "<PEM>", "serial", "not_after",
//    "db": "a_...", "audience": "<your door's name>", "door": "<host:port>", "root": "SHA256:..."}
// The key is yours alone: YT global never had it and cannot make it again.
const ALG = { name: "ECDSA", namedCurve: "P-256" };
const SIGN = { name: "ECDSA", hash: "SHA-256" };
const text = new TextEncoder();
/** The longest a session lives, seconds */
export const LONGEST = 3600;

const base64 = (b) => btoa(String.fromCharCode(...new Uint8Array(b)));
const b64url = (b) => base64(b).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
const part = (v) => b64url(text.encode(JSON.stringify(v)));
const now = () => Math.floor(Date.now() / 1000);
const sha256 = (b) => crypto.subtle.digest("SHA-256", b);
const publicOf = ({ kty, crv, x, y }) => ({ kty, crv, x, y });
/** A PEM certificate's bytes, in base64 */
const derOf = (pem) => pem.replace(/-----[A-Z ]+-----/g, "").replace(/\s/g, "");

async function jws(key, header, claims) {
  const signed = `${part({ alg: "ES256", ...header })}.${part(claims)}`;
  const k = await crypto.subtle.importKey("jwk", { ...publicOf(key), d: key.d }, ALG, false, ["sign"]);
  return `${signed}.${b64url(await crypto.subtle.sign(SIGN, k, text.encode(signed)))}`;
}

/** A new private key, as a JWK */
export async function newKey() {
  const { privateKey } = await crypto.subtle.generateKey(ALG, true, ["sign", "verify"]);
  const { kty, crv, x, y, d } = await crypto.subtle.exportKey("jwk", privateKey);
  return { kty, crv, x, y, d };
}

/** A key's thumbprint (RFC 7638): what `SELECT yt_cell_key()` answers on a device, for its own key */
export const thumbprint = async ({ kty, crv, x, y }) => b64url(await sha256(text.encode(JSON.stringify({ crv, kty, x, y }))));

/** What asks for the first certificate of `key` for the database `db` (good for 5 minutes) */
export const certificateRequest = (key, db) => jws(key, { typ: "yt-cert+jwt", jwk: publicOf(key) }, { aud: db, iat: now() });

/** What renews the certificate of `dev`, signed by its key; with `next`, a new key, the new one is that key's */
export async function certificateRenewal(dev, next) {
  const x5t = b64url(await sha256(Uint8Array.from(atob(derOf(dev.certificate)), (c) => c.charCodeAt(0))));
  return jws(dev.key, { typ: "yt-renew+jwt", "x5t#S256": x5t },
    { aud: dev.db, iat: now(), ...(next && { request: await certificateRequest(next, dev.db) }) });
}

/** Whether the door takes `n` as a nick: 1 to 64 characters, no control ones, no space around it */
export const nickOk = (n) => [...n].length <= 64 && n.trim() === n && n !== "" && !/\p{Cc}/u.test(n);

/**
 * A session for one device of one of your users: what `yt_link` and `yt_access_token` take there.
 * @param {{user: string, jkt: string, nick?: string, seconds?: number}} s the user - a uuid, whose is yours alone
 *   to know; the device's key, as `SELECT yt_cell_key()` answers it; a name to show, if you have one
 */
export function session(dev, { user, jkt, nick, seconds = LONGEST }) {
  if (!/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(user)) throw new TypeError("the user is not a uuid in lower case");
  if (!/^[A-Za-z0-9_-]{43}$/.test(jkt)) throw new TypeError("jkt is not a key's thumbprint");
  if (nick && !nickOk(nick)) throw new TypeError("the nick is not 1 to 64 characters");
  const iat = now();
  return jws(dev.key, { typ: "yt-session+jwt", x5c: [derOf(dev.certificate)] },
    { aud: dev.audience, sub: user, ...(nick && { nick }), cnf: { jkt }, iat, exp: iat + Math.min(seconds, LONGEST) });
}
