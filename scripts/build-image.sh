#!/usr/bin/env bash
set -euo pipefail

: "${ARCH:=arm64}"
: "${RELEASE:=resolute}"
: "${IMAGE_SIZE:=8G}"
: "${TYPE:=base}"
: "${OUT:=dist}"
: "${WORK:=work}"
: "${SMP:=4}"
: "${GITHUB_TOKEN:=}"
: "${BASE_IMAGE:=}"
: "${LIBGUESTFS_ENABLE_DEBUG:=0}"

UBUNTU_BASE_IMAGE_URL="https://cloud-images.ubuntu.com/${RELEASE}/current"
UBUNTU_BASE_IMAGE="${RELEASE}-server-cloudimg-${ARCH}.img"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="$REPO_ROOT/$OUT"
WORK_DIR="$REPO_ROOT/$WORK"
IMAGE_OUTPUT_QCOW2="$OUT_DIR/image-$TYPE-$ARCH.qcow2"
IMAGE_OUTPUT_RAW="$OUT_DIR/image-$TYPE-$ARCH.img"

if [[ -n "$BASE_IMAGE" && "$BASE_IMAGE" != /* ]]; then
	BASE_IMAGE="$REPO_ROOT/$BASE_IMAGE"
fi
OBJECT_IMAGE="${BASE_IMAGE:-$UBUNTU_BASE_IMAGE}"

MISE_VERSION="2026.12.7"
case "$ARCH" in
amd64) MISE_ARCH=x64 ;;
arm64) MISE_ARCH=arm64 ;;
esac
MISE_TARBALL="$WORK_DIR/mise.tar.gz"
MISE_JOBS="${MISE_JOBS:-4}"
BUILD_ENV_FILE="$WORK_DIR/build.env"

BUILD_EPOCH="$(date +%s)"
GITHUB_ENV_FILE=""

mkdir -p "$OUT_DIR" "$WORK_DIR"
if [[ ! -f "$MISE_TARBALL" ]]; then
	echo "::group::download mise ${MISE_VERSION}"
	curl -fL --progress-bar --retry 5 -o "$MISE_TARBALL" \
		"https://github.com/jdx/mise/releases/download/v${MISE_VERSION}/mise-v${MISE_VERSION}-linux-${MISE_ARCH}.tar.gz"
	echo "::endgroup::"
fi

printf 'IMAGE_TYPE=%q\nIMAGE_ARCH=%q\nIMAGE_COMMIT=%q\nIMAGE_BUILT_AT=%q\nMISE_JOBS=%q\n' \
	"$TYPE" "$ARCH" \
	"$(git -C "$REPO_ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)" \
	"$(date -u +%FT%TZ)" "$MISE_JOBS" >"$BUILD_ENV_FILE"
cd "$WORK_DIR"

if [[ ! -n "$BASE_IMAGE" ]]; then
	if [[ ! -f "$UBUNTU_BASE_IMAGE" ]]; then
		echo "::group::download ${UBUNTU_BASE_IMAGE}"
		curl -fL --progress-bar --retry 5 -o "$UBUNTU_BASE_IMAGE" \
			"${UBUNTU_BASE_IMAGE_URL}/${UBUNTU_BASE_IMAGE}"
	fi
	ls -lah "$UBUNTU_BASE_IMAGE"
	echo "::endgroup::"
fi

OBJECT_IMAGE_COPY="$WORK_DIR/image-$TYPE-$ARCH.qcow2"
cp -f "$OBJECT_IMAGE" "$OBJECT_IMAGE_COPY"
OBJECT_IMAGE="$OBJECT_IMAGE_COPY"

echo "::group::resize image"
qemu-img resize "$OBJECT_IMAGE" "$IMAGE_SIZE"
echo "::endgroup::"

ARGS=(
	-a "$OBJECT_IMAGE"
	--smp "$SMP"
	--run-command 'growpart /dev/sda 1'
	--run-command 'resize2fs /dev/sda1'
)

TASK_ARGS=(--mkdir "/opt/provision/tasks")
for task in "$REPO_ROOT"/tasks/*.sh; do
	TASK_ARGS+=(--copy-in "$task:/opt/provision/tasks/")
done

TOKEN_ARGS=()
if [[ -n "$GITHUB_TOKEN" ]]; then
	GITHUB_ENV_FILE="$WORK_DIR/github-token.env"
	printf 'export GITHUB_TOKEN=%q\n' "$GITHUB_TOKEN" >"$GITHUB_ENV_FILE"
	chmod 600 "$GITHUB_ENV_FILE"
	TOKEN_ARGS=(--copy-in "$GITHUB_ENV_FILE:/opt/provision/")
fi

ARGS+=(
	--mkdir "/opt/provision"
	--mkdir "/opt/provision/tasks"
	--copy-in "$REPO_ROOT/mise.toml:/opt/provision/"
	--copy-in "$REPO_ROOT/mise.base.toml:/opt/provision/"
	--copy-in "$REPO_ROOT/mise.red.toml:/opt/provision/"
	--copy-in "$REPO_ROOT/scripts/provision.sh:/opt/provision/"
	--copy-in "$MISE_TARBALL:/opt/provision/"
	--copy-in "$BUILD_ENV_FILE:/opt/provision/"
	"${TASK_ARGS[@]}"
	"${TOKEN_ARGS[@]}"
	--run-command "date -u -s @${BUILD_EPOCH}"
	--run-command 'bash /opt/provision/provision.sh'
	--run-command 'rm -f /opt/provision/github-token.env /opt/provision/burp.jar /opt/provision/proxy.pem /opt/provision/proxy.env /opt/provision/mise.tar.gz'
)

ARGS+=(
	--run-command 'cloud-init clean --logs'
	--truncate /etc/machine-id
	--run-command 'rm -f /var/lib/dbus/machine-id /etc/ssh/ssh_host_*'
	--run-command 'apt-get -y autoremove --purge && apt-get -y clean'
	--run-command 'rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/*'
	--run-command 'rm -f /root/.bash_history /home/*/.bash_history /home/*/.ssh/known_hosts'
)

export XDG_RUNTIME_DIR="$(mktemp -d)"
trap 'rm -rf "$XDG_RUNTIME_DIR"; [ -n "$GITHUB_ENV_FILE" ] && rm -f "$GITHUB_ENV_FILE"' EXIT

echo "::group::run virt-customize"
if [[ "$LIBGUESTFS_ENABLE_DEBUG" == 1 ]]; then
	export LIBGUESTFS_DEBUG=1 LIBGUESTFS_TRACE=1
fi
virt-customize "${ARGS[@]}"
echo "::endgroup::"

echo "::group::convert images"
qemu-img convert -p -W -O raw "$OBJECT_IMAGE" "$IMAGE_OUTPUT_RAW"
qemu-img convert -p -W -c -O qcow2 "$OBJECT_IMAGE" "$IMAGE_OUTPUT_QCOW2"
qemu-img resize "$IMAGE_OUTPUT_QCOW2" "$IMAGE_SIZE"

zstd -T0 -3 --long=27 -f "$IMAGE_OUTPUT_RAW" -o "$OUT_DIR/image-$TYPE-$ARCH.img.zst"
echo "::endgroup::"

echo "::group::result"
qemu-img info "$IMAGE_OUTPUT_QCOW2" | grep -E 'file format|virtual size|disk size'
ls -lh "$OUT_DIR"
echo "::endgroup::"

rm -f "$IMAGE_OUTPUT_RAW"
