// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
use super::*;
use crate::dpop::{b64, jwk_of, sign, thumbprint};
use openssl::bn::BigNum;
use openssl::ec::{EcGroup, EcKey};
use openssl::hash::MessageDigest;
use openssl::nid::Nid;
use openssl::pkey::{PKey, Private, Public};
use openssl::x509::extension::{BasicConstraints, SubjectAlternativeName};
use openssl::x509::X509NameBuilder;
use serde_json::json;

pub(crate) const NOW: i64 = 1_800_000_000;
pub(crate) const DOOR: &str = "yt1.example.com";
pub(crate) const USER: &str = "7d3f1c1e-5a53-4a3e-9a55-0c8f7a1b2c3d";
const DAY: i64 = 86_400;

pub(crate) fn p256() -> PKey<Private> {
	PKey::from_ec_key(EcKey::generate(&EcGroup::from_curve_name(Nid::X9_62_PRIME256V1).unwrap()).unwrap()).unwrap()
}

pub(crate) fn public(k: &PKey<Private>) -> PKey<Public> {
	PKey::public_key_from_der(&k.public_key_to_der().unwrap()).unwrap()
}

pub(crate) fn jkt(k: &PKey<Private>) -> String {
	thumbprint(&jwk_of(&public(k)).unwrap()).unwrap()
}

/// the CA of the developers' certificates
pub(crate) struct Ca {
	key: PKey<Private>,
	pub(crate) cert: X509,
}

/// a certificate of `key`: named `cn`, its URIs, its serial number, its dates in days from NOW; by `by`, else itself
fn cert(cn: &str, key: &PKey<Private>, uris: &[&str], serial: u64, days: (i64, i64), by: Option<&Ca>) -> X509 {
	let mut n = X509NameBuilder::new().unwrap();
	n.append_entry_by_nid(Nid::COMMONNAME, cn).unwrap();
	let n = n.build();
	let mut b = X509::builder().unwrap();
	b.set_version(2).unwrap();
	b.set_serial_number(&BigNum::from_dec_str(&serial.to_string()).unwrap().to_asn1_integer().unwrap()).unwrap();
	b.set_subject_name(&n).unwrap();
	b.set_issuer_name(by.map_or(&*n, |c| c.cert.subject_name())).unwrap();
	b.set_pubkey(key).unwrap();
	b.set_not_before(&Asn1Time::from_unix(NOW + days.0 * DAY).unwrap()).unwrap();
	b.set_not_after(&Asn1Time::from_unix(NOW + days.1 * DAY).unwrap()).unwrap();
	if by.is_none() {
		b.append_extension(BasicConstraints::new().critical().ca().build().unwrap()).unwrap();
	}
	if !uris.is_empty() {
		let mut san = SubjectAlternativeName::new();
		uris.iter().for_each(|u| { san.uri(u); });
		let ext = san.build(&b.x509v3_context(None, None)).unwrap();
		b.append_extension(ext).unwrap();
	}
	let digest = if by.map_or(key, |c| &c.key).id() == openssl::pkey::Id::ED25519 { MessageDigest::null() } else { MessageDigest::sha256() };
	b.sign(by.map_or(key, |c| &c.key), digest).unwrap();
	b.build()
}

impl Ca {
	pub(crate) fn new() -> Ca {
		Ca::dated((-10, 3650))
	}

	fn dated(days: (i64, i64)) -> Ca {
		let key = p256();
		Ca { cert: cert("developers CA", &key, &[], 1, days, None), key }
	}
}

/// a developer: its key and its certificate
pub(crate) struct Dev {
	key: PKey<Private>,
	pub(crate) cert: X509,
}

impl Dev {
	pub(crate) fn new(ca: &Ca, db: &str, serial: u64) -> Dev {
		Dev::with(ca, &[&format!("{DB_URI}{db}")], serial, (-1, 90))
	}

	fn with(ca: &Ca, uris: &[&str], serial: u64, days: (i64, i64)) -> Dev {
		let key = p256();
		Dev { cert: cert("a developer", &key, uris, serial, days, Some(ca)), key }
	}

	fn header(&self) -> Value {
		json!({ "alg": "ES256", "typ": TYP, "x5c": [base64::engine::general_purpose::STANDARD.encode(self.cert.to_der().unwrap())] })
	}

	pub(crate) fn session(&self, claims: &Value) -> String {
		sign(&self.key, &self.header(), claims).unwrap()
	}
}

/// a session's claims for `user` on the device of `jkt`
pub(crate) fn claims(user: &str, jkt: &str) -> Value {
	json!({ "aud": DOOR, "sub": user, "iat": NOW, "exp": NOW + MAX_LIFE, "cnf": { "jkt": jkt } })
}

fn go(token: &str, ca: &Ca) -> Result<Session, String> {
	check(token, std::slice::from_ref(&ca.cert), DOOR, NOW)
}

fn no(r: Result<Session, String>, why: &str) {
	match r {
		Err(m) => assert!(m.contains(why), "{m} - wanted {why}"),
		Ok(s) => panic!("{s:?} - wanted {why}"),
	}
}

#[test]
fn a_session_says_its_database_its_user_and_its_device() {
	let (ca, device) = (Ca::new(), jkt(&p256()));
	let dev = Dev::new(&ca, "a_7f3k", 42);
	let s = go(&dev.session(&claims(USER, &device)), &ca).unwrap();
	assert_eq!(s, Session { db: "a_7f3k".into(), serial: 42, sub: USER.into(), nick: None, exp: NOW + MAX_LIFE, jkt: device.clone() });
	let mut c = claims(USER, &device);
	c["nick"] = json!("Zoë K.");
	c["aud"] = json!(["another", DOOR]);
	assert_eq!(go(&dev.session(&c), &ca).unwrap().nick.as_deref(), Some("Zoë K."));
	c["nick"] = Value::Null;
	assert_eq!(go(&dev.session(&c), &ca).unwrap().nick, None);
}

/// an Ed25519 key of a developer's signs too
#[test]
fn an_ed25519_developer() {
	let ca = Ca::new();
	let key = PKey::generate_ed25519().unwrap();
	let c = cert("a developer", &key, &["urn:yt:db:a_7f3k"], 7, (-1, 90), Some(&ca));
	let h = json!({ "alg": "EdDSA", "typ": TYP, "x5c": [base64::engine::general_purpose::STANDARD.encode(c.to_der().unwrap())] });
	let input = format!("{}.{}", b64(h.to_string().as_bytes()), b64(claims(USER, "device").to_string().as_bytes()));
	let sig = openssl::sign::Signer::new_without_digest(&key).unwrap().sign_oneshot_to_vec(input.as_bytes()).unwrap();
	assert_eq!(go(&format!("{input}.{}", b64(&sig)), &ca).unwrap().serial, 7);
}

/// a certificate the door's CA did not make, one out of its dates, one that names no database or two
#[test]
fn a_developers_certificate_is_the_cas_in_its_dates_for_one_database() {
	let (ca, other) = (Ca::new(), Ca::new());
	let c = claims(USER, "device");
	no(go(&Dev::new(&other, "a_7f3k", 1).session(&c), &ca), "not made by");
	// the same name as the CA's, another key: by its name alone nothing is taken
	let own = p256();
	let named = Dev { cert: cert("developers CA", &own, &["urn:yt:db:a_7f3k"], 1, (-1, 90), None), key: own };
	no(go(&named.session(&c), &ca), "not made by");
	let db = ["urn:yt:db:a_7f3k"];
	no(go(&Dev::with(&ca, &db, 1, (-91, 0)).session(&c), &ca), "not in its dates");
	no(go(&Dev::with(&ca, &db, 1, (1, 90)).session(&c), &ca), "not in its dates");
	for uris in [&[][..], &["urn:yt:db:a_7f3k", "urn:yt:db:a_9"], &["urn:yt:db:"], &["urn:yt:db:A_7"], &["urn:yt:db:a/b"], &["https://a_7f3k"]] {
		no(go(&Dev::with(&ca, uris, 1, (-1, 90)).session(&c), &ca), "names no database");
	}
	// a CA past its own dates makes nothing good; one beside it, while one replaces another, does
	let past = Ca::dated((-900, -1));
	let dev = Dev::new(&past, "a_7f3k", 1);
	no(go(&dev.session(&c), &past), "not made by");
	let new = Dev::new(&other, "a_7f3k", 2);
	assert_eq!(check(&new.session(&c), &[ca.cert.clone(), other.cert.clone()], DOOR, NOW).unwrap().serial, 2);
	no(check(&new.session(&c), &[], DOOR, NOW), "not made by");
}

/// a developer's certificate makes no certificates: one signed with its key is refused, alone or beside its own
#[test]
fn a_developer_is_no_ca() {
	let ca = Ca::new();
	let dev = Dev::new(&ca, "a_7f3k", 1);
	let sub = Ca { cert: dev.cert.clone(), key: dev.key.clone() };
	let below = Dev::new(&sub, "a_9", 9);
	let c = claims(USER, "device");
	no(go(&below.session(&c), &ca), "not made by");
	let mut h = below.header();
	h["x5c"].as_array_mut().unwrap().push(dev.header()["x5c"][0].clone());
	no(go(&sign(&below.key, &h, &c).unwrap(), &ca), "that one alone");
}

#[test]
fn a_header_that_is_not_a_sessions() {
	let ca = Ca::new();
	let dev = Dev::new(&ca, "a_7f3k", 1);
	let c = claims(USER, "device");
	let with = |k: &str, v: Value| { let mut h = dev.header(); h[k] = v; go(&sign(&dev.key, &h, &c).unwrap(), &ca) };
	no(with("typ", json!("JWT")), "typ");
	no(with("typ", Value::Null), "typ");
	no(with("x5c", Value::Null), "x5c");
	no(with("x5c", json!([])), "x5c");
	no(with("x5c", json!(["AAAA"])), "no certificate");
	no(with("x5c", json!(["A".repeat(9000)])), "x5c");
	no(with("alg", json!("none")), "alg");
	no(with("alg", json!("EdDSA")), "alg");
	// signed by another key than the certificate's
	no(go(&sign(&p256(), &dev.header(), &c).unwrap(), &ca), "signature");
	no(go("a.b", &ca), "three parts");
}

#[test]
fn a_sessions_claims() {
	let ca = Ca::new();
	let dev = Dev::new(&ca, "a_7f3k", 1);
	let with = |k: &str, v: Value| { let mut c = claims(USER, "device"); c[k] = v; go(&dev.session(&c), &ca) };
	no(with("aud", json!("yt2.example.com")), "aud");
	no(with("aud", Value::Null), "aud");
	no(with("exp", json!(NOW - SKEW)), "expired");
	no(with("exp", Value::Null), "no exp");
	no(with("iat", Value::Null), "no iat");
	no(with("iat", json!(NOW + SKEW + 1)), "not valid yet");
	no(with("nbf", json!(NOW + SKEW + 1)), "not valid yet");
	// an hour at most, whatever the developer writes: a second more, a year, numbers past any clock
	no(with("exp", json!(NOW + MAX_LIFE + 1)), "longer than");
	no(with("iat", json!(NOW - 1)), "longer than");
	no(with("exp", json!(i64::MAX)), "longer than");
	no(with("iat", json!(i64::MIN)), "longer than");
	for sub in [json!("u1"), json!(""), json!("*"), json!(USER.to_uppercase()), json!(USER.replace('-', "")), json!(format!("{{{USER}}}")),
		json!(format!("{USER} ")), json!(7), Value::Null] {
		no(with("sub", sub), "uuid");
	}
	for nick in [json!(""), json!(" a"), json!("a\nb"), json!("n".repeat(MAX_NICK + 1)), json!(7)] {
		no(with("nick", nick), "nick");
	}
	for cnf in [Value::Null, json!({}), json!({ "jkt": "" }), json!({ "jkt": 7 }), json!("device")] {
		no(with("cnf", cnf), "cnf.jkt");
	}
}

/// the CA file: read again when it changes, the ones before kept when it no longer reads
#[test]
fn the_ca_file_is_read_again() {
	let dir = std::env::temp_dir().join(format!("yt-gw-dev-ca-{}", std::process::id()));
	let _ = std::fs::create_dir_all(&dir);
	let path = dir.join("dev-ca.pem");
	let (a, b) = (Ca::new(), Ca::new());
	let f = CaFile::new(path.clone());
	assert!(f.cas().unwrap_err().contains("dev-ca"), "none yet: said");
	let write = |text: Vec<u8>, at: u64| {
		std::fs::write(&path, text).unwrap();
		std::fs::File::options().write(true).open(&path).unwrap()
			.set_modified(SystemTime::UNIX_EPOCH + std::time::Duration::from_secs(1_700_000_000 + at)).unwrap();
	};
	write(a.cert.to_pem().unwrap(), 1);
	assert_eq!(f.cas().unwrap().len(), 1);
	write([a.cert.to_pem().unwrap(), b.cert.to_pem().unwrap()].concat(), 2);
	assert_eq!(f.cas().unwrap().len(), 2, "both while one replaces the other");
	write(b"nothing".to_vec(), 3);
	assert_eq!(f.cas().unwrap().len(), 2, "kept");
	let _ = std::fs::remove_dir_all(&dir);
}
