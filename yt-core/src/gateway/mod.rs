// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
//! [gateway] ytserv-gw: a YT global cluster's door (gateway.md) - it ends the cells' mutual TLS,
//! checks each call's DPoP header, and passes the call to ytserv on loopback over its own mutual
//! TLS, the cell named in `x-yt-cell`. Calls pass through by path, undecoded (the join's sign-in
//! read for the database it names, its answer for whether the cell is let in).
pub mod filter;
pub mod session;
pub mod token;

use std::convert::Infallible;
use std::future::Future;
use std::path::PathBuf;
use std::pin::Pin;
use std::sync::{Arc, RwLock};
use std::task::{Context, Poll};
use std::time::{Duration, Instant};

use bytes::Bytes;
use http_body_util::BodyExt;
use hyper::body::{Body as HttpBody, Frame, Incoming};
use hyper::{Request, Response};
use openssl::ssl::{AlpnError, SslAcceptor, SslMethod, SslVerifyMode, SslVersion};
use openssl::x509::store::X509StoreBuilder;
use openssl::x509::X509;
use tonic::transport::Channel;
use tower::Service;
use yt_core_proto::link::{LinkGrant, LinkSignIn};

use crate::core::store::{Node, ABOVE};
use crate::tls::{cert_fp, cert_uuid, Tls};
use filter::{Admitted, Asked, Conn, Refusal, Seen, Tenants, View};

/// the header naming the cell upstream (ytserv's `CELL_HEADER`)
pub const CELL_HEADER: &str = "x-yt-cell";
/// the header telling upstream of a call refused here: the path a joined cell asked for (ytserv's `REFUSED_HEADER`)
pub const REFUSED_HEADER: &str = "x-yt-refused";
/// [dev-cert] the header with the nick the cell's session gives its user, base64url (ytserv's `NICK_HEADER`)
pub const NICK_HEADER: &str = "x-yt-nick";
/// headers a cell's call never takes upstream
const STRIPPED: [&str; 6] = ["authorization", crate::dpop::DPOP_HEADER, CELL_HEADER, "x-yt-tls", REFUSED_HEADER, NICK_HEADER];
/// how often the cells' state is read from etcd, and the gateway signs in
const ROUND: Duration = Duration::from_secs(30);
const CONNECT: Duration = Duration::from_secs(5);
/// how often an open call is held against the cells' state again
const OPEN_CHECK: Duration = Duration::from_secs(5);
/// how long a cell let in through this door is known by that alone: ytserv writes its key within a round of its
/// own, and the door reads it within one of its own
const LET_IN: Duration = Duration::from_secs(120);

/// The door's settings (gateway.md's command line)
#[derive(Debug, Clone)]
pub struct Config {
	/// where the cells connect, `ip:port`
	pub listen: String,
	/// ytserv on loopback, `host:port`
	pub upstream: String,
	/// the gateway's uuid, listed in the C row `link_gateways`
	pub uuid: String,
	/// the cluster's root, `SHA256:...`
	pub root: String,
	pub key_dir: PathBuf,
	/// yt-global-id's published keys, a JWKS file
	pub jwks: PathBuf,
	/// [dev-cert] the developers' CAs, a PEM file: their sessions (session.rs) are taken then, and no other token -
	/// `jwks` and the issuer in `rules` are not looked at
	pub dev_ca: Option<PathBuf>,
	pub rules: token::Rules,
	pub clients_per_tenant: usize,
}

/// The cells' state as last read, and the cells let in since that it does not name yet: a cell is known from the
/// moment the cluster granted its sign-in, or its first calls would be refused until the next read
#[derive(Default)]
struct Cells {
	view: Arc<View>,
	/// by its uuid: since when, its database, its user
	let_in: std::collections::HashMap<String, (Instant, String, String)>,
}

impl Cells {
	fn read(&mut self, mut v: View) {
		self.let_in.retain(|cell, (at, _, _)| at.elapsed() < LET_IN && !v.cells.contains_key(cell));
		for (cell, (_, db, user)) in &self.let_in {
			v.cells.insert(cell.clone(), (db.clone(), user.clone()));
		}
		self.view = Arc::new(v);
	}

	fn let_in(&mut self, a: &Admitted) {
		if !self.view.cells.contains_key(&a.cell) {
			self.let_in.insert(a.cell.clone(), (Instant::now(), a.db.clone(), a.user.clone()));
			Arc::make_mut(&mut self.view).cells.insert(a.cell.clone(), (a.db.clone(), a.user.clone()));
		}
	}
}

/// The door: its TLS, the cells' state, the proofs seen, the tenants' connections, the way up
pub struct Door {
	cfg: Config,
	tls: Arc<Tls>,
	node: Arc<Node>,
	keys: token::KeyFile,
	developers: Option<session::CaFile>,
	cells: RwLock<Cells>,
	seen: Seen,
	tenants: Tenants,
	up: tokio::sync::Mutex<Option<(u64, Channel)>>,
}

fn now() -> i64 {
	std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs() as i64).unwrap_or(0)
}

/// The read of the cells' state: `/yt/gw/` whole, the gateway naming itself in `x-yt-cell` - ytserv lets a
/// gateway read its own keys that way only (read only), a call naming no cell is refused (YT-E1977)
pub(crate) fn view_request(me: &str) -> Result<tonic::Request<range::RangeRequest>, String> {
	let mut r = tonic::Request::new(range::RangeRequest { key: filter::PREFIX.as_bytes().to_vec(),
		range_end: prefix_end(filter::PREFIX.as_bytes()) });
	r.metadata_mut().insert(CELL_HEADER, me.parse().map_err(|_| format!("{CELL_HEADER}: not a header value: {me}"))?);
	Ok(r)
}

/// What tells ytserv of a refused call: the cell named as on any call passed up, the path it asked for
pub(crate) fn refused_request(cell: &str, path: &str) -> Result<tonic::Request<()>, String> {
	let mut r = tonic::Request::new(());
	let short: String = path.chars().filter(|c| c.is_ascii_graphic()).take(160).collect();
	for (h, v) in [(CELL_HEADER, cell), (REFUSED_HEADER, short.as_str())] {
		r.metadata_mut().insert(h, v.parse().map_err(|_| format!("{h}: not a header value: {v}"))?);
	}
	Ok(r)
}

/// etcd's KV Range, as much of it as the door asks
mod range {
	#[derive(Clone, PartialEq, prost::Message)]
	pub struct RangeRequest {
		#[prost(bytes = "vec", tag = "1")]
		pub key: Vec<u8>,
		#[prost(bytes = "vec", tag = "2")]
		pub range_end: Vec<u8>,
	}
	#[derive(Clone, PartialEq, prost::Message)]
	pub struct KeyValue {
		#[prost(bytes = "vec", tag = "1")]
		pub key: Vec<u8>,
		#[prost(bytes = "vec", tag = "5")]
		pub value: Vec<u8>,
	}
	#[derive(Clone, PartialEq, prost::Message)]
	pub struct RangeResponse {
		#[prost(message, repeated, tag = "2")]
		pub kvs: Vec<KeyValue>,
	}
}

/// the end of a prefix's range: its last byte one up
fn prefix_end(p: &[u8]) -> Vec<u8> {
	let mut end = p.to_vec();
	while let Some(last) = end.pop() {
		if last < 0xff {
			end.push(last + 1);
			return end;
		}
	}
	vec![0]
}

/// Whether the answer to a sign-in lets the cell in
fn granted(answer: &[u8]) -> bool {
	grpc_message(answer).and_then(|m| <LinkGrant as prost::Message>::decode(m).ok()).is_some_and(|g| g.granted)
}

/// The gRPC frame's message: the 5-byte prefix taken away (uncompressed only)
fn grpc_message(body: &[u8]) -> Option<&[u8]> {
	if body.len() < 5 || body[0] != 0 {
		return None;
	}
	let n = u32::from_be_bytes([body[1], body[2], body[3], body[4]]) as usize;
	body.get(5..5 + n)
}

/// A response body that ends with `grpc-status` 16 once the token it was let through with expires, or with a
/// refusal's own once the cells' state lets the call through no more ([`filter::ended`])
struct Until {
	inner: tonic::body::Body,
	sleep: Pin<Box<tokio::time::Sleep>>,
	over: Box<dyn Fn() -> Option<Refusal> + Send>,
	tick: tokio::time::Interval,
	done: bool,
}

impl Until {
	fn new(inner: tonic::body::Body, left: Duration, each: Duration, over: Box<dyn Fn() -> Option<Refusal> + Send>) -> Until {
		let mut tick = tokio::time::interval_at(tokio::time::Instant::now() + each, each);
		tick.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
		Until { inner, sleep: Box::pin(tokio::time::sleep(left)), over, tick, done: false }
	}

	/// the call's end, with this status
	fn end(&mut self, s: tonic::Status) -> Frame<Bytes> {
		self.done = true;
		let mut t = http::HeaderMap::new();
		t.insert("grpc-status", http::HeaderValue::from(s.code() as i32));
		if let Ok(m) = http::HeaderValue::from_str(s.message()) {
			t.insert("grpc-message", m);
		}
		Frame::trailers(t)
	}
}

impl HttpBody for Until {
	type Data = Bytes;
	type Error = tonic::Status;

	fn poll_frame(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<Option<Result<Frame<Bytes>, tonic::Status>>> {
		if self.done {
			return Poll::Ready(None);
		}
		if self.sleep.as_mut().poll(cx).is_ready() {
			return Poll::Ready(Some(Ok(self.end(tonic::Status::unauthenticated("the token expired")))));
		}
		while self.tick.poll_tick(cx).is_ready() {
			if let Some(r) = (self.over)() {
				return Poll::Ready(Some(Ok(self.end(r.status()))));
			}
		}
		let r = Pin::new(&mut self.inner).poll_frame(cx);
		if let Poll::Ready(None) = r {
			self.done = true;
		}
		r
	}

	fn is_end_stream(&self) -> bool {
		self.done
	}
}

/// A connection's tenant, counted from its first call let through until it ends
struct Counted {
	door: Arc<Door>,
	db: std::sync::Mutex<Option<String>>,
}

impl Drop for Counted {
	fn drop(&mut self) {
		if let Some(db) = self.db.lock().unwrap_or_else(|e| e.into_inner()).take() {
			self.door.tenants.leave(&db);
		}
	}
}

impl Door {
	pub fn new(cfg: Config) -> Result<Arc<Door>, String> {
		let tls = Arc::new(Tls::open(&cfg.key_dir, &cfg.uuid, Some(&cfg.root))?);
		let node = Arc::new(Node::new(yt_core_proto::uuid::Uuid::parse_str(&cfg.uuid).map_err(|e| format!("--uuid: {e}"))?.as_u128(),
			vec![format!("http://{}", cfg.upstream)]).with_tls(tls.clone()));
		let developers = cfg.dev_ca.clone().map(session::CaFile::new);
		if let Some(f) = &developers {
			f.cas()?;
		}
		Ok(Arc::new(Door { keys: token::KeyFile::new(cfg.jwks.clone()), developers, tenants: Tenants::new(cfg.clients_per_tenant), cfg, tls, node,
			cells: RwLock::default(), seen: Seen::default(), up: tokio::sync::Mutex::new(None) }))
	}

	pub fn fingerprint(&self) -> &str {
		self.tls.fingerprint()
	}

	/// the cells' state of now
	fn view(&self) -> Arc<View> {
		self.cells.read().unwrap_or_else(|e| e.into_inner()).view.clone()
	}

	/// One sign-in of the gateway itself: its CA countersigned once approved, the cluster's roots taken
	pub async fn sign_in(&self) -> Result<bool, String> {
		let g = crate::core::signin::sign_in(&self.node, ABOVE).await?;
		Ok(g.granted && self.tls.ready())
	}

	/// The mutual TLS channel to ytserv, made again when the gateway's chain changed
	async fn channel(&self) -> Result<Channel, String> {
		let generation = self.tls.generation();
		let mut up = self.up.lock().await;
		if let Some((g, ch)) = up.as_ref().filter(|(g, _)| *g == generation) {
			let _ = g;
			return Ok(ch.clone());
		}
		let addr = self.cfg.upstream.clone();
		let tls = self.tls.clone();
		let ch = tonic::transport::Endpoint::from_shared(format!("http://{addr}")).map_err(|e| e.to_string())?
			.connect_timeout(CONNECT)
			.connect_with_connector(tower::service_fn(move |_: tonic::transport::Uri| {
				let (tls, addr) = (tls.clone(), addr.clone());
				async move { tls.dial(&addr, CONNECT).await.map(hyper_util::rt::TokioIo::new) }
			})).await.map_err(|e| format!("upstream {}: {e}", self.cfg.upstream))?;
		*up = Some((generation, ch.clone()));
		Ok(ch)
	}

	/// The cells' state read again from etcd (`/yt/gw/`); one that does not read keeps the state before
	pub async fn read_view(&self) -> Result<usize, String> {
		let ch = self.channel().await?;
		let mut g = tonic::client::Grpc::new(ch);
		g.ready().await.map_err(|e| e.to_string())?;
		let path = http::uri::PathAndQuery::from_static("/etcdserverpb.KV/Range");
		let r: tonic::Response<range::RangeResponse> = g.unary(view_request(&self.cfg.uuid)?, path, tonic_prost::ProstCodec::default()).await
			.map_err(|e| format!("etcd {}: {}", filter::PREFIX, e.message()))?;
		let kvs: Vec<(Vec<u8>, Vec<u8>)> = r.into_inner().kvs.into_iter().map(|kv| (kv.key, kv.value)).collect();
		let v = View::of(&kvs);
		let n = v.cells.len();
		self.cells.write().unwrap_or_else(|e| e.into_inner()).read(v);
		Ok(n)
	}

	/// ytserv told of a call of `cell` refused here: an empty fetch in the cell's name with [`REFUSED_HEADER`] -
	/// never answered with rows
	async fn tell_refused(&self, cell: &str, path: &str) -> Result<(), String> {
		let ch = self.channel().await?;
		let mut g = tonic::client::Grpc::new(ch);
		g.ready().await.map_err(|e| e.to_string())?;
		let to = http::uri::PathAndQuery::from_static("/link.Link/fetch");
		let r: Result<tonic::Response<()>, tonic::Status> = g.unary(refused_request(cell, path)?, to, tonic_prost::ProstCodec::default()).await;
		r.map(|_| ()).map_err(|e| e.message().to_string())
	}

	/// The acceptor of now: the gateway's certificate, its countersigned CA and the cluster's roots
	/// beside it (a cell with no roots yet checks the chain by its pin); a client certificate asked,
	/// checked after the handshake (`conn_of`)
	fn acceptor(&self) -> Result<SslAcceptor, String> {
		let s = |e: openssl::error::ErrorStack| e.to_string();
		let (key, cert, signed) = self.tls.identity()?;
		let mut b = SslAcceptor::mozilla_modern_v5(SslMethod::tls_server()).map_err(s)?;
		b.set_min_proto_version(Some(SslVersion::TLS1_3)).map_err(s)?;
		b.set_private_key(&key).map_err(s)?;
		b.set_certificate(&cert).map_err(s)?;
		if let Some(c) = signed {
			b.add_extra_chain_cert(c).map_err(s)?;
		}
		for r in self.tls.roots() {
			b.add_extra_chain_cert(r).map_err(s)?;
		}
		b.set_verify_callback(SslVerifyMode::PEER | SslVerifyMode::FAIL_IF_NO_PEER_CERT, |_, _| true);
		b.set_alpn_select_callback(|_, client| openssl::ssl::select_next_proto(b"\x02h2", client).ok_or(AlpnError::NOACK));
		Ok(b.build())
	}

	/// What a handshake proved: the leaf's uuid - its CA's too, "lite <uuid> CA" - its key's thumbprint,
	/// whether it chains to the cluster's roots, the fingerprints for the revoked ones
	fn conn_of(&self, leaf: &X509, chain: &[X509]) -> Conn {
		let view = self.view();
		conn_of(leaf, chain, &self.trusted(&view), &self.cfg.uuid)
	}

	/// The CAs a cell's chain is checked against: the cluster's roots taken at the gateway's sign-in
	/// and the CAs ytserv publishes (`/yt/gw/ca/`)
	fn trusted(&self, view: &View) -> Vec<X509> {
		let mut roots = self.tls.roots();
		roots.extend(view.cas.iter().filter_map(|p| X509::from_pem(p).ok()));
		roots
	}

	/// One call: checked at the door, then passed up with the cell named
	async fn call(self: Arc<Self>, conn: Arc<Conn>, counted: Arc<Counted>, req: Request<Incoming>) -> Result<Response<tonic::body::Body>, Infallible> {
		let refuse = |r: Refusal| Ok(r.status().into_http());
		let path = req.uri().path().to_string();
		let header = |n: &str| req.headers().get(n).and_then(|v| v.to_str().ok()).map(str::to_string);
		let (authorization, proof) = (header("authorization"), header(crate::dpop::DPOP_HEADER));
		let (parts, body) = req.into_parts();
		// the join's sign-in read for the database it names; any other call passes as it streams
		let (body, join) = if path == filter::SIGNIN {
			let bytes = match body.collect().await {
				Ok(b) => b.to_bytes(),
				Err(e) => return refuse(Refusal::Denied(format!("the sign-in's body: {e}"))),
			};
			let join = grpc_message(&bytes).and_then(|m| <LinkSignIn as prost::Message>::decode(m).ok());
			if join.is_none() {
				return refuse(Refusal::Denied("the sign-in does not read".to_string()));
			}
			(tonic::body::Body::new(http_body_util::Full::new(bytes).map_err(|e: Infallible| match e {})), join)
		} else {
			(tonic::body::Body::new(body), None)
		};
		let view = self.view();
		let asked = Asked { path: &path, authorization: authorization.as_deref(), proof: proof.as_deref(),
			join_db: join.as_ref().map(|s| s.db.as_str()), join_token: join.as_ref().map(|s| s.token.as_str()) };
		let checked = match &self.developers {
			Some(f) => match f.cas() {
				Ok(cas) => filter::check_session(&conn, &view, &asked, &cas, &self.cfg.rules.audience, &self.seen, now()),
				Err(e) => Err(Refusal::Unauthenticated(e)),
			},
			// yt-global-id's keys; a tenant with its own sign-in needs none of them (filter::check_any)
			None => filter::check_any(&conn, &view, &asked, self.keys.keys().ok().as_deref(), &self.cfg.rules, &self.seen, now()),
		};
		let admitted: Admitted = match checked {
			Ok(a) => a,
			Err(r) => {
				// a joined cell asking for a path that is none of the door's: its user's attempt, ytserv's to count
				if filter::told(&conn, &view, &path) {
					let _ = tokio::time::timeout(CONNECT, self.tell_refused(&conn.cell, &path)).await;
				}
				return refuse(r);
			}
		};
		{
			let mut db = counted.db.lock().unwrap_or_else(|e| e.into_inner());
			if db.is_none() {
				if let Err(r) = self.tenants.enter(&admitted.db) {
					return refuse(r);
				}
				*db = Some(admitted.db.clone());
			}
		}
		let mut up = Request::from_parts(parts, body);
		for h in STRIPPED {
			up.headers_mut().remove(h);
		}
		match http::HeaderValue::from_str(&admitted.cell) {
			Ok(v) => { up.headers_mut().insert(CELL_HEADER, v); }
			Err(_) => return refuse(Refusal::Unauthenticated("the cell's uuid".to_string())),
		}
		if let Some(v) = admitted.nick.as_ref().and_then(|n| http::HeaderValue::from_str(&crate::dpop::b64(n.as_bytes())).ok()) {
			up.headers_mut().insert(NICK_HEADER, v);
		}
		let mut ch = match self.channel().await {
			Ok(c) => c,
			Err(e) => return Ok(tonic::Status::unavailable(e).into_http()),
		};
		let ready = match tower::ServiceExt::ready(&mut ch).await {
			Ok(s) => s,
			Err(e) => return Ok(tonic::Status::unavailable(format!("upstream: {e}")).into_http()),
		};
		match ready.call(up).await {
			Ok(r) => {
				let (parts, mut body) = r.into_parts();
				// a cell not known yet: the answer to its sign-in says whether it is let in
				if path == filter::SIGNIN && !view.cells.contains_key(&admitted.cell) {
					let whole = match body.collect().await {
						Ok(b) => b,
						Err(e) => return Ok(tonic::Status::unavailable(format!("upstream: {}", e.message())).into_http()),
					};
					let trailers = whole.trailers().cloned();
					let bytes = whole.to_bytes();
					if granted(&bytes) {
						self.cells.write().unwrap_or_else(|e| e.into_inner()).let_in(&admitted);
					}
					let full = http_body_util::Full::new(bytes).with_trailers(async move { trailers.map(Ok) });
					body = tonic::body::Body::new(full.map_err(|e: Infallible| match e {}));
				}
				let left = Duration::from_secs((admitted.exp - now()).max(0) as u64);
				let (door, conn) = (self.clone(), conn.clone());
				let over = move || {
					filter::ended(&conn, &door.view(), &admitted, &path)
				};
				let until = Until::new(body, left, OPEN_CHECK, Box::new(over));
				Ok(Response::from_parts(parts, tonic::body::Body::new(until)))
			}
			Err(e) => Ok(tonic::Status::unavailable(format!("upstream: {e}")).into_http()),
		}
	}

	/// Serve the cells on `listen` until the process ends
	pub async fn serve(self: Arc<Self>, say: Arc<dyn Fn(String) + Send + Sync>) -> Result<(), String> {
		let listener = tokio::net::TcpListener::bind(&self.cfg.listen).await.map_err(|e| format!("{}: {e}", self.cfg.listen))?;
		loop {
			let (tcp, from) = match listener.accept().await {
				Ok(a) => a,
				Err(e) => {
					say(format!("accept: {e}"));
					continue;
				}
			};
			let (door, say) = (self.clone(), say.clone());
			tokio::spawn(async move {
				if let Err(e) = door.clone().connection(tcp).await {
					say(format!("{from}: {e}"));
				}
			});
		}
	}

	async fn connection(self: Arc<Self>, tcp: tokio::net::TcpStream) -> Result<(), String> {
		let _ = tcp.set_nodelay(true);
		let ssl = openssl::ssl::Ssl::new(self.acceptor()?.context()).map_err(|e| e.to_string())?;
		let mut s = tokio_openssl::SslStream::new(ssl, tcp).map_err(|e| e.to_string())?;
		tokio::time::timeout(CONNECT, Pin::new(&mut s).accept()).await.map_err(|_| "TLS: no handshake in time".to_string())?
			.map_err(|e| format!("TLS: {e}"))?;
		let leaf = s.ssl().peer_certificate().ok_or("TLS: no client certificate")?;
		let chain: Vec<X509> = s.ssl().peer_cert_chain().map(|c| c.iter().map(|x| x.to_owned()).collect()).unwrap_or_default();
		// a server's peer chain may hold the leaf first: the CAs above it only
		let chain: Vec<X509> = chain.into_iter().filter(|c| c.to_der().ok() != leaf.to_der().ok()).collect();
		let conn = Arc::new(self.conn_of(&leaf, &chain));
		let counted = Arc::new(Counted { door: self.clone(), db: std::sync::Mutex::new(None) });
		let door = self.clone();
		let svc = hyper::service::service_fn(move |req| door.clone().call(conn.clone(), counted.clone(), req));
		hyper::server::conn::http2::Builder::new(hyper_util::rt::TokioExecutor::new())
			.serve_connection(hyper_util::rt::TokioIo::new(s), svc).await.map_err(|e| e.to_string())
	}

	/// Run: sign in until the gateway's CA is countersigned and the roots held, then serve - signing in
	/// and reading the cells' state again every round
	pub async fn run(self: Arc<Self>, say: Arc<dyn Fn(String) + Send + Sync>) -> Result<(), String> {
		loop {
			match self.sign_in().await {
				Ok(true) => break,
				Ok(false) => say(format!("waiting to be approved: ytctl --skv-approve {} --fingerprint {}", self.cfg.uuid, self.fingerprint())),
				Err(e) => say(format!("sign-in: {e}")),
			}
			tokio::time::sleep(Duration::from_secs(10)).await;
		}
		match self.read_view().await {
			Ok(n) => say(format!("{n} cells known")),
			Err(e) => say(format!("the cells' state not read yet: {e}")),
		}
		let rounds = self.clone();
		let s = say.clone();
		tokio::spawn(async move {
			loop {
				tokio::time::sleep(ROUND).await;
				if let Err(e) = rounds.sign_in().await {
					s(format!("sign-in: {e}"));
				}
				if let Err(e) = rounds.read_view().await {
					s(format!("the cells' state not read: {e}"));
				}
			}
		});
		say(format!("serving the cells on {}", self.cfg.listen));
		self.serve(say).await
	}
}

/// What a handshake proved, by `trusted`: the leaf's uuid - its CA's too, "lite <uuid> CA" - its key's
/// thumbprint, whether it chains to `trusted`, the fingerprints for the revoked ones. A leaf naming the
/// gateway (`own`) names no cell
pub(crate) fn conn_of(leaf: &X509, chain: &[X509], trusted: &[X509], own: &str) -> Conn {
	let jkt = leaf.public_key().ok().and_then(|k| crate::dpop::jwk_of(&k).ok()).and_then(|j| crate::dpop::thumbprint(&j).ok())
		.unwrap_or_default();
	let cell = cert_uuid(leaf).filter(|c| !c.eq_ignore_ascii_case(own.trim())).unwrap_or_default();
	let own_ca = chain.first().is_some_and(|ca| ca.subject_name().entries_by_nid(openssl::nid::Nid::COMMONNAME).next()
		.and_then(|cn| cn.data().to_string().ok()).is_some_and(|cn| cn.eq_ignore_ascii_case(&format!("lite {cell} CA"))));
	let chained = own_ca && !cell.is_empty() && chains(leaf, chain, trusted);
	let fps = std::iter::once(leaf).chain(chain.iter()).filter_map(|c| cert_fp(c)).collect();
	Conn { cell, jkt, chained, fps }
}

/// whether `leaf` chains to one of `roots` through `chain`
fn chains(leaf: &X509, chain: &[X509], roots: &[X509]) -> bool {
	let Ok(mut store) = X509StoreBuilder::new() else { return false };
	for r in roots {
		if store.add_cert(r.clone()).is_err() {
			return false;
		}
	}
	let store = store.build();
	let Ok(mut untrusted) = openssl::stack::Stack::new() else { return false };
	for c in chain {
		if untrusted.push(c.clone()).is_err() {
			return false;
		}
	}
	let Ok(mut ctx) = openssl::x509::X509StoreContext::new() else { return false };
	let ok = ctx.init(&store, leaf, &untrusted, |c| c.verify_cert()).unwrap_or(false);
	let _ = openssl::error::ErrorStack::get();
	ok
}

#[cfg(test)]
#[path = "mod_test.rs"]
mod tests;
