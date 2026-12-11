#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

: "${ARCH:=arm64}"
: "${RELEASE:=resolute}"
: "${OUT:=dist-docker}"
: "${WORK:=work-docker}"
: "${IMAGE:=lima-templates-builder}"
: "${BASE_IMAGE:=ubuntu:24.04}"
: "${SMP:=4}"
: "${INSTALL_TOOLS:=1}"
: "${TYPE:=base}"
: "${IMAGE_SIZE:=8G}"
: "${SOURCE_IMAGE:=}"
: "${KEEP_RAW:=0}"
: "${GITHUB_TOKEN:=}"

case "$ARCH" in
amd64 | x86_64) ARCH=amd64 ;;
arm64 | aarch64) ARCH=arm64 ;;
*)
    echo "unsupported ARCH: $ARCH" >&2
    exit 1
    ;;
esac

docker build \
    --build-arg BASE_IMAGE="$BASE_IMAGE" \
    -f "$REPO_ROOT/docker/Dockerfile" \
    -t "$IMAGE" \
    "$REPO_ROOT"

docker run --rm \
    -e "ARCH=$ARCH" -e "RELEASE=$RELEASE" -e "OUT=$OUT" -e "WORK=$WORK" \
    -e "SMP=$SMP" -e "INSTALL_TOOLS=$INSTALL_TOOLS" \
    -e "TYPE=$TYPE" -e "IMAGE_SIZE=$IMAGE_SIZE" \
    -e "SOURCE_IMAGE=$SOURCE_IMAGE" -e "KEEP_RAW=$KEEP_RAW" \
    -e "GITHUB_TOKEN=$GITHUB_TOKEN" \
    -v "$REPO_ROOT:/workspace" \
    -w /workspace \
    "$IMAGE" \
    ./scripts/build-image.sh
