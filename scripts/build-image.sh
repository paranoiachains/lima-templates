#!/usr/bin/env bash
set -euo pipefail

: "${ARCH:=arm64}"
: "${RELEASE:=resolute}"
: "${IMAGE_SIZE:=8G}"
: "${TYPE:=base}"
: "${OUT:=dist}"
: "${WORK:=work}"
: "${SMP:=2}"
: "${INSTALL_TOOLS:=1}"

BASE_URL="https://cloud-images.ubuntu.com/${RELEASE}/current"
BASE_IMG="${RELEASE}-server-cloudimg-${ARCH}.img"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="$REPO_ROOT/$OUT"
WORK_DIR="$REPO_ROOT/$WORK"
QCOW2="$OUT_DIR/image-$TYPE-$ARCH.qcow2"
RAW="$OUT_DIR/image-$TYPE-$ARCH.img"
SRC_IMG="$WORK_DIR/image-$TYPE-$ARCH.qcow2"
BUILD_EPOCH="$(date +%s)"

mkdir -p "$OUT_DIR" "$WORK_DIR"
cd "$WORK_DIR"

echo "::group::download ${BASE_IMG}"
if [[ ! -f "$BASE_IMG" ]]; then
    curl -fsSLO "${BASE_URL}/${BASE_IMG}"
fi

curl -fsSL "${BASE_URL}/SHA256SUMS" -o SHA256SUMS
grep "$BASE_IMG" SHA256SUMS | sha256sum -c -
echo "::endgroup::"

cp "$BASE_IMG" "$SRC_IMG"
qemu-img resize "$SRC_IMG" "$IMAGE_SIZE"

ARGS=(
    -a "$SRC_IMG"
    --smp "$SMP"
    --run-command 'growpart /dev/sda 1'
    --run-command 'resize2fs /dev/sda1'
)

if [[ "$INSTALL_TOOLS" == "1" && -f "$REPO_ROOT/scripts/download-tools.sh" ]]; then
    ARGS+=(
        --mkdir "/opt/provision"
        --copy-in "$REPO_ROOT/scripts/download-$TYPE-tools.sh:/opt/provision/"
        --run-command "date -u -s @${BUILD_EPOCH}"
        --run-command 'getent hosts archive.ubuntu.com >/dev/null || { echo "libguestfs appliance cannot resolve DNS"; ip -4 addr; ip route; cat /etc/resolv.conf; exit 1; }'
        --run-command "export HOME=/root && chmod +x /opt/provision/download-$TYPE-tools.sh && /opt/provision/download-tools.sh"
        --run-command 'rm -rf /opt/provision'
    )
fi

ARGS+=(
    --run-command 'cloud-init clean --logs --seed'
    --truncate /etc/machine-id
    --run-command 'rm -f /var/lib/dbus/machine-id /etc/ssh/ssh_host_*'
    --run-command 'apt-get -y autoremove --purge && apt-get -y clean'
    --run-command 'rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/*'
    --run-command 'rm -f /root/.bash_history /home/*/.bash_history /home/*/.ssh/known_hosts'
)

export XDG_RUNTIME_DIR="$(mktemp -d)"
trap 'rm -rf "$XDG_RUNTIME_DIR"' EXIT

virt-customize "${ARGS[@]}"

qemu-img convert -p -O raw "$SRC_IMG" "$RAW"
qemu-img convert -p -c -O qcow2 "$SRC_IMG" "$QCOW2"
qemu-img resize "$QCOW2" "$IMAGE_SIZE"

zstd -T0 -3 --long=27 -f "$RAW" -o "$OUT_DIR/image-$TYPE-$ARCH.img.zst"
rm -f "$SRC_IMG"

qemu-img info "$RAW" | grep -E 'file format|virtual size|disk size'
qemu-img info "$QCOW2" | grep -E 'file format|virtual size|disk size'

(cd "$OUT_DIR" && sha256sum "image-$TYPE-${ARCH}.img.zst" "image-$TYPE-${ARCH}.qcow2" >"SHA256SUMS-${ARCH}")

echo "::group::result"
ls -lh "$OUT_DIR"
cat "$OUT_DIR/SHA256SUMS-${ARCH}"
echo "::endgroup::"
