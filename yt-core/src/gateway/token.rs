// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
//! [gateway] The user's access token: `yt-global-id`'s, checked against its published keys (a
//! JWKS file, read again when it changes), its issuer, this door's audience and its expiry.
use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::Mutex;
use std::time::SystemTime;

use openssl::pkey::{PKey, Public};
use serde_json::Value;

use crate::dpop::{public_of_jwk, Jws};

/// What a token that holds says
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Claims {
	pub sub: String,
	/// the user's organization: the claim the door is told (`org` unless set)
	pub org: String,
	pub exp: i64,
	/// `cnf.jkt`: the key the token is bound to, when its issuer binds it
	pub jkt: Option<String>,
}

/// The published keys, by `kid` (a key with none under "")
pub struct Keys {
	keys: HashMap<String, PKey<Public>>,
}

impl Keys {
	/// A JWKS document's keys: EC P-256, RSA and Ed25519, each `use` `sig` or none
	pub fn parse(jwks: &str) -> Result<Keys, String> {
		let doc: Value = serde_json::from_str(jwks).map_err(|e| format!("jwks: {e}"))?;
		let list = doc.get("keys").and_then(|k| k.as_array()).ok_or("jwks: no keys")?;
		let mut keys = HashMap::new();
		for k in list {
			if k.get("use").and_then(|u| u.as_str()).is_some_and(|u| u != "sig") {
				continue;
			}
			let kid = k.get("kid").and_then(|v| v.as_str()).unwrap_or("").to_string();
			keys.insert(kid, public_of_jwk(k)?);
		}
		if keys.is_empty() {
			return Err("jwks: no signing key".to_string());
		}
		Ok(Keys { keys })
	}

	fn key(&self, kid: &str) -> Option<&PKey<Public>> {
		self.keys.get(kid).or_else(|| if self.keys.len() == 1 { self.keys.values().next() } else { None })
	}
}

/// How a token is checked: its issuer, this door's audience, the organization's claim
#[derive(Debug, Clone)]
pub struct Rules {
	pub issuer: String,
	pub audience: String,
	pub org_claim: String,
}

/// A token checked at `now` (unix seconds): its signature by a key of `keys` (its `kid`'s), `iss`,
/// `aud` (a string or a list holding it), `exp` ahead (5 s of skew), `nbf` passed, `sub` and the
/// organization set
pub fn check(token: &str, keys: &Keys, rules: &Rules, now: i64) -> Result<Claims, String> {
	check_with(token, keys, &rules.issuer, &rules.audience, Some(&rules.org_claim), now)
}

/// [tenant-issuer] A token of a tenant's own sign-in (its developer's): checked as `check` does against that
/// issuer and its keys, with no organization asked - the issuer is the tenant's own; `org` empty
pub fn check_own(token: &str, keys: &Keys, issuer: &str, audience: &str, now: i64) -> Result<Claims, String> {
	check_with(token, keys, issuer, audience, None, now)
}

/// A subject that may be a cell's user, as the node takes it: `*` is the database's own backend, `:` and `/` part its
/// names in the keys
fn subject_ok(s: &str) -> bool {
	(1..=255).contains(&s.len()) && s.bytes().all(|b| b.is_ascii_graphic() && !matches!(b, b':' | b'/' | b'*'))
}

/// Whether `aud` - a string, or a list holding it - is this door
pub(crate) fn for_audience(jws: &Jws, audience: &str) -> bool {
	match jws.claims.get("aud") {
		Some(Value::String(a)) => *a == audience,
		Some(Value::Array(l)) => l.iter().any(|a| a.as_str() == Some(audience)),
		_ => false,
	}
}

fn check_with(token: &str, keys: &Keys, issuer: &str, audience: &str, org_claim: Option<&str>, now: i64) -> Result<Claims, String> {
	let jws = Jws::parse(token).map_err(|e| format!("token: {e}"))?;
	let kid = jws.header.get("kid").and_then(|v| v.as_str()).unwrap_or("");
	let key = keys.key(kid).ok_or_else(|| format!("token: no published key {kid:?}"))?;
	jws.verify(key).map_err(|e| format!("token: {e}"))?;
	if jws.str_claim("iss") != Some(issuer) {
		return Err("token: another issuer".to_string());
	}
	if !for_audience(&jws, audience) {
		return Err("token: not for this door (aud)".to_string());
	}
	let exp = jws.int_claim("exp").ok_or("token: no exp")?;
	if exp + 5 <= now {
		return Err("token: expired".to_string());
	}
	if jws.int_claim("nbf").is_some_and(|n| n > now + 5) {
		return Err("token: not valid yet".to_string());
	}
	let sub = jws.str_claim("sub").filter(|s| !s.is_empty()).ok_or("token: no sub")?.to_string();
	if !subject_ok(&sub) {
		return Err("token: its sub is no user's: 1 to 255 printable ASCII characters, none of : / *".into());
	}
	let org = match org_claim {
		Some(name) => jws.claims.get(name).and_then(|v| match v {
			Value::String(s) => Some(s.clone()),
			Value::Number(n) => Some(n.to_string()),
			_ => None,
		}).filter(|o| !o.is_empty()).ok_or_else(|| format!("token: no {name}"))?,
		None => String::new(),
	};
	let jkt = jws.claims.get("cnf").and_then(|c| c.get("jkt")).and_then(|j| j.as_str()).map(str::to_string);
	Ok(Claims { sub, org, exp, jkt })
}

/// The keys of a JWKS file, read again when the file changes
pub struct KeyFile {
	path: PathBuf,
	held: Mutex<Option<(SystemTime, std::sync::Arc<Keys>)>>,
}

impl KeyFile {
	pub fn new(path: PathBuf) -> KeyFile {
		KeyFile { path, held: Mutex::new(None) }
	}

	/// The keys now: the file's, read again when its time moved; one that does not read keeps the
	/// keys before (none before: the error)
	pub fn keys(&self) -> Result<std::sync::Arc<Keys>, String> {
		let modified = std::fs::metadata(&self.path).and_then(|m| m.modified())
			.map_err(|e| format!("jwks {}: {e}", self.path.display()));
		let mut held = self.held.lock().unwrap_or_else(|e| e.into_inner());
		if let (Ok(m), Some((at, k))) = (&modified, held.as_ref())
			&& m == at {
				return Ok(k.clone());
			}
		let read = modified.and_then(|m| {
			let text = std::fs::read_to_string(&self.path).map_err(|e| format!("jwks {}: {e}", self.path.display()))?;
			Ok((m, std::sync::Arc::new(Keys::parse(&text)?)))
		});
		match read {
			Ok((m, k)) => {
				*held = Some((m, k.clone()));
				Ok(k)
			}
			Err(e) => held.as_ref().map(|(_, k)| k.clone()).ok_or(e),
		}
	}
}
