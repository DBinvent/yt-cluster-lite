# Code coverage

The lines of YT Cluster's Rust code that the nightly's tests ran: the unit tests and
the end-to-end suites below, against an instrumented ytserv and ytctl
([coverage.sh](coverage.sh) says what counts). Not counted: migrate and jepsen, whose
counts are not collected. The coverage badge shows ytserv's figure.

Written from [coverage.yaml](coverage.yaml): run 20261215-161853, measured 2026-12-15
on ytserv 1.21.18, run result: pass. The first nightly with no new code measures
again, so the figures can be days behind the newest release.

## By crate

| Crate | Lines | Covered | By unit tests | By end-to-end suites |
|---|--:|--:|--:|--:|
| ytcluster-types | 1,125 | 94.7% | 90.7% | 31.2% |
| ytctl | 28,895 | 77.0% | 74.6% | 9.1% |
| ytserv | 77,899 | 93.4% | 81.5% | 45.0% |
| **All** | **107,919** | **89.0%** | | |

## yui, the web UI

Its own lines, run by its unit tests and by the web scan of it (ZAP and Nuclei) against an
instrumented yui ([coverage.sh](coverage.sh) yui).

| Lines | Covered | By unit tests | By the web scan | Unit tests |
|--:|--:|--:|--:|--:|
| 20,656 | 90.9% | 90.2% | 3.7% | 819 passed |

## By suite

The share of all those lines each one ran alone. They overlap, so they do not add up.

| Suite | Lines it ran |
|---|--:|
| unit tests | 79.7% |
| all end-to-end suites together | 35.2% |
| hier | 16.9% |
| llm | 8.9% |
| lxc | 8.2% |
| mpp | 8.3% |
| rmc | 17.3% |
| topo | 20.1% |
| topo-faults | 19.9% |
| topo-membership | 17.7% |
| topology-1 | 15.2% |
| topology-2 | 18.1% |
| topology-3 | 17.4% |
| topology-4 | 16.4% |
| topology-py | 15.0% |
