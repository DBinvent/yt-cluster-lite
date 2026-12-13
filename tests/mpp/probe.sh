#!/usr/bin/env bash
# Is the model service there for the second round? The two models it asks - the
# default one (the statement) and LLM_MODEL_ROUTE - each have to answer a one-token
# chat completion through the mutual-TLS proxy.
#
#   ./probe.sh     # exit 0: both answered; 77: the round with the model is skipped
#
# A model that is loading (503) or down (502, 000) is asked again every 10 s for
# up to PROBE_WAIT seconds (default 120) in all.
. "$(dirname "$0")/lib.sh"

skip() { say "SKIP mpp-model: $* - the round with the model is not run"; exit 77; }

for f in "$LLM_CA" "$LLM_CLIENT_CERT" "$LLM_CLIENT_KEY"; do
    [ -r "$f" ] || skip "the model service's client bundle: $f is not readable"
done
resolve=(); [ -n "$LLM_HOST_IP" ] && resolve=(--resolve "$LLM_HOST:$LLM_HOST_IP")
deadline=$(( $(date +%s) + ${PROBE_WAIT:-120} ))
for p in "" "$LLM_MODEL_ROUTE/"; do
    url="https://$LLM_HOST/${p}v1/chat/completions"
    while :; do
        r=$(curl -s -o /dev/null -w '%{http_code} %{time_total}s' --max-time 180 --cacert "$LLM_CA" \
            --cert "$LLM_CLIENT_CERT" --key "$LLM_CLIENT_KEY" "${resolve[@]}" \
            -H 'Content-Type: application/json' \
            -d '{"messages":[{"role":"user","content":"ping"}],"max_tokens":1}' "$url")
        if [ "${r%% *}" = 200 ]; then say "== model ${p:-default/} answers: $r"; break; fi
        [ "$(date +%s)" -lt "$deadline" ] || skip "the model service is not answering: $url gave HTTP ${r%% *}"
        sleep 10
    done
done
