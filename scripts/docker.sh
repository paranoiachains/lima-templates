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
: "${PROXY_CA:=}"

if [[ -z "$GITHUB_TOKEN" && -f "$REPO_ROOT/work/github-token.env" ]]; then
	. "$REPO_ROOT/work/github-token.env"
fi
if [[ -z "$PROXY_CA" && -f "$HOME/Documents/sl/proxy.pem" ]]; then
	PROXY_CA="$HOME/Documents/sl/proxy.pem"
fi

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
		echo "::group::pull $DOCKER_IMAGE"
		docker pull "$DOCKER_IMAGE"
		echo "::endgroup::"
	fi
else
	echo "::group::build docker image"
	docker build \
		--build-arg "HTTP_PROXY=${HTTP_PROXY:-}" \
		--build-arg "HTTPS_PROXY=${HTTPS_PROXY:-}" \
		--build-arg "NO_PROXY=${NO_PROXY:-}" \
		-f "$REPO_ROOT/docker/Dockerfile" \
		-t "$DOCKER_IMAGE" \
		"$REPO_ROOT"
	echo "::endgroup::"
fi

RUN_ARGS=(--rm --privileged)
if [[ -n "$PROXY_CA" && -f "$PROXY_CA" ]]; then
	RUN_ARGS+=(-v "$PROXY_CA:/opt/proxy.pem:ro")
fi
RUN_ARGS+=(
	--env HTTP_PROXY --env HTTPS_PROXY --env ALL_PROXY --env NO_PROXY
	--env http_proxy --env https_proxy --env all_proxy --env no_proxy
	-e "ARCH=$ARCH" -e "RELEASE=$RELEASE" -e "OUT=$OUT" -e "WORK=$WORK"
	-e "TYPE=$TYPE" -e "IMAGE_SIZE=$IMAGE_SIZE"
	-e "GITHUB_TOKEN=$GITHUB_TOKEN"
	-e "BASE_IMAGE=$BASE_IMAGE"
	-v "$REPO_ROOT:/workspace"
)

docker run "${RUN_ARGS[@]}" "$DOCKER_IMAGE" ./scripts/build-image.sh
