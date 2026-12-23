// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
use super::*;
use crate::dpop::{jwk_of, proof, sign, thumbprint};
use openssl::ec::{EcGroup, EcKey};
use openssl::nid::Nid;
use openssl::pkey::{PKey, Private, Public};
use serde_json::json;

const NOW: i64 = 1_800_000_000;
const CELL: &str = "cccccccc-cccc-4ccc-8ccc-cccccccccccc";

fn p256() -> PKey<Private> {
	PKey::from_ec_key(EcKey::generate(&EcGroup::from_curve_name(Nid::X9_62_PRIME256V1).unwrap()).unwrap()).unwrap()
}

fn public(k: &PKey<Private>) -> PKey<Public> {
	PKey::public_key_from_der(&k.public_key_to_der().unwrap()).unwrap()
}

/// the issuer's key, its JWKS, and a token of `claims` it signs
struct Issuer {
	key: PKey<Private>,
	keys: Keys,
}

impl Issuer {
	fn new() -> Issuer {
		let key = p256();
		let mut jwk = jwk_of(&public(&key)).unwrap();
		jwk["kid"] = json!("k1");
		jwk["use"] = json!("sig");
		let keys = Keys::parse(&json!({ "keys": [jwk] }).to_string()).unwrap();
		Issuer { key, keys }
	}

	fn token(&self, claims: serde_json::Value) -> String {
		sign(&self.key, &json!({ "alg": "ES256", "kid": "k1", "typ": "JWT" }), &claims).unwrap()
	}
}

fn rules() -> Rules {
	Rules { issuer: "https://id.example".into(), audience: "m1".into(), org_claim: "org".into() }
}

fn claims(sub: &str, org: &str) -> serde_json::Value {
	json!({ "iss": "https://id.example", "aud": ["m1"], "sub": sub, "org": org, "exp": NOW + 600, "iat": NOW })
}

fn view() -> View {
	View::of(&[
		(b"/yt/gw/cell/CCCCCCCC-cccc-4ccc-8ccc-cccccccccccc".to_vec(), b"a_7f3k:u1".to_vec()),
		(b"/yt/gw/db/a_7f3k".to_vec(), b"org1".to_vec()),
		(b"/yt/gw/db/a_9".to_vec(), b"org9".to_vec()),
		(b"/yt/gw/crl/SHA256:gone".to_vec(), b"1".to_vec()),
		(b"/yt/gw/cell/bad".to_vec(), b"nouser".to_vec()),
		(b"/other/key".to_vec(), b"x".to_vec()),
	])
}

/// the cell's connection: its key's thumbprint, chained or not
fn conn(key: &PKey<Private>, chained: bool) -> Conn {
	let jkt = thumbprint(&jwk_of(&public(key)).unwrap()).unwrap();
	Conn { cell: CELL.into(), jkt, chained, fps: vec!["SHA256:leaf".into()] }
}

fn asked<'a>(path: &'a str, auth: &'a str, proof: &'a str) -> Asked<'a> {
	Asked { path, authorization: Some(auth), proof: Some(proof), join_db: None }
}

/// [sec-audit] an open call goes on while its cell is the same user's of the same database, not banned, its
/// certificate not revoked; a sign-in has no database to hold it against
#[test]
fn an_open_call_ends_with_its_cells_rights() {
	let of = |more: &[(&str, &str)]| {
		let mut kvs = vec![(b"/yt/gw/cell/cccccccc-cccc-4ccc-8ccc-cccccccccccc".to_vec(), b"a_7f3k:u1".to_vec())];
		kvs.extend(more.iter().map(|(k, v)| (k.as_bytes().to_vec(), v.as_bytes().to_vec())));
		View::of(&kvs)
	};
	let c = conn(&p256(), true);
	let a = Admitted { cell: CELL.into(), db: "a_7f3k".into(), exp: 0 };
	let watch = "/etcdserverpb.Watch/Watch";
	assert_eq!(ended(&c, &of(&[]), &a, watch), None);
	assert_eq!(ended(&c, &of(&[("/yt/gw/ban/a_7f3k:u2", "1"), ("/yt/gw/ban/a_9:u1", "1")]), &a, watch), None, "another's ban");
	assert!(matches!(ended(&c, &of(&[("/yt/gw/ban/a_7f3k:u1", "1")]), &a, watch), Some(Refusal::Denied(m)) if m.contains("banned")));
	assert!(matches!(ended(&c, &of(&[("/yt/gw/crl/SHA256:leaf", "1")]), &a, watch), Some(Refusal::Unauthenticated(_))));
	assert!(matches!(ended(&c, &View::default(), &a, watch), Some(Refusal::Denied(_))), "the cell taken away");
	assert_eq!(ended(&c, &View::default(), &a, SIGNIN), None, "a join's sign-in");
	let moved = Admitted { db: "a_9".into(), ..a };
	assert!(matches!(ended(&c, &of(&[]), &moved, watch), Some(Refusal::Denied(_))), "bound to another database since");
}

#[test]
fn the_view_of_the_keys() {
	let v = view();
	assert_eq!(v.cells.get(CELL), Some(&("a_7f3k".to_string(), "u1".to_string())), "a uuid in any case");
	assert_eq!(v.cells.len(), 1, "a value with no user is passed over");
	assert_eq!(v.owners.get("a_7f3k").map(String::as_str), Some("org1"));
	assert!(v.revoked.contains("SHA256:gone"));
}

/// a cell's call with its user's token and a proof by its certificate's key passes, once
#[test]
fn a_cells_call_passes_with_its_users_token_and_its_proof() {
	let (iss, k, seen) = (Issuer::new(), p256(), Seen::default());
	let token = iss.token(claims("u1", "org1"));
	let auth = format!("DPoP {token}");
	let p = proof(&k, "/link.Link/fetch", &token, NOW).unwrap();
	let ok = check(&conn(&k, true), &view(), &asked("/link.Link/fetch", &auth, &p), &iss.keys, &rules(), &seen, NOW).unwrap();
	assert_eq!(ok, Admitted { cell: CELL.into(), db: "a_7f3k".into(), exp: NOW + 600 });
	let again = check(&conn(&k, true), &view(), &asked("/link.Link/fetch", &auth, &p), &iss.keys, &rules(), &seen, NOW);
	assert!(matches!(again, Err(Refusal::Unauthenticated(m)) if m.contains("jti")), "a proof is taken once");
	let p2 = proof(&k, "/etcdserverpb.KV/Range", &token, NOW).unwrap();
	assert!(check(&conn(&k, true), &view(), &asked("/etcdserverpb.KV/Range", &auth, &p2), &iss.keys, &rules(), &seen, NOW).is_ok(), "etcd's calls too");
}

/// every way a call fails at the door
#[test]
fn a_call_is_refused_at_the_door() {
	let (iss, k, seen) = (Issuer::new(), p256(), Seen::default());
	let token = iss.token(claims("u1", "org1"));
	let auth = format!("DPoP {token}");
	let p = |path: &str| proof(&k, path, &token, NOW).unwrap();
	let go = |c: &Conn, a: &Asked| check(c, &view(), a, &iss.keys, &rules(), &seen, NOW);
	let denied = |r: Result<Admitted, Refusal>, why: &str| match r {
		Err(Refusal::Denied(m)) | Err(Refusal::Unauthenticated(m)) => assert!(m.contains(why), "{m} - wanted {why}"),
		other => panic!("{other:?} - wanted {why}"),
	};
	denied(go(&conn(&k, true), &asked("/leader.Leader/register", &auth, &p("/leader.Leader/register"))), "not a call through this door");
	denied(go(&conn(&k, false), &asked("/link.Link/fetch", &auth, &p("/link.Link/fetch"))), "its sign-in only");
	let mut revoked = conn(&k, true);
	revoked.fps.push("SHA256:gone".into());
	denied(go(&revoked, &asked("/link.Link/fetch", &auth, &p("/link.Link/fetch"))), "revoked");
	denied(go(&conn(&k, true), &asked("/link.Link/fetch", &format!("Bearer {token}"), &p("/link.Link/fetch"))), "no DPoP token");
	denied(go(&conn(&k, true), &Asked { path: "/link.Link/fetch", authorization: Some(&auth), proof: None, join_db: None }), "no DPoP proof");
	// a proof by another key than the certificate's
	let other = p256();
	denied(go(&conn(&k, true), &asked("/link.Link/fetch", &auth, &proof(&other, "/link.Link/fetch", &token, NOW).unwrap())), "certificate's key");
	// another user's token, another organization's
	let theirs = format!("DPoP {}", iss.token(claims("u2", "org1")));
	let tp = proof(&k, "/link.Link/fetch", theirs.trim_start_matches("DPoP "), NOW).unwrap();
	denied(go(&conn(&k, true), &asked("/link.Link/fetch", &theirs, &tp)), "another user's");
	let org = format!("DPoP {}", iss.token(claims("u1", "org9")));
	let op = proof(&k, "/link.Link/fetch", org.trim_start_matches("DPoP "), NOW).unwrap();
	denied(go(&conn(&k, true), &asked("/link.Link/fetch", &org, &op)), "does not own the cell's database");
	// a token bound to another key
	let mut bound = claims("u1", "org1");
	bound["cnf"] = json!({ "jkt": "someone-else" });
	let b = iss.token(bound);
	denied(go(&conn(&k, true), &asked("/link.Link/fetch", &format!("DPoP {b}"), &proof(&k, "/link.Link/fetch", &b, NOW).unwrap())), "cnf.jkt");
	// a token of another issuer's key, audience, expired
	let stranger = Issuer::new();
	let s = stranger.token(claims("u1", "org1"));
	denied(go(&conn(&k, true), &asked("/link.Link/fetch", &format!("DPoP {s}"), &proof(&k, "/link.Link/fetch", &s, NOW).unwrap())), "signature");
	let mut aud = claims("u1", "org1");
	aud["aud"] = json!("m2");
	let a = iss.token(aud);
	denied(go(&conn(&k, true), &asked("/link.Link/fetch", &format!("DPoP {a}"), &proof(&k, "/link.Link/fetch", &a, NOW).unwrap())), "aud");
	let mut old = claims("u1", "org1");
	old["exp"] = json!(NOW - 10);
	let o = iss.token(old);
	denied(go(&conn(&k, true), &asked("/link.Link/fetch", &format!("DPoP {o}"), &proof(&k, "/link.Link/fetch", &o, NOW).unwrap())), "expired");
}

/// the join: a cell with no pair yet, its sign-in only, into a database its user's organization owns -
/// its certificate not chained yet
#[test]
fn the_join_goes_through_the_same_door() {
	let (iss, k, seen) = (Issuer::new(), p256(), Seen::default());
	let mut c = conn(&k, false);
	c.cell = "dddddddd-dddd-4ddd-8ddd-dddddddddddd".into();
	let token = iss.token(claims("u7", "org9"));
	let auth = format!("DPoP {token}");
	let join = |db: Option<&'static str>, seen: &Seen| {
		let p = proof(&k, SIGNIN, &token, NOW).unwrap();
		check(&c, &view(), &Asked { path: SIGNIN, authorization: Some(&auth), proof: Some(&p), join_db: db }, &iss.keys, &rules(), seen, NOW)
	};
	assert_eq!(join(Some("a_9"), &seen).unwrap().db, "a_9");
	assert!(matches!(join(Some("a_7f3k"), &seen), Err(Refusal::Denied(m)) if m.contains("does not own the database the join names")));
	assert!(matches!(join(None, &seen), Err(Refusal::Denied(m)) if m.contains("names no database")));
	let mut chained = c.clone();
	chained.chained = true;
	let p = proof(&k, "/link.Link/fetch", &token, NOW).unwrap();
	assert!(matches!(check(&chained, &view(), &asked("/link.Link/fetch", &auth, &p), &iss.keys, &rules(), &seen, NOW),
		Err(Refusal::Denied(m)) if m.contains("no database yet")), "no pair: the sign-in only");
}

#[test]
fn clients_per_tenant_are_counted() {
	let t = Tenants::new(2);
	t.enter("a_1").unwrap();
	t.enter("a_1").unwrap();
	assert!(matches!(t.enter("a_1"), Err(Refusal::Exhausted(_))));
	t.enter("a_2").unwrap();
	t.leave("a_1");
	assert_eq!(t.live("a_1"), 1);
	t.enter("a_1").unwrap();
	assert_eq!(Refusal::Exhausted("x".into()).status().code(), tonic::Code::ResourceExhausted);
}

/// the JWKS file read again when it changes; one that no longer reads keeps the keys before
#[test]
fn the_key_file_is_read_again_when_it_changes() {
	let dir = std::env::temp_dir().join(format!("yt-gw-jwks-{}", std::process::id()));
	let _ = std::fs::create_dir_all(&dir);
	let path = dir.join("jwks.json");
	let (a, b) = (Issuer::new(), Issuer::new());
	let jwks = |i: &Issuer| { let mut j = jwk_of(&public(&i.key)).unwrap(); j["kid"] = json!("k1"); json!({ "keys": [j] }).to_string() };
	std::fs::write(&path, jwks(&a)).unwrap();
	let f = super::super::token::KeyFile::new(path.clone());
	let t = a.token(claims("u1", "org1"));
	assert!(token::check(&t, &f.keys().unwrap(), &rules(), NOW).is_ok());
	std::thread::sleep(std::time::Duration::from_millis(20));
	std::fs::write(&path, jwks(&b)).unwrap();
	let mt = std::fs::metadata(&path).unwrap().modified().unwrap() + std::time::Duration::from_secs(1);
	std::fs::File::options().write(true).open(&path).unwrap().set_modified(mt).unwrap();
	assert!(token::check(&t, &f.keys().unwrap(), &rules(), NOW).is_err(), "the new keys");
	std::fs::write(&path, "not json").unwrap();
	std::fs::File::options().write(true).open(&path).unwrap().set_modified(mt + std::time::Duration::from_secs(1)).unwrap();
	assert!(token::check(&b.token(claims("u1", "org1")), &f.keys().unwrap(), &rules(), NOW).is_ok(), "kept");
	let _ = std::fs::remove_dir_all(&dir);
	assert!(Keys::parse(r#"{"keys":[]}"#).is_err());
}

/// [tenant-issuer] a database with its own sign-in: `iss/<db>` read into the view, its keys parsed once
fn own_view(own: &Issuer, iss: &str) -> View {
	let jwk = jwk_of(&public(&own.key)).unwrap();
	let mut jwk = jwk;
	jwk["kid"] = json!("k1");
	View::of(&[
		(b"/yt/gw/cell/cccccccc-cccc-4ccc-8ccc-cccccccccccc".to_vec(), b"a_7f3k:u1".to_vec()),
		(b"/yt/gw/db/a_7f3k".to_vec(), b"org1".to_vec()),
		(b"/yt/gw/iss/a_7f3k".to_vec(), format!("{iss} {}", json!({ "keys": [jwk] })).into_bytes()),
		(b"/yt/gw/iss/a_bad".to_vec(), b"https://id.bad.dev not-json".to_vec()),
	])
}

#[test]
fn a_tenants_own_issuer_is_in_the_view() {
	let own = Issuer::new();
	let v = own_view(&own, "https://id.myapp.dev/api/auth");
	let i = v.issuers.get("a_7f3k").unwrap();
	assert_eq!(i.iss, "https://id.myapp.dev/api/auth");
	assert!(i.keys.is_some(), "its keys read");
	assert!(v.issuers.get("a_bad").unwrap().keys.is_none(), "keys that do not read: kept as none");
}

/// [tenant-issuer] its users' tokens are its own issuer's, with no organization; yt-global-id's - even of the
/// organization that owns it - another tenant's issuer's, or none at all are refused, never checked elsewhere
#[test]
fn a_database_with_its_own_sign_in_takes_its_issuers_tokens_alone() {
	let (own, global, other, k) = (Issuer::new(), Issuer::new(), Issuer::new(), p256());
	let v = own_view(&own, "https://id.myapp.dev/api/auth");
	let call = |token: &str, keys: Option<&Keys>| {
		let auth = format!("DPoP {token}");
		let p = proof(&k, "/link.Link/fetch", token, NOW).unwrap();
		check_any(&conn(&k, true), &v, &asked("/link.Link/fetch", &auth, &p), keys, &rules(), &Seen::default(), NOW)
	};
	let mine = own.token(json!({ "iss": "https://id.myapp.dev/api/auth", "aud": ["m1"], "sub": "u1", "exp": NOW + 600 }));
	assert_eq!(call(&mine, None).unwrap().db, "a_7f3k", "its own issuer's token, no organization, yt-global-id's keys not even read");
	assert_eq!(call(&mine, Some(&global.keys)).unwrap().db, "a_7f3k");
	let by_global = global.token(claims("u1", "org1"));
	assert!(matches!(call(&by_global, Some(&global.keys)), Err(Refusal::Unauthenticated(_))), "yt-global-id's token: refused here");
	let forged = other.token(json!({ "iss": "https://id.myapp.dev/api/auth", "aud": ["m1"], "sub": "u1", "exp": NOW + 600 }));
	assert!(matches!(call(&forged, None), Err(Refusal::Unauthenticated(m)) if m.contains("token")), "its issuer's name, another key");
	let elsewhere = own.token(json!({ "iss": "https://id.other.dev", "aud": ["m1"], "sub": "u1", "exp": NOW + 600 }));
	assert!(matches!(call(&elsewhere, None), Err(Refusal::Unauthenticated(m)) if m.contains("another issuer")));
	let not_door = own.token(json!({ "iss": "https://id.myapp.dev/api/auth", "aud": ["m2"], "sub": "u1", "exp": NOW + 600 }));
	assert!(matches!(call(&not_door, None), Err(Refusal::Unauthenticated(m)) if m.contains("aud")), "this door's audience still");
	let someone = own.token(json!({ "iss": "https://id.myapp.dev/api/auth", "aud": ["m1"], "sub": "u2", "exp": NOW + 600 }));
	assert!(matches!(call(&someone, None), Err(Refusal::Denied(m)) if m.contains("another user")), "the cell's user still");
}

/// [tenant-issuer] a join into a database with its own sign-in: its issuer's token; one whose keys do not read
/// refuses every token - yt-global-id's too
#[test]
fn a_join_into_a_database_with_its_own_sign_in() {
	let (own, global, k) = (Issuer::new(), Issuer::new(), p256());
	let v = own_view(&own, "https://id.myapp.dev/api/auth");
	let mut c = conn(&k, false);
	c.cell = "dddddddd-dddd-4ddd-8ddd-dddddddddddd".into();
	let join = |token: &str, db: &str| {
		let auth = format!("DPoP {token}");
		let p = proof(&k, SIGNIN, token, NOW).unwrap();
		let a = Asked { path: SIGNIN, authorization: Some(&auth), proof: Some(&p), join_db: Some(db) };
		check_any(&c, &v, &a, Some(&global.keys), &rules(), &Seen::default(), NOW)
	};
	let mine = own.token(json!({ "iss": "https://id.myapp.dev/api/auth", "aud": "m1", "sub": "u5", "exp": NOW + 600 }));
	assert_eq!(join(&mine, "a_7f3k").unwrap().db, "a_7f3k");
	assert!(join(&mine, "a_9").is_err(), "its token into a database without its own sign-in: yt-global-id's keys, refused");
	// a developer's own sign-in may name its users anything: a subject that is the database's backend's mark is nobody's
	for sub in ["*", "u5:*", "a/b", "", "u 5"] {
		let t = own.token(json!({ "iss": "https://id.myapp.dev/api/auth", "aud": "m1", "sub": sub, "exp": NOW + 600 }));
		assert!(matches!(join(&t, "a_7f3k"), Err(Refusal::Unauthenticated(m)) if m.contains("sub")), "{sub:?}");
	}
	assert!(matches!(join(&global.token(claims("u5", "org1")), "a_bad"), Err(Refusal::Unauthenticated(m)) if m.contains("do not read")),
		"own keys that do not read: refused, never yt-global-id's");
}

/// ytserv is told of a joined, proven cell's call of a path that is none of the door's - and of nothing else
#[test]
fn a_joined_cells_call_past_the_door_is_told() {
	let (k, v) = (p256(), view());
	let joined = conn(&k, true);
	assert!(told(&joined, &v, "/leader.Leader/register") && told(&joined, &v, "/rg.Grpc/ping") && told(&joined, &v, "/"));
	for p in ["/link.Link/fetch", "/etcdserverpb.Auth/UserAdd", "/grpc.health.v1.Health/Check", "/grpc.reflection.v1.ServerReflection/ServerReflectionInfo"] {
		assert!(!told(&joined, &v, p), "{p}: the door's own, or a client library's");
	}
	let unjoined = Conn { cell: "dddddddd-dddd-4ddd-8ddd-dddddddddddd".into(), ..joined.clone() };
	let revoked = Conn { fps: vec!["SHA256:gone".into()], ..joined.clone() };
	for c in [conn(&k, false), unjoined, revoked] {
		assert!(!told(&c, &v, "/leader.Leader/register"), "attributed to no user: {c:?}");
	}
}
