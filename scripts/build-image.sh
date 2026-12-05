#!/usr/bin/env bash
set -euo pipefail

: "${ARCH:=arm64}"
: "${RELEASE:=resolute}"
: "${IMAGE_SIZE:=8G}"
: "${OUT:=dist}"
: "${WORK:=work}"

BASE_URL="https://cloud-images.ubuntu.com/${RELEASE}/current"
BASE_IMG="${RELEASE}-server-cloudimg-${ARCH}.img"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="$REPO_ROOT/$OUT"
WORK_DIR="$REPO_ROOT/$WORK"
QCOW2="$OUT_DIR/image.qcow2"
BUILD_EPOCH="$(date +%s)"

mkdir -p "$OUT_DIR" "$WORK_DIR"
cd "$WORK_DIR"

echo "::group::download ${BASE_IMG}"
if [[ ! -f "$BASE_IMG" ]]; then
    curl -fLO --progress-bar "${BASE_URL}/${BASE_IMG}"
fi

curl -fsSL "${BASE_URL}/SHA256SUMS" -o SHA256SUMS
grep "$BASE_IMG" SHA256SUMS | sha256sum -c -
echo "::endgroup::"

cp "$BASE_IMG" "$OUT_DIR/image.img"
IMG="$OUT_DIR/image.img"
qemu-img resize "$IMG" "$IMAGE_SIZE"

ARGS=(
    -a "$IMG"
    --run-command 'growpart /dev/sda 1'
    --run-command 'resize2fs /dev/sda1'
)

if [[ -f "$REPO_ROOT/scripts/download-tools.sh" ]]; then
    ARGS+=(
        --mkdir "/opt/provision"
        --copy-in "$REPO_ROOT/scripts/download-tools.sh:/opt/provision/"
        --run-command "date -u -s @${BUILD_EPOCH}"
        --run-command 'export HOME=/root && chmod +x /opt/provision/download-tools.sh && /opt/provision/download-tools.sh'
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

echo "virt-customize" "${ARGS[@]}"
virt-customize "${ARGS[@]}"

qemu-img convert -p -c -O qcow2 "$IMG" "$QCOW2"
qemu-img resize "$QCOW2" "$IMAGE_SIZE"

zstd -T0 -3 --long=27 -f "$IMG" -o "$OUT_DIR/image.img.zst"
rm -f "$IMG"

virt-inspector -a "$QCOW2" >"$WORK_DIR/inspector.xml"
virt-df -a "$QCOW2" -h
virt-cat -a "$QCOW2" /etc/hostname

(cd "$OUT_DIR" && sha256sum image.qcow2 image.img.zst >SHA256SUMS)

echo "::group::result"
ls -lh "$OUT_DIR"
cat "$OUT_DIR/SHA256SUMS"
echo "::endgroup::"
