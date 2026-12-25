// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
//! [attach] A table the application had before it was a node: its rows go up once, and a first re-seed never puts the
//! cluster's rows in place of rows it did not get.
use turso::{Builder, Value};
use yt_core_proto::base::{var_type::Value as V, ColumnRef, TableRef, VarType};
use yt_core_proto::db::{DbAction, DbInputEntity};
use yt_core_proto::link::{RelayBatch, RelayItem, RelayPos};

use crate::db::Db;
use crate::turso::Turso;

async fn app(name: &str) -> (turso::Database, turso::Connection, std::path::PathBuf) {
	let path = std::env::temp_dir().join(format!("yt-attach-{}-{}.db", name, std::process::id()));
	let _ = std::fs::remove_file(&path);
	let db = Builder::new_local(path.to_str().unwrap()).build().await.unwrap();
	let c = db.connect().unwrap();
	c.execute("CREATE TABLE notes (id bigint PRIMARY KEY, v text)", ()).await.unwrap();
	c.execute("INSERT INTO notes VALUES (1, 'one'), (2, 'two')", ()).await.unwrap();
	(db, c, path)
}

async fn ids(c: &turso::Connection) -> Vec<i64> {
	let mut r = c.query("SELECT id FROM notes ORDER BY id", ()).await.unwrap();
	let mut out = Vec::new();
	while let Some(row) = r.next().await.unwrap() {
		if let Value::Integer(i) = row.get_value(0).unwrap() {
			out.push(i);
		}
	}
	out
}

/// the cluster's rows of the table, whole, up to position `at`
fn seed(at: (u64, u32), rows: &[i64]) -> RelayBatch {
	let columns = vec![ColumnRef { attnum: 1, name: "id".into(), pk: true, atttypid: 20, ..Default::default() },
		ColumnRef { attnum: 2, name: "v".into(), pk: false, atttypid: 25, ..Default::default() }];
	let data = rows.iter().map(|i| DbInputEntity {
		table: Some(TableRef { db: "appdb".into(), schema: "public".into(), table: "notes".into(), columns: columns.clone(), ..Default::default() }),
		new_data: [(1, VarType { value: Some(V::Int(*i)) }), (2, VarType { value: Some(V::Universal(format!("r{i}"))) })].into(),
		action: DbAction::Insert as i32, ..Default::default() }).collect();
	RelayBatch { items: vec![RelayItem { term: at.0, subterm: at.1, data }], upto: Some(RelayPos { term: at.0, subterm: at.1 }),
		reseed: true, seeded: vec!["public.notes".into()], ..Default::default() }
}

#[tokio::test]
async fn a_tables_rows_of_before_go_up_once() {
	let (db, c, path) = app("once").await;
	let s = Turso::open(&db, "appdb").await.unwrap();
	assert_eq!(s.attach("public.notes").await.unwrap(), 2);
	assert!(s.attached("notes").await.unwrap());
	c.execute("INSERT INTO notes VALUES (3, 'three')", ()).await.unwrap();
	let (items, upto, _) = s.collect(None, 10).await.unwrap();
	let sent: Vec<_> = items.iter().map(|i| (i.data[0].action, i.data[0].new_data[&1].value.clone(), i.data[0].new_data[&2].value.clone())).collect();
	let row = |i: i64, v: &str| (DbAction::Insert as i32, Some(V::Int(i)), Some(V::Universal(v.into())));
	assert_eq!(sent, vec![row(1, "one"), row(2, "two"), row(3, "three")]);
	assert_eq!(s.attach("notes").await.unwrap(), 0, "asked at each start: once");
	s.passed(upto).await.unwrap();
	// they came back whole: nothing is lost, nothing goes up again
	s.apply(&seed((5, 1), &[1, 2, 3])).await.unwrap();
	assert_eq!(ids(&c).await, [1, 2, 3]);
	assert!(s.collect(Some(upto), 10).await.unwrap().0.is_empty());
	let _ = std::fs::remove_file(path);
}

#[tokio::test]
async fn a_first_reseed_does_not_replace_rows_the_cluster_never_got() {
	let (db, c, path) = app("kept").await;
	let s = Turso::open(&db, "appdb").await.unwrap();
	s.setup("notes").await.unwrap();
	// one written after the set-up is captured, the two of before are not
	c.execute("INSERT INTO notes VALUES (3, 'three')", ()).await.unwrap();
	s.passed((1, 1)).await.unwrap();
	let e = s.apply(&seed((5, 1), &[3, 9])).await.unwrap_err();
	assert!(e.starts_with("YT-E090") && e.contains("2 row(s)"), "{e}");
	assert_eq!((ids(&c).await, s.cursor().await.unwrap()), (vec![1, 2, 3], None), "nothing changed");
	// sent now: the two, and not the third again
	assert_eq!(s.attach("notes").await.unwrap(), 2);
	let (items, upto, _) = s.collect(Some((1, 1)), 10).await.unwrap();
	assert_eq!(items.iter().map(|i| i.data[0].new_data[&1].value.clone()).collect::<Vec<_>>(), vec![Some(V::Int(1)), Some(V::Int(2))]);
	assert!(s.apply(&seed((5, 1), &[3, 9])).await.unwrap_err().starts_with("YT-E087"), "it waits for them");
	s.passed(upto).await.unwrap();
	s.apply(&seed((5, 2), &[1, 2, 3, 9])).await.unwrap();
	assert_eq!(ids(&c).await, [1, 2, 3, 9]);
	// a later one replaces them as ever: what the cluster holds is what counts then
	s.apply(&seed((9, 1), &[9])).await.unwrap();
	assert_eq!(ids(&c).await, [9]);
	let _ = std::fs::remove_file(path);
}

#[tokio::test]
async fn an_attach_needs_a_table_with_a_key() {
	let (db, c, path) = app("key").await;
	c.execute("CREATE TABLE log (line text)", ()).await.unwrap();
	let s = Turso::open(&db, "appdb").await.unwrap();
	assert!(s.attach("log").await.unwrap_err().starts_with("YT-E080"));
	assert!(s.attach("nothing").await.unwrap_err().starts_with("YT-E079"));
	assert!(!s.attached("log").await.unwrap());
	let _ = std::fs::remove_file(path);
}

#[tokio::test]
async fn a_table_set_up_and_filled_from_above_is_not_attached() {
	let (db, c, path) = app("late").await;
	c.execute("DELETE FROM notes", ()).await.unwrap();
	let s = Turso::open(&db, "appdb").await.unwrap();
	s.setup("notes").await.unwrap();
	s.apply(&seed((5, 1), &[1, 2])).await.unwrap();
	assert!(s.attach("notes").await.unwrap_err().starts_with("YT-E091"), "its rows are the cluster's");
	assert_eq!(s.waiting().await.unwrap(), 0);
	let _ = std::fs::remove_file(path);
}

/// a table an update of the application brings to a node that has joined: the cluster's rows of before come to it, the
/// rows it had go up, the other tables and the cursor stay as they are
#[tokio::test]
async fn a_new_table_of_a_joined_node_is_filled() {
	let (db, c, path) = app("fill").await;
	let s = Turso::open(&db, "appdb").await.unwrap();
	c.execute("CREATE TABLE other (id bigint PRIMARY KEY, v text)", ()).await.unwrap();
	s.setup("other").await.unwrap();
	let of = |mut b: RelayBatch, t: &str| {
		b.items[0].data.iter_mut().for_each(|r| r.table.as_mut().unwrap().table = t.into());
		b.seeded = vec![format!("public.{t}")];
		b
	};
	s.apply(&of(seed((5, 1), &[7]), "other")).await.unwrap();
	assert!(!s.fill().await, "nothing new");

	// notes comes with the update, two rows in it
	s.setup("notes").await.unwrap();
	assert_eq!(s.attach("notes").await.unwrap(), 2, "new here: its rows go up though the node has joined");
	assert!(s.fill().await);
	assert!(!s.fill().await, "asked once, not at each turn");
	let mut whole = seed((9, 1), &[2, 9]);
	let more = of(seed((9, 1), &[8]), "other");
	whole.items.extend(more.items);
	whole.seeded.extend(more.seeded);
	assert_eq!(s.apply(&whole).await.unwrap(), Some((5, 1)), "the history goes on from where it was");
	assert_eq!(s.cursor().await.unwrap(), Some((5, 1)));
	assert_eq!(ids(&c).await, [1, 2, 9], "beside the ones there");
	let mut r = c.query("SELECT v FROM notes WHERE id = 2", ()).await.unwrap();
	assert_eq!(r.next().await.unwrap().unwrap().get_value(0).unwrap(), Value::Text("two".into()), "the node's own value");
	let mut r = c.query("SELECT count(*), max(id) FROM other", ()).await.unwrap();
	let row = r.next().await.unwrap().unwrap();
	assert_eq!((row.get_value(0).unwrap(), row.get_value(1).unwrap()), (Value::Integer(1), Value::Integer(7)));
	assert_eq!(s.waiting().await.unwrap(), 2, "what came down does not go up");
	// done: not asked again, set up again or not
	s.setup("notes").await.unwrap();
	let s = Turso::open(&db, "appdb").await.unwrap();
	assert!(!s.fill().await);
	let _ = std::fs::remove_file(path);
}

/// a table the cluster does not send yet is asked for at the next start; a source that sends none whole, never again
#[tokio::test]
async fn a_new_table_not_sent_yet_is_asked_for_again_at_the_next_start() {
	let (db, _c, path) = app("fill-later").await;
	let s = Turso::open(&db, "appdb").await.unwrap();
	s.apply(&RelayBatch { upto: Some(RelayPos { term: 5, subterm: 1 }), ..Default::default() }).await.unwrap();
	s.setup("notes").await.unwrap();
	assert!(s.fill().await);
	let mut none = seed((9, 1), &[]);
	none.seeded.clear();
	assert_eq!(s.apply(&none).await.unwrap(), Some((5, 1)));
	assert!(!s.fill().await);
	let s = Turso::open(&db, "appdb").await.unwrap();
	assert!(s.fill().await, "the next start");
	s.apply(&RelayBatch { upto: Some(RelayPos { term: 6, subterm: 1 }), ..Default::default() }).await.unwrap();
	assert_eq!(s.cursor().await.unwrap(), Some((6, 1)));
	let s = Turso::open(&db, "appdb").await.unwrap();
	assert!(!s.fill().await);
	let _ = std::fs::remove_file(path);
}
