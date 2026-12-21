# Code coverage

The lines of YT Cluster's Rust code that the nightly's tests ran: the unit tests and
the end-to-end suites below, against an instrumented ytserv and ytctl
([coverage.sh](coverage.sh) says what counts). Not counted: migrate and jepsen, whose
counts are not collected. The coverage badge shows ytserv's figure.

Written from [coverage.yaml](coverage.yaml): run 20261219-004941, measured 2026-12-19
on ytserv 1.21.21, run result: pass. The first nightly with no new code measures
again, so the figures can be days behind the newest release.

## By crate

| Crate | Lines | Covered | By unit tests | By end-to-end suites |
|---|--:|--:|--:|--:|
| ytcluster-types | 1,125 | 94.7% | 90.7% | 31.1% |
| ytctl | 29,641 | 77.1% | 74.8% | 8.9% |
| ytserv | 78,254 | 93.5% | 81.5% | 44.9% |
| **All** | **109,020** | **89.0%** | | |

## yui, the web UI

Its own lines, run by its unit tests and by the web scan of it (ZAP and Nuclei) against an
instrumented yui ([coverage.sh](coverage.sh) yui).

| Lines | Covered | By unit tests | By the web scan | Unit tests |
|--:|--:|--:|--:|--:|
| 21,740 | 90.0% | 89.3% | 3.6% | 846 passed |

Measured again by hand on 2026-12-19 13:37 UTC ([scan.sh](scan.sh)): the run's own measurement had no
unit profile, as one unit test failed, and showed the web scan's lines alone.

## By suite

The share of all those lines each one ran alone. They overlap, so they do not add up.

| Suite | Lines it ran |
|---|--:|
| unit tests | 79.8% |
| all end-to-end suites together | 34.9% |
| hier | 16.8% |
| llm | 8.8% |
| lxc | 8.2% |
| mpp | 8.4% |
| rmc | 18.4% |
| topo | 20.0% |
| topo-faults | 19.7% |
| topo-membership | 17.5% |
| topology-1 | 15.0% |
| topology-2 | 17.9% |
| topology-3 | 17.2% |
| topology-4 | 16.3% |
| topology-py | 14.9% |
