// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
//! [ukey] A cell's user's session keys (yt-cluster secrets.md, "User and tenant keys"): handed in the
//! sign-in's answer (`LinkGrant.user_keys`) by the cluster that holds the user's master, kept here in
//! memory only, and what seals the user's values on the cell - before SQLite keeps them - and opens
//! them again. The cluster opens the same values with the user's master; no other user can.
//!
//! The envelope is ytproxy's `YTE1` (its colenc/envelope.rs) byte for byte, kept equal by the test
//! vector its tests and ytserv's hold too - not by shared code:
//! `YTE1 | name length (u8) | the key's name | nonce (12) | ciphertext | tag (16)`, AES-256-GCM. Its
//! AAD binds it to its place: the column (`db.schema.table.column`), the key's name and the row's key,
//! each framed by its length after `ytcolenc/1`. A user's key is named `u/<user>/<version>`.
use std::collections::BTreeMap;

use openssl::symm::{decrypt_aead, encrypt_aead, Cipher};
use yt_core_proto::link::UserKey;
use zeroize::Zeroizing;

/// The envelope's first bytes
pub const ENVELOPE_MAGIC: &[u8; 4] = b"YTE1";
const NONCE: usize = 12;
const TAG: usize = 16;

/// A user's session keys, by version: the newest seals, any opens
pub struct UserKeys {
	pub db: String,
	pub user: String,
	keys: BTreeMap<u32, Zeroizing<[u8; 32]>>,
}

impl std::fmt::Debug for UserKeys {
	fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
		write!(f, "UserKeys({}/{}, versions {:?}, <redacted>)", self.db, self.user, self.keys.keys().collect::<Vec<_>>())
	}
}

impl UserKeys {
	/// The keys a grant hands: none when it hands none, or one of them is not 32 bytes or names
	/// another user or database than the first
	pub fn from_grant(keys: &[UserKey]) -> Option<UserKeys> {
		let first = keys.first()?;
		let mut out = UserKeys { db: first.db.clone(), user: first.user.clone(), keys: BTreeMap::new() };
		for k in keys {
			if k.user != out.user || k.db != out.db || k.user.is_empty() || k.version == 0 {
				return None;
			}
			let mut b = Zeroizing::new([0u8; 32]);
			if k.key.len() != 32 {
				return None;
			}
			b.copy_from_slice(&k.key);
			out.keys.insert(k.version, b);
		}
		Some(out)
	}

	/// The newest version held
	pub fn current(&self) -> Option<u32> {
		self.keys.keys().next_back().copied()
	}

	/// `plain` sealed under the newest key for its place: `column` of the row `pk`
	pub fn seal(&self, column: &str, pk: &[u8], plain: &[u8]) -> Result<Vec<u8>, String> {
		let ver = self.current().ok_or_else(|| "ukey: no key held".to_string())?;
		let mut nonce = [0u8; NONCE];
		openssl::rand::rand_bytes(&mut nonce).map_err(|e| format!("ukey: no randomness for a nonce: {e}"))?;
		seal_with(&self.keys[&ver], &key_name(&self.user, ver), column, pk, plain, &nonce)
	}

	/// `env` opened for its place with the key its name says - another user's, an unknown version, another
	/// place or a changed byte does not open
	pub fn open(&self, column: &str, pk: &[u8], env: &[u8]) -> Result<Zeroizing<Vec<u8>>, String> {
		let name = envelope_key_name(env)?;
		let ver = name.strip_prefix(&format!("u/{}/", self.user)).and_then(|v| v.parse::<u32>().ok())
			.ok_or_else(|| format!("ukey: a value sealed under {name}, not one of this user's keys"))?;
		let key = self.keys.get(&ver).ok_or_else(|| format!("ukey: no key of version {ver} held"))?;
		open_with(key, column, pk, env)
	}
}

/// The words of a seal or an open with no user keys held
pub fn no_user_keys() -> String {
	t!("lite-ukey-none").to_string()
}

/// A user's key's name in an envelope
pub fn key_name(user: &str, ver: u32) -> String {
	format!("u/{user}/{ver}")
}

/// The AAD of a value: the column, the key's name, the row's key - each framed by its length
pub fn aad(column: &str, key_name: &str, pk: &[u8]) -> Vec<u8> {
	let mut out = Vec::with_capacity(32 + column.len() + key_name.len() + pk.len());
	for p in [b"ytcolenc/1".as_slice(), column.as_bytes(), key_name.as_bytes(), pk] {
		out.extend_from_slice(&(p.len() as u32).to_be_bytes());
		out.extend_from_slice(p);
	}
	out
}

/// `plain` sealed under `key` (named `name`) with `nonce`: the envelope
pub fn seal_with(key: &[u8; 32], name: &str, column: &str, pk: &[u8], plain: &[u8], nonce: &[u8; NONCE]) -> Result<Vec<u8>, String> {
	if name.is_empty() || name.len() > 255 {
		return Err("ukey: a key's name is 1 to 255 bytes".to_string());
	}
	let mut tag = [0u8; TAG];
	let ct = encrypt_aead(Cipher::aes_256_gcm(), key, Some(nonce), &aad(column, name, pk), plain, &mut tag)
		.map_err(|e| format!("ukey: sealing: {e}"))?;
	let mut out = Vec::with_capacity(5 + name.len() + NONCE + ct.len() + TAG);
	out.extend_from_slice(ENVELOPE_MAGIC);
	out.push(name.len() as u8);
	out.extend_from_slice(name.as_bytes());
	out.extend_from_slice(nonce);
	out.extend_from_slice(&ct);
	out.extend_from_slice(&tag);
	Ok(out)
}

/// The name of the key an envelope says it is sealed under
pub fn envelope_key_name(env: &[u8]) -> Result<&str, String> {
	if env.len() < 5 || &env[..4] != ENVELOPE_MAGIC {
		return Err("ukey: not an envelope".to_string());
	}
	let n = env[4] as usize;
	if n == 0 || env.len() < 5 + n + NONCE + TAG {
		return Err("ukey: a short envelope".to_string());
	}
	std::str::from_utf8(&env[5..5 + n]).map_err(|_| "ukey: an envelope's key name is not UTF-8".to_string())
}

/// `env` opened with `key` for its place
pub fn open_with(key: &[u8; 32], column: &str, pk: &[u8], env: &[u8]) -> Result<Zeroizing<Vec<u8>>, String> {
	let name = envelope_key_name(env)?;
	let at = 5 + name.len();
	let (nonce, rest) = env[at..].split_at(NONCE);
	let (ct, tag) = rest.split_at(rest.len() - TAG);
	decrypt_aead(Cipher::aes_256_gcm(), key, Some(nonce), &aad(column, name, pk), ct, tag)
		.map(Zeroizing::new)
		.map_err(|_| format!("ukey: a value of {column} does not open with the key {name}: changed, moved or not sealed here"))
}

#[cfg(test)]
#[path = "ukey_test.rs"]
mod tests;
