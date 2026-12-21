// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
//! [migrate] The directories a migration called from SQL may read
use super::*;

fn scratch(name: &str) -> PathBuf {
	let d = std::env::temp_dir().join(format!("yt-migrate-allowed-{}-{}", name, std::process::id()));
	let _ = std::fs::remove_dir_all(&d);
	std::fs::create_dir_all(&d).unwrap();
	d
}

/// unset: any directory; set: one under a root alone, and no file of it leading out (a link)
#[test]
fn a_migration_reads_the_allowed_directories_alone() {
	let root = scratch("root");
	let ok = root.join("app");
	std::fs::create_dir_all(&ok).unwrap();
	std::fs::write(ok.join("S1__t.yaml"), "database: []\n").unwrap();
	let other = scratch("other");
	std::fs::write(other.join("V1__x.sql"), "select 1;\n").unwrap();
	let roots = format!("/nowhere/at/all:{}", root.display());

	assert_eq!(allowed(&other, None), Ok(other.canonicalize().unwrap()), "unset: any, as before");
	assert_eq!(allowed(&other, Some(" ")), Ok(other.canonicalize().unwrap()), "empty: any");
	assert_eq!(allowed(&ok, Some(&roots)), Ok(ok.canonicalize().unwrap()));
	assert!(allowed(&other, Some(&roots)).unwrap_err().contains("not under YT_MIGRATE_DIRS"));
	assert!(allowed(&ok.join("../../"), Some(&roots)).unwrap_err().contains("not under"), "no way up by ..");
	assert!(allowed(Path::new("/no/such/dir"), Some(&roots)).is_err());

	#[cfg(unix)]
	{
		std::os::unix::fs::symlink(other.join("V1__x.sql"), ok.join("V2__out.sql")).unwrap();
		assert!(allowed(&ok, Some(&roots)).unwrap_err().contains("V2__out.sql: leads out of"), "a file linked out");
		std::fs::remove_file(ok.join("V2__out.sql")).unwrap();
		std::os::unix::fs::symlink(&other, root.join("linked")).unwrap();
		assert!(allowed(&root.join("linked"), Some(&roots)).unwrap_err().contains("not under"), "a directory linked out");
	}
	let _ = std::fs::remove_dir_all(&root);
	let _ = std::fs::remove_dir_all(&other);
}
