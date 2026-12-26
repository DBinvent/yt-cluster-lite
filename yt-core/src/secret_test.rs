// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
use std::collections::BTreeMap;
use std::sync::{Arc, Mutex};

use yt_core_proto::link::link_server::{Link, LinkServer};
use yt_core_proto::link::{LinkGrant, LinkSignIn, RelayAck, RelayBatch, RelayFetch, UserKey};

use super::*;

/// The cluster above as far as secrets go: it keeps what it is sent, for one user
#[derive(Default, Clone)]
struct Above {
	kept: Arc<Mutex<BTreeMap<String, Vec<u8>>>>,
	/// the user its grants name; none: a grant with no keys
	user: Option<&'static str>,
	refuse: Option<&'static str>,
}

type Answer<T> = Result<tonic::Response<T>, tonic::Status>;

#[tonic::async_trait]
impl Link for Above {
	async fn signin(&self, _r: tonic::Request<LinkSignIn>) -> Answer<LinkGrant> {
		let user_keys = self.user.map(|u| UserKey { version: 1, key: vec![7; 32], user: u.into(), db: "a_g1".into() }).into_iter().collect();
		Ok(tonic::Response::new(LinkGrant { granted: true, user_keys, ..Default::default() }))
	}
	async fn fetch(&self, _r: tonic::Request<RelayFetch>) -> Answer<RelayBatch> {
		Ok(tonic::Response::new(RelayBatch::default()))
	}
	async fn deliver(&self, _r: tonic::Request<RelayBatch>) -> Answer<RelayAck> {
		Ok(tonic::Response::new(RelayAck::default()))
	}
	async fn secret(&self, r: tonic::Request<SecretAsk>) -> Answer<SecretAnswer> {
		if self.refuse == Some("old") {
			return Err(tonic::Status::unimplemented(""));
		}
		if let Some(why) = self.refuse {
			return Ok(tonic::Response::new(SecretAnswer { error: why.into(), ..Default::default() }));
		}
		let (a, mut kept) = (r.into_inner(), self.kept.lock().unwrap());
		Ok(tonic::Response::new(match a.op() {
			SecretOp::SecretList => SecretAnswer { names: kept.keys().cloned().collect(), ..Default::default() },
			SecretOp::SecretGet => SecretAnswer { found: kept.contains_key(&a.name), sealed: kept.get(&a.name).cloned().unwrap_or_default(), ..Default::default() },
			SecretOp::SecretPut => SecretAnswer { found: kept.insert(a.name, a.sealed).is_some(), ..Default::default() },
			SecretOp::SecretRemove => SecretAnswer { found: kept.remove(&a.name).is_some(), ..Default::default() },
		}))
	}
}

async fn node(above: &Above) -> Node {
	let l = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
	let host = format!("http://{}", l.local_addr().unwrap());
	tokio::spawn(tonic::transport::Server::builder().add_service(LinkServer::new(above.clone()))
		.serve_with_incoming(tokio_stream::wrappers::TcpListenerStream::new(l)));
	Node::new(1, vec![host])
}

fn run(what: &str) -> Ask {
	Ask::parse(what).unwrap()
}

/// [user-secret] a secret is sealed before it leaves: the cluster above holds no plain value, and what it hands back
/// opens for its user and its name only
#[tokio::test]
async fn a_secret_is_set_read_listed_and_removed() {
	crate::i18n::set("en");
	let above = Above { user: Some("ana"), ..Default::default() };
	let n = node(&above).await;
	assert!(n.secret_put("token", b"t0p").await.unwrap_err().starts_with("YT-E089"), "no keys before a sign-in");
	signin::sign_in(&n, ABOVE).await.unwrap();
	assert_eq!(n.secret_get("token").await.unwrap(), None);
	n.secret_put("token", b"t0p").await.unwrap();
	n.secret_put("blob", &[0, 255, 1]).await.unwrap();
	let held = above.kept.lock().unwrap()["token"].clone();
	assert!(!held.windows(3).any(|w| w == b"t0p") && held.starts_with(b"YTE1"), "sealed on the way");
	assert_eq!(n.secret_get("token").await.unwrap().unwrap().as_slice(), b"t0p");
	assert_eq!(n.secret_get("blob").await.unwrap().unwrap().as_slice(), [0, 255, 1]);
	assert_eq!(n.secret_names().await.unwrap(), ["blob", "token"]);
	// another name's value in its place, or another user's: not opened
	above.kept.lock().unwrap().insert("blob".into(), held);
	assert!(n.secret_get("blob").await.is_err());
	let bob = node(&Above { user: Some("bob"), ..above.clone() }).await;
	signin::sign_in(&bob, ABOVE).await.unwrap();
	assert!(bob.secret_get("token").await.is_err());
	assert!(n.secret_remove("token").await.unwrap() && !n.secret_remove("token").await.unwrap());
	assert_eq!(n.secret_get("token").await.unwrap(), None);
}

#[tokio::test]
async fn a_refusal_is_said_as_the_cluster_says_it() {
	let n = node(&Above { user: Some("ana"), refuse: Some("YT-E2048 at most"), ..Default::default() }).await;
	signin::sign_in(&n, ABOVE).await.unwrap();
	assert_eq!(n.secret_put("token", b"x").await.unwrap_err(), "YT-E2048 at most");
	assert_eq!(n.secret_names().await.unwrap_err(), "YT-E2048 at most");
	crate::i18n::set("en");
	assert!(n.secret_put("big", &vec![b'x'; MAX_VALUE + 1]).await.unwrap_err().starts_with("YT-E096"), "not sent");
	let n = node(&Above { user: Some("ana"), refuse: Some("old"), ..Default::default() }).await;
	signin::sign_in(&n, ABOVE).await.unwrap();
	assert!(n.secret_names().await.unwrap_err().starts_with("YT-E098"), "a cluster from before the call");
}

#[test]
fn what_secret_asks_for_is_read() {
	crate::i18n::set("en");
	assert_eq!(run("list"), Ask::List);
	assert_eq!(run("get:a.b"), Ask::Get("a.b".into()));
	assert_eq!(run("put:t"), Ask::Put("t".into()));
	assert_eq!(run("remove:t"), Ask::Remove("t".into()));
	for bad in ["", "get", "get:", "set:x", "LIST"] {
		assert!(Ask::parse(bad).unwrap_err().starts_with("YT-E092"), "{bad:?}");
	}
}

/// [user-secret] `--secret`: signed in, asked, done - a value in and out as it is
#[tokio::test]
async fn one_ask_signs_in_and_ends() {
	crate::i18n::set("en");
	let above = Above { user: Some("ana"), ..Default::default() };
	async fn say(above: &Above, what: &str, input: &[u8]) -> Result<Vec<u8>, String> {
		let (n, mut out) = (node(above).await, Vec::new());
		once(&n, &run(what), &mut &input[..], &mut out).await.map(|_| out)
	}
	assert_eq!(say(&above, "put:token", b"line 1\nline 2\n").await.unwrap(), b"");
	assert_eq!(say(&above, "get:token", b"").await.unwrap(), b"line 1\nline 2\n", "nothing added or taken");
	assert_eq!(say(&above, "list", b"").await.unwrap(), b"token\n");
	assert!(say(&above, "get:none", b"").await.unwrap_err().starts_with("YT-E093"));
	assert!(say(&above, "remove:none", b"").await.unwrap_err().starts_with("YT-E093"));
	assert!(say(&above, "put:big", &vec![b'x'; MAX_VALUE + 1]).await.unwrap_err().starts_with("YT-E096"));
	assert_eq!(say(&above, "remove:token", b"").await.unwrap(), b"");
	assert!(above.kept.lock().unwrap().is_empty());
	assert!(say(&Above::default(), "list", b"").await.unwrap().is_empty(), "the names need no key");
}
