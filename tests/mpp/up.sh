#!/usr/bin/env bash
# Bring up the mpp test cluster on docker - a new one each run: the previous
# cluster and its secrets go first.
#
#   MPP_MODEL=0 ./up.sh    # the first round: no model service configured at all
#   MPP_MODEL=1 ./up.sh    # the second: the model service too (its client bundle, as the llm suite)
#
#   1. the three YT Cluster nodes, PostgreSQL only: ytserv waits for C cfg_ready
#   2. the data (data/pg.sql) on each node, the reference (data/ref.sql) on yt1
#   3. the cluster config, the same rows on every node - the roster (N), the cluster
#      settings (C), serve_llm (l: with the model, its host and its client keys in K),
#      the synced tables with their shard rules (A) - and last C cfg_ready
#   4. wait: one leader for all three
. "$(dirname "$0")/lib.sh"
. "$(dirname "$0")/../license.sh" # [license] the test license

MODEL="${MPP_MODEL:-0}"
docker image inspect "$IMAGE" >/dev/null 2>&1 || die "no image $IMAGE - run build.sh first"
if [ "$MODEL" = 1 ]; then
    for f in "$LLM_CA" "$LLM_CLIENT_CERT" "$LLM_CLIENT_KEY"; do
        [ -r "$f" ] || die "the model service's client bundle: $f is not readable (LLM_CA, LLM_CLIENT_CERT, LLM_CLIENT_KEY)"
    done
fi

say "== a new cluster, docker ${DOCKER_HOST:-(default)}, $([ "$MODEL" = 1 ] && echo "the model service $LLM_HOST" || echo "no model service")"
cluster_rm
new_state "$MODEL"

say "== 1. YT Cluster nodes ${NODES[*]}"
docker network create ytmpp >/dev/null || die "docker network create ytmpp"
for i in 1 2 3; do node_run "$i" || die "docker run yt$i"; done
ext_ready() { [ "$(q "$1" <<< "select count(*) from pg_extension where extname = 'yt_cluster'" 2>/dev/null)" = 1 ]; }
for n in "${NODES[@]}"; do
    wait_for 180 "$n: PostgreSQL with the extension" ext_ready "$n"
done
say "  PostgreSQL 18 with the extension yt_cluster on ${NODES[*]}"

say "== 2. data (data/pg.sql), the reference on yt1 (data/ref.sql)"
i=0
for n in "${NODES[@]}"; do
    uv="YT$((i + 1))_UUID"
    out=$(q "$n" -v node_index=$i -v node_uuid="${!uv}" < "$HERE/data/pg.sql") || die "$n: data/pg.sql"
    say "  $n: $(echo "$out" | tr '\n' ' ')"
    i=$((i + 1))
done
out=$(q yt1 -v node_uuid="$YT1_UUID" < "$HERE/data/ref.sql") || die "yt1: data/ref.sql"
say "  yt1: $out"

say "== 3. cluster config (the same rows on every node)"
pin=$(docker exec "$(cname yt1)" ytctl --encode-table-cfg 'shard=owner; outer=pin' | tail -1 | tr -d '\r')
ring=$(docker exec "$(cname yt1)" ytctl --encode-table-cfg 'shard=id; outer=reject' | tail -1 | tr -d '\r')
[ -n "$pin" ] && [ -n "$ring" ] || die "ytctl --encode-table-cfg gave nothing"
model_rows=""
if [ "$MODEL" = 1 ]; then
    # module K: encrypted with ytserv's app key (the hex SHA3-256 of SECRET), as in the llm suite
    export YT_LLM_PASS=$(printf '%s' "$YT_SECRET" | openssl dgst -sha3-256 -r | cut -d' ' -f1)
    ENC=(openssl enc -aes-256-cbc -pbkdf2 -iter 100000 -md sha256 -salt -a -A -pass env:YT_LLM_PASS)
    k_ca=$("${ENC[@]}" -in "$LLM_CA") || die "encrypting $LLM_CA"
    k_cert=$("${ENC[@]}" -in "$LLM_CLIENT_CERT") || die "encrypting $LLM_CLIENT_CERT"
    k_key=$(openssl pkcs8 -topk8 -v2 aes-256-cbc -in "$LLM_CLIENT_KEY" -passout env:YT_LLM_PASS) || die "encrypting $LLM_CLIENT_KEY"
    unset YT_LLM_PASS
    model_rows="
    ('llm_host', 'l', '$LLM_HOST'),
    ('llm_ca', 'l', 'llm.ca'),
    ('llm_cert', 'l', 'llm.cert'),
    ('llm_key', 'l', 'llm.key'),
    ('llm_model_route', 'l', '$LLM_MODEL_ROUTE'),
    ('llm.ca', 'K', '$k_ca'),
    ('llm.cert', 'K', '$k_cert'),
    ('llm.key', 'K', \$key\$$k_key\$key\$),"
fi
TABLES="shop.customers shop.orders shop.big shop.clicks shop.events shop.refunds"
cfg_sql() {
    cat <<SQL
BEGIN;
DELETE FROM public.yt_config WHERE module IN ('N', 'K', 'A', 'l', 'C');
INSERT INTO public.yt_config (name, module, value) VALUES
    ('$YT1_UUID', 'N', 'yt1:7421'),
    ('$YT2_UUID', 'N', 'yt2:7421'),
    ('$YT3_UUID', 'N', 'yt3:7421'),
    ('min_cluster_size', 'C', '2'),
    ('tcp_timeout_ms', 'C', '2000'),
    ('log_level', 'C', 'info'),
    ('cluster', 'C', '$CLUSTER_UUID'),
    ('serve_llm', 'l', 'true'),$model_rows
    ('shop.customers', 'A', ''),
    ('shop.orders', 'A', ''),
    ('shop.big', 'A', ''),
    ('shop.clicks', 'A', '$pin'),
    ('shop.events', 'A', '$pin'),
    ('shop.refunds', 'A', '$ring');
SQL
    for t in $TABLES; do
        echo "CREATE TRIGGER zytsync_${t//./_}_trigger AFTER INSERT OR UPDATE OR DELETE ON $t FOR EACH ROW EXECUTE PROCEDURE public.yt_synchronize();"
    done
    # [license] the suites' test license (../license.sh): the cluster runs with no limits
    license_sql public.yt_config; echo
    echo "COMMIT;"
}
for n in "${NODES[@]}"; do
    cfg_sql | q "$n" >/dev/null || die "$n: the cluster config"
done
for n in "${NODES[@]}"; do   # the sentinel last, on all three at once: one synchronized start
    q "$n" <<< "INSERT INTO public.yt_config (name, module, value) VALUES ('cfg_ready', 'C', '1')" || die "$n: cfg_ready"
done
say "  $(q yt1 <<< "SELECT string_agg(module || ':' || n, ' ' ORDER BY module) FROM (SELECT module, count(*) n FROM public.yt_config GROUP BY module) m") rows on each node"

say "== 4. waiting for the cluster"
wait_for 240 "one settled leader for ${NODES[*]}" settled_leader
for n in "${NODES[@]}"; do
    say "  $n: term $(info "$n" E term), leader $(info "$n" E leader | cut -c1-8), ytserv $(info "$n" E version)"
done
say "== up: ./test.sh"
