// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
//! The lite node's version of a replaceable file: the members that apply what
//! this node applies. A lite node is a leaf, one node: it has none. (ytserv has its
//! own `members.rs`: the slowest fresh member, and the fan-out to them.)
use yt_core_proto::link::RelayBatch;

use super::pos::Pos;
use super::store::{self, Node};

/// Where a fetch starts: this node's own cursor - or nowhere, for the tables whole, when one is new here (`Db::fill`).
pub async fn start(node: &Node, src: &str) -> Option<Pos> {
	if let Some(db) = &node.db && db.fill().await {
		return None;
	}
	store::cursor(node, src).await
}

/// After an apply: nobody else to hand the batch to.
pub async fn after_apply(_node: &Node, _batch: &RelayBatch) {}
