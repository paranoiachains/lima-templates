#!/usr/bin/env bash
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive

case "$(uname -m)" in
	x86_64) HOST_ARCH="amd64" ;;
	aarch64 | arm64) HOST_ARCH="arm64" ;;
	*) HOST_ARCH="$(uname -m)" ;;
esac

: "${ARCH:=$HOST_ARCH}"
: "${RELEASE:=resolute}"
: "${IMAGE_SIZE:=8G}"
: "${TYPE:=base}"
: "${OUT:=dist}"
: "${WORK:=work}"
: "${GITHUB_TOKEN:=}"
: "${BASE_IMAGE:=}"

if [[ "$ARCH" != "$HOST_ARCH" ]]; then
	echo "ARCH=$ARCH does not match host architecture ($HOST_ARCH)" >&2
	exit 1
fi

UBUNTU_BASE_IMAGE_URL="https://cloud-images.ubuntu.com/${RELEASE}/current"
UBUNTU_BASE_IMAGE="${RELEASE}-server-cloudimg-${ARCH}.img"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="$REPO_ROOT/$OUT"
WORK_DIR="$REPO_ROOT/$WORK"
IMAGE_QCOW2="$OUT_DIR/image-$TYPE-$ARCH.qcow2"
IMAGE_ZST="$OUT_DIR/image-$TYPE-$ARCH.img.zst"
RAW="$WORK_DIR/image-$TYPE-$ARCH.raw"
MOUNT="$WORK_DIR/image-$TYPE-$ARCH.mnt"

apt-get update &&
    apt-get install -y --no-install-recommends \
        ca-certificates \
        cloud-guest-utils \
        curl \
        e2fsprogs \
        git \
        qemu-utils \
        util-linux \
        zstd

if [[ -n "$BASE_IMAGE" && "$BASE_IMAGE" != /* ]]; then
    BASE_IMAGE="$REPO_ROOT/$BASE_IMAGE"
fi

mkdir -p "$OUT_DIR" "$WORK_DIR"

LOOP=""
cleanup() {
    for dir in "$MOUNT/dev" "$MOUNT/sys" "$MOUNT/proc" "$MOUNT"; do
        mountpoint -q "$dir" && umount -R "$dir" || true
    done
    if [[ -n "$LOOP" ]]; then losetup -d "$LOOP" || true; fi
}
trap cleanup EXIT

fetch() {
    local url="$1" out="$2"
    [[ -f "$out" ]] && return
    echo "::group::download $(basename "$out")"
    curl -fL --progress-bar --retry 5 -o "$out" "$url"
    echo "::endgroup::"
}

if [[ -z "$BASE_IMAGE" ]]; then
    fetch "$UBUNTU_BASE_IMAGE_URL/$UBUNTU_BASE_IMAGE" "$WORK_DIR/$UBUNTU_BASE_IMAGE"
fi

OBJECT_IMAGE="${BASE_IMAGE:-$WORK_DIR/$UBUNTU_BASE_IMAGE}"
COMMIT="$(git -C "$REPO_ROOT" -c safe.directory="$REPO_ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"
BUILT_AT="$(date -u +%FT%TZ)"

echo "::group::create $IMAGE_SIZE image"
qemu-img convert -p -m 16 -O raw "$OBJECT_IMAGE" "$RAW"
truncate -s "$IMAGE_SIZE" "$RAW"
echo "::endgroup::"

echo "::group::prepare root filesystem"
LOOP="$(losetup -Pf --show "$RAW")"
growpart "$LOOP" 1
partx -u "$LOOP" 2>/dev/null || true

PART="${LOOP}p1"
rm -f "$PART"
udevadm settle 2>/dev/null || true
if [[ ! -b "$PART" ]]; then
    dev="$(cat "/sys/class/block/$(basename "$PART")/dev")"
    mknod "$PART" b "${dev%%:*}" "${dev##*:}"
fi

rc=0
e2fsck -f -y "$PART" || rc=$?
if ((rc > 2)); then
    exit "$rc"
fi
resize2fs "$PART"
echo "::endgroup::"

mkdir -p "$MOUNT"
mount "$PART" "$MOUNT"
mount -t proc proc "$MOUNT/proc"
mount -t sysfs sysfs "$MOUNT/sys"
mount --rbind /dev "$MOUNT/dev"

RESOLV_LINK=""
RESOLV_BACKUP=""
if [[ -L "$MOUNT/etc/resolv.conf" ]]; then
    RESOLV_LINK="$(readlink "$MOUNT/etc/resolv.conf")"
    rm -f "$MOUNT/etc/resolv.conf"
elif [[ -f "$MOUNT/etc/resolv.conf" ]]; then
    RESOLV_BACKUP="$WORK_DIR/resolv.conf.$TYPE-$ARCH"
    cp "$MOUNT/etc/resolv.conf" "$RESOLV_BACKUP"
    rm -f "$MOUNT/etc/resolv.conf"
fi
cp /etc/resolv.conf "$MOUNT/etc/resolv.conf"
printf '#!/bin/sh\nexit 101\n' >"$MOUNT/usr/sbin/policy-rc.d"
chmod 0755 "$MOUNT/usr/sbin/policy-rc.d"

PROVISION_DIR="/home/keira/.local/opt/provision"
install -d "$MOUNT$PROVISION_DIR/tasks"
cp "$REPO_ROOT/mise.toml" "$REPO_ROOT/mise.base.toml" "$REPO_ROOT/mise.red.toml" "$MOUNT$PROVISION_DIR/"
cp "$REPO_ROOT/scripts/provision.sh" "$MOUNT$PROVISION_DIR/"
cp "$REPO_ROOT"/tasks/*.sh "$MOUNT$PROVISION_DIR/tasks/"

if [[ -n "$GITHUB_TOKEN" ]]; then
    printf 'export GITHUB_TOKEN=%q\n' "$GITHUB_TOKEN" >"$MOUNT$PROVISION_DIR/github-token.env"
    chmod 600 "$MOUNT$PROVISION_DIR/github-token.env"
fi

echo "::group::provision $TYPE $ARCH"
CHROOT_ENV=(
    MISE_ENV="$TYPE"
    IMAGE_TYPE="$TYPE"
    IMAGE_ARCH="$ARCH"
    IMAGE_COMMIT="$COMMIT"
    IMAGE_BUILT_AT="$BUILT_AT"
)
chroot "$MOUNT" /usr/bin/env "${CHROOT_ENV[@]}" /bin/bash "$PROVISION_DIR/provision.sh"
echo "::endgroup::"

rm -f "$MOUNT$PROVISION_DIR/github-token.env"

rm -f "$MOUNT/etc/resolv.conf"
if [[ -n "$RESOLV_LINK" ]]; then
    ln -s "$RESOLV_LINK" "$MOUNT/etc/resolv.conf"
elif [[ -n "$RESOLV_BACKUP" ]]; then
    cp "$RESOLV_BACKUP" "$MOUNT/etc/resolv.conf"
    rm -f "$RESOLV_BACKUP"
fi

rm -f "$MOUNT/usr/sbin/policy-rc.d"

cleanup
trap - EXIT

echo "::group::compress qcow2"
qemu-img convert -p -m 16 -c -o compression_type=zstd -O qcow2 "$RAW" "$IMAGE_QCOW2"
echo "::endgroup::"

echo "::group::compress raw"
zstd -T0 -3 --long=27 -f "$RAW" -o "$IMAGE_ZST"
echo "::endgroup::"

rm -f "$RAW"

echo "::group::result"
qemu-img info "$IMAGE_QCOW2" | grep -E 'file format|virtual size|disk size'
ls -lh "$OUT_DIR"
echo "::endgroup::"
