// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
use super::*;

fn p256() -> PKey<Private> {
	let g = EcGroup::from_curve_name(Nid::X9_62_PRIME256V1).unwrap();
	PKey::from_ec_key(EcKey::generate(&g).unwrap()).unwrap()
}

fn public(k: &PKey<Private>) -> PKey<Public> {
	PKey::public_key_from_der(&k.public_key_to_der().unwrap()).unwrap()
}

const PATH: &str = "/link.Link/Fetch";
const NOW: i64 = 1_800_000_000;

/// a proof made for a call checks for it: its key's thumbprint is the key's, its jti given
#[test]
fn a_proof_checks_for_its_call() {
	let k = p256();
	let p = proof(&k, PATH, "tok", NOW).unwrap();
	let got = check(&p, PATH, "tok", NOW + 5).unwrap();
	assert_eq!(got.jkt, thumbprint(&jwk_of(&public(&k)).unwrap()).unwrap());
	assert_eq!(got.iat, NOW);
	assert!(!got.jti.is_empty());
	let again = check(&proof(&k, PATH, "tok", NOW).unwrap(), PATH, "tok", NOW).unwrap();
	assert_ne!(again.jti, got.jti, "every proof its own jti");
	let [a, d] = headers(&k, PATH, " tok ", NOW).unwrap();
	assert_eq!(a, ("authorization", "DPoP tok".to_string()));
	assert_eq!(d.0, DPOP_HEADER);
	assert!(check(&d.1, PATH, "tok", NOW).is_ok(), "the token trimmed for its hash too");
}

/// a proof for another path, token or time, or changed, or of another form, is refused
#[test]
fn a_proof_for_anything_else_is_refused() {
	let k = p256();
	let p = proof(&k, PATH, "tok", NOW).unwrap();
	assert!(check(&p, "/link.Link/Deliver", "tok", NOW).unwrap_err().contains("htu"));
	assert!(check(&p, PATH, "other", NOW).unwrap_err().contains("ath"));
	assert!(check(&p, PATH, "tok", NOW + PROOF_WINDOW + 1).unwrap_err().contains("iat"));
	assert!(check(&p, PATH, "tok", NOW - PROOF_WINDOW - 1).unwrap_err().contains("iat"), "from the future");
	// its claims changed after signing
	let parts: Vec<&str> = p.split('.').collect();
	let forged = json!({ "jti": "x", "htm": "POST", "htu": PATH, "iat": NOW, "ath": ath("tok") });
	let swapped = format!("{}.{}.{}", parts[0], b64(forged.to_string().as_bytes()), parts[2]);
	assert!(check(&swapped, PATH, "tok", NOW).unwrap_err().contains("signature"));
	// signed by one key, another's jwk in its header
	let other = p256();
	let header = json!({ "typ": "dpop+jwt", "alg": "ES256", "jwk": jwk_of(&public(&other)).unwrap() });
	let claims = json!({ "jti": "j1", "htm": "POST", "htu": PATH, "iat": NOW, "ath": ath("tok") });
	assert!(check(&sign(&k, &header, &claims).unwrap(), PATH, "tok", NOW).unwrap_err().contains("signature"));
	// another typ, alg none, no jwk, a private jwk, GET, no jti
	let own = jwk_of(&public(&k)).unwrap();
	let mk = |h: Value, c: Value| sign(&k, &h, &c).unwrap();
	assert!(check(&mk(json!({ "typ": "JWT", "alg": "ES256", "jwk": own }), claims.clone()), PATH, "tok", NOW).unwrap_err().contains("typ"));
	assert!(check(&mk(json!({ "typ": "dpop+jwt", "alg": "none", "jwk": own }), claims.clone()), PATH, "tok", NOW).unwrap_err().contains("alg"));
	assert!(check(&mk(json!({ "typ": "dpop+jwt", "alg": "ES256" }), claims.clone()), PATH, "tok", NOW).unwrap_err().contains("jwk"));
	let mut private = own.clone();
	private["d"] = json!("AAAA");
	assert!(check(&mk(json!({ "typ": "dpop+jwt", "alg": "ES256", "jwk": private }), claims.clone()), PATH, "tok", NOW).unwrap_err().contains("private"));
	let h = json!({ "typ": "dpop+jwt", "alg": "ES256", "jwk": own });
	assert!(check(&mk(h.clone(), json!({ "jti": "j", "htm": "GET", "htu": PATH, "iat": NOW, "ath": ath("tok") })), PATH, "tok", NOW).unwrap_err().contains("htm"));
	assert!(check(&mk(h, json!({ "htm": "POST", "htu": PATH, "iat": NOW, "ath": ath("tok") })), PATH, "tok", NOW).unwrap_err().contains("jti"));
	assert!(check("a.b", PATH, "tok", NOW).is_err());
}

/// RFC 7638's example: an RSA key's thumbprint is RSA's - here the EC form, checked against a fixed value
#[test]
fn a_thumbprint_is_of_the_required_members_in_order() {
	let jwk = json!({ "kty": "EC", "crv": "P-256", "x": "f83OJ3D2xF1Bg8vub9tLe1gHMzV76e8Tus9uPHvRVEU",
		"y": "x_FEzRu9m36HLN_tue659LNpXW6pCyStikYjKIWI5a0", "kid": "ignored" });
	let canonical = r#"{"crv":"P-256","kty":"EC","x":"f83OJ3D2xF1Bg8vub9tLe1gHMzV76e8Tus9uPHvRVEU","y":"x_FEzRu9m36HLN_tue659LNpXW6pCyStikYjKIWI5a0"}"#;
	assert_eq!(thumbprint(&jwk).unwrap(), b64(&hash(MessageDigest::sha256(), canonical.as_bytes()).unwrap()));
	assert!(thumbprint(&json!({ "kty": "RSA", "n": "x", "e": "AQAB" })).is_err());
}

/// an RS256 token checks with its RSA JWK; a key under 2048 bits is not taken
#[test]
fn rs256_with_an_rsa_jwk() {
	let rsa = Rsa::generate(2048).unwrap();
	let jwk = json!({ "kty": "RSA", "n": b64(&rsa.n().to_vec()), "e": b64(&rsa.e().to_vec()) });
	let key = PKey::from_rsa(rsa).unwrap();
	let input = format!("{}.{}", b64(br#"{"alg":"RS256"}"#), b64(br#"{"sub":"u"}"#));
	let mut s = openssl::sign::Signer::new(MessageDigest::sha256(), &key).unwrap();
	s.update(input.as_bytes()).unwrap();
	let token = format!("{input}.{}", b64(&s.sign_to_vec().unwrap()));
	let jws = Jws::parse(&token).unwrap();
	assert!(jws.verify(&public_of_jwk(&jwk).unwrap()).is_ok());
	assert_eq!(jws.str_claim("sub"), Some("u"));
	let small = Rsa::generate(1024).unwrap();
	assert!(public_of_jwk(&json!({ "kty": "RSA", "n": b64(&small.n().to_vec()), "e": b64(&small.e().to_vec()) })).is_err());
}

/// EdDSA (Ed25519, Better Auth's JWT plugin's default): an OKP JWK's key verifies its token; an alg
/// that is not its key's type is refused - ES256 or RS256 named over an Ed25519 key, EdDSA over P-256
#[test]
fn eddsa_with_an_okp_jwk_and_no_alg_of_another_key() {
	let k = PKey::generate_ed25519().unwrap();
	let jwk = json!({ "kty": "OKP", "crv": "Ed25519", "x": b64(&k.raw_public_key().unwrap()) });
	let key = public_of_jwk(&jwk).unwrap();
	let jws = |alg: &str| {
		let signed = format!("{}.{}", b64(json!({ "alg": alg }).to_string().as_bytes()), b64(br#"{"sub":"u1"}"#));
		let mut s = openssl::sign::Signer::new_without_digest(&k).unwrap();
		format!("{signed}.{}", b64(&s.sign_oneshot_to_vec(signed.as_bytes()).unwrap()))
	};
	let ok = Jws::parse(&jws("EdDSA")).unwrap();
	assert!(ok.verify(&key).is_ok());
	assert_eq!(ok.str_claim("sub"), Some("u1"));
	// one symbol of the signature changed, not its last: still base64url (a shifted last symbol could
	// carry bits a strict decoder refuses - the parse, not the verify, failed now and then)
	let mut tampered = jws("EdDSA").into_bytes();
	let at = tampered.iter().rposition(|c| *c == b'.').unwrap() + 10;
	tampered[at] = if tampered[at] == b'A' { b'B' } else { b'A' };
	let tampered = String::from_utf8(tampered).unwrap();
	assert!(Jws::parse(&tampered).unwrap().verify(&key).is_err(), "another signature");
	for alg in ["ES256", "RS256"] {
		assert!(Jws::parse(&jws(alg)).unwrap().verify(&key).unwrap_err().contains("not its key's"), "{alg}");
	}
	assert!(ok.verify(&public(&p256())).unwrap_err().contains("not its key's"), "EdDSA over a P-256 key");
	assert!(public_of_jwk(&json!({ "kty": "OKP", "crv": "X25519", "x": b64(&[0u8; 32]) })).is_err(), "X25519 signs nothing");
	assert!(public_of_jwk(&json!({ "kty": "OKP", "crv": "Ed25519", "x": b64(&[0u8; 31]) })).is_err());
}
