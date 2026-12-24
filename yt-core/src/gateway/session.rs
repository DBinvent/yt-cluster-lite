// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
//! [dev-cert] A user's session, signed by the user's developer (gateway.md "The developers' sessions").
//!
//! The door knows developers, not users. A developer holds a certificate for the key it signs with, made by the CA
//! the door is given (`--dev-ca`), for one database: the URI `urn:yt:db:<database>` in it. The developer signs its
//! users in however it likes and gives each a session: a JWS with that certificate in its header.
//!
//! | header | |
//! |---|---|
//! | `alg` | `ES256` (P-256) or `EdDSA` (Ed25519): the certificate's key |
//! | `typ` | `yt-session+jwt` |
//! | `x5c` | one certificate, DER in base64 |
//!
//! | claim | |
//! |---|---|
//! | `aud` | this door |
//! | `sub` | the user: a uuid in its usual form, lower case. Whose it is, the developer alone knows |
//! | `nick` | a name to show, when the developer gives one |
//! | `cnf.jkt` | the thumbprint of the device's key: the session is of no use to another |
//! | `iat`, `exp` | an hour apart at most |
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::time::SystemTime;

use base64::Engine;
use openssl::asn1::Asn1Time;
use openssl::x509::{X509, X509VerifyResult};
use serde_json::Value;

use crate::dpop::Jws;

/// the header's `typ`: no other token of the developer's key is taken for a session
pub const TYP: &str = "yt-session+jwt";
/// the longest a session lives, seconds
pub const MAX_LIFE: i64 = 3600;
/// how far two clocks may be apart, seconds
const SKEW: i64 = 5;
/// what a certificate names its database with
pub const DB_URI: &str = "urn:yt:db:";
/// the longest certificate read, bytes
const MAX_CERT: usize = 4096;
/// the longest nick, characters
pub const MAX_NICK: usize = 64;

/// What a session that holds says
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Session {
	/// the database its developer's certificate is for
	pub db: String,
	/// that certificate's serial number
	pub serial: u64,
	pub sub: String,
	pub nick: Option<String>,
	pub exp: i64,
	pub jkt: String,
}

/// A developer's certificate: made by one of `cas`, in its dates, for one database -> its database, its serial number
fn developer(cert: &X509, cas: &[X509], now: i64) -> Result<(String, u64), String> {
	let e = |e: openssl::error::ErrorStack| format!("certificate: {e}");
	let at = Asn1Time::from_unix(now).map_err(e)?;
	let current = |c: &X509| -> Result<bool, String> {
		Ok(c.not_before().compare(&at).map_err(e)?.is_le() && c.not_after().compare(&at).map_err(e)?.is_gt())
	};
	let mut made = false;
	for ca in cas {
		if ca.issued(cert) == X509VerifyResult::OK && cert.verify(&*ca.public_key().map_err(e)?).unwrap_or(false) && current(ca)? {
			made = true;
			break;
		}
	}
	if !made {
		return Err("certificate: not made by this door's CA for developers".to_string());
	}
	if !current(cert)? {
		return Err("certificate: not in its dates, the developer renews it".to_string());
	}
	let uris: Vec<String> = cert.subject_alt_names().map(|n| n.iter().filter_map(|n| n.uri().map(str::to_string)).collect()).unwrap_or_default();
	let db = match uris.as_slice() {
		[one] => one.strip_prefix(DB_URI).filter(|d| db_ok(d)),
		_ => None,
	}.ok_or("certificate: it names no database")?;
	let serial = cert.serial_number().to_bn().and_then(|n| n.to_dec_str()).map_err(e)?.parse::<u64>()
		.map_err(|_| "certificate: its serial number is no number of 64 bits".to_string())?;
	Ok((db.to_string(), serial))
}

fn db_ok(s: &str) -> bool {
	(1..=63).contains(&s.len()) && s.bytes().all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'_')
}

/// a uuid in its one usual form: another spelling of it would be another user
fn uuid_ok(s: &str) -> bool {
	yt_core_proto::uuid::Uuid::parse_str(s).is_ok_and(|u| u.hyphenated().to_string() == s)
}

/// A session checked at `now` (unix seconds) for the door `audience`, its developer's certificate by `cas`
pub fn check(token: &str, cas: &[X509], audience: &str, now: i64) -> Result<Session, String> {
	let jws = Jws::parse(token).map_err(|e| format!("session: {e}"))?;
	if jws.header.get("typ").and_then(|v| v.as_str()) != Some(TYP) {
		return Err(format!("session: typ is not {TYP}"));
	}
	let der = match jws.header.get("x5c").and_then(|v| v.as_array()).map(Vec::as_slice) {
		Some([Value::String(one)]) if one.len() <= MAX_CERT * 4 / 3 + 4 => {
			base64::engine::general_purpose::STANDARD.decode(one).map_err(|e| format!("session: x5c: {e}"))?
		}
		_ => return Err("session: x5c holds the developer's certificate, that one alone".to_string()),
	};
	let cert = X509::from_der(&der).map_err(|_| "session: x5c is no certificate".to_string())?;
	let (db, serial) = developer(&cert, cas, now).map_err(|e| format!("session: {e}"))?;
	let key = cert.public_key().map_err(|e| format!("session: certificate: {e}"))?;
	jws.verify(&key).map_err(|e| format!("session: {e}"))?;

	if !super::token::for_audience(&jws, audience) {
		return Err("session: not for this door (aud)".to_string());
	}
	let (iat, exp) = (jws.int_claim("iat").ok_or("session: no iat")?, jws.int_claim("exp").ok_or("session: no exp")?);
	if exp.saturating_add(SKEW) <= now {
		return Err("session: expired".to_string());
	}
	if iat > now + SKEW || jws.int_claim("nbf").is_some_and(|n| n > now + SKEW) {
		return Err("session: not valid yet".to_string());
	}
	if exp.saturating_sub(iat) > MAX_LIFE {
		return Err(format!("session: longer than {MAX_LIFE} s"));
	}
	let sub = jws.str_claim("sub").filter(|s| uuid_ok(s)).ok_or("session: its sub is no user's uuid, lower case")?.to_string();
	let nick = match jws.claims.get("nick") {
		None | Some(Value::Null) => None,
		Some(Value::String(n)) if (1..=MAX_NICK).contains(&n.chars().count()) && !n.chars().any(char::is_control) && n.trim() == n => Some(n.clone()),
		Some(_) => return Err(format!("session: its nick is not 1 to {MAX_NICK} characters")),
	};
	let jkt = jws.claims.get("cnf").and_then(|c| c.get("jkt")).and_then(|j| j.as_str()).filter(|j| !j.is_empty())
		.ok_or("session: bound to no device's key (cnf.jkt)")?.to_string();
	Ok(Session { db, serial, sub, nick, exp, jkt })
}

type Held = (SystemTime, Arc<Vec<X509>>);

/// The developers' CAs, a PEM file: read again when it changes, several while one replaces another
pub struct CaFile {
	path: PathBuf,
	held: Mutex<Option<Held>>,
}

impl CaFile {
	pub fn new(path: PathBuf) -> CaFile {
		CaFile { path, held: Mutex::new(None) }
	}

	/// The CAs now; a file that does not read keeps the ones before (none before: the error)
	pub fn cas(&self) -> Result<Arc<Vec<X509>>, String> {
		let e = |e: &dyn std::fmt::Display| format!("dev-ca {}: {e}", self.path.display());
		let mut held = self.held.lock().unwrap_or_else(|e| e.into_inner());
		let read = std::fs::metadata(&self.path).and_then(|m| m.modified()).map_err(|x| e(&x)).and_then(|at| {
			if let Some((_, c)) = held.as_ref().filter(|(t, _)| *t == at) {
				return Ok((at, c.clone()));
			}
			let pem = std::fs::read(&self.path).map_err(|x| e(&x))?;
			let cas = X509::stack_from_pem(&pem).map_err(|x| e(&x))?;
			if cas.is_empty() { Err(e(&"no certificate in it")) } else { Ok((at, Arc::new(cas))) }
		});
		match read {
			Ok(h) => {
				*held = Some(h.clone());
				Ok(h.1)
			}
			Err(why) => held.as_ref().map(|(_, c)| c.clone()).ok_or(why),
		}
	}
}

#[cfg(test)]
#[path = "session_test.rs"]
pub(crate) mod tests;
