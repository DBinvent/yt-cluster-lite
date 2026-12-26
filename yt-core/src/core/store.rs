// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
//! The lite node's version of a replaceable file: the node itself, its rows and
//! its cursor. (ytserv has its own `store.rs`: the cluster log and its apply lane.)
//!
//! **A lite node has no az.** An az places a cluster's nodes and relates clusters to
//! each other - which leader signs in above, which neighbours it dials. A lite node is
//! none of that: a leaf of one cluster, the lowest there is, with nothing below it, never
//! a leader, never dialling a neighbour. So it names no az, for itself or for the cluster
//! above - wherever the shared link files ask for one (`my_az`, the `upper` of a relay
//! turn) it answers with none. The node it is linked to takes it for a node of its own
//! az and says which (`told_az`); a lite node cannot set that.
//!
//! A node's store (`crate::db::Db`) holds both: in yt-lite, the service beside one
//! PostgreSQL instance, that database (`crate::pg`); inside an application, its own
//! database (`crate::turso`), in one transaction with the cursor. Without one the rows live
//! in memory: committed local batches wait in the outbox, and what comes down is kept as it
//! arrived.
use std::collections::BTreeMap;
use tokio::sync::Mutex;
use yt_core_proto::base::{BaseApi, PeerUuid};
use yt_core_proto::db::DbInputEntity;
use yt_core_proto::link::{CellPos, RelayBatch, RelayItem};

use super::pos::{to_pos, Pos};
use super::route::Flow;

/// The cluster above, where a shared link file asks which az that is: a lite node has
/// one cluster above and names no az for it.
pub const ABOVE: &str = "";

/// A lite node: a leaf of one cluster, known there by its uuid. It has no az (see the
/// head of this file).
pub struct Node {
	/// its own uuid: what the cluster above knows it by
	pub uuid: u128,
	/// nodes of the cluster above to dial: `http(s)://host:port`, tried in turn
	pub hosts: Vec<String>,
	/// the next host to try (calls.rs)
	pub(crate) next_host: Mutex<usize>,
	/// how far this node applied what came down: one cursor, the cluster above's history
	pub(crate) cursor: Mutex<Option<Pos>>,
	/// the az the node above takes this one to be in, as its last grant said - its own;
	/// `None` until a sign-in was granted. Told, never set here
	pub(crate) az: Mutex<Option<String>>,
	/// local batches committed and not yet passed by the cluster above: by position
	pub(crate) outbox: Mutex<BTreeMap<Pos, Vec<DbInputEntity>>>,
	/// what came down, as it arrived
	pub(crate) applied: Mutex<Vec<RelayItem>>,
	/// the last challenge the cluster above handed (offer.rs)
	pub(crate) challenge: Mutex<Vec<u8>>,
	/// the channel to the target, kept between calls: its target, and - when it is TLS -
	/// which change of the chain it was made with (calls.rs)
	pub(crate) channel: Mutex<Option<(String, Option<u64>, tonic::transport::Channel)>>,
	/// the database that is the store: yt-lite's PostgreSQL, an application's Turso
	pub db: Option<std::sync::Arc<dyn crate::db::Db>>,
	/// [cell-join] YT global 2.11: the user's token and the database the node joins as a cell -
	/// in memory only, never written to a database; sent with each sign-in until one is granted
	pub(crate) join: Mutex<Option<(String, String)>>,
	/// [dpop] YT global 2.20: the user's access token every link call carries with its proof (a
	/// cell behind a gateway) - in memory only; the application gives a new one before it expires.
	/// A std lock: set from an application's thread (yt-sqlite's SQL function), never held across an await
	pub(crate) access: std::sync::Mutex<Option<String>>,
	/// [dpop] a token was given: the node is behind a gateway, which takes TLS only - the sign-in
	/// too, checked by the pinned root until the cluster's roots are held (crate::tls `dial`)
	pub(crate) gated: std::sync::atomic::AtomicBool,
	/// its CA, offered at every sign-in, and the TLS of its calls once the cluster above
	/// countersigned it (crate::tls)
	#[cfg(feature = "tls")]
	pub tls: Option<std::sync::Arc<crate::tls::Tls>>,
	/// [ukey] the cell's user's session keys, as the last grant handed them - in memory only. A std
	/// lock: read from an application's thread (yt-sqlite's `yt_seal`, `yt_open`), never held across an await
	#[cfg(feature = "tls")]
	pub(crate) user_keys: std::sync::Mutex<Option<crate::ukey::UserKeys>>,
}

impl Node {
	pub fn new(uuid: u128, hosts: Vec<String>) -> Self {
		Node { uuid, hosts, next_host: Mutex::new(0), cursor: Mutex::new(None), az: Mutex::new(None),
			outbox: Mutex::new(BTreeMap::new()), applied: Mutex::new(Vec::new()), challenge: Mutex::new(Vec::new()),
			channel: Mutex::new(None),
			db: None,
			join: Mutex::new(None),
			access: std::sync::Mutex::new(None),
			gated: std::sync::atomic::AtomicBool::new(false),
			#[cfg(feature = "tls")]
			tls: None,
			#[cfg(feature = "tls")]
			user_keys: std::sync::Mutex::new(None) }
	}

	/// yt-lite's node: its store the database `pg` serves.
	#[cfg(feature = "service")]
	pub fn with_pg(uuid: u128, hosts: Vec<String>, pg: std::sync::Arc<crate::pg::Pg>) -> Self {
		Node { db: Some(pg), ..Node::new(uuid, hosts) }
	}

	/// A node whose store is `db`: an application's database.
	pub fn with_db(uuid: u128, hosts: Vec<String>, db: std::sync::Arc<dyn crate::db::Db>) -> Self {
		Node { db: Some(db), ..Node::new(uuid, hosts) }
	}

	/// The node with its CA (crate::tls).
	#[cfg(feature = "tls")]
	pub fn with_tls(self, tls: std::sync::Arc<crate::tls::Tls>) -> Self {
		Node { tls: Some(tls), ..self }
	}

	/// [cell-join] YT global 2.11: join as a cell of `db` with the user's `token` (its signed-in
	/// session's): sent with each sign-in until one is granted, then forgotten. Held in memory only.
	/// [dpop] 2.20: the join passes the gateway's filter as every call does - the token is the
	/// access token of the calls too, unless one was given already (`use_access_token`)
	pub async fn join_as_cell(&self, token: &str, db: &str) {
		let t = token.trim();
		*self.join.lock().await = (!t.is_empty()).then(|| (t.to_string(), db.trim().to_string()));
		if !t.is_empty() && self.access_token().is_none() {
			self.use_access_token(Some(t));
		}
	}

	/// [ukey] The user's session keys a grant handed, or none
	#[cfg(feature = "tls")]
	pub(crate) fn take_user_keys(&self, keys: Option<crate::ukey::UserKeys>) {
		*self.user_keys.lock().unwrap_or_else(|e| e.into_inner()) = keys;
	}

	/// [ukey] `plain` sealed for its place under the user's newest session key; an error when the
	/// cluster handed none (no grant yet, or the cell is bound to no user)
	#[cfg(feature = "tls")]
	pub fn seal_for_user(&self, column: &str, pk: &[u8], plain: &[u8]) -> Result<Vec<u8>, String> {
		match &*self.user_keys.lock().unwrap_or_else(|e| e.into_inner()) {
			Some(k) => k.seal(column, pk, plain),
			None => Err(crate::ukey::no_user_keys()),
		}
	}

	/// [ukey] An envelope opened for its place with the user's session key its name says
	#[cfg(feature = "tls")]
	pub fn open_for_user(&self, column: &str, pk: &[u8], env: &[u8]) -> Result<zeroize::Zeroizing<Vec<u8>>, String> {
		match &*self.user_keys.lock().unwrap_or_else(|e| e.into_inner()) {
			Some(k) => k.open(column, pk, env),
			None => Err(crate::ukey::no_user_keys()),
		}
	}

	/// [ukey] The user whose session keys are held; an error when the cluster handed none
	#[cfg(feature = "tls")]
	pub fn key_user(&self) -> Result<String, String> {
		self.user_keys.lock().unwrap_or_else(|e| e.into_inner()).as_ref().map(|k| k.user.clone()).ok_or_else(crate::ukey::no_user_keys)
	}

	/// [dpop] YT global 2.20: the user's access token for every link call from now, with a proof
	/// signed by this node's TLS key (`crate::dpop`); `None` or empty: none. A gateway refuses a call
	/// without one; a node linked to a cluster directly needs none
	pub fn use_access_token(&self, token: Option<&str>) {
		let t = token.map(str::trim).filter(|t| !t.is_empty()).map(str::to_string);
		self.gated.store(t.is_some(), std::sync::atomic::Ordering::Relaxed);
		*self.access.lock().unwrap_or_else(|e| e.into_inner()) = t;
	}

	/// [dpop] the access token held, if any
	pub fn access_token(&self) -> Option<String> {
		self.access.lock().unwrap_or_else(|e| e.into_inner()).clone()
	}

	/// [cell-join] whether a join's token is still held - none was given, or a sign-in was granted
	pub async fn joining(&self) -> bool {
		self.join.lock().await.is_some()
	}

	/// The az the node above takes this one to be in - its own, shared with this node - as
	/// the last granted sign-in said: `None` before one, `Some("")` in a cluster with no
	/// azs. For showing only: nothing here reads it to decide anything.
	pub async fn told_az(&self) -> Option<String> {
		self.az.lock().await.clone()
	}

	/// No sign-in is granted now - refused, or no answer: the az told before is not this
	/// node's to show any more (review of 2026-11-13).
	pub async fn not_granted(&self) {
		*self.az.lock().await = None;
	}

	/// A local batch, committed: it goes up from `pos`, this node's next position.
	pub async fn committed(&self, pos: Pos, rows: Vec<DbInputEntity>) {
		self.outbox.lock().await.insert(pos, rows);
	}

	/// Local batches not yet passed by the cluster above.
	pub async fn waiting(&self) -> usize {
		if let Some(db) = &self.db {
			return db.waiting().await.unwrap_or(0) as usize;
		}
		self.outbox.lock().await.len()
	}

	/// What came down so far.
	pub async fn received(&self) -> Vec<RelayItem> {
		self.applied.lock().await.clone()
	}
}

pub async fn api(node: &Node) -> Option<BaseApi> {
	Some(BaseApi { version: 1, peer: Some(PeerUuid::from(node.uuid)), ..Default::default() })
}

pub async fn me(node: &Node) -> Option<PeerUuid> {
	Some(PeerUuid::from(node.uuid))
}

/// The az of a lite node: none. The shared link files put it in a sign-in, a fetch and
/// a batch - a lite node leaves all three empty, and the node above reads none of them
/// from it.
pub async fn my_az(_node: &Node) -> String {
	String::new()
}

/// How far this node applied what came down. One cursor, whatever `_src` names: a lite
/// node has one cluster above, and the positions are that cluster's.
pub async fn cursor(node: &Node, _src: &str) -> Option<Pos> {
	if let Some(db) = &node.db {
		return db.cursor().await.ok().flatten();
	}
	*node.cursor.lock().await
}

/// [cells] How far this node took what the other cells of its database delivered, for a fetch to ask for more: with no
/// node when it took none yet; none without a database.
pub async fn cells(node: &Node) -> Option<CellPos> {
	match &node.db {
		Some(db) => db.cells().await.ok().flatten(),
		None => None,
	}
}

/// What goes up after `from`: the outbox, every row of it - a lite node writes
/// only its own tables. At most `max_rows` rows, whole batches; `more` when some
/// are left. The position is the last batch taken, or `from` with none.
pub async fn collect(node: &Node, _to_az: &str, flow: Flow, from: Option<Pos>, max_rows: usize)
	-> Result<(Vec<RelayItem>, Pos, bool), String> {
	if flow != Flow::Up {
		return Err(t!("lite-leaf-no-down"));
	}
	if let Some(db) = &node.db {
		return db.collect(from, max_rows).await;
	}
	let ob = node.outbox.lock().await;
	let mut items = Vec::new();
	let mut rows = 0;
	let mut upto = from.unwrap_or((0, 0));
	let mut more = false;
	for (pos, data) in ob.iter().filter(|(p, _)| Some(**p) > from) {
		if !items.is_empty() && rows + data.len() > max_rows {
			more = true;
			break;
		}
		rows += data.len();
		items.push(RelayItem { term: pos.0, subterm: pos.1, data: data.clone() });
		upto = *pos;
	}
	Ok((items, upto, more))
}

/// Apply a batch that came down: what is at or below the cursor is skipped, so a
/// batch sent twice changes nothing. The cursor moves to the batch's end.
pub async fn apply(node: &Node, batch: &RelayBatch) -> Result<Option<Pos>, String> {
	if let Some(db) = &node.db {
		return db.apply(batch).await;
	}
	let mut cursor = node.cursor.lock().await;
	let at = *cursor;
	let Some(upto) = to_pos(&batch.upto) else { return Ok(at) };
	if Some(upto) <= at {
		return Ok(at);
	}
	let mut applied = node.applied.lock().await;
	for i in batch.items.iter().filter(|i| Some((i.term, i.subterm)) > at) {
		applied.push(i.clone());
	}
	*cursor = Some(upto);
	Ok(Some(upto))
}

/// A round ran: a lite node keeps no record of it.
pub async fn note_round(_node: &Node, _az: &str, _flow: Flow, _idle: bool) {}

/// The cluster above holds everything through `upto`: those outbox batches can go.
pub async fn passed(node: &Node, _upper: &str, upto: Pos) {
	if let Some(db) = &node.db {
		let _ = db.passed(upto).await; // again at the next turn when it failed
		return;
	}
	node.outbox.lock().await.retain(|p, _| *p > upto);
}
