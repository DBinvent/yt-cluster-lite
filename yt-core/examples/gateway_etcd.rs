// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
//! An app's etcd client through a YT global gateway (ytserv-gw), in Rust, beside its lite node:
//! the node's own TLS (its key directory) and a DPoP proof on every call (`Tls::dpop_headers`).
//!
//!   GATEWAY=<host:port> KEY_DIR=<the node's key directory> NODE_UUID=<its uuid> ROOT=<SHA256:...> \
//!   TENANT=<t> CELL_USER=<the user's id> ACCESS_TOKEN=<the user's session> \
//!   cargo run -p yt-core --features gateway --example gateway_etcd
//!
//! An app that runs the node itself (feature turso) takes `node.tls` instead of opening the directory.
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use yt_core::tls::Tls;

#[derive(Clone, PartialEq, prost::Message)]
struct PutRequest {
	#[prost(bytes = "vec", tag = "1")]
	key: Vec<u8>,
	#[prost(bytes = "vec", tag = "2")]
	value: Vec<u8>,
}

#[derive(Clone, PartialEq, prost::Message)]
struct RangeRequest {
	#[prost(bytes = "vec", tag = "1")]
	key: Vec<u8>,
	#[prost(bytes = "vec", tag = "2")]
	range_end: Vec<u8>,
}

#[derive(Clone, PartialEq, prost::Message)]
struct KeyValue {
	#[prost(bytes = "vec", tag = "1")]
	key: Vec<u8>,
	#[prost(bytes = "vec", tag = "5")]
	value: Vec<u8>,
}

#[derive(Clone, PartialEq, prost::Message)]
struct RangeResponse {
	#[prost(message, repeated, tag = "2")]
	kvs: Vec<KeyValue>,
}

/// An empty answer (PutResponse: its header only, not read)
#[derive(Clone, PartialEq, prost::Message)]
struct Empty {}

/// one request: its two headers, the proof for its own path
fn dressed<M>(tls: &Tls, token: &str, path: &str, m: M) -> Result<tonic::Request<M>, String> {
	let now = SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs() as i64).unwrap_or(0);
	let mut r = tonic::Request::new(m);
	for (k, v) in tls.dpop_headers(path, token, now)? {
		r.metadata_mut().insert(k, v.parse().map_err(|_| format!("{k}: not a header value"))?);
	}
	Ok(r)
}

fn env(k: &str) -> String {
	std::env::var(k).unwrap_or_else(|_| panic!("{k} is not set"))
}

#[tokio::main(flavor = "multi_thread")]
async fn main() -> Result<(), String> {
	let (addr, token) = (env("GATEWAY"), env("ACCESS_TOKEN"));
	let tls = std::sync::Arc::new(Tls::open(std::path::Path::new(&env("KEY_DIR")), &env("NODE_UUID"), Some(&env("ROOT")))?);
	let dial = tls.clone();
	let a = addr.clone();
	let ch = tonic::transport::Endpoint::from_shared(format!("http://{addr}")).map_err(|e| e.to_string())?
		.connect_with_connector(tower::service_fn(move |_: tonic::transport::Uri| {
			let (t, a) = (dial.clone(), a.clone());
			async move { t.dial(&a, Duration::from_secs(5)).await.map(hyper_util::rt::TokioIo::new) }
		})).await.map_err(|e| format!("{addr}: {e}"))?;
	let mut g = tonic::client::Grpc::new(ch);
	let (t, user) = (env("TENANT"), env("CELL_USER"));
	let out = format!("/a/{t}/o/{user}/hello");
	g.ready().await.map_err(|e| e.to_string())?;
	let put = "/etcdserverpb.KV/Put";
	let _: tonic::Response<Empty> = g.unary(dressed(&tls, &token, put, PutRequest { key: out.clone().into_bytes(), value: b"from the app".to_vec() })?,
		http::uri::PathAndQuery::from_static("/etcdserverpb.KV/Put"), tonic_prost::ProstCodec::default()).await
		.map_err(|e| format!("{put}: {}", e.message()))?;
	println!("put {out}");
	let d = format!("/a/{t}/d/{user}/").into_bytes();
	let mut end = d.clone();
	*end.last_mut().unwrap() += 1;
	g.ready().await.map_err(|e| e.to_string())?;
	let range = "/etcdserverpb.KV/Range";
	let r: tonic::Response<RangeResponse> = g.unary(dressed(&tls, &token, range, RangeRequest { key: d, range_end: end })?,
		http::uri::PathAndQuery::from_static("/etcdserverpb.KV/Range"), tonic_prost::ProstCodec::default()).await
		.map_err(|e| format!("{range}: {}", e.message()))?;
	for kv in r.into_inner().kvs {
		println!("{} = {}", String::from_utf8_lossy(&kv.key), String::from_utf8_lossy(&kv.value));
	}
	Ok(())
}
