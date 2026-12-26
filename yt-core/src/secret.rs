// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
//! [user-secret] The own secrets of the user a cell is bound to, on every one of that user's devices: a token the
//! user gave the application, a key it keeps for them. The cluster above keeps each one sealed; it is sealed and
//! opened here, under the user's session keys the sign-in handed (`crate::ukey`), so neither the call nor the
//! cluster's etcd carries a plain value. No other user of the database reads it, on any device.
//!
//! Nothing of them is written on the device: a secret is asked of the cluster each time, so a device with no
//! connection has none. An application that wants one offline keeps it in a place of its own.
//!
//! - in Rust: `Node::secret_get`, `secret_put`, `secret_remove`, `secret_names`;
//! - in SQLite (../yt-sqlite): `yt_secret(name)`, `yt_secret_put(name, value)`, `yt_secret_remove(name)`, `yt_secrets()`;
//! - beside PostgreSQL and MySQL, where a statement's text is logged: `yt-lite ... --secret get:<name>`, the same of
//!   `yt-lite-mysql` ([`once`]): a process of its own, which signs in as the node does and ends.
use std::io::{Read, Write};
use std::time::{Duration, Instant};

use yt_core_proto::link::{SecretAnswer, SecretAsk, SecretOp};
use zeroize::Zeroizing;

use crate::core::store::{self, Node, ABOVE};
use crate::core::{calls, signin};

/// the longest value the cluster keeps
pub const MAX_VALUE: usize = 4096;
/// how long `once` signs in for before it gives up
const LET_IN: Duration = Duration::from_secs(30);

/// The place a secret is sealed for; its user is the row's key (`crate::ukey`)
fn place(name: &str) -> String {
	format!("@secret/{name}")
}

impl Node {
	/// [user-secret] The user's secret `name`, opened; `None`: there is none
	pub async fn secret_get(&self, name: &str) -> Result<Option<Zeroizing<Vec<u8>>>, String> {
		let a = self.secret_call(SecretOp::SecretGet, name, vec![]).await?;
		if !a.found {
			return Ok(None);
		}
		self.open_for_user(&place(name), self.key_user()?.as_bytes(), &a.sealed).map(Some)
	}

	/// [user-secret] The user's secret `name` set to `value`, in place of the one there
	pub async fn secret_put(&self, name: &str, value: &[u8]) -> Result<(), String> {
		if value.len() > MAX_VALUE {
			return Err(t!("lite-secret-size", max = MAX_VALUE));
		}
		let sealed = self.seal_for_user(&place(name), self.key_user()?.as_bytes(), value)?;
		self.secret_call(SecretOp::SecretPut, name, sealed).await.map(|_| ())
	}

	/// [user-secret] The user's secret `name` removed; whether there was one
	pub async fn secret_remove(&self, name: &str) -> Result<bool, String> {
		self.secret_call(SecretOp::SecretRemove, name, vec![]).await.map(|a| a.found)
	}

	/// [user-secret] The names of the user's secrets, in order
	pub async fn secret_names(&self) -> Result<Vec<String>, String> {
		self.secret_call(SecretOp::SecretList, "", vec![]).await.map(|a| a.names)
	}

	async fn secret_call(&self, op: SecretOp, name: &str, sealed: Vec<u8>) -> Result<SecretAnswer, String> {
		let ask = SecretAsk { base: store::api(self).await, op: op as i32, name: name.to_string(), sealed };
		let target = calls::target(self, ABOVE).await.ok_or_else(|| t!("link-no-target-above"))?;
		let a = calls::secret(self, &target, ask).await?;
		if a.error.is_empty() { Ok(a) } else { Err(a.error) }
	}
}

/// [user-secret] The words of a call the cluster above did not answer in time
pub fn late(waited: Duration) -> String {
	t!("lite-secret-late", sec = waited.as_secs())
}

/// [user-secret] The words of a set with no value
pub fn no_value(name: &str) -> String {
	t!("lite-secret-no-value", name = name)
}

/// What `--secret` asks for
#[derive(Debug, Clone, PartialEq)]
pub enum Ask {
	List,
	Get(String),
	/// its value from the standard input, so in no process list
	Put(String),
	Remove(String),
}

impl Ask {
	/// `list`, `get:<name>`, `put:<name>`, `remove:<name>`
	pub fn parse(v: &str) -> Result<Ask, String> {
		let bad = || t!("lite-secret-ask", ask = v);
		if v == "list" {
			return Ok(Ask::List);
		}
		let (what, name) = v.split_once(':').filter(|(_, n)| !n.is_empty()).ok_or_else(bad)?;
		match what {
			"get" => Ok(Ask::Get(name.to_string())),
			"put" => Ok(Ask::Put(name.to_string())),
			"remove" => Ok(Ask::Remove(name.to_string())),
			_ => Err(bad()),
		}
	}
}

/// [user-secret] One ask of a node that is not running here: signed in, asked, done. A value is read from `input` and
/// written to `out` as it is, nothing added; the names one a line
pub async fn once(node: &Node, ask: &Ask, input: &mut impl Read, out: &mut impl Write) -> Result<(), String> {
	// read before the sign-in: a value too long is said at once
	let mut value = Zeroizing::new(Vec::new());
	if let Ask::Put(_) = ask {
		input.take(MAX_VALUE as u64 + 1).read_to_end(&mut value).map_err(|e| e.to_string())?;
		if value.len() > MAX_VALUE {
			return Err(t!("lite-secret-size", max = MAX_VALUE));
		}
	}
	let began = Instant::now();
	loop {
		let why = match signin::sign_in(node, ABOVE).await {
			Ok(g) if g.granted => break,
			Ok(g) => calls::refused(&g.reason),
			Err(e) => {
				calls::forget(node, ABOVE).await;
				e
			}
		};
		if began.elapsed() >= LET_IN {
			return Err(t!("lite-secret-not-in", sec = LET_IN.as_secs(), error = why));
		}
		tokio::time::sleep(Duration::from_secs(1)).await;
	}
	let mut say = |b: &[u8]| out.write_all(b).and_then(|_| out.flush()).map_err(|e| e.to_string());
	match ask {
		Ask::List => {
			for n in node.secret_names().await? {
				say(format!("{n}\n").as_bytes())?;
			}
			Ok(())
		}
		Ask::Get(name) => say(&node.secret_get(name).await?.ok_or_else(|| t!("lite-secret-none", name = name))?),
		Ask::Put(name) => node.secret_put(name, &value).await,
		Ask::Remove(name) => if node.secret_remove(name).await? { Ok(()) } else { Err(t!("lite-secret-none", name = name)) },
	}
}

#[cfg(test)]
#[path = "secret_test.rs"]
mod tests;
