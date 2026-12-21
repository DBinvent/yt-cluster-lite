// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
//! The lite node's version of a replaceable file: what its sign-in offers, and
//! what it takes from the answer. (ytserv has its own `offer.rs`: the secret store,
//! rotation, continuity, the meter and splits.)
//!
//! yt-lite offers its one CA (crate::tls): the certificate as held, its key as the one
//! live, what it holds of the upper's roots, and the key's proof over the challenge the
//! last answer handed (`signin::proof_message`); from the answer it keeps the next
//! challenge, and takes the countersigned CA and the roots. A lite node with no CA - in
//! an application, for now - offers nothing and keeps only the challenge.
use yt_core_proto::link::{LinkGrant, LinkSignIn};

use super::store::Node;

#[cfg_attr(not(feature = "tls"), allow(unused_variables))]
pub async fn offer(node: &Node, _mine: &str, _upper: &str, req: &mut LinkSignIn) {
	// [cell-join] YT global 2.11: the user's token and the database the node joins as a cell
	if let Some((token, db)) = node.join.lock().await.as_ref() {
		req.token = token.clone();
		req.db = db.clone();
	}
	#[cfg(feature = "tls")]
	if let Some(tls) = &node.tls {
		// a lite node has no az: its own uuid binds the proof - what the far end knows it
		// by, the peer of the sign-in
		let id = yt_core_proto::base::PeerUuid::from(node.uuid).to_string();
		let challenge = node.challenge.lock().await.clone();
		let o = tls.offer(&id, &challenge);
		req.ca_cert = o.cert;
		req.ca_live = o.live;
		req.ca_roots_hash = o.roots_hash;
		req.ca_proof = o.proof;
	}
}

pub async fn take(node: &Node, _mine: &str, _upper: &str, grant: &LinkGrant) {
	if !grant.challenge.is_empty() {
		*node.challenge.lock().await = grant.challenge.clone();
	}
	// the az the node above takes this one to be in - its own: kept to be shown
	// (yt_info), set by nothing here
	*node.az.lock().await = if grant.granted { Some(grant.az.clone()) } else { None };
	// [cell-join] granted: the join is decided, its token not needed any more
	if grant.granted {
		*node.join.lock().await = None;
	}
	#[cfg(feature = "tls")]
	if let Some(tls) = &node.tls {
		tls.take(grant);
	}
	// [ukey] a granted cell's user's session keys: kept while the grants hand them, gone when one does not
	#[cfg(feature = "tls")]
	if grant.granted {
		node.take_user_keys(crate::ukey::UserKeys::from_grant(&grant.user_keys));
	}
}

#[cfg(test)]
mod tests {
	use super::*;

	/// [cell-join] the user's token and database go with each sign-in until one is granted, then
	/// the token is forgotten
	#[tokio::test]
	async fn a_join_token_goes_until_a_sign_in_is_granted() {
		let node = Node::new(7, vec![]);
		let mut req = LinkSignIn::default();
		offer(&node, "", "", &mut req).await;
		assert!(req.token.is_empty() && req.db.is_empty(), "none given: none sent");
		node.join_as_cell(" eyJ.a.b ", "a_7f3k").await;
		offer(&node, "", "", &mut req).await;
		assert_eq!((req.token.as_str(), req.db.as_str()), ("eyJ.a.b", "a_7f3k"));
		take(&node, "", "", &LinkGrant { granted: false, ..Default::default() }).await;
		assert!(node.joining().await, "not granted yet: still held");
		take(&node, "", "", &LinkGrant { granted: true, ..Default::default() }).await;
		assert!(!node.joining().await, "granted: forgotten");
		let mut again = LinkSignIn::default();
		offer(&node, "", "", &mut again).await;
		assert!(again.token.is_empty());
		node.join_as_cell("  ", "a_7f3k").await;
		assert!(!node.joining().await, "an empty token is none");
		// [dpop] the join's token is the calls' access token too, unless one was given
		assert_eq!(node.access_token().as_deref(), Some("eyJ.a.b"), "kept after the grant: every call carries it");
		let n2 = Node::new(2, vec![]);
		n2.use_access_token(Some("eyJ.given"));
		n2.join_as_cell("eyJ.join", "a_7f3k").await;
		assert_eq!(n2.access_token().as_deref(), Some("eyJ.given"));
	}
}
