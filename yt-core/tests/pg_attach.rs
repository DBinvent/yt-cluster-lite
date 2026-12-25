// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
//! [attach] A PostgreSQL database with rows of before it was a node (crate::pg): they go up once, as the extension would
//! have sent them, and a first re-seed never puts the cluster's rows in place of rows it did not get. On a throwaway
//! PostgreSQL (tests/fixture); skipped with no extension library named:
//!
//!   YT_LITE_EXT_SO=ytpgc/yt_cluster.so cargo test --test pg_attach
mod fixture;
use yt_core::db::Db;
use yt_core::pg::Pg;
use yt_core_proto::base::{var_type::Value, ColumnRef, TableRef, VarType};
use yt_core_proto::db::{DbAction, DbInputEntity};
use yt_core_proto::link::{RelayBatch, RelayItem, RelayPos};

fn seed(at: (u64, u32)) -> RelayBatch {
	RelayBatch { upto: Some(RelayPos { term: at.0, subterm: at.1 }), reseed: true, seeded: vec!["public.notes".into()], ..Default::default() }
}

#[tokio::test]
async fn the_rows_of_before_go_up_once_and_are_never_lost() {
	let Some(tmp) = fixture::TmpPg::start("attach").await else { return };
	let c = tmp.client("appdb").await;
	// the server's own switch off while there is no node: the application wrote these with none
	c.batch_execute("SET yt.node = 'local'; CREATE TABLE notes (id uuid PRIMARY KEY, n int, ok boolean, x double precision, v text, j jsonb, at timestamptz); \
		INSERT INTO notes SELECT gen_random_uuid(), i, i % 2 = 0, i + 0.1, 'row ' || i, jsonb_build_object('i', i), '2026-12-24 10:00:00+00' FROM generate_series(1, 250) i; \
		CREATE TABLE log (line text); CREATE TABLE f (k double precision PRIMARY KEY); INSERT INTO f VALUES (1e20), (0.1), (-2.5e-9)").await.unwrap();
	let pg = Pg::connect(&tmp.url("appdb"), None, Some("top".into())).await.unwrap();
	assert!(pg.attach("log").await.unwrap_err().starts_with("YT-E080"));
	assert!(pg.attach("nothing").await.unwrap_err().starts_with("YT-E079"));

	// set up, not attached: a first re-seed is refused, the rows stay
	c.batch_execute("SELECT yt_setup('public.notes', '', true, 'public.yt_config')").await.unwrap();
	let e = pg.apply(&seed((5, 1))).await.unwrap_err();
	assert!(e.starts_with("YT-E090") && e.contains("250 row(s)"), "{e}");
	assert_eq!(pg.cursor().await.unwrap(), None);

	assert_eq!(pg.attach("public.notes").await.unwrap(), Some(250));
	assert_eq!(pg.attach("notes").await.unwrap(), None, "once");
	let (items, upto, _) = pg.collect(None, 1000).await.unwrap();
	let rows: Vec<_> = items.iter().flat_map(|i| i.data.iter()).collect();
	assert_eq!((items.len(), rows.len()), (3, 250), "a hundred in one item");
	let t = rows[0].table.as_ref().unwrap();
	assert_eq!((t.db.as_str(), t.schema.as_str(), t.table.as_str()), ("top", "public", "notes"));
	assert_eq!(t.columns.iter().map(|c| (c.name.as_str(), c.pk, c.atttypid)).collect::<Vec<_>>(),
		vec![("id", true, 2950), ("n", false, 23), ("ok", false, 16), ("x", false, 701), ("v", false, 25), ("j", false, 3802), ("at", false, 1184)]);
	let two = rows.iter().find(|r| r.new_data[&2].value == Some(Value::Int(2))).unwrap();
	assert_eq!((two.action, &two.new_data[&3].value, &two.new_data[&4].value, &two.new_data[&5].value, &two.new_data[&6].value),
		(DbAction::Insert as i32, &Some(Value::Bool(true)), &Some(Value::Flt(2.1)), &Some(Value::Universal("row 2".into())), &Some(Value::Universal("{\"i\": 2}".into()))));

	// a key of a floating type, sent: its rows are known as sent
	assert_eq!(pg.attach("f").await.unwrap(), Some(3));
	let (more, upto, _) = pg.collect(Some(upto), 1000).await.unwrap();
	assert_eq!(more.iter().map(|i| i.data.len()).sum::<usize>(), 3);

	// it waits for them; once they are above, what the cluster holds is taken whole
	assert!(pg.apply(&seed((5, 1))).await.unwrap_err().starts_with("YT-E087"));
	pg.passed(upto).await.unwrap();
	let mut both = seed((5, 1));
	both.seeded.push("public.f".into());
	assert_eq!(pg.apply(&both).await.unwrap(), Some((5, 1)));
	let n: i64 = c.query_one("SELECT count(*) FROM notes", &[]).await.unwrap().get(0);
	assert_eq!(n, 0, "the cluster sent none here: its word, now that it has them");
}

/// a start's migration of a schema, then its attach, with no node serving the database yet
#[tokio::test]
async fn a_schema_is_migrated_and_set_up_before_the_node_serves() {
	let Some(tmp) = fixture::TmpPg::start("migrate").await else { return };
	let c = tmp.client("appdb").await;
	c.batch_execute("SET yt.node = 'local'; CREATE TABLE items (id bigint PRIMARY KEY, v text); INSERT INTO items VALUES (1, 'before')").await.unwrap();
	let dir = tmp.dir.join("schema");
	std::fs::create_dir_all(&dir).unwrap();
	std::fs::write(dir.join("S1__items.yaml"), "database:
  - schemaName: public
    tables:
      - table:
          tableName: items
          columns:
            - column:
                name: id
                type: bigint
                constraint:
                  primaryKey: true
            - column:
                name: v
                type: text
            - column:
                name: more
                type: text
").unwrap();
	let r = yt_core::migrate::migrate_pg(&tmp.url("appdb"), "public", &dir).await.unwrap();
	assert_eq!(r.synced, ["public.items"], "{r:?}");
	let pg = Pg::connect(&tmp.url("appdb"), None, None).await.unwrap();
	assert_eq!(pg.attach("public.items").await.unwrap(), Some(1), "set up by the migration: the row of before still goes up");
	let (items, upto, _) = pg.collect(None, 10).await.unwrap();
	assert_eq!(items[0].data[0].table.as_ref().unwrap().columns.len(), 3);

	// joined; then an update brings another table: the cluster's rows of before are asked for, for it alone
	pg.passed(upto).await.unwrap();
	let mut first = seed((5, 1));
	first.seeded = vec![];
	pg.apply(&first).await.unwrap();
	assert!(!pg.fill().await, "nothing new");
	let s1 = std::fs::read_to_string(dir.join("S1__items.yaml")).unwrap();
	std::fs::write(dir.join("S2__late.yaml"), s1.replace("tableName: items", "tableName: late")).unwrap();
	yt_core::migrate::migrate_pg(&tmp.url("appdb"), "public", &dir).await.unwrap();
	assert!(pg.fill().await);
	let row = |t: &str, id: i64| DbInputEntity {
		table: Some(TableRef { db: "appdb".into(), schema: "public".into(), table: t.into(),
			columns: vec![ColumnRef { attnum: 1, name: "id".into(), pk: true, atttypid: 20, ..Default::default() }], ..Default::default() }),
		new_data: [(1, VarType { value: Some(Value::Universal(id.to_string())) })].into(), action: DbAction::Insert as i32, ..Default::default() };
	let whole = RelayBatch { items: vec![RelayItem { term: 9, subterm: 1, data: vec![row("late", 7), row("items", 8)] }],
		seeded: vec!["public.items".into(), "public.late".into()], ..seed((9, 1)) };
	assert_eq!(pg.apply(&whole).await.unwrap(), Some((5, 1)), "the history goes on from where it was");
	let ids: String = c.query_one("SELECT (SELECT string_agg(id::text, ',') FROM items) || ' ' || (SELECT string_agg(id::text, ',') FROM late)", &[]).await.unwrap().get(0);
	assert_eq!(ids, "1 7");
	let pg = Pg::connect(&tmp.url("appdb"), None, None).await.unwrap();
	assert!(!pg.fill().await, "taken");
}
