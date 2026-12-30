#!/usr/bin/env bash
# Puts the amd64 and arm64 images of one commit under one name. CI runs this.
set -euo pipefail
: "${REPO:?for example ghcr.io/someone}" "${GITHUB_SHA:?the commit}"

for part in backend mcp-server ui; do
    image=$REPO/chat-$part:$GITHUB_SHA
    docker buildx imagetools create -t "$image" "$image-amd64" "$image-arm64"
    has=$(docker buildx imagetools inspect --raw "$image" |
        jq -r '[.manifests[].platform.architecture | select(. != "unknown")] | sort | join(" ")')
    [ "$has" = "amd64 arm64" ] || { echo "$image has: $has" >&2; exit 1; }
    echo "$image: $has"
done
