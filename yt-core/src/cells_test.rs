// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
//! [cells] The rows the other cells of a database delivered - this user's other devices - put here as they stand in the
//! cluster: beside the history, never over a write of this node's own that waits, and never sent back up.
use std::sync::{Arc, Mutex};

use turso::{Builder, Value};
use yt_core_proto::base::{var_type::Value as V, ColumnRef, TableRef, VarType};
use yt_core_proto::db::{DbAction, DbInputEntity};
use yt_core_proto::link::link_server::{Link, LinkServer};
use yt_core_proto::link::{CellPos, LinkGrant, LinkSignIn, RelayAck, RelayBatch, RelayFetch, RelayPos, SecretAnswer, SecretAsk};

use crate::core::relay::{self, Outcome};
use crate::core::store::{Node, ABOVE};
use crate::db::Db;
use crate::turso::Turso;

async fn app(name: &str) -> (turso::Database, turso::Connection, std::path::PathBuf) {
	let path = std::env::temp_dir().join(format!("yt-cells-{}-{}.db", name, std::process::id()));
	let _ = std::fs::remove_file(&path);
	let db = Builder::new_local(path.to_str().unwrap()).build().await.unwrap();
	let c = db.connect().unwrap();
	c.execute("CREATE TABLE notes (id bigint PRIMARY KEY, name text UNIQUE, v text)", ()).await.unwrap();
	(db, c, path)
}

async fn rows(c: &turso::Connection) -> Vec<(i64, String, String)> {
	let mut r = c.query("SELECT id, name, v FROM notes ORDER BY id", ()).await.unwrap();
	let mut out = Vec::new();
	let s = |v: Value| if let Value::Text(t) = v { t } else { String::new() };
	while let Some(row) = r.next().await.unwrap() {
		if let Value::Integer(i) = row.get_value(0).unwrap() {
			out.push((i, s(row.get_value(1).unwrap()), s(row.get_value(2).unwrap())));
		}
	}
	out
}

/// a row as the cluster sends it: every column as text; `None`: its delete
fn sent(id: i64, now: Option<(&str, &str)>) -> DbInputEntity {
	let u = |s: &str| VarType { value: Some(V::Universal(s.to_string())) };
	let col = |a: u32, n: &str| ColumnRef { attnum: a, name: n.into(), pk: a == 1, ..Default::default() };
	let mut new_data: std::collections::HashMap<u32, VarType> = [(1, u(&id.to_string()))].into();
	let mut columns = vec![col(1, "id")];
	if let Some((name, v)) = now {
		new_data.extend([(2, u(name)), (3, u(v))]);
		columns.extend([col(2, "name"), col(3, "v")]);
	}
	DbInputEntity { table: Some(TableRef { db: "appdb".into(), schema: "public".into(), table: "notes".into(), columns, ..Default::default() }),
		new_data, action: if now.is_some() { DbAction::Insert } else { DbAction::Delete } as i32, ..Default::default() }
}

fn batch(at: (u64, u32), seq: u64, cells: Vec<DbInputEntity>) -> RelayBatch {
	RelayBatch { upto: Some(RelayPos { term: at.0, subterm: at.1 }), cells, cells_upto: Some(CellPos { node: "n1".into(), seq }), ..Default::default() }
}

fn r(id: i64, name: &str, v: &str) -> (i64, String, String) {
	(id, name.into(), v.into())
}

#[tokio::test]
async fn the_other_devices_rows_are_put_as_they_stand() {
	let (db, c, path) = app("put").await;
	let s = Turso::open(&db, "appdb").await.unwrap();
	s.setup("notes").await.unwrap();
	assert_eq!(s.cells().await.unwrap(), Some(CellPos::default()), "none taken yet, and it says so");
	s.apply(&RelayBatch { reseed: true, seeded: vec!["public.notes".into()], ..batch((5, 1), 100, vec![]) }).await.unwrap();
	assert_eq!(s.cells().await.unwrap(), Some(CellPos { node: "n1".into(), seq: 100 }), "the tables whole: from there on");
	// nothing new in the history: its cursor stays, the rows come
	assert_eq!(s.apply(&batch((5, 1), 101, vec![sent(1, Some(("a", "one"))), sent(2, Some(("b", "two")))])).await.unwrap(), Some((5, 1)));
	assert_eq!(rows(&c).await, [r(1, "a", "one"), r(2, "b", "two")]);
	assert_eq!(s.apply(&batch((4, 9), 102, vec![sent(1, Some(("a", "1"))), sent(2, None), sent(3, None)])).await.unwrap(), Some((5, 1)),
		"a node behind in the history: the cursor never goes back");
	assert_eq!(rows(&c).await, [r(1, "a", "1")]);
	assert_eq!((s.cells().await.unwrap().unwrap().seq, s.cursor().await.unwrap()), (102, Some((5, 1))));
	assert_eq!(s.waiting().await.unwrap(), 0, "nothing of it goes back up");
	assert_eq!(s.missed.load(std::sync::atomic::Ordering::Relaxed), 0, "a delete of a row not here is no miss");
	// another node: its list, its place
	s.apply(&RelayBatch { cells_upto: Some(CellPos { node: "n2".into(), seq: 7 }), ..batch((5, 1), 0, vec![]) }).await.unwrap();
	assert_eq!(s.cells().await.unwrap(), Some(CellPos { node: "n2".into(), seq: 7 }));
	drop(c);
	let _ = std::fs::remove_file(&path);
}

/// a row this device wrote and has not sent is not overwritten; once sent it is
#[tokio::test]
async fn a_write_that_waits_is_kept() {
	let (db, c, path) = app("waits").await;
	let s = Turso::open(&db, "appdb").await.unwrap();
	s.setup("notes").await.unwrap();
	c.execute("INSERT INTO notes VALUES (1, 'a', 'mine'), (2, 'b', 'mine')", ()).await.unwrap();
	assert_eq!(s.cells().await.unwrap(), None, "the tables whole are not asked for while a write waits");
	let (_, upto, _) = s.collect(None, 10).await.unwrap();
	s.passed(upto).await.unwrap();
	assert_eq!(s.cells().await.unwrap(), Some(CellPos::default()));
	c.execute("UPDATE notes SET v = 'newer' WHERE id = 1", ()).await.unwrap();
	s.apply(&batch((5, 1), 101, vec![sent(1, Some(("a", "theirs"))), sent(2, Some(("b", "theirs"))), sent(3, Some(("c", "theirs")))])).await.unwrap();
	assert_eq!(rows(&c).await, [r(1, "a", "newer"), r(2, "b", "theirs"), r(3, "c", "theirs")]);
	c.execute("DELETE FROM notes WHERE id = 2", ()).await.unwrap();
	s.apply(&batch((5, 1), 102, vec![sent(2, Some(("b", "again")))])).await.unwrap();
	assert_eq!(rows(&c).await, [r(1, "a", "newer"), r(3, "c", "theirs")], "a delete that waits, as well");
	let (items, upto, _) = s.collect(Some(upto), 10).await.unwrap();
	assert_eq!(items.iter().map(|i| i.data[0].action).collect::<Vec<_>>(), [DbAction::Update as i32, DbAction::Delete as i32], "both go up");
	s.passed(upto).await.unwrap();
	s.apply(&batch((5, 1), 103, vec![sent(1, Some(("a", "kept")))])).await.unwrap();
	assert_eq!(rows(&c).await, [r(1, "a", "kept"), r(3, "c", "theirs")]);
	drop(c);
	let _ = std::fs::remove_file(&path);
}

/// the tables whole, sent for a place too old, are not taken while a write waits - nor asked for again until it is sent
#[tokio::test]
async fn a_place_too_old_waits_for_this_devices_writes() {
	let (db, c, path) = app("old").await;
	let s = Turso::open(&db, "appdb").await.unwrap();
	s.setup("notes").await.unwrap();
	s.apply(&batch((5, 1), 101, vec![])).await.unwrap();
	c.execute("INSERT INTO notes VALUES (1, 'a', 'mine')", ()).await.unwrap();
	assert_eq!(s.cells().await.unwrap().unwrap().seq, 101, "a write alone is no reason");
	let whole = RelayBatch { reseed: true, seeded: vec!["public.notes".into()], ..batch((6, 1), 900, vec![]) };
	assert!(s.apply(&whole).await.unwrap_err().starts_with("YT-E087"));
	assert_eq!(s.cells().await.unwrap(), None);
	let (_, upto, _) = s.collect(None, 10).await.unwrap();
	s.passed(upto).await.unwrap();
	assert_eq!(s.cells().await.unwrap().unwrap().seq, 101, "sent: asked again");
	s.apply(&whole).await.unwrap();
	assert_eq!((rows(&c).await.len(), s.cells().await.unwrap().unwrap().seq), (0, 900));
	drop(c);
	let _ = std::fs::remove_file(&path);
}

/// a unique value that went from one row to the other on the other device: both are put
#[tokio::test]
async fn a_unique_value_that_changed_rows() {
	let (db, c, path) = app("unique").await;
	let s = Turso::open(&db, "appdb").await.unwrap();
	s.setup("notes").await.unwrap();
	s.apply(&batch((5, 1), 101, vec![sent(1, Some(("a", "x"))), sent(2, Some(("b", "y")))])).await.unwrap();
	s.apply(&batch((5, 1), 102, vec![sent(1, Some(("b", "x"))), sent(2, Some(("a", "y")))])).await.unwrap();
	assert_eq!(rows(&c).await, [r(1, "b", "x"), r(2, "a", "y")]);
	assert_eq!(s.waiting().await.unwrap(), 0);
	drop(c);
	let _ = std::fs::remove_file(&path);
}

/// a table this device does not take down is left alone, and so is another database's row
#[tokio::test]
async fn a_table_that_does_not_come_down() {
	let (db, c, path) = app("other").await;
	let s = Turso::open(&db, "appdb").await.unwrap();
	let mut other = sent(2, Some(("b", "y")));
	other.table.as_mut().unwrap().db = "otherdb".into();
	s.apply(&batch((5, 1), 101, vec![sent(1, Some(("a", "x"))), other])).await.unwrap();
	assert!(rows(&c).await.is_empty());
	assert_eq!(s.cells().await.unwrap().unwrap().seq, 101);
	drop(c);
	let _ = std::fs::remove_file(&path);
}

/// A node above whose history stands still at (5, 1), with a list of rows: (place, row)
#[derive(Clone, Default)]
struct Above {
	list: Arc<Mutex<Vec<(u64, DbInputEntity)>>>,
	asked: Arc<Mutex<Vec<Option<CellPos>>>>,
	/// one of before: it knows nothing of the list
	old: bool,
}

#[tonic::async_trait]
impl Link for Above {
	async fn secret(&self, _r: tonic::Request<SecretAsk>) -> Result<tonic::Response<SecretAnswer>, tonic::Status> {
		Err(tonic::Status::unimplemented(""))
	}
	async fn signin(&self, _r: tonic::Request<LinkSignIn>) -> Result<tonic::Response<LinkGrant>, tonic::Status> {
		Err(tonic::Status::unimplemented(""))
	}
	async fn deliver(&self, _r: tonic::Request<RelayBatch>) -> Result<tonic::Response<RelayAck>, tonic::Status> {
		Err(tonic::Status::unimplemented(""))
	}
	/// two rows an answer
	async fn fetch(&self, r: tonic::Request<RelayFetch>) -> Result<tonic::Response<RelayBatch>, tonic::Status> {
		let at = r.into_inner().cells;
		self.asked.lock().unwrap().push(at.clone());
		let mut out = RelayBatch { upto: Some(RelayPos { term: 5, subterm: 1 }), ..Default::default() };
		if let (Some(at), false) = (at, self.old) {
			let new: Vec<_> = self.list.lock().unwrap().iter().filter(|(s, _)| *s > at.seq).cloned().collect();
			out.more = new.len() > 2;
			out.cells = new.iter().take(2).map(|(_, e)| e.clone()).collect();
			out.cells_upto = Some(CellPos { node: "n1".into(), seq: new.iter().take(2).last().map_or(at.seq, |(s, _)| *s) });
		}
		Ok(tonic::Response::new(out))
	}
}

async fn serve(above: Above) -> String {
	let l = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
	let addr = l.local_addr().unwrap();
	tokio::spawn(tonic::transport::Server::builder().add_service(LinkServer::new(above))
		.serve_with_incoming(tokio_stream::wrappers::TcpListenerStream::new(l)));
	format!("http://{}", addr)
}

/// a turn takes them all, with the history standing still, and the next one is idle
#[tokio::test]
async fn a_turn_takes_what_the_other_devices_wrote() {
	let (db, c, path) = app("turn").await;
	let s = Arc::new(Turso::open(&db, "appdb").await.unwrap());
	s.setup("notes").await.unwrap();
	let above = Above::default();
	let node = Node::with_db(7, vec![serve(above.clone()).await], s.clone());
	assert_eq!(relay::down(&node, ABOVE).await, Outcome::Moved);
	assert_eq!(relay::down(&node, ABOVE).await, Outcome::Idle);
	*above.list.lock().unwrap() = (1..=5).map(|i| (100 + i as u64, sent(i, Some((&format!("n{i}"), "x"))))).collect();
	above.asked.lock().unwrap().clear();
	assert_eq!(relay::down(&node, ABOVE).await, Outcome::Moved);
	assert_eq!(rows(&c).await.len(), 5);
	assert_eq!(above.asked.lock().unwrap().iter().map(|a| a.as_ref().unwrap().seq).collect::<Vec<_>>(), [0, 102, 104], "each answer from the last one's end");
	assert_eq!(relay::down(&node, ABOVE).await, Outcome::Idle);
	drop(c);
	let _ = std::fs::remove_file(&path);
}

/// a cluster of before says nothing of them: the history goes on as it did
#[tokio::test]
async fn a_cluster_of_before() {
	let (db, c, path) = app("before").await;
	let s = Arc::new(Turso::open(&db, "appdb").await.unwrap());
	s.setup("notes").await.unwrap();
	let node = Node::with_db(7, vec![serve(Above { old: true, ..Default::default() }).await], s.clone());
	assert_eq!(relay::down(&node, ABOVE).await, Outcome::Moved);
	assert_eq!(relay::down(&node, ABOVE).await, Outcome::Idle);
	assert_eq!((s.cursor().await.unwrap(), s.cells().await.unwrap()), (Some((5, 1)), Some(CellPos::default())));
	drop(c);
	let _ = std::fs::remove_file(&path);
}
