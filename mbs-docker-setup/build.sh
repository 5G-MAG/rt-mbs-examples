#!/bin/bash
# Builds the images from images/<image>/src (./fetch-sources.sh puts it there): ./build.sh [image ...]. TAG names the tag
# (default latest). Several images compile a core network or a radio stack: expect about an hour from nothing.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
TAG="${TAG:-latest}"; REGISTRY="${REGISTRY:-ghcr.io/5g-mag}"
IMAGES=("$@"); [ ${#IMAGES[@]} -gt 0 ] || IMAGES=(open5gs mbsf mbstf gnb ue client application provider media-origin)
for n in "${IMAGES[@]}"; do
    [ -d "images/$n/src" ] || { echo "images/$n/src is missing: run ./fetch-sources.sh first" >&2; exit 1; }
    echo "=== $n"
    docker build --build-arg UBUNTU_VERSION="${UBUNTU_VERSION:-24.04}" -t "$REGISTRY/$n:$TAG" "images/$n"
done
