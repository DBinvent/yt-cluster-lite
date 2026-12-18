# Trivy: YT Cluster

[![trivy](https://github.com/DBinvent/yt-cluster-lite/actions/workflows/trivy-image.yml/badge.svg)](https://github.com/DBinvent/yt-cluster-lite/actions/workflows/trivy-image.yml) - the daily Trivy workflow on the image as Docker Hub
serves it: it fails on a HIGH or CRITICAL finding with a fix.

The nightly's scan (yt-cluster-lite tests/nightly/nightly.sh, `security_report`), run 20261218-065148, 2026-12-18 07:02 UTC:
Trivy 0.69.3 on YT Cluster's crates - the lock file of the source the run tested - and on the
image `dbinvent/yt:latest` as Docker Hub serves it: every known vulnerability counted by severity, the CRITICAL
and HIGH ones listed.

Software bills of materials, CycloneDX: [sbom-yt-cluster.cdx.json](sbom-yt-cluster.cdx.json) (the crates),
[sbom-yt-cluster-image.cdx.json](sbom-yt-cluster-image.cdx.json) (the image).

## The crates

```text

Report Summary

┌────────────┬───────┬─────────────────┐
│   Target   │ Type  │ Vulnerabilities │
├────────────┼───────┼─────────────────┤
│ Cargo.lock │ cargo │        2        │
└────────────┴───────┴─────────────────┘
Legend:
- '-': Not scanned
- '0': Clean (no security findings detected)

Report Summary

┌────────────┬───────┬─────────────────┐
│   Target   │ Type  │ Vulnerabilities │
├────────────┼───────┼─────────────────┤
│ Cargo.lock │ cargo │        0        │
└────────────┴───────┴─────────────────┘
Legend:
- '-': Not scanned
- '0': Clean (no security findings detected)
```

## The image `dbinvent/yt:latest`

```text

Report Summary

┌──────────────────────────────────┬──────────┬─────────────────┐
│              Target              │   Type   │ Vulnerabilities │
├──────────────────────────────────┼──────────┼─────────────────┤
│ dbinvent/yt:latest (debian 13.8) │  debian  │       980       │
├──────────────────────────────────┼──────────┼─────────────────┤
│ usr/local/bin/gosu               │ gobinary │       66        │
└──────────────────────────────────┴──────────┴─────────────────┘
Legend:
- '-': Not scanned
- '0': Clean (no security findings detected)

Report Summary

┌──────────────────────────────────┬──────────┬─────────────────┐
│              Target              │   Type   │ Vulnerabilities │
├──────────────────────────────────┼──────────┼─────────────────┤
│ dbinvent/yt:latest (debian 13.8) │  debian  │       67        │
├──────────────────────────────────┼──────────┼─────────────────┤
│ usr/local/bin/gosu               │ gobinary │       31        │
└──────────────────────────────────┴──────────┴─────────────────┘
Legend:
- '-': Not scanned
- '0': Clean (no security findings detected)


dbinvent/yt:latest (debian 13.8)
================================
Total: 67 (HIGH: 66, CRITICAL: 1)

┌───────────────────┬─────────────────┬──────────┬──────────────┬──────────────────────────────────────┬───────────────┬──────────────────────────────────────────────────────────────┐
│      Library      │  Vulnerability  │ Severity │    Status    │          Installed Version           │ Fixed Version │                            Title                             │
├───────────────────┼─────────────────┼──────────┼──────────────┼──────────────────────────────────────┼───────────────┼──────────────────────────────────────────────────────────────┤
│ bsdutils          │ CVE-2026-76642  │ HIGH     │ affected     │ 1:2.41.5-0+deb13u1                   │               │ util-linux: util-linux: failed external mount helper still   │
│                   │                 │          │              │                                      │               │ runs privileged X-mount post-hooks                           │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-76642                   │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-78408  │          │              │                                      │               │ util-linux: util-linux: nsenter --join-cgroup leaks root     │
│                   │                 │          │              │                                      │               │ cgroup migration authority                                   │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-78408                   │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-78409  │          │              │                                      │               │ util-linux: util-linux: X-mount.subdir detached-tree         │
│                   │                 │          │              │                                      │               │ resolution can escape via intermediate symlinks              │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-78409                   │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-78410  │          │              │                                      │               │ util-linux: util-linux: restricted bind mounts do not pin    │
│                   │                 │          │              │                                      │               │ the source, allowing X-mount.owner/group/mode...             │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-78410                   │
├───────────────────┼─────────────────┤          │              ├──────────────────────────────────────┼───────────────┼──────────────────────────────────────────────────────────────┤
│ dpkg              │ CVE-2026-91094  │          │              │ 1.22.22                              │               │ dpkg: dpkg: Arbitrary file modification or deletion via      │
│                   │                 │          │              │                                      │               │ symlink traversal in quilt...                                │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-91094                   │
├───────────────────┼─────────────────┤          │              ├──────────────────────────────────────┼───────────────┼──────────────────────────────────────────────────────────────┤
│ libacl1           │ CVE-2026-54369  │          │              │ 2.3.2-2+b1                           │               │ acl: Symlink traversal privilege escalation via libacl       │
│                   │                 │          │              │                                      │               │ functions                                                    │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-54369                   │
├───────────────────┼─────────────────┤          │              ├──────────────────────────────────────┼───────────────┼──────────────────────────────────────────────────────────────┤
│ libblkid1         │ CVE-2026-76642  │          │              │ 2.41.5-0+deb13u1                     │               │ util-linux: util-linux: failed external mount helper still   │
│                   │                 │          │              │                                      │               │ runs privileged X-mount post-hooks                           │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-76642                   │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-78408  │          │              │                                      │               │ util-linux: util-linux: nsenter --join-cgroup leaks root     │
│                   │                 │          │              │                                      │               │ cgroup migration authority                                   │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-78408                   │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-78409  │          │              │                                      │               │ util-linux: util-linux: X-mount.subdir detached-tree         │
│                   │                 │          │              │                                      │               │ resolution can escape via intermediate symlinks              │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-78409                   │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-78410  │          │              │                                      │               │ util-linux: util-linux: restricted bind mounts do not pin    │
│                   │                 │          │              │                                      │               │ the source, allowing X-mount.owner/group/mode...             │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-78410                   │
├───────────────────┼─────────────────┤          │              ├──────────────────────────────────────┼───────────────┼──────────────────────────────────────────────────────────────┤
│ libcurl4t64       │ CVE-2026-12064  │          │              │ 8.14.1-2+deb13u7                     │               │ curl: curl: SSH host verification bypass when using          │
│                   │                 │          │              │                                      │               │ schemeless URLs with SFTP/SCP...                             │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-12064                   │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-8458   │          │              │                                      │               │ curl: libcurl: Unauthorized connection reuse due to a        │
│                   │                 │          │              │                                      │               │ logical error                                                │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-8458                    │
├───────────────────┼─────────────────┤          │              ├──────────────────────────────────────┼───────────────┼──────────────────────────────────────────────────────────────┤
│ libgssapi-krb5-2  │ CVE-2026-137717 │          │              │ 1.21.3-5+deb13u2                     │               │ krb5: krb5: Denial of Service via KDC stack exhaustion       │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-137717                  │
├───────────────────┤                 │          │              │                                      ├───────────────┤                                                              │
│ libk5crypto3      │                 │          │              │                                      │               │                                                              │
│                   │                 │          │              │                                      │               │                                                              │
├───────────────────┤                 │          │              │                                      ├───────────────┤                                                              │
│ libkrb5-3         │                 │          │              │                                      │               │                                                              │
│                   │                 │          │              │                                      │               │                                                              │
├───────────────────┤                 │          │              │                                      ├───────────────┤                                                              │
│ libkrb5support0   │                 │          │              │                                      │               │                                                              │
│                   │                 │          │              │                                      │               │                                                              │
├───────────────────┼─────────────────┤          │              ├──────────────────────────────────────┼───────────────┼──────────────────────────────────────────────────────────────┤
│ liblastlog2-2     │ CVE-2026-76642  │          │              │ 2.41.5-0+deb13u1                     │               │ util-linux: util-linux: failed external mount helper still   │
│                   │                 │          │              │                                      │               │ runs privileged X-mount post-hooks                           │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-76642                   │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-78408  │          │              │                                      │               │ util-linux: util-linux: nsenter --join-cgroup leaks root     │
│                   │                 │          │              │                                      │               │ cgroup migration authority                                   │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-78408                   │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-78409  │          │              │                                      │               │ util-linux: util-linux: X-mount.subdir detached-tree         │
│                   │                 │          │              │                                      │               │ resolution can escape via intermediate symlinks              │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-78409                   │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-78410  │          │              │                                      │               │ util-linux: util-linux: restricted bind mounts do not pin    │
│                   │                 │          │              │                                      │               │ the source, allowing X-mount.owner/group/mode...             │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-78410                   │
├───────────────────┼─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│ libmount1         │ CVE-2026-76642  │          │              │                                      │               │ util-linux: util-linux: failed external mount helper still   │
│                   │                 │          │              │                                      │               │ runs privileged X-mount post-hooks                           │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-76642                   │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-78408  │          │              │                                      │               │ util-linux: util-linux: nsenter --join-cgroup leaks root     │
│                   │                 │          │              │                                      │               │ cgroup migration authority                                   │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-78408                   │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-78409  │          │              │                                      │               │ util-linux: util-linux: X-mount.subdir detached-tree         │
│                   │                 │          │              │                                      │               │ resolution can escape via intermediate symlinks              │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-78409                   │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-78410  │          │              │                                      │               │ util-linux: util-linux: restricted bind mounts do not pin    │
│                   │                 │          │              │                                      │               │ the source, allowing X-mount.owner/group/mode...             │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-78410                   │
├───────────────────┼─────────────────┤          │              ├──────────────────────────────────────┼───────────────┼──────────────────────────────────────────────────────────────┤
│ libncursesw6      │ CVE-2025-69720  │          │              │ 6.5+20250216-2                       │               │ ncurses: ncurses: Buffer overflow vulnerability may lead to  │
│                   │                 │          │              │                                      │               │ arbitrary code execution.                                    │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2025-69720                   │
├───────────────────┼─────────────────┤          ├──────────────┼──────────────────────────────────────┼───────────────┼──────────────────────────────────────────────────────────────┤
│ libperl5.40       │ CVE-2026-9538   │          │ fix_deferred │ 5.40.1-6+deb13u1                     │               │ perl-Archive-Tar: perl-Archive-Tar: Denial of Service via    │
│                   │                 │          │              │                                      │               │ crafted tar header with large entry...                       │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-9538                    │
├───────────────────┼─────────────────┤          ├──────────────┼──────────────────────────────────────┼───────────────┼──────────────────────────────────────────────────────────────┤
│ libsmartcols1     │ CVE-2026-76642  │          │ affected     │ 2.41.5-0+deb13u1                     │               │ util-linux: util-linux: failed external mount helper still   │
│                   │                 │          │              │                                      │               │ runs privileged X-mount post-hooks                           │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-76642                   │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-78408  │          │              │                                      │               │ util-linux: util-linux: nsenter --join-cgroup leaks root     │
│                   │                 │          │              │                                      │               │ cgroup migration authority                                   │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-78408                   │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-78409  │          │              │                                      │               │ util-linux: util-linux: X-mount.subdir detached-tree         │
│                   │                 │          │              │                                      │               │ resolution can escape via intermediate symlinks              │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-78409                   │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-78410  │          │              │                                      │               │ util-linux: util-linux: restricted bind mounts do not pin    │
│                   │                 │          │              │                                      │               │ the source, allowing X-mount.owner/group/mode...             │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-78410                   │
├───────────────────┼─────────────────┤          │              ├──────────────────────────────────────┼───────────────┼──────────────────────────────────────────────────────────────┤
│ libsqlite3-0      │ CVE-2026-119373 │          │              │ 3.46.1-7+deb13u2                     │               │ sqlite: sqlite: Denial of service via heap-based buffer      │
│                   │                 │          │              │                                      │               │ overflow in FTS5                                             │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-119373                  │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-119374 │          │              │                                      │               │ sqlite: sqlite: Arbitrary code execution via corrupted FTS5  │
│                   │                 │          │              │                                      │               │ index                                                        │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-119374                  │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-119379 │          │              │                                      │               │ sqlite: sqlite: Arbitrary code execution via crafted session │
│                   │                 │          │              │                                      │               │ changesets                                                   │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-119379                  │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-119586 │          │              │                                      │               │ sqlite: sqlite: Arbitrary command execution via .recover     │
│                   │                 │          │              │                                      │               │ command                                                      │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-119586                  │
├───────────────────┼─────────────────┤          │              ├──────────────────────────────────────┼───────────────┼──────────────────────────────────────────────────────────────┤
│ libsystemd-shared │ CVE-2026-16742  │          │              │ 257.13-1~deb13u1                     │               │ systemd: systemd-homed: Local privilege escalation via       │
│                   │                 │          │              │                                      │               │ missing home-record signature verification                   │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-16742                   │
├───────────────────┤                 │          │              │                                      ├───────────────┤                                                              │
│ libsystemd0       │                 │          │              │                                      │               │                                                              │
│                   │                 │          │              │                                      │               │                                                              │
│                   │                 │          │              │                                      │               │                                                              │
├───────────────────┼─────────────────┤          │              ├──────────────────────────────────────┼───────────────┼──────────────────────────────────────────────────────────────┤
│ libtinfo6         │ CVE-2025-69720  │          │              │ 6.5+20250216-2                       │               │ ncurses: ncurses: Buffer overflow vulnerability may lead to  │
│                   │                 │          │              │                                      │               │ arbitrary code execution.                                    │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2025-69720                   │
├───────────────────┼─────────────────┤          │              ├──────────────────────────────────────┼───────────────┼──────────────────────────────────────────────────────────────┤
│ libudev1          │ CVE-2026-16742  │          │              │ 257.13-1~deb13u1                     │               │ systemd: systemd-homed: Local privilege escalation via       │
│                   │                 │          │              │                                      │               │ missing home-record signature verification                   │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-16742                   │
├───────────────────┼─────────────────┤          │              ├──────────────────────────────────────┼───────────────┼──────────────────────────────────────────────────────────────┤
│ libuuid1          │ CVE-2026-76642  │          │              │ 2.41.5-0+deb13u1                     │               │ util-linux: util-linux: failed external mount helper still   │
│                   │                 │          │              │                                      │               │ runs privileged X-mount post-hooks                           │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-76642                   │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-78408  │          │              │                                      │               │ util-linux: util-linux: nsenter --join-cgroup leaks root     │
│                   │                 │          │              │                                      │               │ cgroup migration authority                                   │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-78408                   │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-78409  │          │              │                                      │               │ util-linux: util-linux: X-mount.subdir detached-tree         │
│                   │                 │          │              │                                      │               │ resolution can escape via intermediate symlinks              │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-78409                   │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-78410  │          │              │                                      │               │ util-linux: util-linux: restricted bind mounts do not pin    │
│                   │                 │          │              │                                      │               │ the source, allowing X-mount.owner/group/mode...             │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-78410                   │
├───────────────────┼─────────────────┼──────────┤              ├──────────────────────────────────────┼───────────────┼──────────────────────────────────────────────────────────────┤
│ libxml2           │ CVE-2026-6653   │ CRITICAL │              │ 2.12.7+dfsg+really2.9.14-2.1+deb13u3 │               │ libxml2: mingw-libxml2: libxml2: Denial of Service via       │
│                   │                 │          │              │                                      │               │ crafted XML input due to...                                  │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-6653                    │
│                   ├─────────────────┼──────────┤              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-74860  │ HIGH     │              │                                      │               │ libxml2: double-free/UAF in libxml2 Python bindings          │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-74860                   │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-86138  │          │              │                                      │               │ libxml2: libxml2: Arbitrary code execution via heap-based    │
│                   │                 │          │              │                                      │               │ buffer overflow                                              │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-86138                   │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-86140  │          │              │                                      │               │ libxml2: libxml2: Arbitrary code execution via stack-based   │
│                   │                 │          │              │                                      │               │ buffer overflow in xmlSnprintfElements                       │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-86140                   │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-86142  │          │              │                                      │               │ libxml2: libxml2: Heap-based buffer overflow in xmlXPtrEval  │
│                   │                 │          │              │                                      │               │ due to xpointer length saturation...                         │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-86142                   │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-86143  │          │              │                                      │               │ libxml2: libxml2: Data integrity issues due to integer       │
│                   │                 │          │              │                                      │               │ overflow in write callbacks...                               │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-86143                   │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-86144  │          │              │                                      │               │ libxml2: libxml2: Information disclosure, SSRF, or denial of │
│                   │                 │          │              │                                      │               │ service due to improper...                                   │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-86144                   │
├───────────────────┼─────────────────┤          │              ├──────────────────────────────────────┼───────────────┼──────────────────────────────────────────────────────────────┤
│ login             │ CVE-2026-76642  │          │              │ 1:4.16.0-2+really2.41.5-0+deb13u1    │               │ util-linux: util-linux: failed external mount helper still   │
│                   │                 │          │              │                                      │               │ runs privileged X-mount post-hooks                           │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-76642                   │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-78408  │          │              │                                      │               │ util-linux: util-linux: nsenter --join-cgroup leaks root     │
│                   │                 │          │              │                                      │               │ cgroup migration authority                                   │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-78408                   │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-78409  │          │              │                                      │               │ util-linux: util-linux: X-mount.subdir detached-tree         │
│                   │                 │          │              │                                      │               │ resolution can escape via intermediate symlinks              │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-78409                   │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-78410  │          │              │                                      │               │ util-linux: util-linux: restricted bind mounts do not pin    │
│                   │                 │          │              │                                      │               │ the source, allowing X-mount.owner/group/mode...             │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-78410                   │
├───────────────────┼─────────────────┤          │              ├──────────────────────────────────────┼───────────────┼──────────────────────────────────────────────────────────────┤
│ mount             │ CVE-2026-76642  │          │              │ 2.41.5-0+deb13u1                     │               │ util-linux: util-linux: failed external mount helper still   │
│                   │                 │          │              │                                      │               │ runs privileged X-mount post-hooks                           │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-76642                   │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-78408  │          │              │                                      │               │ util-linux: util-linux: nsenter --join-cgroup leaks root     │
│                   │                 │          │              │                                      │               │ cgroup migration authority                                   │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-78408                   │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-78409  │          │              │                                      │               │ util-linux: util-linux: X-mount.subdir detached-tree         │
│                   │                 │          │              │                                      │               │ resolution can escape via intermediate symlinks              │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-78409                   │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-78410  │          │              │                                      │               │ util-linux: util-linux: restricted bind mounts do not pin    │
│                   │                 │          │              │                                      │               │ the source, allowing X-mount.owner/group/mode...             │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-78410                   │
├───────────────────┼─────────────────┤          │              ├──────────────────────────────────────┼───────────────┼──────────────────────────────────────────────────────────────┤
│ ncurses-base      │ CVE-2025-69720  │          │              │ 6.5+20250216-2                       │               │ ncurses: ncurses: Buffer overflow vulnerability may lead to  │
│                   │                 │          │              │                                      │               │ arbitrary code execution.                                    │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2025-69720                   │
├───────────────────┤                 │          │              │                                      ├───────────────┤                                                              │
│ ncurses-bin       │                 │          │              │                                      │               │                                                              │
│                   │                 │          │              │                                      │               │                                                              │
│                   │                 │          │              │                                      │               │                                                              │
├───────────────────┼─────────────────┤          ├──────────────┼──────────────────────────────────────┼───────────────┼──────────────────────────────────────────────────────────────┤
│ perl              │ CVE-2026-9538   │          │ fix_deferred │ 5.40.1-6+deb13u1                     │               │ perl-Archive-Tar: perl-Archive-Tar: Denial of Service via    │
│                   │                 │          │              │                                      │               │ crafted tar header with large entry...                       │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-9538                    │
├───────────────────┤                 │          │              │                                      ├───────────────┤                                                              │
│ perl-base         │                 │          │              │                                      │               │                                                              │
│                   │                 │          │              │                                      │               │                                                              │
│                   │                 │          │              │                                      │               │                                                              │
├───────────────────┤                 │          │              │                                      ├───────────────┤                                                              │
│ perl-modules-5.40 │                 │          │              │                                      │               │                                                              │
│                   │                 │          │              │                                      │               │                                                              │
│                   │                 │          │              │                                      │               │                                                              │
├───────────────────┼─────────────────┤          ├──────────────┼──────────────────────────────────────┼───────────────┼──────────────────────────────────────────────────────────────┤
│ systemd           │ CVE-2026-16742  │          │ affected     │ 257.13-1~deb13u1                     │               │ systemd: systemd-homed: Local privilege escalation via       │
│                   │                 │          │              │                                      │               │ missing home-record signature verification                   │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-16742                   │
├───────────────────┼─────────────────┤          │              ├──────────────────────────────────────┼───────────────┼──────────────────────────────────────────────────────────────┤
│ util-linux        │ CVE-2026-76642  │          │              │ 2.41.5-0+deb13u1                     │               │ util-linux: util-linux: failed external mount helper still   │
│                   │                 │          │              │                                      │               │ runs privileged X-mount post-hooks                           │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-76642                   │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-78408  │          │              │                                      │               │ util-linux: util-linux: nsenter --join-cgroup leaks root     │
│                   │                 │          │              │                                      │               │ cgroup migration authority                                   │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-78408                   │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-78409  │          │              │                                      │               │ util-linux: util-linux: X-mount.subdir detached-tree         │
│                   │                 │          │              │                                      │               │ resolution can escape via intermediate symlinks              │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-78409                   │
│                   ├─────────────────┤          │              │                                      ├───────────────┼──────────────────────────────────────────────────────────────┤
│                   │ CVE-2026-78410  │          │              │                                      │               │ util-linux: util-linux: restricted bind mounts do not pin    │
│                   │                 │          │              │                                      │               │ the source, allowing X-mount.owner/group/mode...             │
│                   │                 │          │              │                                      │               │ https://avd.aquasec.com/nvd/cve-2026-78410                   │
└───────────────────┴─────────────────┴──────────┴──────────────┴──────────────────────────────────────┴───────────────┴──────────────────────────────────────────────────────────────┘

usr/local/bin/gosu (gobinary)
=============================
Total: 31 (HIGH: 30, CRITICAL: 1)

┌─────────┬─────────────────┬──────────┬────────┬───────────────────┬──────────────────────────────┬──────────────────────────────────────────────────────────────┐
│ Library │  Vulnerability  │ Severity │ Status │ Installed Version │        Fixed Version         │                            Title                             │
├─────────┼─────────────────┼──────────┼────────┼───────────────────┼──────────────────────────────┼──────────────────────────────────────────────────────────────┤
│ stdlib  │ CVE-2025-68121  │ CRITICAL │ fixed  │ v1.24.6           │ 1.24.13, 1.25.7, 1.26.0-rc.3 │ crypto/tls: crypto/tls: Incorrect certificate validation     │
│         │                 │          │        │                   │                              │ during TLS session resumption                                │
│         │                 │          │        │                   │                              │ https://avd.aquasec.com/nvd/cve-2025-68121                   │
│         ├─────────────────┼──────────┤        │                   ├──────────────────────────────┼──────────────────────────────────────────────────────────────┤
│         │ CVE-2025-61726  │ HIGH     │        │                   │ 1.24.12, 1.25.6              │ golang: net/url: Memory exhaustion in query parameter        │
│         │                 │          │        │                   │                              │ parsing in net/url                                           │
│         │                 │          │        │                   │                              │ https://avd.aquasec.com/nvd/cve-2025-61726                   │
│         ├─────────────────┤          │        │                   ├──────────────────────────────┼──────────────────────────────────────────────────────────────┤
│         │ CVE-2025-61729  │          │        │                   │ 1.24.11, 1.25.5              │ crypto/x509: golang: Denial of Service due to excessive      │
│         │                 │          │        │                   │                              │ resource consumption via crafted...                          │
│         │                 │          │        │                   │                              │ https://avd.aquasec.com/nvd/cve-2025-61729                   │
│         ├─────────────────┤          │        │                   ├──────────────────────────────┼──────────────────────────────────────────────────────────────┤
│         │ CVE-2026-111943 │          │        │                   │ 1.26.10, 1.27.3              │ crypto/x509: golang: crypto/x509: Man-in-the-middle attacks  │
│         │                 │          │        │                   │                              │ via untrusted intermediate certificates                      │
│         │                 │          │        │                   │                              │ https://avd.aquasec.com/nvd/cve-2026-111943                  │
│         ├─────────────────┤          │        │                   ├──────────────────────────────┼──────────────────────────────────────────────────────────────┤
│         │ CVE-2026-25679  │          │        │                   │ 1.25.8, 1.26.1               │ net/url: Incorrect parsing of IPv6 host literals in net/url  │
│         │                 │          │        │                   │                              │ https://avd.aquasec.com/nvd/cve-2026-25679                   │
│         ├─────────────────┤          │        │                   ├──────────────────────────────┼──────────────────────────────────────────────────────────────┤
│         │ CVE-2026-27145  │          │        │                   │ 1.25.11, 1.26.4              │ crypto/x509: golang: golang crypto/x509: Denial of Service   │
│         │                 │          │        │                   │                              │ via excessive processing of DNS...                           │
│         │                 │          │        │                   │                              │ https://avd.aquasec.com/nvd/cve-2026-27145                   │
│         ├─────────────────┤          │        │                   ├──────────────────────────────┼──────────────────────────────────────────────────────────────┤
│         │ CVE-2026-32280  │          │        │                   │ 1.25.9, 1.26.2               │ crypto/x509: crypto/tls: golang: Go: Denial of Service       │
│         │                 │          │        │                   │                              │ vulnerability in certificate chain building...               │
│         │                 │          │        │                   │                              │ https://avd.aquasec.com/nvd/cve-2026-32280                   │
│         ├─────────────────┤          │        │                   │                              ├──────────────────────────────────────────────────────────────┤
│         │ CVE-2026-32281  │          │        │                   │                              │ crypto/x509: golang: Go crypto/x509: Denial of Service via   │
│         │                 │          │        │                   │                              │ inefficient certificate chain validation...                  │
│         │                 │          │        │                   │                              │ https://avd.aquasec.com/nvd/cve-2026-32281                   │
│         ├─────────────────┤          │        │                   │                              ├──────────────────────────────────────────────────────────────┤
│         │ CVE-2026-32283  │          │        │                   │                              │ crypto/tls: golang: Go crypto/tls: Denial of Service via     │
│         │                 │          │        │                   │                              │ multiple TLS 1.3 key...                                      │
│         │                 │          │        │                   │                              │ https://avd.aquasec.com/nvd/cve-2026-32283                   │
│         ├─────────────────┤          │        │                   ├──────────────────────────────┼──────────────────────────────────────────────────────────────┤
│         │ CVE-2026-33811  │          │        │                   │ 1.25.10, 1.26.3              │ net: golang: Go net package: Denial of Service via long      │
│         │                 │          │        │                   │                              │ CNAME response...                                            │
│         │                 │          │        │                   │                              │ https://avd.aquasec.com/nvd/cve-2026-33811                   │
│         ├─────────────────┤          │        │                   │                              ├──────────────────────────────────────────────────────────────┤
│         │ CVE-2026-33814  │          │        │                   │                              │ net/http/internal/http2: golang: golang.org/x/net: Go        │
│         │                 │          │        │                   │                              │ HTTP/2: Denial of Service via malformed                      │
│         │                 │          │        │                   │                              │ SETTINGS_MAX_FRAME_SIZE frame...                             │
│         │                 │          │        │                   │                              │ https://avd.aquasec.com/nvd/cve-2026-33814                   │
│         ├─────────────────┤          │        │                   ├──────────────────────────────┼──────────────────────────────────────────────────────────────┤
│         │ CVE-2026-33818  │          │        │                   │ 1.25.13, 1.26.6, 1.27.0-rc.3 │ encoding/asn1: golang: Go encoding/asn1: Denial of Service   │
│         │                 │          │        │                   │                              │ via excessive recursion in Unmarshal...                      │
│         │                 │          │        │                   │                              │ https://avd.aquasec.com/nvd/cve-2026-33818                   │
│         ├─────────────────┤          │        │                   ├──────────────────────────────┼──────────────────────────────────────────────────────────────┤
│         │ CVE-2026-39820  │          │        │                   │ 1.25.10, 1.26.3              │ net/mail: golang: Go net/mail: Denial of Service via crafted │
│         │                 │          │        │                   │                              │ email inputs                                                 │
│         │                 │          │        │                   │                              │ https://avd.aquasec.com/nvd/cve-2026-39820                   │
│         ├─────────────────┤          │        │                   ├──────────────────────────────┼──────────────────────────────────────────────────────────────┤
│         │ CVE-2026-39821  │          │        │                   │ 1.25.13, 1.26.6, 1.27.0-rc.3 │ golang.org/x/net/idna: golang: net/http:                     │
│         │                 │          │        │                   │                              │ golang.org/x/net/idna: Privilege escalation via incorrect    │
│         │                 │          │        │                   │                              │ Punycode label processing                                    │
│         │                 │          │        │                   │                              │ https://avd.aquasec.com/nvd/cve-2026-39821                   │
│         ├─────────────────┤          │        │                   ├──────────────────────────────┼──────────────────────────────────────────────────────────────┤
│         │ CVE-2026-39822  │          │        │                   │ 1.25.12, 1.26.5, 1.27.0-rc.2 │ golang: Go os.Root: Symlink following vulnerability allows   │
│         │                 │          │        │                   │                              │ directory traversal                                          │
│         │                 │          │        │                   │                              │ https://avd.aquasec.com/nvd/cve-2026-39822                   │
│         ├─────────────────┤          │        │                   ├──────────────────────────────┼──────────────────────────────────────────────────────────────┤
│         │ CVE-2026-39836  │          │        │                   │ 1.25.10, 1.26.3              │ net: golang: Go net package: Denial of Service via NUL byte  │
│         │                 │          │        │                   │                              │ in...                                                        │
│         │                 │          │        │                   │                              │ https://avd.aquasec.com/nvd/cve-2026-39836                   │
│         ├─────────────────┤          │        │                   │                              ├──────────────────────────────────────────────────────────────┤
│         │ CVE-2026-42499  │          │        │                   │                              │ net/mail: golang: net/mail: Denial of Service via            │
│         │                 │          │        │                   │                              │ pathological email address parsing                           │
│         │                 │          │        │                   │                              │ https://avd.aquasec.com/nvd/cve-2026-42499                   │
│         ├─────────────────┤          │        │                   ├──────────────────────────────┼──────────────────────────────────────────────────────────────┤
│         │ CVE-2026-42504  │          │        │                   │ 1.25.11, 1.26.4              │ mime: golang: Golang MIME: Denial of Service via             │
│         │                 │          │        │                   │                              │ maliciously-crafted MIME header                              │
│         │                 │          │        │                   │                              │ https://avd.aquasec.com/nvd/cve-2026-42504                   │
│         ├─────────────────┤          │        │                   ├──────────────────────────────┼──────────────────────────────────────────────────────────────┤
│         │ CVE-2026-56853  │          │        │                   │ 1.25.13, 1.26.6, 1.27.0-rc.3 │ net/http: golang: Go net/http: Unencrypted HTTP/2            │
│         │                 │          │        │                   │                              │ connections vulnerable to Denial of Service...               │
│         │                 │          │        │                   │                              │ https://avd.aquasec.com/nvd/cve-2026-56853                   │
│         ├─────────────────┤          │        │                   │                              ├──────────────────────────────────────────────────────────────┤
│         │ CVE-2026-56858  │          │        │                   │                              │ html/template: golang: Go html/template: Cross-Site          │
│         │                 │          │        │                   │                              │ Scripting via pathological input                             │
│         │                 │          │        │                   │                              │ https://avd.aquasec.com/nvd/cve-2026-56858                   │
│         ├─────────────────┤          │        │                   │                              ├──────────────────────────────────────────────────────────────┤
│         │ CVE-2026-56859  │          │        │                   │                              │ encoding/xml: golang: Go: Denial of Service via XML decoding │
│         │                 │          │        │                   │                              │ recursion depth issue...                                     │
│         │                 │          │        │                   │                              │ https://avd.aquasec.com/nvd/cve-2026-56859                   │
│         ├─────────────────┤          │        │                   │                              ├──────────────────────────────────────────────────────────────┤
│         │ CVE-2026-56860  │          │        │                   │                              │ net/url: golang: golang net/url: Denial of Service from      │
│         │                 │          │        │                   │                              │ quadratic complexity in path...                              │
│         │                 │          │        │                   │                              │ https://avd.aquasec.com/nvd/cve-2026-56860                   │
│         ├─────────────────┤          │        │                   │                              ├──────────────────────────────────────────────────────────────┤
│         │ CVE-2026-56862  │          │        │                   │                              │ crypto/tls: golang: Golang crypto/tls: Denial of Service via │
│         │                 │          │        │                   │                              │ indefinite KeyUpdate messages                                │
│         │                 │          │        │                   │                              │ https://avd.aquasec.com/nvd/cve-2026-56862                   │
│         ├─────────────────┤          │        │                   ├──────────────────────────────┼──────────────────────────────────────────────────────────────┤
│         │ CVE-2026-78667  │          │        │                   │ 1.26.9, 1.27.2               │ net/http: golang: golang: Denial of Service via crafted HTTP │
│         │                 │          │        │                   │                              │ Range headers                                                │
│         │                 │          │        │                   │                              │ https://avd.aquasec.com/nvd/cve-2026-78667                   │
│         ├─────────────────┤          │        │                   │                              ├──────────────────────────────────────────────────────────────┤
│         │ CVE-2026-78669  │          │        │                   │                              │ net/http: net/http/internal/http2: golang.org/x/net/http2:   │
│         │                 │          │        │                   │                              │ net/http: Denial of Service via excessive HTTP/2 SETTINGS    │
│         │                 │          │        │                   │                              │ frames...                                                    │
│         │                 │          │        │                   │                              │ https://avd.aquasec.com/nvd/cve-2026-78669                   │
│         ├─────────────────┤          │        │                   │                              ├──────────────────────────────────────────────────────────────┤
│         │ CVE-2026-97031  │          │        │                   │                              │ crypto/tls: golang: crypto/tls: Denial of Service via        │
│         │                 │          │        │                   │                              │ multiple ECH outer extension references...                   │
│         │                 │          │        │                   │                              │ https://avd.aquasec.com/nvd/cve-2026-97031                   │
│         ├─────────────────┤          │        │                   ├──────────────────────────────┼──────────────────────────────────────────────────────────────┤
│         │ CVE-2026-97044  │          │        │                   │ 1.26.12, 1.27.5              │ Conversion of Unicode hostnames to ASCII did not limit the   │
│         │                 │          │        │                   │                              │ maximum siz...                                               │
│         │                 │          │        │                   │                              │ https://avd.aquasec.com/nvd/cve-2026-97044                   │
│         ├─────────────────┤          │        │                   │                              ├──────────────────────────────────────────────────────────────┤
│         │ CVE-2026-97047  │          │        │                   │                              │ A malicious backend returning a very large number of         │
│         │                 │          │        │                   │                              │ trailers could ca...                                         │
│         │                 │          │        │                   │                              │ https://avd.aquasec.com/nvd/cve-2026-97047                   │
│         ├─────────────────┤          │        │                   │                              ├──────────────────────────────────────────────────────────────┤
│         │ CVE-2026-97048  │          │        │                   │                              │ A maliciously-crafted Content-Type or Content-Disposition    │
│         │                 │          │        │                   │                              │ header could ...                                             │
│         │                 │          │        │                   │                              │ https://avd.aquasec.com/nvd/cve-2026-97048                   │
│         ├─────────────────┤          │        │                   │                              ├──────────────────────────────────────────────────────────────┤
│         │ CVE-2026-97049  │          │        │                   │                              │ A Content-Disposition header containing a small field and/or │
│         │                 │          │        │                   │                              │ file name ...                                                │
│         │                 │          │        │                   │                              │ https://avd.aquasec.com/nvd/cve-2026-97049                   │
│         ├─────────────────┤          │        │                   │                              ├──────────────────────────────────────────────────────────────┤
│         │ CVE-2026-97053  │          │        │                   │                              │ Under certain circumstances, an HTTPS proxy could observe    │
│         │                 │          │        │                   │                              │ the content ......                                           │
│         │                 │          │        │                   │                              │ https://avd.aquasec.com/nvd/cve-2026-97053                   │
└─────────┴─────────────────┴──────────┴────────┴───────────────────┴──────────────────────────────┴──────────────────────────────────────────────────────────────┘
```
