#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

: "${ARCH:=arm64}"
: "${RELEASE:=resolute}"
: "${OUT:=dist}"
: "${WORK:=work}"
: "${DOCKER_IMAGE:=lima-templates-builder}"
: "${SMP:=4}"
: "${TYPE:=base}"
: "${IMAGE_SIZE:=8G}"
: "${GITHUB_TOKEN:=}"
: "${LIBGUESTFS_ENABLE_DEBUG:=1}"

case "$ARCH" in
amd64 | x86_64) ARCH=amd64 ;;
arm64 | aarch64) ARCH=arm64 ;;
*)
    echo "unsupported ARCH: $ARCH" >&2
    exit 1
    ;;
esac

docker build \
    -f "$REPO_ROOT/docker/Dockerfile" \
    -t "$DOCKER_IMAGE" \
    "$REPO_ROOT"

docker run --rm \
    -e "ARCH=$ARCH" -e "RELEASE=$RELEASE" -e "OUT=$OUT" -e "WORK=$WORK" \
    -e "SMP=$SMP" -e "TYPE=$TYPE" -e "IMAGE_SIZE=$IMAGE_SIZE" \
    -e "GITHUB_TOKEN=$GITHUB_TOKEN" -e "LIBGUESTFS_ENABLE_DEBUG=$LIBGUESTFS_ENABLE_DEBUG" \
    -v "$REPO_ROOT:/workspace" \
    "$DOCKER_IMAGE" \
    ./scripts/build-image.sh
