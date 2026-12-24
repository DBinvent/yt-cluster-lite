// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
//! [gateway] Whether a call passes the door (gateway.md "A call, in order"): what its connection's
//! certificate proved, the cell's state from etcd, the access token and the proof.
use std::collections::{HashMap, HashSet};
use std::sync::Mutex;

use super::token::{self, Keys, Rules};
use super::session;

/// the paths a cell may call: the link and etcd's services - nothing else of ytserv's port
pub const PATHS: [&str; 4] = ["/link.Link/", "/etcdserverpb.", "/v3electionpb.", "/v3lockpb."];
/// the one call of a cell not joined yet
pub const SIGNIN: &str = "/link.Link/signin";

/// Whether ytserv is told of a refused call: one of a path that is none of the door's, by a cell that is joined
/// and proven - its user's attempt. Not a client library's own health or reflection call; not a token or a proof
/// refused, which an expired one, a clock off or a user signed in anew also are
pub fn told(conn: &Conn, view: &View, path: &str) -> bool {
	conn.chained && view.cells.contains_key(&conn.cell) && !conn.fps.iter().any(|f| view.revoked.contains(f))
		&& !PATHS.iter().any(|p| path.starts_with(p)) && !path.starts_with("/grpc.")
}

/// What a connection's TLS handshake proved of the cell
#[derive(Debug, Clone, Default)]
pub struct Conn {
	/// the leaf's uuid (its CN), lower case
	pub cell: String,
	/// the leaf key's JWK thumbprint: what its proofs must be signed with
	pub jkt: String,
	/// the leaf chains to the cluster's roots: its CA was countersigned at its join
	pub chained: bool,
	/// the fingerprints of the leaf's key and of its chain's CA keys, for the revoked ones
	pub fps: Vec<String>,
}

/// [tenant-issuer] A tenant's own sign-in: its issuer and published keys (read once; none when they do not
/// read - its tokens are refused then, never checked against yt-global-id's)
#[derive(Clone)]
pub struct Issuer {
	pub iss: String,
	pub jwks: String,
	pub keys: Option<std::sync::Arc<Keys>>,
}

impl PartialEq for Issuer {
	fn eq(&self, o: &Issuer) -> bool {
		self.iss == o.iss && self.jwks == o.jwks
	}
}

impl std::fmt::Debug for Issuer {
	fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
		write!(f, "Issuer({}, keys read: {})", self.iss, self.keys.is_some())
	}
}

/// [dev-cert] What is taken of a database's developer
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Developer {
	/// a certificate of this serial number or a later one
	From(u64),
	/// none: blocked
	Blocked,
}

/// The cells' state, from the etcd keys ytserv keeps (gateway.md)
#[derive(Debug, Clone, Default, PartialEq)]
pub struct View {
	/// a cell's database and user, by its uuid
	pub cells: HashMap<String, (String, String)>,
	/// the revoked keys' fingerprints
	pub revoked: HashSet<String>,
	/// a tenant database's organization
	pub owners: HashMap<String, String>,
	/// the CAs ytserv trusts, PEM: a cell's chain is checked against them too
	pub cas: Vec<Vec<u8>>,
	/// [tenant-issuer] a tenant database's own sign-in, when it has one
	pub issuers: HashMap<String, Issuer>,
	/// [sec-audit] the banned users, each `<db>:<user>`
	pub banned: HashSet<String>,
	/// [dev-cert] a database's developer; a database with none takes nobody's session
	pub developers: HashMap<String, Developer>,
}

/// the keys' prefix
pub const PREFIX: &str = "/yt/gw/";

impl View {
	/// The view of the keys under [`PREFIX`]: `cell/<uuid>` = `<db>:<user>`, `crl/<fp>`, `db/<db>` = `<org>`,
	/// `ca/<fp>` = PEM, `iss/<db>` = `<issuer> <JWKS>`, `ban/<db>:<user>`, `dev/<db>` = `<serial>` or `blocked`; a key
	/// of another form is passed over
	pub fn of(kvs: &[(Vec<u8>, Vec<u8>)]) -> View {
		let mut v = View::default();
		for (k, val) in kvs {
			let (Ok(k), Ok(val)) = (std::str::from_utf8(k), std::str::from_utf8(val)) else { continue };
			let Some(rest) = k.strip_prefix(PREFIX) else { continue };
			let val = val.trim();
			if let Some(uuid) = rest.strip_prefix("cell/") {
				if let Some((db, user)) = val.split_once(':').filter(|(d, u)| !d.is_empty() && !u.is_empty()) {
					v.cells.insert(uuid.trim().to_lowercase(), (db.to_string(), user.to_string()));
				}
			} else if let Some(fp) = rest.strip_prefix("crl/") {
				v.revoked.insert(fp.to_string());
			} else if let Some(who) = rest.strip_prefix("ban/") {
				v.banned.insert(who.to_string());
			} else if let Some(db) = rest.strip_prefix("dev/") {
				// what is no number blocks too: never more is let in than was meant
				v.developers.insert(db.to_string(), val.parse().map_or(Developer::Blocked, Developer::From));
			} else if let Some(db) = rest.strip_prefix("db/") {
				if !val.is_empty() {
					v.owners.insert(db.to_string(), val.to_string());
				}
			} else if rest.starts_with("ca/") && !val.is_empty() {
				v.cas.push(val.as_bytes().to_vec());
			} else if let Some(db) = rest.strip_prefix("iss/") {
				if let Some((iss, jwks)) = val.split_once(' ').map(|(i, j)| (i.trim(), j.trim())).filter(|(i, _)| !i.is_empty()) {
					let keys = Keys::parse(jwks).ok().map(std::sync::Arc::new);
					v.issuers.insert(db.to_string(), Issuer { iss: iss.to_string(), jwks: jwks.to_string(), keys });
				}
			}
		}
		v
	}
}

/// Why a call is refused: its gRPC status
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Refusal {
	/// 16
	Unauthenticated(String),
	/// 7
	Denied(String),
	/// 8
	Exhausted(String),
}

impl Refusal {
	pub fn status(&self) -> tonic::Status {
		match self {
			Refusal::Unauthenticated(m) => tonic::Status::unauthenticated(m.clone()),
			Refusal::Denied(m) => tonic::Status::permission_denied(m.clone()),
			Refusal::Exhausted(m) => tonic::Status::resource_exhausted(m.clone()),
		}
	}
}

/// A call let through: its cell, its tenant's database and user, and when its token expires
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Admitted {
	pub cell: String,
	pub db: String,
	pub user: String,
	pub exp: i64,
	/// [dev-cert] the serial number of its developer's certificate
	pub dev: Option<u64>,
	/// [dev-cert] the nick its developer gave the user
	pub nick: Option<String>,
}

/// The proofs' `jti`s seen in their minute, per cell: a proof is taken once
#[derive(Default)]
pub struct Seen {
	held: Mutex<HashMap<(String, String), i64>>,
}

impl Seen {
	/// Whether `jti` of `cell` is new (and kept now); those past the window are let go
	pub fn first(&self, cell: &str, jti: &str, iat: i64, now: i64) -> bool {
		let mut h = self.held.lock().unwrap_or_else(|e| e.into_inner());
		if h.len() > 4096 {
			h.retain(|_, at| *at >= now - 2 * crate::dpop::PROOF_WINDOW);
		}
		h.insert((cell.to_string(), jti.to_string()), iat).is_none()
	}
}

/// The call's headers the door reads
pub struct Asked<'a> {
	pub path: &'a str,
	pub authorization: Option<&'a str>,
	pub proof: Option<&'a str>,
	/// the database a sign-in names (`LinkSignIn.db`): the join's
	pub join_db: Option<&'a str>,
	/// the token a sign-in holds (`LinkSignIn.token`): ytserv takes the joining cell's user from it
	pub join_token: Option<&'a str>,
}

/// What each call has to have before its token is looked at -> the token
fn opened<'a>(conn: &Conn, view: &View, asked: &Asked<'a>) -> Result<&'a str, Refusal> {
	let deny = |m: &str| Refusal::Denied(m.to_string());
	let unauth = |m: &str| Refusal::Unauthenticated(m.to_string());
	if !PATHS.iter().any(|p| asked.path.starts_with(p)) {
		return Err(deny("not a call through this door"));
	}
	if !conn.chained && asked.path != SIGNIN {
		return Err(deny("a cell not joined yet: its sign-in only"));
	}
	if conn.cell.is_empty() {
		return Err(unauth("the certificate names no cell"));
	}
	if conn.fps.iter().any(|f| view.revoked.contains(f)) {
		return Err(unauth("the certificate is revoked"));
	}
	asked.authorization.map(str::trim)
		.and_then(|a| a.split_once(' ').filter(|(s, _)| s.eq_ignore_ascii_case("DPoP")).map(|(_, t)| t.trim()))
		.filter(|t| !t.is_empty())
		.ok_or_else(|| unauth("no DPoP token (authorization: DPoP <token>)"))
}

/// The call's proof: signed by the key of the cell's certificate, for this call and `token`, once
fn proven(conn: &Conn, asked: &Asked, token: &str, seen: &Seen, now: i64) -> Result<(), Refusal> {
	let unauth = |m: String| Refusal::Unauthenticated(m);
	let proof = asked.proof.ok_or_else(|| unauth("no DPoP proof (dpop header)".to_string()))?;
	let proven = crate::dpop::check(proof, asked.path, token, now).map_err(unauth)?;
	if proven.jkt != conn.jkt {
		return Err(unauth("dpop: not signed by the certificate's key".to_string()));
	}
	if !seen.first(&conn.cell, &proven.jti, proven.iat, now) {
		return Err(unauth("dpop: a proof used before (jti)".to_string()));
	}
	Ok(())
}

/// The token inside a sign-in is not checked by whom it is read: it has to name the user of the one checked here, or a
/// user would join a cell in another's name
fn joins_as(asked: &Asked, sub: &str) -> Result<(), Refusal> {
	let Some(t) = asked.join_token.map(str::trim).filter(|t| !t.is_empty() && asked.path == SIGNIN) else { return Ok(()) };
	let named = crate::dpop::Jws::parse(t).map_err(|e| Refusal::Denied(format!("the sign-in's own token: {e}")))?;
	if named.str_claim("sub") != Some(sub) {
		return Err(Refusal::Denied("the sign-in's own token is another user's".to_string()));
	}
	Ok(())
}

/// [dev-cert] Whether a call passes a door of the developers' sessions (session.rs): no other token is taken there
pub fn check_session(conn: &Conn, view: &View, asked: &Asked, cas: &[openssl::x509::X509], audience: &str, seen: &Seen, now: i64) -> Result<Admitted, Refusal> {
	let deny = |m: &str| Refusal::Denied(m.to_string());
	let token = opened(conn, view, asked)?;
	let s = session::check(token, cas, audience, now).map_err(Refusal::Unauthenticated)?;
	if s.jkt != conn.jkt {
		return Err(Refusal::Unauthenticated("the session is bound to another key (cnf.jkt)".to_string()));
	}
	proven(conn, asked, token, seen, now)?;
	if let Some(r) = refused_developer(view, &s.db, s.serial) {
		return Err(r);
	}
	joins_as(asked, &s.sub)?;
	match view.cells.get(&conn.cell) {
		Some((db, _)) if *db != s.db => return Err(deny("the session's certificate is for another database than the cell's")),
		Some((_, user)) if *user != s.sub => return Err(deny("the session is another user's than the cell's")),
		Some(_) => {}
		None if asked.path != SIGNIN => return Err(deny("a cell with no database yet: its sign-in only")),
		None => {
			let db = asked.join_db.map(str::trim).filter(|d| !d.is_empty()).ok_or_else(|| deny("the join names no database"))?;
			if db != s.db {
				return Err(deny("the session's certificate is for another database than the join names"));
			}
		}
	}
	Ok(Admitted { cell: conn.cell.clone(), db: s.db, user: s.sub, exp: s.exp, dev: Some(s.serial), nick: s.nick })
}

/// [dev-cert] Why nothing signed under certificate `serial` for `db` is taken now
fn refused_developer(view: &View, db: &str, serial: u64) -> Option<Refusal> {
	match view.developers.get(db) {
		Some(Developer::From(n)) if serial >= *n => None,
		Some(Developer::From(_)) => Some(Refusal::Unauthenticated("the developer's certificate was replaced".to_string())),
		Some(Developer::Blocked) => Some(Refusal::Denied("the developer is blocked".to_string())),
		None => Some(Refusal::Denied("no developer has this database".to_string())),
	}
}

/// Whether a call passes, in the order gateway.md gives
pub fn check(conn: &Conn, view: &View, asked: &Asked, keys: &Keys, rules: &Rules, seen: &Seen, now: i64) -> Result<Admitted, Refusal> {
	check_any(conn, view, asked, Some(keys), rules, seen, now)
}

/// [tenant-issuer] `check`, yt-global-id's keys maybe not read: a call for a database with its own sign-in
/// (`View::issuers`) is checked against that issuer and its keys alone - its organization is the issuer's
/// own - and any other against yt-global-id's, its organization owning the database
pub fn check_any(conn: &Conn, view: &View, asked: &Asked, keys: Option<&Keys>, rules: &Rules, seen: &Seen, now: i64) -> Result<Admitted, Refusal> {
	let deny = |m: &str| Refusal::Denied(m.to_string());
	let unauth = |m: String| Refusal::Unauthenticated(m);
	let token = opened(conn, view, asked)?;
	// the database the call is for, as far as it is known yet: the cell's, or the one its join names
	let db_hint = match view.cells.get(&conn.cell) {
		Some((db, _)) => Some(db.as_str()),
		None if asked.path == SIGNIN => asked.join_db.map(str::trim).filter(|d| !d.is_empty()),
		None => None,
	};
	let own = db_hint.and_then(|d| view.issuers.get(d));
	let claims = match own {
		Some(i) => {
			let k = i.keys.as_deref().ok_or_else(|| unauth("the tenant's own sign-in: its published keys do not read".to_string()))?;
			token::check_own(token, k, &i.iss, &rules.audience, now).map_err(unauth)?
		}
		None => {
			let k = keys.ok_or_else(|| unauth("no published keys to check a token with".to_string()))?;
			token::check(token, k, rules, now).map_err(unauth)?
		}
	};
	if claims.jkt.as_deref().is_some_and(|j| j != conn.jkt) {
		return Err(unauth("the token is bound to another key (cnf.jkt)".to_string()));
	}
	proven(conn, asked, token, seen, now)?;
	joins_as(asked, &claims.sub)?;
	// a database with its own sign-in: the token is its issuer's, checked above against that database's alone
	let owner = |db: &str| own.is_some() || view.owners.get(db).is_some_and(|o| *o == claims.org);
	match view.cells.get(&conn.cell) {
		Some((db, user)) => {
			if claims.sub != *user {
				return Err(deny("the token is another user's than the cell's"));
			}
			if !owner(db) {
				return Err(deny("the token's organization does not own the cell's database"));
			}
			Ok(Admitted { cell: conn.cell.clone(), db: db.clone(), user: claims.sub, exp: claims.exp, dev: None, nick: None })
		}
		// the join: no pair yet - its sign-in only, into a database the token's organization owns
		None => {
			if asked.path != SIGNIN {
				return Err(deny("a cell with no database yet: its sign-in only"));
			}
			let db = asked.join_db.map(str::trim).filter(|d| !d.is_empty()).ok_or_else(|| deny("the join names no database"))?;
			if !owner(db) {
				return Err(deny("the token's organization does not own the database the join names"));
			}
			Ok(Admitted { cell: conn.cell.clone(), db: db.to_string(), user: claims.sub, exp: claims.exp, dev: None, nick: None })
		}
	}
}

/// Live connections per tenant database, under a limit
pub struct Tenants {
	limit: usize,
	live: Mutex<HashMap<String, usize>>,
}

impl Tenants {
	pub fn new(limit: usize) -> Tenants {
		Tenants { limit: limit.max(1), live: Mutex::new(HashMap::new()) }
	}

	/// A connection of `db` counted, while there is room
	pub fn enter(&self, db: &str) -> Result<(), Refusal> {
		let mut l = self.live.lock().unwrap_or_else(|e| e.into_inner());
		let n = l.entry(db.to_string()).or_insert(0);
		if *n >= self.limit {
			return Err(Refusal::Exhausted(format!("{} clients of this tenant already", self.limit)));
		}
		*n += 1;
		Ok(())
	}

	pub fn leave(&self, db: &str) {
		let mut l = self.live.lock().unwrap_or_else(|e| e.into_inner());
		if let Some(n) = l.get_mut(db) {
			*n = n.saturating_sub(1);
			if *n == 0 {
				l.remove(db);
			}
		}
	}

	pub fn live(&self, db: &str) -> usize {
		self.live.lock().unwrap_or_else(|e| e.into_inner()).get(db).copied().unwrap_or(0)
	}
}

/// Why a call let through goes on no more, by the state of now: its certificate revoked, its developer blocked or that
/// one's certificate replaced, its cell taken away or bound to another database, its user banned. Its sign-in - a cell
/// with no database yet - by the first two alone
pub fn ended(conn: &Conn, view: &View, admitted: &Admitted, path: &str) -> Option<Refusal> {
	if conn.fps.iter().any(|f| view.revoked.contains(f)) {
		return Some(Refusal::Unauthenticated("the certificate is revoked".to_string()));
	}
	if let Some(r) = admitted.dev.and_then(|serial| refused_developer(view, &admitted.db, serial)) {
		return Some(r);
	}
	match view.cells.get(&admitted.cell) {
		_ if path == SIGNIN => None,
		Some((db, _)) if *db != admitted.db => Some(Refusal::Denied("the cell is another database's now".to_string())),
		Some((db, user)) if view.banned.contains(&format!("{db}:{user}")) => Some(Refusal::Denied("the user is banned".to_string())),
		Some(_) => None,
		None => Some(Refusal::Denied("the cell is no more".to_string())),
	}
}

#[cfg(test)]
#[path = "filter_test.rs"]
mod tests;
