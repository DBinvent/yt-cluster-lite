// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
//! [mysql] yt-lite-mysql: the lite node beside one MySQL database (owner, 2026-11-19) - crate
//! yt_core::mysql's store on it, linked to the cluster above as yt-lite links.
//!
//!   yt-lite-mysql <url> --uuid <uuid> --upper <host:port,...> --cluster-db <name>
//!                 [--root <SHA256:...>] [--key-dir <dir>] [--migrate <dir>] [--sync <schema.table,...>]
//!                 [--attach <schema.table,...>]
//!                 [--token <token> | --token @<file>] [--access-token <token> | --access-token @<file>]
//!                 [--secret list | get:<name> | put:<name> | remove:<name>]
//!   yt-lite-mysql <url> --migrate <dir> --once
//!
//! - `<url>`: `mysql://user:password@host:3306/database` - the database the node serves.
//! - `--migrate <dir>`: sge's schemas and scripts there deployed first, mapped from the
//!   cluster's PostgreSQL, and every table they name with a primary key set up to sync
//!   (yt_core::migrate). Run it again after a schema change. With `--once`, that alone.
//! - `--sync`: tables synced with no capture here: an A row, both ways, no triggers - their rows
//!   come down; writes here go up only for a table `--migrate` set up.
//! - `--attach` [attach]: tables the application had before, their rows with them: set up as `--migrate` sets one up, and
//!   every row there now sent up, once - given again at the next start it changes nothing.
//! - The node's key and certificate in `--key-dir` (`~/.yt-lite/<uuid>` by default); its CA's
//!   fingerprint is said at the start, to approve on the cluster's leader:
//!   `ytctl --skv-approve <uuid> --fingerprint <fp>`.
//! - `--token` [cell-join] YT global 2.11: join as a cell of `--cluster-db` with the user's token
//!   (its signed-in session's) - the join waits for the token's checks, not for an operator.
//!   `@<file>`: read from that file, out of the process list. Held in memory only, sent until a
//!   sign-in is granted.
//! - `--access-token` [dpop] YT global 2.20: behind a gateway, every link call carries the user's
//!   access token and a proof by the node's TLS key. `@<file>`: read again every minute - the
//!   application writes a new token there before the old one expires.
//! - `--secret` [user-secret]: with the options the node runs with - one of its user's own secrets read (to the
//!   standard output, as it is), set (from the standard input), removed, or their names, then the end; the node
//!   itself goes on running (yt_core::secret).
mod banner;
use std::collections::BTreeMap;
use std::path::PathBuf;
use std::sync::{Arc, Mutex};

use yt_core::core::store::Node;
use yt_core::leaf::{self, Status};
use yt_core::mysql::Mysql;

fn args() -> Result<(String, BTreeMap<String, String>), String> {
	let mut a = std::env::args().skip(1);
	let mut url = String::new();
	let mut m = BTreeMap::new();
	while let Some(k) = a.next() {
		match k.strip_prefix("--") {
			Some("once") => { m.insert("once".to_string(), "1".to_string()); }
			Some("help") | Some("version") => { m.insert(k[2..].to_string(), "1".to_string()); }
			// [review 2026-11-19] a lone `--` or an option given twice: said, not taken
			Some("") => return Err("`--` alone: an option's name after it".to_string()),
			Some(k) if m.contains_key(k) => return Err(format!("--{} given twice", k)),
			Some(k) => { m.insert(k.to_string(), a.next().ok_or_else(|| format!("--{} needs a value", k))?); }
			None if url.is_empty() => url = k,
			None => return Err(format!("`{}`: one database URL only", k)),
		}
	}
	Ok((url, m))
}

fn usage() -> &'static str {
	"yt-lite-mysql <mysql://user:password@host:3306/database> --uuid <uuid> --upper <host:port,...> --cluster-db <name>\n\
	 \x20             [--root <SHA256:...>] [--key-dir <dir>] [--migrate <dir>] [--sync <schema.table,...>]\n\
	 \x20             [--attach <schema.table,...>]\n\
	 \x20             [--token <token> | --token @<file>] [--access-token <token> | --access-token @<file>]\n\
	 \x20             [--secret list | get:<name> | put:<name> | remove:<name>]\n\
	 yt-lite-mysql <url> --migrate <dir> --once"
}

fn say(s: &str) {
	println!("{}", s);
}

/// The names of option `--<opt>`, apart by commas
fn listed(m: &BTreeMap<String, String>, opt: &str) -> Vec<String> {
	m.get(opt).map(|s| s.split(',').map(str::trim).filter(|t| !t.is_empty()).map(String::from).collect()).unwrap_or_default()
}

/// [cell-join] `--token`'s value: the token itself, or `@<file>` - read from that file (its
/// whitespace trimmed), so the token is in no process list. Empty: none
fn token_of(v: &str) -> Result<Option<String>, String> {
	value_of("token", v)
}

/// The value of option `--<opt>`: itself, or `@<file>` - read from that file, trimmed. Empty: none
fn value_of(opt: &str, v: &str) -> Result<Option<String>, String> {
	let t = match v.strip_prefix('@') {
		Some(path) => std::fs::read_to_string(path).map_err(|e| format!("--{} @{}: {}", opt, path, e))?,
		None => v.to_string(),
	};
	Ok(Some(t.trim().to_string()).filter(|t| !t.is_empty()))
}

/// Where the node's key and certificate are
fn key_dir(m: &BTreeMap<String, String>, uuid: &str) -> PathBuf {
	m.get("key-dir").map(PathBuf::from)
		.unwrap_or_else(|| PathBuf::from(std::env::var("HOME").unwrap_or_else(|_| ".".into())).join(".yt-lite").join(uuid))
}

/// [dpop] how often `--access-token @<file>` is read again
const ACCESS_REREAD: std::time::Duration = std::time::Duration::from_secs(60);

async fn run(url: &str, m: &BTreeMap<String, String>) -> Result<(), String> {
	let need = |k: &str| m.get(k).cloned().ok_or_else(|| format!("--{} is missing\n{}", k, usage()));
	let cluster_db = if m.contains_key("once") { m.get("cluster-db").cloned().unwrap_or_default() } else { need("cluster-db")? };
	// [review 2026-11-19] the link's settings checked before anything is written
	let link = if m.contains_key("once") { None } else {
		let uuid = yt_core_proto::uuid::Uuid::parse_str(&need("uuid")?).map_err(|e| format!("--uuid: {}", e))?;
		let hosts: Vec<String> = need("upper")?.split(',').map(|s| s.trim().to_string()).filter(|s| !s.is_empty()).collect();
		if hosts.is_empty() {
			return Err(format!("--upper names no node\n{}", usage()));
		}
		Some((uuid, hosts))
	};
	let ask = m.get("secret").map(|v| yt_core::secret::Ask::parse(v)).transpose()?;
	let store = Arc::new(Mysql::open(url, &cluster_db).await?);
	if let Some(ask) = ask {
		let (uuid, hosts) = link.ok_or_else(|| usage().to_string())?;
		let tls = Arc::new(yt_core::tls::Tls::open(&key_dir(m, &uuid.to_string()), &uuid.to_string(), m.get("root").map(|s| s.as_str()))?);
		let node = Node::with_db(uuid.as_u128(), hosts, store).with_tls(tls);
		// the session its calls carry: the one of now, or the join's
		let session = match m.get("access-token") {
			Some(v) => value_of("access-token", v)?,
			None => m.get("token").map(|v| token_of(v)).transpose()?.flatten(),
		};
		node.use_access_token(session.as_deref());
		return yt_core::secret::once(&node, &ask, &mut std::io::stdin(), &mut std::io::stdout()).await;
	}
	if let Some(dir) = m.get("migrate") {
		let r = store.migrate_dir(&*store, &PathBuf::from(dir)).await?;
		for (f, what) in &r.ran {
			say(&format!("{}: {}", f, what));
		}
		for n in &r.notes {
			say(&format!("note: {}", n));
		}
		if !r.synced.is_empty() {
			say(&format!("synced: {}", r.synced.join(", ")));
		}
	}
	if m.contains_key("once") {
		return Ok(());
	}
	for t in listed(m, "sync") {
		store.sync(&t, "").await?;
	}
	for t in listed(m, "attach") {
		if store.attached(&t).await? {
			continue;
		}
		let n = store.attach(&t).await?;
		say(&format!("{}: {} row(s) of before go up", t, n));
	}
	let Some((uuid, hosts)) = link else { return Ok(()) };
	let uuid_s = uuid.to_string();
	let key_dir = key_dir(m, &uuid_s);
	let tls = Arc::new(yt_core::tls::Tls::open(&key_dir, &uuid_s, m.get("root").map(|s| s.as_str()))?);
	tls.rooted()?;
	say(&format!("fingerprint {}", tls.fingerprint()));
	say(&format!("approve on the cluster's leader: ytctl --skv-approve {} --fingerprint {}", uuid_s, tls.fingerprint()));
	say(&format!("this device's key, for its session: {} (kept in {})", tls.write_cell_jkt()?, key_dir.join("cell.jkt").display()));
	let node = Arc::new(Node::with_db(uuid.as_u128(), hosts, store.clone()).with_tls(tls));
	if let Some(t) = m.get("token").map(|v| token_of(v)).transpose()?.flatten() {
		node.join_as_cell(&t, &cluster_db).await;
		say(&format!("joining as a cell of {}: the join waits for the token's checks", cluster_db));
	}
	if let Some(v) = m.get("access-token").cloned() {
		node.use_access_token(value_of("access-token", &v)?.as_deref());
		say("link calls carry the access token and its proof (DPoP): a cell behind a gateway");
		if v.starts_with('@') {
			let n = node.clone();
			tokio::spawn(async move {
				loop {
					tokio::time::sleep(ACCESS_REREAD).await;
					match value_of("access-token", &v) {
						Ok(Some(t)) => n.use_access_token(Some(&t)),
						Ok(None) => say("--access-token: the file is empty - the token before kept"),
						Err(e) => say(&format!("{} - the token before kept", e)),
					}
				}
			});
		}
	}
	let status = Arc::new(Mutex::new(Status::default()));
	leaf::run(node, status, |s| say(&s)).await;
	Ok(())
}

#[tokio::main(flavor = "multi_thread")]
async fn main() -> std::process::ExitCode {
	// [banner] DBinvent's, on a console run only
	banner::show("YT lite for MySQL");
	let (url, m) = match args() {
		Ok(a) => a,
		Err(e) => { eprintln!("yt-lite-mysql: {}\n{}", e, usage()); return std::process::ExitCode::from(2) }
	};
	if m.contains_key("version") {
		println!("yt-lite-mysql {}", env!("CARGO_PKG_VERSION"));
		return std::process::ExitCode::SUCCESS;
	}
	if m.contains_key("help") || url.is_empty() {
		println!("{}", usage());
		return if url.is_empty() && !m.contains_key("help") { std::process::ExitCode::from(2) } else { std::process::ExitCode::SUCCESS };
	}
	match run(&url, &m).await {
		Ok(()) => std::process::ExitCode::SUCCESS,
		Err(e) => { eprintln!("yt-lite-mysql: {}", e); std::process::ExitCode::from(1) }
	}
}

#[cfg(test)]
mod tests {
	/// [cell-join] `--token` itself, or `@<file>` read and trimmed; empty: none
	#[test]
	fn a_token_is_given_or_read_from_a_file() {
		assert_eq!(super::token_of("eyJ.a.b").unwrap().as_deref(), Some("eyJ.a.b"));
		assert_eq!(super::token_of("  ").unwrap(), None);
		let f = std::env::temp_dir().join(format!("yt-lite-token-{}", std::process::id()));
		std::fs::write(&f, "eyJ.c.d\n").unwrap();
		assert_eq!(super::token_of(&format!("@{}", f.display())).unwrap().as_deref(), Some("eyJ.c.d"));
		let _ = std::fs::remove_file(&f);
		assert!(super::token_of("@/nonexistent/yt-lite-token").unwrap_err().starts_with("--token @"));
	}

	/// [dpop] the access token, as the join's: given or read from a file, its option named in an error
	#[test]
	fn an_access_token_is_given_or_read_from_a_file() {
		assert_eq!(super::value_of("access-token", " eyJ.a.b ").unwrap().as_deref(), Some("eyJ.a.b"));
		assert!(super::value_of("access-token", "@/nonexistent/yt-lite-access").unwrap_err().starts_with("--access-token @"));
		assert!(super::usage().contains("--access-token"));
	}
}
