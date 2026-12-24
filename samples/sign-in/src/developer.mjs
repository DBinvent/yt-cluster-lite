// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
// Your developer's file (the secret YTG_DEVELOPER, as the dash hands it to you) and its certificate, renewed before it
// ends: the key stays in the secret, the renewed certificate - no secret - in the table `developer`.
import { certificateRenewal, thumbprint } from "./session.mjs";

/** Days before its end that a certificate is renewed */
const AHEAD = 30;

/** The file, with the newest certificate of its key */
export async function developer(env) {
  const file = JSON.parse(env.YTG_DEVELOPER);
  const row = await env.DB.prepare("SELECT value FROM developer WHERE jkt = ?").bind(await thumbprint(file.key)).first();
  const kept = row ? JSON.parse(row.value) : undefined;
  return kept && kept.serial > file.serial ? { ...file, ...kept } : file;
}

/** Renews the certificate when its end is near: true when it did. Run every day (wrangler.toml, `crons`) */
export async function renew(env) {
  const dev = await developer(env);
  if (Date.parse(dev.not_after) - Date.now() > AHEAD * 86400e3) return false;
  const r = await fetch(`${dev.api}/v1/ytg/certificate/renew`, { method: "POST", headers: { "content-type": "application/json" },
    body: JSON.stringify({ renewal: await certificateRenewal(dev) }) });
  const next = await r.json().catch(() => ({}));
  // refused: it ended, you replaced it, or your account is blocked - a new file from the dash
  if (!r.ok) throw new Error(`the certificate was not renewed: ${r.status} ${next.error ?? ""}`);
  await env.DB.prepare("INSERT INTO developer (jkt, value) VALUES (?, ?) ON CONFLICT (jkt) DO UPDATE SET value = excluded.value")
    .bind(await thumbprint(dev.key), JSON.stringify(next)).run();
  return true;
}
