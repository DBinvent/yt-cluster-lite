#!/usr/bin/env bash
# The whole suite, as the nightly runs it: the image, the round without the model,
# then - when the model service answers (probe.sh) - the round with it; the cluster
# removed at the end. Exit 0 when every round run passed.
#
#   YT_CLUSTER_DEB=<deb> ./run.sh
#
# The model service asked again after a failed round with it: not answering by then, that
# round says nothing about the cluster - exit 77 (skipped), as the llm suite, when the first
# round passed.
cd "$(dirname "$0")" || exit 1
trap './down.sh >/dev/null 2>&1' EXIT
./build.sh || exit 1
rc1=0; MPP_MODEL=0 ./up.sh && ./test.sh || rc1=1
rc2=0
if ./probe.sh; then
    MPP_MODEL=1 ./up.sh && ./test.sh || rc2=1
    if [ "$rc2" = 1 ] && ! PROBE_WAIT=60 ./probe.sh; then
        [ "$rc1" = 0 ] && exit 77
        rc2=0
    fi
fi
[ "$rc1" = 0 ] && [ "$rc2" = 0 ]
