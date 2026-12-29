// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
//! The lite node's version of a replaceable file: the calls to the cluster above, over
//! the public Link service. (ytserv has its own `calls.rs`: its peer pool, and a
//! target that is not leading there.)
//!
//! One channel to the target, kept between calls and made again after a failure, a
//! new target, or once TLS is held (review of 2026-11-13: a TCP and TLS handshake a
//! second otherwise).
use tonic::transport::Channel;
use yt_core_proto::link::link_client::LinkClient;
use yt_core_proto::link::{LinkGrant, LinkSignIn, RelayAck, RelayBatch, RelayFetch};
#[cfg(feature = "tls")]
use yt_core_proto::link::{SecretAnswer, SecretAsk};

use super::relay::CALL_TIMEOUT;
use super::store::Node;

/// A node of the cluster above: its address.
pub type Target = String;

/// The host to call: the configured ones in turn, the next one after a failure.
pub async fn target(node: &Node, _az: &str) -> Option<Target> {
	if node.hosts.is_empty() {
		return None;
	}
	let i = *node.next_host.lock().await % node.hosts.len();
	Some(node.hosts[i].clone())
}

/// The target failed: the next host next time.
pub async fn forget(node: &Node, _az: &str) {
	let mut i = node.next_host.lock().await;
	*i = i.wrapping_add(1);
}

/// Which turn of the hosts the calls are at: it changes whenever a target is forgotten.
/// The cluster above admits a lite node on the node it signed in through, so a new target
/// is signed in to before anything else is asked of it.
pub async fn turn(node: &Node) -> usize {
	*node.next_host.lock().await
}

/// how long a host may take to answer the dial: an unreachable one is left soon
const CONNECT_TIMEOUT: std::time::Duration = std::time::Duration::from_secs(5);

/// yt-lite, once the cluster above countersigned its CA: every call is TLS (crate::tls) -
/// `Some`, with which change of the chain it holds this is. A channel is kept for one of
/// them: after the cluster handed over another countersigned CA or other roots, the next
/// call connects again and presents the new chain (review of 2026-11-13).
#[cfg_attr(not(feature = "tls"), allow(unused_variables))]
fn tls_held(node: &Node) -> Option<u64> {
	#[cfg(feature = "tls")]
	if let Some(t) = &node.tls {
		// [dpop] behind a gateway (a token given) every call is TLS, the first sign-in too: its
		// chain checked by the pinned root until the roots are held
		let gated = node.gated.load(std::sync::atomic::Ordering::Relaxed) && t.pinned();
		return (t.ready() || gated).then(|| t.generation());
	}
	None
}

/// A channel to `t`: TLS when `tls` - every reconnect too - else plaintext, the sign-in
/// being the one call the cluster above takes so.
#[cfg_attr(not(feature = "tls"), allow(unused_variables))]
async fn connect(node: &Node, t: &Target, tls: bool) -> Result<Channel, String> {
	#[cfg(feature = "tls")]
	if let Some(own) = &node.tls {
		own.rooted()?;
	}
	#[cfg(feature = "tls")]
	if let Some(tls) = node.tls.as_ref().filter(|_| tls) {
		let addr = t.trim().trim_start_matches("http://").trim_start_matches("https://").trim_end_matches('/').to_string();
		let ep = tonic::transport::Endpoint::from_shared(format!("http://{}", addr)).map_err(|e| format!("{}: {}", t, e))?
			.connect_timeout(CONNECT_TIMEOUT);
		let tls = tls.clone();
		return ep.connect_with_connector(tower::service_fn(move |_: tonic::transport::Uri| {
			let (tls, addr) = (tls.clone(), addr.clone());
			async move { tls.dial(&addr, CONNECT_TIMEOUT).await.map(hyper_util::rt::TokioIo::new) }
		})).await.map_err(|e| t!("lite-call-tls", host = t, error = e));
	}
	tonic::transport::Endpoint::new(t.clone()).map_err(|e| format!("{}: {}", t, e))?
		.connect_timeout(CONNECT_TIMEOUT).connect().await.map_err(|e| format!("{}: {}", t, e))
}

/// The client of `t`, on the kept channel when it is to the same target the same way.
async fn client(node: &Node, t: &Target) -> Result<LinkClient<Channel>, String> {
	let tls = tls_held(node);
	if let Some((kt, ktls, ch)) = node.channel.lock().await.as_ref()
		&& kt == t && *ktls == tls {
			return Ok(LinkClient::new(ch.clone()));
		}
	let ch = connect(node, t, tls.is_some()).await?;
	*node.channel.lock().await = Some((t.clone(), tls, ch.clone()));
	Ok(LinkClient::new(ch))
}

/// The client of a call that carries rows or secrets. A node with a CA of its own sends none before it holds
/// the chain its `upper_root` knows: the plaintext answer that let it in proves nobody
async fn sure_client(node: &Node, t: &Target) -> Result<LinkClient<Channel>, String> {
	#[cfg(feature = "tls")]
	if node.tls.is_some() && tls_held(node).is_none() {
		return Err(t!("lite-no-tls", host = t));
	}
	client(node, t).await
}

/// A call failed: its channel is not kept.
async fn failed(node: &Node, t: &Target, e: tonic::Status) -> String {
	*node.channel.lock().await = None;
	no_link(t, &e).unwrap_or_else(|| e.message().to_string())
}

/// A node that has no Link service - a YT Cluster before 1.21 - answers Unimplemented, with
/// no text: said as what it is, the host named
fn no_link(t: &Target, e: &tonic::Status) -> Option<String> {
	(e.code() == tonic::Code::Unimplemented).then(|| t!("lite-no-link-service", host = t))
}

/// [compat] What a YT Cluster leader before 1.21 answers a sign-in that names no az - a
/// lite node's, which it does not know: its words, as that release says them
const BEFORE_LITE: &str = "sign-in carried a level but no target_az";

/// A refusal of the cluster above as yt-lite says it: one from a leader before 1.21 with
/// what that means, any other as it is
pub fn refused(reason: &str) -> String {
	if reason.contains(BEFORE_LITE) {
		t!("lite-leader-before-link", reason = reason)
	} else {
		t!("lite-signin-refused", reason = reason)
	}
}

fn timed<T>(m: T) -> tonic::Request<T> {
	let mut r = tonic::Request::new(m);
	r.set_timeout(CALL_TIMEOUT);
	r
}

/// [dpop] YT global 2.20: a call of `path` with the user's access token and its proof, when the
/// node holds a token (`Node::use_access_token`) and its TLS key - a cell behind a gateway; else as
/// `timed`. A proof that cannot be made leaves the headers out: the gateway refuses the call, said there
#[cfg_attr(not(feature = "tls"), allow(unused_variables))]
fn dressed<T>(node: &Node, m: T, path: &str) -> tonic::Request<T> {
	let mut r = timed(m);
	#[cfg(feature = "tls")]
	if let (Some(tls), Some(token)) = (node.tls.as_ref(), node.access_token()) {
		let now = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs() as i64).unwrap_or(0);
		if let Ok(headers) = tls.dpop_headers(path, &token, now) {
			for (k, v) in headers {
				if let Ok(v) = v.parse() {
					r.metadata_mut().insert(k, v);
				}
			}
		}
	}
	r
}

pub async fn fetch(node: &Node, t: &Target, req: RelayFetch) -> Result<RelayBatch, String> {
	match sure_client(node, t).await?.fetch(dressed(node, req, "/link.Link/fetch")).await {
		Ok(r) => Ok(r.into_inner()),
		Err(e) => Err(failed(node, t, e).await),
	}
}

pub async fn deliver(node: &Node, t: &Target, batch: RelayBatch) -> Result<RelayAck, String> {
	match sure_client(node, t).await?.deliver(dressed(node, batch, "/link.Link/deliver")).await {
		Ok(r) => Ok(r.into_inner()),
		Err(e) => Err(failed(node, t, e).await),
	}
}

/// [user-secret] A call on the user's own secrets (crate::secret); a refusal is in the answer
#[cfg(feature = "tls")]
pub async fn secret(node: &Node, t: &Target, ask: SecretAsk) -> Result<SecretAnswer, String> {
	match sure_client(node, t).await?.secret(dressed(node, ask, "/link.Link/secret")).await {
		Ok(r) => Ok(r.into_inner()),
		// a cluster from before this call: the link itself goes on
		Err(e) if e.code() == tonic::Code::Unimplemented => Err(t!("lite-secret-old", host = t)),
		Err(e) => Err(failed(node, t, e).await),
	}
}

/// A sign-in: on TLS once it is held; plaintext when TLS does not get through - the one
/// call the cluster above takes either way, and the one that brings what TLS to it needs (its
/// roots after a rotation there, a CA countersigned again). Only then: an answer the az
/// above gave over TLS stands - it took the challenge, so the same sign-in again would be
/// refused (review of 2026-11-13). Never plaintext with a user's token in it, nor to a gateway, which
/// speaks TLS alone.
pub async fn signin(node: &Node, t: &Target, req: LinkSignIn) -> Result<LinkGrant, String> {
	let tls = tls_held(node).is_some();
	let first = match client(node, t).await {
		Ok(mut c) => match c.signin(dressed(node, req.clone(), "/link.Link/signin")).await {
			Ok(r) => return Ok(r.into_inner()),
			Err(e) => {
				let through = !matches!(e.code(), tonic::Code::Unavailable | tonic::Code::Unknown);
				let m = failed(node, t, e).await;
				if through || !tls {
					return Err(m);
				}
				m
			}
		},
		Err(e) if tls => e,
		Err(e) => return Err(e),
	};
	if !req.token.is_empty() || node.gated.load(std::sync::atomic::Ordering::Relaxed) {
		return Err(first);
	}
	// The answer over plaintext is unauthenticated (review of 2026-11-13). What it hands over
	// for TLS is taken only as it chains to the root pinned in `upper_root` (tls.rs `take`);
	// its `granted` and `az` are taken as they are: the az is shown, no more, and the fetch
	// and deliver after it are TLS again, which a node without the cluster's chain cannot answer.
	let ch = connect(node, t, false).await.map_err(|e| t!("lite-call-then-plaintext", first = first, error = e))?;
	LinkClient::new(ch).signin(timed(req)).await.map(|r| r.into_inner())
		.map_err(|e| t!("lite-call-then-plaintext", first = first, error = no_link(t, &e).unwrap_or_else(|| e.message().to_string())))
}

#[cfg(all(test, feature = "service"))]
#[path = "calls_tls_test.rs"]
mod tls_tests;

#[cfg(test)]
mod tests {
	use super::*;

	/// [compat] a node of a YT Cluster before 1.21 has no Link service: it answers
	/// Unimplemented with no text, which is said as what it is, the host named
	#[test]
	fn a_node_with_no_link_service_is_said_as_one() {
		crate::i18n::set("en");
		let host = "http://u2:7421".to_string();
		let m = no_link(&host, &tonic::Status::unimplemented("")).unwrap();
		assert!(m.starts_with("YT-E077 http://u2:7421 has no Link service"), "{m}");
		assert!(no_link(&host, &tonic::Status::unavailable("refused")).is_none(), "another failure is said as it is");
	}

	/// [compat] a leader before 1.21 refuses a sign-in with no az in its own words: said with
	/// what that means; any other refusal as it is
	#[test]
	fn a_refusal_of_a_leader_before_lite_nodes_says_so() {
		crate::i18n::set("en");
		let old = "sign-in carried a level but no target_az, so there is no cluster to match a key against";
		let m = refused(old);
		assert!(m.starts_with("YT-E078 ") && m.contains(old) && m.contains("1.21"), "{m}");
		let m = refused("lite node x awaits approval");
		assert_eq!(m, "YT-E051 the cluster above refused the sign-in: lite node x awaits approval");
	}
	/// [dpop] a node holding an access token sends it with a proof by its TLS key on each call, the
	/// proof for that call's path; with none - or no TLS - the call goes as before. Every call TLS once
	/// a token is given and a root pinned (behind a gateway the sign-in too)
	#[cfg(feature = "tls")]
	#[test]
	fn a_token_rides_each_call_with_its_proof() {
		let d = std::env::temp_dir().join(format!("yt-lite-dpop-{}", std::process::id()));
		let tls = std::sync::Arc::new(crate::tls::Tls::open(&d, "dddddddd-dddd-4ddd-8ddd-dddddddddddd", Some("SHA256:pin")).unwrap());
		let node = Node::new(1, vec!["http://up:7421".into()]).with_tls(tls);
		let plain = dressed(&node, (), "/link.Link/fetch");
		assert!(plain.metadata().get("authorization").is_none() && plain.metadata().get("dpop").is_none());
		assert_eq!(tls_held(&node), None, "no token, not countersigned: the sign-in plaintext as before");
		node.use_access_token(Some(" eyJ.t.k "));
		assert!(tls_held(&node).is_some(), "behind a gateway every call is TLS");
		let r = dressed(&node, (), "/link.Link/fetch");
		assert_eq!(r.metadata().get("authorization").unwrap(), "DPoP eyJ.t.k");
		let proof = r.metadata().get("dpop").unwrap().to_str().unwrap().to_string();
		let now = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap().as_secs() as i64;
		assert!(crate::dpop::check(&proof, "/link.Link/fetch", "eyJ.t.k", now).is_ok());
		assert!(crate::dpop::check(&proof, "/link.Link/deliver", "eyJ.t.k", now).is_err(), "a proof for its own call only");
		node.use_access_token(None);
		assert!(dressed(&node, (), "/link.Link/fetch").metadata().get("dpop").is_none());
		assert_eq!(tls_held(&node), None);
		let _ = std::fs::remove_dir_all(&d);
	}
}
