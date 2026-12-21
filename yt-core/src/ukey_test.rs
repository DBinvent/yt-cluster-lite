// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
use super::*;

fn grant(user: &str, versions: &[(u32, u8)]) -> Vec<UserKey> {
	versions.iter().map(|(v, b)| UserKey { version: *v, key: vec![*b; 32], user: user.to_string(), db: "a_g1".to_string() }).collect()
}

/// The vector ytproxy's and ytserv's tests hold too (yt-cluster secrets.md, user and tenant keys):
/// key 00..1f, nonce a0..ab, the key `u/alice@example.com/1`, column `a_g1.public.t.secret`, row `7`
#[test]
fn the_envelope_is_ytproxys_byte_for_byte() {
	let key: [u8; 32] = std::array::from_fn(|i| i as u8);
	let nonce: [u8; 12] = std::array::from_fn(|i| 0xa0 + i as u8);
	let env = seal_with(&key, "u/alice@example.com/1", "a_g1.public.t.secret", b"7", b"hello", &nonce).unwrap();
	assert_eq!(hex(&env), "5954453115752f616c696365406578616d706c652e636f6d2f31a0a1a2a3a4a5a6a7a8a9aaab\
		8e7d10412aa801e115debcbd0dba841e1f8e5745f7");
	assert_eq!(&open_with(&key, "a_g1.public.t.secret", b"7", &env).unwrap()[..], b"hello");
}

#[test]
fn a_value_opens_for_its_user_at_its_place_only() {
	let keys = UserKeys::from_grant(&grant("alice", &[(1, 1), (2, 2)])).unwrap();
	assert_eq!(keys.current(), Some(2));
	let env = keys.seal("a_g1.public.t.secret", b"7", b"card 4242").unwrap();
	assert_eq!(envelope_key_name(&env).unwrap(), "u/alice/2", "sealed under the newest");
	assert_eq!(&keys.open("a_g1.public.t.secret", b"7", &env).unwrap()[..], b"card 4242");
	assert!(keys.open("a_g1.public.t.secret", b"8", &env).is_err(), "another row");
	assert!(keys.open("a_g1.public.t.other", b"7", &env).is_err(), "another column");
	let mut changed = env.clone();
	let last = changed.len() - 1;
	changed[last] ^= 1;
	assert!(keys.open("a_g1.public.t.secret", b"7", &changed).is_err(), "a changed byte");
	let bob = UserKeys::from_grant(&grant("bob", &[(2, 2)])).unwrap();
	assert!(bob.open("a_g1.public.t.secret", b"7", &env).unwrap_err().contains("not one of this user's keys"));
}

#[test]
fn an_older_version_still_opens_and_an_unknown_one_says_so() {
	let old = UserKeys::from_grant(&grant("alice", &[(1, 1)])).unwrap();
	let env = old.seal("c", b"1", b"v1").unwrap();
	let both = UserKeys::from_grant(&grant("alice", &[(1, 1), (2, 2)])).unwrap();
	assert_eq!(&both.open("c", b"1", &env).unwrap()[..], b"v1");
	let newer = both.seal("c", b"1", b"v2").unwrap();
	assert!(old.open("c", b"1", &newer).unwrap_err().contains("no key of version 2"));
}

#[test]
fn a_grant_of_mixed_users_bad_lengths_or_none_holds_nothing() {
	assert!(UserKeys::from_grant(&[]).is_none());
	let mut mixed = grant("alice", &[(1, 1)]);
	mixed.extend(grant("bob", &[(2, 2)]));
	assert!(UserKeys::from_grant(&mixed).is_none());
	let mut short = grant("alice", &[(1, 1)]);
	short[0].key.truncate(31);
	assert!(UserKeys::from_grant(&short).is_none());
	assert!(UserKeys::from_grant(&grant("alice", &[(0, 1)])).is_none(), "no version 0");
	assert!(format!("{:?}", UserKeys::from_grant(&grant("alice", &[(1, 9)])).unwrap()).contains("<redacted>"));
}

fn hex(b: &[u8]) -> String {
	b.iter().map(|x| format!("{x:02x}")).collect()
}
