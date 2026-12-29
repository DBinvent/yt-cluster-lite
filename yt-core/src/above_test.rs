// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
//! [test] The cluster above, its door as ytserv's: one port, a connection's first byte says TLS or not. Its CA
//! countersigns a leaf's, and a TLS caller shows a certificate that chains to it. Used by the unit tests and by
//! tests/sqlite_ext.rs.
use std::pin::Pin;

use openssl::asn1::Asn1Time;
use openssl::bn::BigNum;
use openssl::ec::{EcGroup, EcKey};
use openssl::hash::MessageDigest;
use openssl::nid::Nid;
use openssl::pkey::{PKey, Private};
use openssl::ssl::{AlpnError, Ssl, SslAcceptor, SslContext, SslMethod, SslVerifyMode, SslVersion};
use openssl::x509::extension::BasicConstraints;
use openssl::x509::store::X509StoreBuilder;
use openssl::x509::{X509, X509Builder, X509NameBuilder, X509NameRef};
use tokio::io::DuplexStream;
use tokio::sync::mpsc::{UnboundedReceiver, UnboundedSender, unbounded_channel};

pub struct Ca {
	key: PKey<Private>,
	pub root: X509,
}

fn key() -> PKey<Private> {
	let g = EcGroup::from_curve_name(Nid::X9_62_PRIME256V1).unwrap();
	PKey::from_ec_key(EcKey::generate(&g).unwrap()).unwrap()
}

fn name(cn: &str) -> openssl::x509::X509Name {
	let mut n = X509NameBuilder::new().unwrap();
	n.append_entry_by_text("CN", cn).unwrap();
	n.build()
}

fn signed(subject: &X509NameRef, of: &PKey<openssl::pkey::Public>, issuer: &X509NameRef, by: &PKey<Private>, ca: bool) -> X509 {
	let mut b = X509Builder::new().unwrap();
	b.set_version(2).unwrap();
	let mut sn = BigNum::new().unwrap();
	sn.rand(120, openssl::bn::MsbOption::MAYBE_ZERO, false).unwrap();
	b.set_serial_number(&sn.to_asn1_integer().unwrap()).unwrap();
	b.set_subject_name(subject).unwrap();
	b.set_issuer_name(issuer).unwrap();
	b.set_not_before(&Asn1Time::from_unix(1_700_000_000).unwrap()).unwrap();
	b.set_not_after(&Asn1Time::days_from_now(30).unwrap()).unwrap();
	b.set_pubkey(of).unwrap();
	if ca {
		b.append_extension(BasicConstraints::new().critical().ca().build().unwrap()).unwrap();
	}
	b.sign(by, MessageDigest::sha256()).unwrap();
	b.build()
}

fn public(k: &PKey<Private>) -> PKey<openssl::pkey::Public> {
	PKey::public_key_from_der(&k.public_key_to_der().unwrap()).unwrap()
}

impl Ca {
	pub fn new() -> Ca {
		let (key, n) = (key(), name("the cluster above"));
		let root = signed(&n, &public(&key), &n, &key, true);
		Ca { key, root }
	}

	/// What `ytctl --skv-status` prints there: the leaf's `upper_root`
	pub fn pin(&self) -> String {
		use base64::Engine;
		let h = openssl::sha::sha256(&self.root.public_key().unwrap().public_key_to_der().unwrap());
		format!("SHA256:{}", base64::engine::general_purpose::STANDARD_NO_PAD.encode(h))
	}

	/// The leaf's CA, countersigned; as an answer to a sign-in hands it
	pub fn countersign(&self, leaf_ca: &[u8]) -> Vec<u8> {
		let c = X509::from_der(leaf_ca).unwrap();
		signed(c.subject_name(), &c.public_key().unwrap(), self.root.subject_name(), &self.key, true).to_der().unwrap()
	}

	fn door(&self) -> SslContext {
		let k = key();
		let cert = signed(&name("aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"), &public(&k), self.root.subject_name(), &self.key, false);
		let mut b = SslAcceptor::mozilla_modern_v5(SslMethod::tls_server()).unwrap();
		b.set_min_proto_version(Some(SslVersion::TLS1_3)).unwrap();
		b.set_private_key(&k).unwrap();
		b.set_certificate(&cert).unwrap();
		let mut store = X509StoreBuilder::new().unwrap();
		store.add_cert(self.root.clone()).unwrap();
		b.set_cert_store(store.build());
		b.set_verify(SslVerifyMode::PEER | SslVerifyMode::FAIL_IF_NO_PEER_CERT);
		b.set_alpn_select_callback(|_, offered| openssl::ssl::select_next_proto(b"\x02h2", offered).ok_or(AlpnError::NOACK));
		b.build().into_context()
	}

	/// The connections of `l`, apart: those over TLS, then the plaintext ones
	pub fn serve(&self, l: tokio::net::TcpListener) -> (Incoming, Incoming) {
		let ((tls, over_tls), (plain, in_plain)) = (unbounded_channel(), unbounded_channel());
		let door = self.door();
		tokio::spawn(async move {
			while let Ok((mut tcp, _)) = l.accept().await {
				let (tls, plain, ssl): (Io, Io, Ssl) = (tls.clone(), plain.clone(), Ssl::new(&door).unwrap());
				tokio::spawn(async move {
					let mut first = [0u8; 1];
					if tcp.peek(&mut first).await.is_err() {
						return;
					}
					let (mut near, far) = tokio::io::duplex(1 << 16);
					if first[0] != 0x16 {
						let _ = plain.send(Ok(far));
						let _ = tokio::io::copy_bidirectional(&mut tcp, &mut near).await;
						return;
					}
					let mut s = tokio_openssl::SslStream::new(ssl, tcp).unwrap();
					if Pin::new(&mut s).accept().await.is_ok() {
						let _ = tls.send(Ok(far));
						let _ = tokio::io::copy_bidirectional(&mut s, &mut near).await;
					}
				});
			}
		});
		(Incoming(over_tls), Incoming(in_plain))
	}
}

type Io = UnboundedSender<std::io::Result<DuplexStream>>;
pub struct Incoming(UnboundedReceiver<std::io::Result<DuplexStream>>);

impl tokio_stream::Stream for Incoming {
	type Item = std::io::Result<DuplexStream>;
	fn poll_next(mut self: Pin<&mut Self>, cx: &mut std::task::Context<'_>) -> std::task::Poll<Option<Self::Item>> {
		self.0.poll_recv(cx)
	}
}
