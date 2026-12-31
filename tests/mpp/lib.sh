#!/usr/bin/env bash
# Shared by build.sh, probe.sh, up.sh, test.sh and down.sh. Source, do not execute.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LLM_DIR="$HERE/../llm"   # the node image's files, and the model service's settings
RUN="$HERE/run"          # per cluster: the app key, uuids - never committed
mkdir -p "$RUN"

# Settings: ../llm/.env (the model service: its address and client bundle), then
# .env next to this file (see env.example). A variable already set in the
# environment wins over both.
_pre="$(export -p)"
for _f in "$LLM_DIR/.env" "$HERE/.env"; do
    [ -f "$_f" ] && { set -a; . "$_f"; set +a; }
done
eval "$_pre"
unset _pre _f
# the docker daemon to run on: YTMPP_DOCKER_HOST, else the llm suite's, over the shell's DOCKER_HOST
_dh="${YTMPP_DOCKER_HOST:-${YTLLM_DOCKER_HOST:-}}"
[ -n "$_dh" ] && export DOCKER_HOST="$_dh"
unset _dh

# The model service (the second round only): llama.cpp behind a mutual-TLS
# proxy, as in the llm suite - by default the llm suite's (its lib.sh). Its NAME; an
# address, where it does not resolve, from .env.
LLM_HOST=${LLM_HOST:-$(sed -n 's/^LLM_HOST=\${LLM_HOST:-\(.*\)}$/\1/p' "$LLM_DIR/lib.sh")}
LLM_HOST_IP=${LLM_HOST_IP:-}
LLM_CA=${LLM_CA:-$HOME/llm-client/ca.crt}
LLM_CLIENT_CERT=${LLM_CLIENT_CERT:-$HOME/llm-client/linux.crt}
LLM_CLIENT_KEY=${LLM_CLIENT_KEY:-$HOME/llm-client/linux.key}
LLM_MODEL_ROUTE=${LLM_MODEL_ROUTE:-route}
YT_CLUSTER_DEB=${YT_CLUSTER_DEB:-}

DB=ytmpp
NODES=(yt1 yt2 yt3)
IMAGE=ytmpp-node
# the namespace ytctl's --peers roster derives node uuids in: uuid5(ns, host name)
YT_CLUSTER_NS=6a9f5c2e-1b3d-5e47-9a08-0bf99b3e0275

say() { printf '%s\n' "$*"; }
die() { say "== STOP: $*" >&2; exit 1; }

node_uuid() { python3 -c 'import sys, uuid; print(uuid.uuid5(uuid.UUID(sys.argv[1]), sys.argv[2]))' "$YT_CLUSTER_NS" "$1"; }
cname() { echo "ytmpp-$1"; }

# Three YT Cluster nodes in plain docker, on the network ytmpp under their short
# names (yt1..yt3: the roster's ytN:7421). The model host by its name (LLM_HOST);
# where that does not resolve, .env's LLM_HOST_IP is mapped to it (--add-host).
# YX_COV_MOUNT: a coverage run's volume for the instrumented ytserv's counts.
node_run() { # node_run <1|2|3>
    local n="yt$1" uuid_var="YT$1_UUID" add=()
    [ -n "$LLM_HOST_IP" ] && add=(--add-host "${LLM_HOST%:*}:$LLM_HOST_IP")
    docker run -d --name "$(cname "$n")" --hostname "$n" --network ytmpp --network-alias "$n" \
        -e NODE_UUID="${!uuid_var}" -e SECRET="$YT_SECRET" -e DB="$DB" \
        ${YX_COV_MOUNT:-} "${add[@]}" "$IMAGE" >/dev/null
}

cluster_rm() {
    local n
    for n in "${NODES[@]}"; do docker rm -f "$(cname "$n")" >/dev/null 2>&1; done
    docker network rm ytmpp >/dev/null 2>&1
    true
}

# psql on a node as postgres, SQL on stdin
q() { # q <node> [psql args...]
    local n="$1"; shift
    docker exec -i -u postgres "$(cname "$n")" psql -X -q -At -v ON_ERROR_STOP=1 -d "$DB" "$@"
}

# one value of yt_info, e.g. info yt1 E leader
info() { # info <node> <letters> <name>
    q "$1" <<< "SELECT value FROM json_to_recordset(yt_info('$2')) AS x(name text, value text, module text) WHERE name = '$3'" 2>/dev/null
}

# wait_for <seconds> <description> <command...>: until the command succeeds
wait_for() {
    local secs="$1" what="$2"; shift 2
    local t=0
    until "$@" >/dev/null 2>&1; do
        t=$((t + 2)); [ "$t" -ge "$secs" ] && die "$what: not within ${secs}s"
        sleep 2
    done
}

# every node up names one leader; "None" is yt_info's word for no leader yet
one_leader() {
    local l n seen=""
    for n in "${NODES[@]}"; do
        l=$(info "$n" E leader); [ -n "$l" ] && [ "$l" != None ] || return 1
        [ -z "$seen" ] || [ "$seen" = "$l" ] || return 1
        seen=$l
    done
    echo "$seen"
}

# the election is over: the same leader on every node in LEADER_CHECKS checks in a row
# (wait_for runs this in this shell, 2 s apart, so the count lives in globals)
LEADER_CHECKS=${LEADER_CHECKS:-3}
SETTLED_SEEN=""; SETTLED_RUNS=0
settled_leader() {
    local l
    l=$(one_leader) || { SETTLED_RUNS=0; return 1; }
    if [ "$l" = "$SETTLED_SEEN" ]; then SETTLED_RUNS=$((SETTLED_RUNS + 1)); else SETTLED_SEEN=$l; SETTLED_RUNS=1; fi
    [ "$SETTLED_RUNS" -ge "$LEADER_CHECKS" ]
}

# The cluster's own secrets and identities, made once per cluster by up.sh: ytserv's
# app key (it decrypts module K), the cluster uuid, and the round (MODEL=0: no model
# service configured, MODEL=1: the model asked). Node uuids from the host names.
state() {
    [ -s "$RUN/state.env" ] || die "no $RUN/state.env - run up.sh first"
    set -a; . "$RUN/state.env"; set +a
    YT1_UUID=$(node_uuid yt1); YT2_UUID=$(node_uuid yt2); YT3_UUID=$(node_uuid yt3)
    export YT1_UUID YT2_UUID YT3_UUID
}
new_state() { # new_state <0|1>
    ( umask 077
      { echo "YT_SECRET=$(openssl rand -hex 24)"
        echo "CLUSTER_UUID=$(python3 -c 'import uuid; print(uuid.uuid4())')"
        echo "MODEL=$1"
      } > "$RUN/state.env" )
    state
}
