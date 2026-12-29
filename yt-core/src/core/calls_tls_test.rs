// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
//! What a leaf sends before it is on TLS: its sign-in, with no token, and nothing else.
use std::sync::{Arc, Mutex};

use yt_core_proto::link::link_server::{Link, LinkServer};
use yt_core_proto::link::{LinkGrant, LinkSignIn, RelayAck, RelayBatch, RelayFetch, SecretAnswer, SecretAsk};

use super::*;
use crate::above_test::Ca;
use crate::core::signin::sign_in;
use crate::tls::Tls;

type Calls = Arc<Mutex<Vec<(&'static str, bool, String)>>>;

/// A door above: `tls` which one, `ca` what it countersigns with - none: it lets everyone in and proves nothing
#[derive(Clone)]
struct Door {
	tls: bool,
	ca: Option<Arc<Ca>>,
	calls: Calls,
}

impl Door {
	fn saw(&self, what: &'static str, token: String) {
		self.calls.lock().unwrap().push((what, self.tls, token));
	}
}

#[tonic::async_trait]
impl Link for Door {
	async fn signin(&self, r: tonic::Request<LinkSignIn>) -> Result<tonic::Response<LinkGrant>, tonic::Status> {
		let r = r.into_inner();
		self.saw("signin", r.token.clone());
		let (ca_signed, ca_roots) = self.ca.as_ref().map(|c| (c.countersign(&r.ca_cert), vec![c.root.to_der().unwrap()])).unwrap_or_default();
		Ok(tonic::Response::new(LinkGrant { granted: true, challenge: b"c".to_vec(), ca_signed, ca_roots, ..Default::default() }))
	}
	async fn secret(&self, _: tonic::Request<SecretAsk>) -> Result<tonic::Response<SecretAnswer>, tonic::Status> {
		self.saw("secret", String::new());
		Ok(tonic::Response::new(SecretAnswer::default()))
	}
	async fn fetch(&self, _: tonic::Request<RelayFetch>) -> Result<tonic::Response<RelayBatch>, tonic::Status> {
		self.saw("fetch", String::new());
		Ok(tonic::Response::new(RelayBatch::default()))
	}
	async fn deliver(&self, _: tonic::Request<RelayBatch>) -> Result<tonic::Response<RelayAck>, tonic::Status> {
		self.saw("deliver", String::new());
		Ok(tonic::Response::new(RelayAck::default()))
	}
}

/// A cluster above with `ca`'s door, handing out `hands`: its address, and the calls it took
async fn above(ca: &Ca, hands: Option<Arc<Ca>>) -> (String, Calls) {
	let l = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
	let host = format!("http://{}", l.local_addr().unwrap());
	let calls = Calls::default();
	let (over_tls, plain) = ca.serve(l);
	for (tls, incoming) in [(true, over_tls), (false, plain)] {
		let door = Door { tls, ca: hands.clone(), calls: calls.clone() };
		tokio::spawn(tonic::transport::Server::builder().add_service(LinkServer::new(door)).serve_with_incoming(incoming));
	}
	(host, calls)
}

struct Dir(std::path::PathBuf);
impl Drop for Dir {
	fn drop(&mut self) {
		let _ = std::fs::remove_dir_all(&self.0);
	}
}

fn leaf(host: &str, pin: Option<&str>) -> (Node, Dir) {
	let dir = std::env::temp_dir().join(format!("yt-leaf-{}", yt_core_proto::uuid::Uuid::new_v4()));
	let id = 0xdddddddd_dddd_4ddd_8ddd_dddddddddddd_u128;
	let tls = Tls::open(&dir, &yt_core_proto::uuid::Uuid::from_u128(id).to_string(), pin).unwrap();
	(Node::new(id, vec![host.to_string()]).with_tls(Arc::new(tls)), Dir(dir))
}

fn seen(c: &Calls) -> Vec<(&'static str, bool)> {
	c.lock().unwrap().iter().map(|(w, t, _)| (*w, *t)).collect()
}

/// [mtls] the first sign-in is plaintext and brings the certificates; all after it is TLS, a caller's checked too
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn nothing_but_the_first_sign_in_is_plaintext() {
	let ca = Arc::new(Ca::new());
	let (host, calls) = above(&ca, Some(ca.clone())).await;
	let (node, _d) = leaf(&host, Some(&ca.pin()));
	let e = fetch(&node, &host, RelayFetch::default()).await.unwrap_err();
	assert!(e.starts_with("YT-E099 "), "before the sign-in: {e}");
	assert!(sign_in(&node, "above").await.unwrap().granted);
	fetch(&node, &host, RelayFetch::default()).await.unwrap();
	deliver(&node, &host, RelayBatch::default()).await.unwrap();
	secret(&node, &host, SecretAsk::default()).await.unwrap();
	assert!(sign_in(&node, "above").await.unwrap().granted);
	assert_eq!(seen(&calls), [("signin", false), ("fetch", true), ("deliver", true), ("secret", true), ("signin", true)]);
}

/// [mtls] one that lets the leaf in and is not the cluster of `upper_root` - no certificate, or another CA's - gets no
/// row and no secret
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn an_impostor_above_gets_no_row() {
	let real = Ca::new();
	for hands in [None, Some(Arc::new(Ca::new()))] {
		let (host, calls) = above(&Ca::new(), hands).await;
		let (node, _d) = leaf(&host, Some(&real.pin()));
		assert!(sign_in(&node, "above").await.unwrap().granted, "it says so");
		for e in [fetch(&node, &host, RelayFetch::default()).await.err(), deliver(&node, &host, RelayBatch::default()).await.err(),
			secret(&node, &host, SecretAsk::default()).await.err()] {
			assert!(e.as_deref().is_some_and(|e| e.starts_with("YT-E099 ")), "{e:?}");
		}
		assert_eq!(seen(&calls), [("signin", false)]);
	}
}

/// [mtls] a user's token goes over TLS or not at all: a door whose TLS does not get through is not signed in to in
/// plaintext with it
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_token_is_never_sent_in_plaintext() {
	let (host, calls) = above(&Ca::new(), None).await;
	let (node, _d) = leaf(&host, Some(&Ca::new().pin()));
	node.join_as_cell("eyJ.a.b", "appdb").await;
	assert!(sign_in(&node, "above").await.is_err());
	assert_eq!(seen(&calls), []);
}

/// [mtls] no `upper_root`: no call at all, the sign-in too
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn with_no_root_nothing_is_linked() {
	let ca = Arc::new(Ca::new());
	let (host, calls) = above(&ca, Some(ca.clone())).await;
	let (node, _d) = leaf(&host, None);
	node.join_as_cell("eyJ.a.b", "appdb").await;
	let e = sign_in(&node, "above").await.err().unwrap();
	assert!(e.contains("YT-E042 "), "{e}");
	assert_eq!(seen(&calls), []);
}
