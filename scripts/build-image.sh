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
: "${LIBGUESTFS_ENABLE_DEBUG:=1}"

UBUNTU_BASE_IMAGE_URL="https://cloud-images.ubuntu.com/${RELEASE}/current"
UBUNTU_BASE_IMAGE="${RELEASE}-server-cloudimg-${ARCH}.img"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="$REPO_ROOT/$OUT"
WORK_DIR="$REPO_ROOT/$WORK"
IMAGE_OUTPUT_QCOW2="$OUT_DIR/image-$TYPE-$ARCH.qcow2"
IMAGE_OUTPUT_RAW="$OUT_DIR/image-$TYPE-$ARCH.img"
if [[ -n "$BASE_IMAGE" ]]; then
    OBJECT_IMAGE="$BASE_IMAGE"
else
    OBJECT_IMAGE="$UBUNTU_BASE_IMAGE"
fi
TOOL_SCRIPT="$REPO_ROOT/scripts/download-$TYPE-tools.sh"
BUILD_EPOCH="$(date +%s)"
GITHUB_ENV_FILE=""

mkdir -p "$OUT_DIR" "$WORK_DIR"
cd "$WORK_DIR"

if [[ ! -n "$BASE_IMAGE" ]]; then
    if [[ ! -f "$UBUNTU_BASE_IMAGE" ]]; then
        echo "::group::download ${UBUNTU_BASE_IMAGE}"
        curl -fsSLO --retry 3 --retry-delay 2 "${UBUNTU_BASE_IMAGE_URL}/${UBUNTU_BASE_IMAGE}"
    fi
    ls -lah "$UBUNTU_BASE_IMAGE"
    echo "::endgroup::"
fi

echo "::group::resize image"
qemu-img resize "$OBJECT_IMAGE" "$IMAGE_SIZE"
echo "::endgroup::"

ARGS=(
    -a "$OBJECT_IMAGE"
    --smp "$SMP"
    --run-command 'growpart /dev/sda 1'
    --run-command 'resize2fs /dev/sda1'
)

# gh token
TOKEN_ARGS=()
if [[ -n "$GITHUB_TOKEN" ]]; then
    GITHUB_ENV_FILE="$WORK_DIR/github-token.env"
    printf 'export GITHUB_TOKEN=%q\n' "$GITHUB_TOKEN" >"$GITHUB_ENV_FILE"
    chmod 600 "$GITHUB_ENV_FILE"
    TOKEN_ARGS=(--copy-in "$GITHUB_ENV_FILE:/opt/provision/")
fi

# main workload
ARGS+=(
    --mkdir "/opt/provision"
    --copy-in "$TOOL_SCRIPT:/opt/provision/"
    --copy-in "$REPO_ROOT/mise.toml:/opt/provision/"
    "${TOKEN_ARGS[@]}"
    --run-command "date -u -s @${BUILD_EPOCH}"
    --run-command """
    if [ -f /opt/provision/proxy.env ]; then
        . /opt/provision/proxy.env;
    fi;
    if [ -f /opt/provision/github-token.env ]; then
        . /opt/provision/github-token.env;
    fi;
    export HOME=/root REPO_ROOT=/opt/provision && chmod +x /opt/provision/download-$TYPE-tools.sh && /opt/provision/download-$TYPE-tools.sh
    """
    --run-command 'rm -rf /opt/provision'
)

# cleanup
ARGS+=(
    --run-command 'cloud-init clean --logs --seed'
    --truncate /etc/machine-id
    --run-command 'rm -f /var/lib/dbus/machine-id /etc/ssh/ssh_host_*'
    --run-command 'apt-get -y autoremove --purge && apt-get -y clean'
    --run-command 'rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/*'
    --run-command 'rm -f /root/.bash_history /home/*/.bash_history /home/*/.ssh/known_hosts'
)

export XDG_RUNTIME_DIR="$(mktemp -d)"
trap 'rm -rf "$XDG_RUNTIME_DIR"; [ -n "$GITHUB_ENV_FILE" ] && rm -f "$GITHUB_ENV_FILE"' EXIT

echo "::group::run virt-customize"
if [[ "$LIBGUESTFS_ENABLE_DEBUG" == 0 ]]; then
    export LIBGUESTFS_DEBUG=1 LIBGUESTFS_TRACE=1
fi
virt-customize "${ARGS[@]}"
echo "::endgroup::"

echo "::group::convert images"
qemu-img convert -p -O raw "$OBJECT_IMAGE" "$IMAGE_OUTPUT_RAW"
qemu-img convert -p -c -O qcow2 "$OBJECT_IMAGE" "$IMAGE_OUTPUT_QCOW2"
qemu-img resize "$IMAGE_OUTPUT_QCOW2" "$IMAGE_SIZE"

zstd -T0 -3 --long=27 -f "$IMAGE_OUTPUT_RAW" -o "$OUT_DIR/image-$TYPE-$ARCH.img.zst"
rm -f "$OBJECT_IMAGE"
echo "::endgroup::"

echo "::group::result"
qemu-img info "$IMAGE_OUTPUT_RAW" | grep -E 'file format|virtual size|disk size'
qemu-img info "$IMAGE_OUTPUT_QCOW2" | grep -E 'file format|virtual size|disk size'

ls -lh "$OUT_DIR"
echo "::endgroup::"
