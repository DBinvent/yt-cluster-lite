#!/usr/bin/env bash
# Build the node image (ytmpp-node) from a yt-cluster package: the llm suite's
# node (../llm/node), tagged for this suite.
#
#   ./build.sh                 # YT_CLUSTER_DEB from .env / the environment
#
# YT_CLUSTER_DEB: a yt-cluster_<version>_amd64.deb built with the feature mpp (on by
# default), e.g. `cargo deb -p ytctl --no-build` in yt-cluster. Unset: the newest in
# ../../../yt-cluster/target/debian, when that checkout is next to this one.
. "$(dirname "$0")/lib.sh"

deb="${YT_CLUSTER_DEB:-$(ls -t "$HERE"/../../../yt-cluster/target/debian/yt-cluster_*_amd64.deb 2>/dev/null | head -1)}"
[ -n "$deb" ] && [ -f "$deb" ] || die "no yt-cluster package: set YT_CLUSTER_DEB to a yt-cluster_<version>_amd64.deb"
say "== package $(basename "$deb") ($(md5sum < "$deb" | cut -c1-12)), docker ${DOCKER_HOST:-(default)}"

stage="$HERE/build"
rm -rf "$stage" && mkdir -p "$stage"
cp "$LLM_DIR"/node/Dockerfile "$LLM_DIR"/node/entrypoint.sh "$LLM_DIR"/node/requirements.txt "$stage"/
cp "$deb" "$stage/yt-cluster.deb"
docker build -q -t "$IMAGE" "$stage" >/dev/null || die "docker build failed"
rm -f "$stage/yt-cluster.deb"
say "== $IMAGE: $(docker run --rm --entrypoint /bin/sh "$IMAGE" -c 'dpkg-query -W -f="yt-cluster \${Version}" yt-cluster')"
