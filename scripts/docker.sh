#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

: "${ARCH:=arm64}"
: "${RELEASE:=resolute}"
: "${OUT:=dist}"
: "${WORK:=work}"
: "${DOCKER_IMAGE:=lima-templates-builder}"
: "${TYPE:=base}"
: "${IMAGE_SIZE:=8G}"
: "${GITHUB_TOKEN:=}"
: "${BASE_IMAGE:=}"

case "$ARCH" in
amd64 | x86_64) ARCH=amd64 ;;
arm64 | aarch64) ARCH=arm64 ;;
*)
	echo "unsupported ARCH: $ARCH" >&2
	exit 1
	;;
esac

if [[ "$DOCKER_IMAGE" == ghcr.io/* ]]; then
	if ! docker image inspect "$DOCKER_IMAGE" >/dev/null 2>&1; then
		docker pull "$DOCKER_IMAGE"
	fi
else
	echo "::group::build docker image"
	docker build \
		-f "$REPO_ROOT/docker/Dockerfile" \
		-t "$DOCKER_IMAGE" \
		"$REPO_ROOT"
	echo "::endgroup::"
fi

docker run --rm --privileged \
	-e "ARCH=$ARCH" -e "RELEASE=$RELEASE" -e "OUT=$OUT" -e "WORK=$WORK" \
	-e "TYPE=$TYPE" -e "IMAGE_SIZE=$IMAGE_SIZE" \
	-e "GITHUB_TOKEN=$GITHUB_TOKEN" \
	-e "BASE_IMAGE=$BASE_IMAGE" \
	-v "$REPO_ROOT:/workspace" \
	"$DOCKER_IMAGE" \
	./scripts/build-image.sh
