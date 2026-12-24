// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
//! ytserv-gw: a YT global cluster's door (gateway.md, feature `gateway`).
//!
//!   ytserv-gw --listen <ip:port> --upstream <host:port> --uuid <uuid> --root <SHA256:...>
//!             --dev-ca <file> --audience <name> [--key-dir <dir>] [--clients-per-tenant 100]
//!   ytserv-gw ... --jwks <file> --issuer <url> --audience <name> [--org-claim org] ...
//!
//! - `--upstream`: ytserv on loopback; the gateway signs in there as a lite node with no store,
//!   its CA approved once: `ytctl --skv-approve <uuid> --fingerprint <fp>` (said at the start),
//!   its uuid listed in the C row `link_gateways`.
//! - `--dev-ca`: the CA of the developers' certificates, PEM, a file read again when it changes: the sessions the
//!   developers sign for their users are taken (gateway.md), and no other token.
//! - `--jwks`: without `--dev-ca`, an identity service's published keys, a file read again when it changes.
//! - `ytserv-gw --fingerprint --uuid <uuid> [--key-dir <dir>]`: its CA's fingerprint - made at the first
//!   start - printed, for the approval; nothing served.
mod banner;
use std::collections::BTreeMap;
use std::path::PathBuf;
use std::sync::Arc;

use yt_core::gateway::{token::Rules, Config, Door};

/// clients per tenant unless set (YT global 2.20)
const CLIENTS_PER_TENANT: usize = 100;

fn usage() -> &'static str {
	"ytserv-gw --listen <ip:port> --upstream <host:port> --uuid <uuid> --root <SHA256:...>\n\
	 \x20         --dev-ca <file> --audience <name> [--key-dir <dir>] [--clients-per-tenant 100]\n\
	 ytserv-gw ... --jwks <file> --issuer <url> --audience <name> [--org-claim org] ...\n\
	 ytserv-gw --fingerprint --uuid <uuid> [--key-dir <dir>]"
}

fn args(given: impl Iterator<Item = String>) -> Result<BTreeMap<String, String>, String> {
	let mut a = given;
	let mut m = BTreeMap::new();
	while let Some(k) = a.next() {
		match k.strip_prefix("--") {
			Some("help") | Some("version") | Some("fingerprint") => { m.insert(k[2..].to_string(), "1".to_string()); }
			Some("") => return Err("`--` alone: an option's name after it".to_string()),
			Some(k) if m.contains_key(k) => return Err(format!("--{} given twice", k)),
			Some(k) => { m.insert(k.to_string(), a.next().ok_or_else(|| format!("--{} needs a value", k))?); }
			None => return Err(format!("`{}`: options only", k)),
		}
	}
	Ok(m)
}

/// `--fingerprint`: the CA in the key directory (made there when none is), its fingerprint
fn fingerprint(m: &BTreeMap<String, String>) -> Result<String, String> {
	let uuid = m.get("uuid").map(|u| u.trim().to_string()).filter(|u| !u.is_empty()).ok_or("--uuid is missing")?;
	let uuid = yt_core_proto::uuid::Uuid::parse_str(&uuid).map_err(|e| format!("--uuid: {}", e))?.hyphenated().to_string();
	let dir = key_dir(m, &uuid);
	Ok(yt_core::tls::Tls::open(&dir, &uuid, None)?.fingerprint().to_string())
}

fn key_dir(m: &BTreeMap<String, String>, uuid: &str) -> PathBuf {
	m.get("key-dir").map(PathBuf::from)
		.unwrap_or_else(|| PathBuf::from(std::env::var("HOME").unwrap_or_else(|_| ".".into())).join(".ytserv-gw").join(uuid))
}

fn config(m: &BTreeMap<String, String>) -> Result<Config, String> {
	let need = |k: &str| m.get(k).map(|v| v.trim().to_string()).filter(|v| !v.is_empty())
		.ok_or_else(|| format!("--{} is missing", k));
	let uuid = yt_core_proto::uuid::Uuid::parse_str(&need("uuid")?).map_err(|e| format!("--uuid: {}", e))?.hyphenated().to_string();
	let root = need("root")?;
	if !root.starts_with("SHA256:") {
		return Err("--root: the cluster root's fingerprint, SHA256:...".to_string());
	}
	let clients_per_tenant = match m.get("clients-per-tenant") {
		Some(v) => v.trim().parse::<usize>().ok().filter(|n| *n > 0).ok_or_else(|| format!("--clients-per-tenant {}: a number above 0", v))?,
		None => CLIENTS_PER_TENANT,
	};
	let key_dir = key_dir(m, &uuid);
	let dev_ca = m.get("dev-ca").map(|v| v.trim()).filter(|v| !v.is_empty()).map(PathBuf::from);
	// one way in or the other: a door told both would leave open which one it is
	if let Some(both) = ["jwks", "issuer", "org-claim"].iter().find(|k| dev_ca.is_some() && m.contains_key(**k)) {
		return Err(format!("--{both} beside --dev-ca: a door of the developers' sessions takes no other token"));
	}
	let (jwks, issuer) = if dev_ca.is_some() { (PathBuf::new(), String::new()) } else { (PathBuf::from(need("jwks")?), need("issuer")?) };
	Ok(Config {
		listen: need("listen")?,
		upstream: need("upstream")?,
		uuid,
		root,
		key_dir,
		jwks,
		dev_ca,
		rules: Rules { issuer, audience: need("audience")?,
			org_claim: m.get("org-claim").map(|s| s.trim().to_string()).filter(|s| !s.is_empty()).unwrap_or_else(|| "org".into()) },
		clients_per_tenant,
	})
}

#[tokio::main(flavor = "multi_thread")]
async fn main() -> std::process::ExitCode {
	banner::show("YT global gateway");
	let m = match args(std::env::args().skip(1)) {
		Ok(m) => m,
		Err(e) => { eprintln!("ytserv-gw: {}\n{}", e, usage()); return std::process::ExitCode::from(2) }
	};
	if m.contains_key("version") {
		println!("ytserv-gw {}", env!("CARGO_PKG_VERSION"));
		return std::process::ExitCode::SUCCESS;
	}
	if m.contains_key("help") {
		println!("{}", usage());
		return std::process::ExitCode::SUCCESS;
	}
	if m.contains_key("fingerprint") {
		return match fingerprint(&m) {
			Ok(f) => { println!("{}", f); std::process::ExitCode::SUCCESS }
			Err(e) => { eprintln!("ytserv-gw: {}", e); std::process::ExitCode::from(1) }
		};
	}
	let cfg = match config(&m) {
		Ok(c) => c,
		Err(e) => { eprintln!("ytserv-gw: {}\n{}", e, usage()); return std::process::ExitCode::from(2) }
	};
	let say: Arc<dyn Fn(String) + Send + Sync> = Arc::new(|s: String| eprintln!("ytserv-gw: {}", s));
	let door = match Door::new(cfg) {
		Ok(d) => d,
		Err(e) => { eprintln!("ytserv-gw: {}", e); return std::process::ExitCode::from(1) }
	};
	say(format!("fingerprint {}", door.fingerprint()));
	tokio::select! {
		r = door.run(say.clone()) => match r {
			Ok(()) => std::process::ExitCode::SUCCESS,
			Err(e) => { eprintln!("ytserv-gw: {}", e); std::process::ExitCode::from(1) }
		},
		_ = tokio::signal::ctrl_c() => std::process::ExitCode::SUCCESS,
	}
}

#[cfg(test)]
mod tests {
	use super::*;

	fn given(s: &str) -> Result<BTreeMap<String, String>, String> {
		args(s.split_whitespace().map(String::from))
	}

	const ALL: &str = "--listen 0.0.0.0:7443 --upstream 127.0.0.1:7421 --uuid EEEEEEEE-eeee-4eee-8eee-eeeeeeeeeeee \
		--root SHA256:abc --jwks /x/jwks.json --issuer https://id.example --audience m1";

	#[test]
	fn the_door_is_told_what_it_needs() {
		let c = config(&given(ALL).unwrap()).unwrap();
		assert_eq!(c.uuid, "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee");
		assert_eq!((c.clients_per_tenant, c.rules.org_claim.as_str()), (CLIENTS_PER_TENANT, "org"));
		assert!(c.key_dir.ends_with("eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee"));
		let more = config(&given(&format!("{ALL} --clients-per-tenant 7 --org-claim tenant --key-dir /k")).unwrap()).unwrap();
		assert_eq!((more.clients_per_tenant, more.rules.org_claim.as_str(), more.key_dir), (7, "tenant", PathBuf::from("/k")));
		assert!(config(&given(&ALL.replace("--audience m1", "")).unwrap()).unwrap_err().contains("--audience"));
		assert!(config(&given(&ALL.replace("SHA256:abc", "abc")).unwrap()).unwrap_err().contains("--root"));
		assert!(config(&given(&format!("{ALL} --clients-per-tenant 0")).unwrap()).is_err());
		assert!(given("--uuid a --uuid b").unwrap_err().contains("twice"));
		assert!(given("stray").is_err());
		assert!(given("--listen").unwrap_err().contains("needs a value"));
	}

	/// a door of the developers' sessions needs neither keys nor an issuer - and is told none
	#[test]
	fn a_door_of_the_developers_sessions() {
		let dev = ALL.replace("--jwks /x/jwks.json --issuer https://id.example", "--dev-ca /x/dev-ca.pem");
		let c = config(&given(&dev).unwrap()).unwrap();
		assert_eq!((c.dev_ca, c.rules.audience.as_str(), c.rules.issuer.as_str()), (Some(PathBuf::from("/x/dev-ca.pem")), "m1", ""));
		assert_eq!(config(&given(ALL).unwrap()).unwrap().dev_ca, None);
		for both in ["--jwks /x/jwks.json", "--issuer https://id.example", "--org-claim org"] {
			assert!(config(&given(&format!("{dev} {both}")).unwrap()).unwrap_err().contains("beside --dev-ca"), "{both}");
		}
		assert!(config(&given(&dev.replace("--audience m1", "")).unwrap()).unwrap_err().contains("--audience"));
		assert!(config(&given(&ALL.replace("--jwks /x/jwks.json", "")).unwrap()).unwrap_err().contains("--jwks"));
	}

	/// `--fingerprint`: the CA made once in the key directory, the same fingerprint every time
	#[test]
	fn the_fingerprint_is_the_key_dirs_ca() {
		let d = std::env::temp_dir().join(format!("ytserv-gw-fp-{}", std::process::id()));
		let m = given(&format!("--fingerprint --uuid EEEEEEEE-eeee-4eee-8eee-eeeeeeeeeeee --key-dir {}", d.display())).unwrap();
		let a = fingerprint(&m).unwrap();
		assert!(a.starts_with("SHA256:") && a == fingerprint(&m).unwrap());
		assert!(fingerprint(&given("--fingerprint").unwrap()).unwrap_err().contains("--uuid"));
		let _ = std::fs::remove_dir_all(&d);
	}
}
