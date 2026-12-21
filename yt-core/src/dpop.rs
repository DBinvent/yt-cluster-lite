// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
//! [dpop] YT global 2.20: a call's proof of possession (RFC 9449) on the gRPC call's HTTP/2
//! headers, made by a lite node and checked by the gateway (`ytserv-gw`).
//!
//! - **The headers:** `authorization: DPoP <token>` - the user's access token - and `dpop:
//!   <proof>`, a JWT (`typ` `dpop+jwt`, ES256) signed by the key of the node's TLS certificate,
//!   its public key in the header's `jwk`; claims `jti` (random, once), `htm` `POST`, `htu` the
//!   gRPC method's path, `iat` (unix seconds), `ath` the token's SHA-256 (base64url).
//! - **One proof per call:** the gateway keeps each `jti` for the minute a proof is taken in.
//! - **The key is the certificate's:** the gateway takes a proof only when its `jwk`'s thumbprint
//!   (RFC 7638) is the TLS certificate's key's - a token copied to another node proves nothing.
//!
//! The JWS helpers here (ES256, RS256 and EdDSA on openssl) check the access token too (`gateway`):
//! Better Auth's JWT plugin - `yt-global-id` - signs with EdDSA (Ed25519) unless told otherwise.
use base64::Engine;
use openssl::bn::{BigNum, BigNumContext};
use openssl::ec::{EcGroup, EcKey};
use openssl::ecdsa::EcdsaSig;
use openssl::hash::{hash, MessageDigest};
use openssl::nid::Nid;
use openssl::pkey::{Id, PKey, Private, Public};
use openssl::rsa::Rsa;
use openssl::sign::Verifier;
use serde_json::{json, Value};

/// the header a proof goes in
pub const DPOP_HEADER: &str = "dpop";
/// how long a proof is taken after its `iat`, and how far ahead of the clock (seconds)
pub const PROOF_WINDOW: i64 = 60;

/// base64url, no padding
pub fn b64(data: &[u8]) -> String {
	base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(data)
}

fn unb64(s: &str) -> Result<Vec<u8>, String> {
	base64::engine::general_purpose::URL_SAFE_NO_PAD.decode(s.trim_end_matches('=')).map_err(|e| format!("base64url: {e}"))
}

/// `ath`: the access token's SHA-256, base64url
pub fn ath(token: &str) -> String {
	hash(MessageDigest::sha256(), token.as_bytes()).map(|d| b64(&d)).unwrap_or_default()
}

/// The public JWK of a P-256 key: `kty`, `crv`, `x`, `y`
pub fn jwk_of(key: &PKey<Public>) -> Result<Value, String> {
	let ec = key.ec_key().map_err(|_| "dpop: the key is no EC key".to_string())?;
	if ec.group().curve_name() != Some(Nid::X9_62_PRIME256V1) {
		return Err("dpop: the key is not P-256".to_string());
	}
	let mut ctx = BigNumContext::new().map_err(|e| e.to_string())?;
	let (mut x, mut y) = (BigNum::new().map_err(|e| e.to_string())?, BigNum::new().map_err(|e| e.to_string())?);
	ec.public_key().affine_coordinates(ec.group(), &mut x, &mut y, &mut ctx).map_err(|e| e.to_string())?;
	let pad = |n: &BigNum| n.to_vec_padded(32).map_err(|e| e.to_string());
	Ok(json!({ "kty": "EC", "crv": "P-256", "x": b64(&pad(&x)?), "y": b64(&pad(&y)?) }))
}

/// RFC 7638's thumbprint of an EC JWK: the SHA-256 of its required members in order, base64url
pub fn thumbprint(jwk: &Value) -> Result<String, String> {
	let f = |k: &str| jwk.get(k).and_then(|v| v.as_str()).ok_or_else(|| format!("dpop: jwk has no {k}"));
	if f("kty")? != "EC" || f("crv")? != "P-256" {
		return Err("dpop: jwk is not an EC P-256 key".to_string());
	}
	let canonical = format!(r#"{{"crv":"P-256","kty":"EC","x":"{}","y":"{}"}}"#, f("x")?, f("y")?);
	Ok(b64(&hash(MessageDigest::sha256(), canonical.as_bytes()).map_err(|e| e.to_string())?))
}

/// The P-256 public key of an EC JWK
fn key_of_jwk(jwk: &Value) -> Result<PKey<Public>, String> {
	let f = |k: &str| jwk.get(k).and_then(|v| v.as_str()).ok_or_else(|| format!("jwk has no {k}"));
	let (x, y) = (unb64(f("x")?)?, unb64(f("y")?)?);
	if x.len() != 32 || y.len() != 32 {
		return Err("jwk: x and y are 32 bytes each".to_string());
	}
	let group = EcGroup::from_curve_name(Nid::X9_62_PRIME256V1).map_err(|e| e.to_string())?;
	let x = BigNum::from_slice(&x).map_err(|e| e.to_string())?;
	let y = BigNum::from_slice(&y).map_err(|e| e.to_string())?;
	let ec = EcKey::from_public_key_affine_coordinates(&group, &x, &y).map_err(|e| format!("jwk: {e}"))?;
	PKey::from_ec_key(ec).map_err(|e| e.to_string())
}

/// The RSA public key of an RSA JWK (`n`, `e`)
fn rsa_of_jwk(jwk: &Value) -> Result<PKey<Public>, String> {
	let f = |k: &str| jwk.get(k).and_then(|v| v.as_str()).ok_or_else(|| format!("jwk has no {k}"));
	let n = BigNum::from_slice(&unb64(f("n")?)?).map_err(|e| e.to_string())?;
	let e = BigNum::from_slice(&unb64(f("e")?)?).map_err(|e| e.to_string())?;
	let rsa = Rsa::from_public_components(n, e).map_err(|e| e.to_string())?;
	if rsa.size() < 256 {
		return Err("jwk: an RSA key of 2048 bits at least".to_string());
	}
	PKey::from_rsa(rsa).map_err(|e| e.to_string())
}

/// The Ed25519 public key of an OKP JWK (`crv` `Ed25519`, `x`)
fn ed25519_of_jwk(jwk: &Value) -> Result<PKey<Public>, String> {
	if jwk.get("crv").and_then(|v| v.as_str()) != Some("Ed25519") {
		return Err("jwk: an OKP key of crv Ed25519 only".to_string());
	}
	let x = unb64(jwk.get("x").and_then(|v| v.as_str()).ok_or("jwk has no x")?)?;
	if x.len() != 32 {
		return Err("jwk: an Ed25519 key of 32 bytes".to_string());
	}
	PKey::public_key_from_raw_bytes(&x, Id::ED25519).map_err(|e| e.to_string())
}

/// A key of a JWK, by its `kty`: EC P-256 (ES256), RSA (RS256) or OKP Ed25519 (EdDSA)
pub fn public_of_jwk(jwk: &Value) -> Result<PKey<Public>, String> {
	match jwk.get("kty").and_then(|v| v.as_str()) {
		Some("EC") => key_of_jwk(jwk),
		Some("RSA") => rsa_of_jwk(jwk),
		Some("OKP") => ed25519_of_jwk(jwk),
		other => Err(format!("jwk: kty {other:?} is not EC, RSA or OKP")),
	}
}

/// A JWS in compact form: its header and claims parsed, what is signed and the signature
pub struct Jws {
	pub header: Value,
	pub claims: Value,
	signed: Vec<u8>,
	sig: Vec<u8>,
}

impl Jws {
	pub fn parse(token: &str) -> Result<Jws, String> {
		let mut parts = token.trim().split('.');
		let (Some(h), Some(c), Some(s), None) = (parts.next(), parts.next(), parts.next(), parts.next()) else {
			return Err("not a JWS: three parts".to_string());
		};
		let header: Value = serde_json::from_slice(&unb64(h)?).map_err(|e| format!("JWS header: {e}"))?;
		let claims: Value = serde_json::from_slice(&unb64(c)?).map_err(|e| format!("JWS claims: {e}"))?;
		Ok(Jws { header, claims, signed: format!("{h}.{c}").into_bytes(), sig: unb64(s)? })
	}

	pub fn alg(&self) -> &str {
		self.header.get("alg").and_then(|v| v.as_str()).unwrap_or("")
	}

	/// Whether `key` signed it, by its `alg`: ES256 (the raw r||s of 64 bytes), RS256 or EdDSA
	/// (Ed25519); any other - `none` too - is not taken, nor an `alg` that is not its key's type
	pub fn verify(&self, key: &PKey<Public>) -> Result<(), String> {
		let own = match self.alg() {
			"ES256" => Id::EC,
			"RS256" => Id::RSA,
			"EdDSA" => Id::ED25519,
			other => return Err(format!("alg {other:?} is not taken: ES256, RS256 or EdDSA")),
		};
		if key.id() != own {
			return Err(format!("alg {} is not its key's", self.alg()));
		}
		let ok = match self.alg() {
			"ES256" => {
				if self.sig.len() != 64 {
					return Err("ES256: a signature of 64 bytes".to_string());
				}
				let r = BigNum::from_slice(&self.sig[..32]).map_err(|e| e.to_string())?;
				let s = BigNum::from_slice(&self.sig[32..]).map_err(|e| e.to_string())?;
				let der = EcdsaSig::from_private_components(r, s).and_then(|s| s.to_der()).map_err(|e| e.to_string())?;
				let mut v = Verifier::new(MessageDigest::sha256(), key).map_err(|e| e.to_string())?;
				v.update(&self.signed).map_err(|e| e.to_string())?;
				v.verify(&der).unwrap_or(false)
			}
			"RS256" => {
				let mut v = Verifier::new(MessageDigest::sha256(), key).map_err(|e| e.to_string())?;
				v.update(&self.signed).map_err(|e| e.to_string())?;
				v.verify(&self.sig).unwrap_or(false)
			}
			_ => {
				if self.sig.len() != 64 {
					return Err("EdDSA: a signature of 64 bytes".to_string());
				}
				let mut v = Verifier::new_without_digest(key).map_err(|e| e.to_string())?;
				v.verify_oneshot(&self.sig, &self.signed).unwrap_or(false)
			}
		};
		if ok { Ok(()) } else { Err("the signature does not verify".to_string()) }
	}

	pub fn str_claim(&self, name: &str) -> Option<&str> {
		self.claims.get(name).and_then(|v| v.as_str())
	}

	pub fn int_claim(&self, name: &str) -> Option<i64> {
		self.claims.get(name).and_then(|v| v.as_i64())
	}
}

/// ES256 over `msg` with `key`: the raw r||s, 64 bytes
fn es256(key: &PKey<Private>, msg: &[u8]) -> Result<Vec<u8>, String> {
	let ec = key.ec_key().map_err(|_| "dpop: the key is no EC key".to_string())?;
	let digest = hash(MessageDigest::sha256(), msg).map_err(|e| e.to_string())?;
	let sig = EcdsaSig::sign(&digest, &ec).map_err(|e| e.to_string())?;
	let mut out = sig.r().to_vec_padded(32).map_err(|e| e.to_string())?;
	out.extend(sig.s().to_vec_padded(32).map_err(|e| e.to_string())?);
	Ok(out)
}

/// A compact JWS of `header` and `claims`, ES256 by `key`
pub fn sign(key: &PKey<Private>, header: &Value, claims: &Value) -> Result<String, String> {
	let input = format!("{}.{}", b64(header.to_string().as_bytes()), b64(claims.to_string().as_bytes()));
	Ok(format!("{input}.{}", b64(&es256(key, input.as_bytes())?)))
}

/// A proof for one call: `path` the gRPC method's (`/link.Link/Fetch`), `token` the access token
/// it goes with, `iat` now (unix seconds); signed by `key`, the TLS certificate's
pub fn proof(key: &PKey<Private>, path: &str, token: &str, iat: i64) -> Result<String, String> {
	let public = PKey::public_key_from_der(&key.public_key_to_der().map_err(|e| e.to_string())?).map_err(|e| e.to_string())?;
	let mut jti = [0u8; 16];
	openssl::rand::rand_bytes(&mut jti).map_err(|e| e.to_string())?;
	let header = json!({ "typ": "dpop+jwt", "alg": "ES256", "jwk": jwk_of(&public)? });
	let claims = json!({ "jti": b64(&jti), "htm": "POST", "htu": path, "iat": iat, "ath": ath(token) });
	sign(key, &header, &claims)
}

/// The two headers of a call: `authorization` and `dpop`
pub fn headers(key: &PKey<Private>, path: &str, token: &str, iat: i64) -> Result<[(&'static str, String); 2], String> {
	Ok([("authorization", format!("DPoP {}", token.trim())), (DPOP_HEADER, proof(key, path, token.trim(), iat)?)])
}

/// What a proof that holds says
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Proven {
	/// its key's thumbprint
	pub jkt: String,
	pub jti: String,
	pub iat: i64,
}

/// A proof checked for a call of `path` with `token` at `now`: its form, its signature by its own
/// `jwk`, `htm` POST, `htu` the path, `iat` within [`PROOF_WINDOW`], `ath` the token's. Its `jti` is
/// the caller's to keep (replay); its `jkt` the caller's to match with the certificate's key.
pub fn check(proof: &str, path: &str, token: &str, now: i64) -> Result<Proven, String> {
	let jws = Jws::parse(proof).map_err(|e| format!("dpop: {e}"))?;
	if jws.header.get("typ").and_then(|v| v.as_str()) != Some("dpop+jwt") {
		return Err("dpop: typ is not dpop+jwt".to_string());
	}
	if jws.alg() != "ES256" {
		return Err("dpop: alg is not ES256".to_string());
	}
	let jwk = jws.header.get("jwk").ok_or("dpop: no jwk in the header")?;
	if jwk.get("d").is_some() {
		return Err("dpop: the jwk holds a private key".to_string());
	}
	jws.verify(&key_of_jwk(jwk).map_err(|e| format!("dpop: {e}"))?).map_err(|e| format!("dpop: {e}"))?;
	if jws.str_claim("htm") != Some("POST") {
		return Err("dpop: htm is not POST".to_string());
	}
	if jws.str_claim("htu") != Some(path) {
		return Err(format!("dpop: htu is not {path}"));
	}
	let iat = jws.int_claim("iat").ok_or("dpop: no iat")?;
	if iat < now - PROOF_WINDOW || iat > now + PROOF_WINDOW {
		return Err(format!("dpop: iat {iat} is not within {PROOF_WINDOW} s of now"));
	}
	if jws.str_claim("ath") != Some(ath(token).as_str()) {
		return Err("dpop: ath is not the token's".to_string());
	}
	let jti = jws.str_claim("jti").filter(|j| !j.is_empty() && j.len() <= 128).ok_or("dpop: no jti")?.to_string();
	Ok(Proven { jkt: thumbprint(jwk)?, jti, iat })
}

#[cfg(test)]
#[path = "dpop_test.rs"]
mod tests;
