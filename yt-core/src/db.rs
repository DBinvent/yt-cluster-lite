// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
//! A lite node's store: the database its rows live in - what it committed and has not seen
//! passed by the cluster above, and what came down with the cursor of how far. yt-lite's is
//! the PostgreSQL database it serves (crate::pg); an application's is its own (crate::turso,
//! feature `turso`). A node with none keeps both in memory (core/store.rs).
use yt_core_proto::link::{CellPos, RelayBatch, RelayItem};

use crate::core::pos::Pos;

#[tonic::async_trait]
pub trait Db: Send + Sync {
	/// Local batches not yet passed by the cluster above.
	async fn waiting(&self) -> Result<i64, String>;
	/// How far this node applied what came down.
	async fn cursor(&self) -> Result<Option<Pos>, String>;
	/// [cells] How far it took what the other cells of its database delivered - with no node when none yet; `None`: it takes
	/// none now.
	async fn cells(&self) -> Result<Option<CellPos>, String> {
		Ok(None)
	}
	/// [fill] Whether the next fetch asks for the tables whole: one was set up here after this node had joined, and the
	/// rows the cluster had in it before are not here. The answer is applied to such tables alone, the cursor kept.
	async fn fill(&self) -> bool {
		false
	}
	/// What goes up after `from`: whole batches, at most `max_rows` rows of them - one more
	/// when the first alone has more; the position of the last one taken (`from` with
	/// none); and whether some are left.
	async fn collect(&self, from: Option<Pos>, max_rows: usize) -> Result<(Vec<RelayItem>, Pos, bool), String>;
	/// A batch that came down, applied with the cursor in one transaction: what is at or
	/// below the cursor is skipped, so a batch sent twice changes nothing. A row of a table
	/// this database does not hold is not this node's: skipped and counted.
	/// [cells] After those, `cells`: each row put as it is sent, unless a write of this node's own to it waits to go up.
	async fn apply(&self, batch: &RelayBatch) -> Result<Option<Pos>, String>;
	/// The cluster above holds everything through `upto`.
	async fn passed(&self, upto: Pos) -> Result<(), String>;
}
