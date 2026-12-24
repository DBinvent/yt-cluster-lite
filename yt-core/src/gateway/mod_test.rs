// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
use super::*;
use openssl::asn1::Asn1Time;
use openssl::bn::BigNum;
use openssl::ec::{EcGroup, EcKey};
use openssl::hash::MessageDigest;
use openssl::nid::Nid;
use openssl::pkey::{PKey, Private};
use openssl::x509::extension::BasicConstraints;
use openssl::x509::{X509Builder, X509NameBuilder};

fn p256() -> PKey<Private> {
	PKey::from_ec_key(EcKey::generate(&EcGroup::from_curve_name(Nid::X9_62_PRIME256V1).unwrap()).unwrap()).unwrap()
}

/// a certificate of `cn` with `key`, issued by `by` (itself when none), a CA when `ca`
fn cert(cn: &str, key: &PKey<Private>, by: Option<(&X509, &PKey<Private>)>, ca: bool) -> X509 {
	let mut n = X509NameBuilder::new().unwrap();
	n.append_entry_by_nid(Nid::COMMONNAME, cn).unwrap();
	let n = n.build();
	let mut b = X509Builder::new().unwrap();
	b.set_version(2).unwrap();
	b.set_serial_number(&BigNum::from_u32(rand_u32()).unwrap().to_asn1_integer().unwrap()).unwrap();
	b.set_subject_name(&n).unwrap();
	b.set_issuer_name(by.map(|(c, _)| c.subject_name()).unwrap_or(&n)).unwrap();
	b.set_not_before(&Asn1Time::days_from_now(0).unwrap()).unwrap();
	b.set_not_after(&Asn1Time::days_from_now(30).unwrap()).unwrap();
	b.set_pubkey(key).unwrap();
	if ca {
		b.append_extension(BasicConstraints::new().critical().ca().build().unwrap()).unwrap();
	}
	b.sign(by.map(|(_, k)| k).unwrap_or(key), MessageDigest::sha256()).unwrap();
	b.build()
}

fn rand_u32() -> u32 {
	let mut b = [0u8; 4];
	openssl::rand::rand_bytes(&mut b).unwrap();
	u32::from_be_bytes(b) >> 1
}

const CELL: &str = "cccccccc-cccc-4ccc-8ccc-cccccccccccc";
const GW: &str = "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee";

/// the cluster's root, a cell's CA countersigned by it, the cell's leaf from that CA
struct Chain {
	root: X509,
	signed_ca: X509,
	leaf: X509,
	leaf_key: PKey<Private>,
}

fn chain(cell: &str) -> Chain {
	let (rk, ck, lk) = (p256(), p256(), p256());
	let root = cert("yt-cluster root", &rk, None, true);
	let signed_ca = cert(&format!("lite {cell} CA"), &ck, Some((&root, &rk)), true);
	let leaf = cert(cell, &lk, Some((&signed_ca, &ck)), false);
	Chain { root, signed_ca, leaf, leaf_key: lk }
}

/// a cell's leaf through its countersigned CA chains to the cluster's root; its key's thumbprint is
/// the one its proofs are signed with
#[test]
fn a_joined_cells_chain_is_proved() {
	let c = chain(CELL);
	let conn = conn_of(&c.leaf, std::slice::from_ref(&c.signed_ca), std::slice::from_ref(&c.root), GW);
	assert_eq!(conn.cell, CELL);
	assert!(conn.chained);
	let public = PKey::public_key_from_der(&c.leaf_key.public_key_to_der().unwrap()).unwrap();
	assert_eq!(conn.jkt, crate::dpop::thumbprint(&crate::dpop::jwk_of(&public).unwrap()).unwrap());
	assert_eq!(conn.fps.len(), 2, "the leaf's key and its CA's, for the revoked ones");
	assert_eq!(conn.fps[0], cert_fp(&c.leaf).unwrap());
}

/// not joined yet, another cluster's, a CA named for another cell, a leaf naming the gateway: no
#[test]
fn a_chain_not_proved_is_the_sign_in_only() {
	let c = chain(CELL);
	let other = chain(CELL);
	let not_joined = conn_of(&c.leaf, &[], std::slice::from_ref(&c.root), GW);
	assert!(!not_joined.chained && not_joined.cell == CELL, "no CA sent: its sign-in only");
	assert!(!conn_of(&c.leaf, std::slice::from_ref(&c.signed_ca), std::slice::from_ref(&other.root), GW).chained, "another root");
	// a CA countersigned for one cell issuing a leaf that names another
	let (ck, lk) = (p256(), p256());
	let rk = p256();
	let root = cert("yt-cluster root", &rk, None, true);
	let ca = cert(&format!("lite {CELL} CA"), &ck, Some((&root, &rk)), true);
	let forged = cert("dddddddd-dddd-4ddd-8ddd-dddddddddddd", &lk, Some((&ca, &ck)), false);
	assert!(!conn_of(&forged, std::slice::from_ref(&ca), std::slice::from_ref(&root), GW).chained, "a CA names its own cell only");
	// a leaf naming the gateway
	let g = chain(GW);
	let as_gw = conn_of(&g.leaf, std::slice::from_ref(&g.signed_ca), std::slice::from_ref(&g.root), &GW.to_uppercase());
	assert!(as_gw.cell.is_empty() && !as_gw.chained, "no cell is the gateway");
}

/// the view's CAs (ytserv's `/yt/gw/ca/`) are trusted beside the roots held
#[test]
fn the_published_cas_are_read() {
	let c = chain(CELL);
	let pem = c.root.to_pem().unwrap();
	let v = View::of(&[(b"/yt/gw/ca/SHA256:r".to_vec(), pem.clone()), (b"/yt/gw/ca/SHA256:e".to_vec(), Vec::new())]);
	assert_eq!(v.cas.len(), 1, "an empty value is passed over");
	assert_eq!(X509::from_pem(&v.cas[0]).unwrap().to_der().unwrap(), c.root.to_der().unwrap(), "trimmed, the same certificate");
	let trusted: Vec<X509> = v.cas.iter().filter_map(|p| X509::from_pem(p).ok()).collect();
	assert!(conn_of(&c.leaf, std::slice::from_ref(&c.signed_ca), &trusted, GW).chained);
}

/// the end of a prefix's range, and a gRPC frame's message
#[test]
fn ranges_and_frames() {
	assert_eq!(prefix_end(b"/yt/gw/"), b"/yt/gw0".to_vec());
	assert_eq!(prefix_end(&[b'a', 0xff]), b"b".to_vec());
	assert_eq!(prefix_end(&[0xff]), vec![0]);
	let mut f = vec![0, 0, 0, 0, 3];
	f.extend_from_slice(b"abcdef");
	assert_eq!(grpc_message(&f), Some(&b"abc"[..]));
	assert_eq!(grpc_message(&[1, 0, 0, 0, 1, 9]), None, "compressed: not read");
	assert_eq!(grpc_message(&[0, 0, 0, 0, 9, 1]), None, "short");
	// a join's sign-in names its database
	let s = LinkSignIn { db: "a_9".into(), ..Default::default() };
	let m = prost::Message::encode_to_vec(&s);
	let mut frame = vec![0];
	frame.extend_from_slice(&(m.len() as u32).to_be_bytes());
	frame.extend_from_slice(&m);
	let got = grpc_message(&frame).and_then(|m| <LinkSignIn as prost::Message>::decode(m).ok()).map(|s| s.db);
	assert_eq!(got.as_deref(), Some("a_9"));
}

/// a cell the cluster let in is known at once, and stays known by the reads that do not name it yet; one the state
/// names is the state's, and a cell let in long ago and named by no read is known no more
#[test]
fn a_cell_let_in_is_known_at_once() {
	let read = |s: &str| View::of(&s.split_whitespace().map(|c| (format!("/yt/gw/cell/{c}").into_bytes(), b"a_1:u2".to_vec())).collect::<Vec<_>>());
	let a = Admitted { cell: CELL.into(), db: "a_1".into(), user: "u1".into(), exp: 0, dev: None, nick: None };
	let known = |c: &Cells| c.view.cells.get(CELL).map(|(db, u)| format!("{db}:{u}"));
	let mut c = Cells::default();
	c.read(read(GW));
	assert_eq!(known(&c), None);
	let before = c.view.clone();
	c.let_in(&a);
	assert_eq!(known(&c).as_deref(), Some("a_1:u1"));
	assert!(!before.cells.contains_key(CELL), "a call's own view is left as it was");
	c.read(read(GW));
	assert_eq!(known(&c).as_deref(), Some("a_1:u1"), "a read begun before it, or ytserv's key not written yet");
	assert!(c.view.cells.contains_key(GW), "the others beside it");
	c.read(read(CELL));
	assert_eq!((known(&c).as_deref(), c.let_in.len()), (Some("a_1:u2"), 0), "the state's from then on");
	c.let_in(&a);
	assert_eq!(known(&c).as_deref(), Some("a_1:u2"), "a cell the state names is not changed by a sign-in");
	c.read(read(GW));
	assert_eq!(known(&c), None, "taken away");
	c.let_in(&a);
	if let Some(at) = Instant::now().checked_sub(LET_IN) {
		c.let_in.get_mut(CELL).unwrap().0 = at;
		c.read(read(GW));
		assert_eq!(known(&c), None, "no key of its came in time");
	}
	// the answer that lets it in
	let frame = |g: LinkGrant| { let m = prost::Message::encode_to_vec(&g); [&[0][..], &(m.len() as u32).to_be_bytes(), &m].concat() };
	assert!(granted(&frame(LinkGrant { granted: true, ..Default::default() })));
	assert!(!granted(&frame(LinkGrant { reason: "it waits".into(), ..Default::default() })) && !granted(b""), "none - refused with a status alone");
}

/// a stream let through ends with status 16 when its token expires
#[tokio::test]
async fn a_stream_ends_when_its_token_expires() {
	let (tx, rx) = tokio::sync::mpsc::channel::<Result<Frame<Bytes>, tonic::Status>>(4);
	let inner = tonic::body::Body::new(http_body_util::StreamBody::new(tokio_stream::wrappers::ReceiverStream::new(rx)));
	let mut until = Until::new(inner, Duration::from_millis(50), Duration::from_secs(60), Box::new(|| None));
	tx.send(Ok(Frame::data(Bytes::from_static(b"x")))).await.unwrap();
	let first = until.frame().await.unwrap().unwrap();
	assert_eq!(first.into_data().unwrap(), Bytes::from_static(b"x"));
	let last = until.frame().await.unwrap().unwrap();
	let t = last.into_trailers().unwrap();
	assert_eq!(t.get("grpc-status").unwrap(), "16");
	assert!(until.frame().await.is_none() && until.is_end_stream());
	drop(tx);
}

/// an open stream ends with the refusal's status once the cells' state lets it through no more, its token still good
#[tokio::test]
async fn a_stream_ends_when_its_user_is_banned() {
	let banned = Arc::new(std::sync::atomic::AtomicBool::new(false));
	let (tx, rx) = tokio::sync::mpsc::channel::<Result<Frame<Bytes>, tonic::Status>>(4);
	let inner = tonic::body::Body::new(http_body_util::StreamBody::new(tokio_stream::wrappers::ReceiverStream::new(rx)));
	let b = banned.clone();
	let over = move || b.load(std::sync::atomic::Ordering::Relaxed).then(|| Refusal::Denied("the user is banned".to_string()));
	let mut until = Until::new(inner, Duration::from_secs(600), Duration::from_millis(20), Box::new(over));
	tx.send(Ok(Frame::data(Bytes::from_static(b"x")))).await.unwrap();
	assert_eq!(until.frame().await.unwrap().unwrap().into_data().unwrap(), Bytes::from_static(b"x"));
	assert!(tokio::time::timeout(Duration::from_millis(100), until.frame()).await.is_err(), "open while the user is not banned");
	banned.store(true, std::sync::atomic::Ordering::Relaxed);
	let t = tokio::time::timeout(Duration::from_secs(5), until.frame()).await.expect("ended").unwrap().unwrap().into_trailers().unwrap();
	assert_eq!((t.get("grpc-status").unwrap().to_str().unwrap(), t.get("grpc-message").unwrap().to_str().unwrap()), ("7", "the user is banned"));
	assert!(until.frame().await.is_none() && until.is_end_stream());
	drop(tx);
}

/// [2.4, 2.11] a token of yt-global-id (Better Auth 1.7.31, its oauth-provider and JWT plugins: EdDSA,
/// `aud` a list holding the door, `org` from its claims hook, `cnf.jkt`) passes the door's check at its
/// own time, and the key it is bound to is the app's DPoP key by the door's thumbprint; the fixture is
/// remade by the back office's sign-in fixture (door-fixture.mjs, DBinvent's)
#[test]
fn a_better_auth_token_passes_the_door() {
	let f: serde_json::Value = serde_json::from_str(include_str!("testdata/better-auth.json")).unwrap();
	let s = |k: &str| f[k].as_str().unwrap().to_string();
	let keys = token::Keys::parse(&f["jwks"].to_string()).unwrap();
	let rules = token::Rules { issuer: s("issuer"), audience: s("audience"), org_claim: "org".into() };
	let at = f["iat"].as_i64().unwrap() + 1;
	let c = token::check(&s("access_token"), &keys, &rules, at).unwrap();
	assert_eq!((c.sub.as_str(), c.org.as_str()), (s("sub").as_str(), s("org").as_str()));
	assert_eq!(c.jkt.as_deref(), Some(s("jkt").as_str()));
	assert_eq!(crate::dpop::thumbprint(&f["dpop_jwk"]).unwrap(), s("jkt"), "the door's thumbprint of the app's key");
	let other = token::Rules { audience: "https://m2.example.com".into(), ..rules.clone() };
	assert!(token::check(&s("access_token"), &keys, &other, at).unwrap_err().contains("aud"), "another door's: refused");
	assert!(token::check(&s("access_token"), &keys, &rules, f["exp"].as_i64().unwrap() + 6).is_err(), "expired: refused");
	let mut t = s("access_token");
	t.replace_range(t.len() - 4.., "AAAA");
	assert!(token::check(&t, &keys, &rules, at).is_err(), "another signature: refused");
}

/// [2.20] the door reads its cells' state naming itself in x-yt-cell - ytserv's etcd refuses a gateway's
/// call that names no cell (YT-E1977), and lets one naming itself read /yt/gw/ only
#[test]
fn the_doors_own_read_names_the_door() {
	let r = view_request("dffda0df-645c-4b91-980e-bc14f0612b2c").unwrap();
	assert_eq!(r.metadata().get(CELL_HEADER).unwrap(), "dffda0df-645c-4b91-980e-bc14f0612b2c");
	assert_eq!(r.get_ref().key, b"/yt/gw/".to_vec());
	assert_eq!(r.get_ref().range_end, b"/yt/gw0".to_vec());
	assert!(view_request("bad\nvalue").is_err());
}

/// a call refused at the door is told in the cell's name with the path it asked for, in plain characters - and a
/// cell cannot tell of itself through the door
#[test]
fn a_refused_call_is_told_in_the_cells_name() {
	let r = refused_request("cccccccc-cccc-4ccc-8ccc-cccccccccccc", "/leader.Leader/reg\u{e9}ister\r\nx: y").unwrap();
	assert_eq!(r.metadata().get(CELL_HEADER).unwrap(), "cccccccc-cccc-4ccc-8ccc-cccccccccccc");
	assert_eq!(r.metadata().get(REFUSED_HEADER).unwrap(), "/leader.Leader/registerx:y");
	assert!(refused_request("c", &"x".repeat(9000)).unwrap().metadata().get(REFUSED_HEADER).unwrap().len() == 160);
	assert!(STRIPPED.contains(&REFUSED_HEADER));
}
