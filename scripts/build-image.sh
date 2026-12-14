#!/usr/bin/env bash
set -euo pipefail

: "${ARCH:=arm64}"
: "${RELEASE:=resolute}"
: "${IMAGE_SIZE:=8G}"
: "${TYPE:=base}"
: "${OUT:=dist}"
: "${WORK:=work}"
: "${GITHUB_TOKEN:=}"
: "${BASE_IMAGE:=}"
: "${MISE_VERSION:=2026.12.7}"

UBUNTU_BASE_IMAGE_URL="https://cloud-images.ubuntu.com/${RELEASE}/current"
UBUNTU_BASE_IMAGE="${RELEASE}-server-cloudimg-${ARCH}.img"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="$REPO_ROOT/$OUT"
WORK_DIR="$REPO_ROOT/$WORK"
IMAGE_QCOW2="$OUT_DIR/image-$TYPE-$ARCH.qcow2"
IMAGE_ZST="$OUT_DIR/image-$TYPE-$ARCH.img.zst"
RAW="$WORK_DIR/image-$TYPE-$ARCH.raw"
MOUNT="$WORK_DIR/image-$TYPE-$ARCH.mnt"
MISE_TARBALL="$WORK_DIR/mise.tar.gz"

case "$ARCH" in
amd64) MISE_ARCH=x64 ;;
arm64) MISE_ARCH=arm64 ;;
esac

if [[ -n "$BASE_IMAGE" && "$BASE_IMAGE" != /* ]]; then
	BASE_IMAGE="$REPO_ROOT/$BASE_IMAGE"
fi

mkdir -p "$OUT_DIR" "$WORK_DIR"

if [[ -f /opt/proxy.pem ]]; then
	install -m 0644 /opt/proxy.pem /usr/local/share/ca-certificates/local-proxy.crt
	update-ca-certificates >/dev/null 2>&1 || true
	export SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt
	export CURL_CA_BUNDLE=/etc/ssl/certs/ca-certificates.crt
fi

LOOP=""
cleanup() {
	set +e
	for dir in "$MOUNT/dev/pts" "$MOUNT/dev" "$MOUNT/sys" "$MOUNT/proc" "$MOUNT"; do
		mountpoint -q "$dir" && umount -R "$dir"
	done
	[[ -n "$LOOP" ]] && losetup -d "$LOOP"
}
trap cleanup EXIT

fetch() {
	local url="$1" out="$2"
	[[ -f "$out" ]] && return
	echo "::group::download $(basename "$out")"
	curl -fL --progress-bar --retry 5 -o "$out" "$url"
	echo "::endgroup::"
}

pids=()
fetch "https://github.com/jdx/mise/releases/download/v${MISE_VERSION}/mise-v${MISE_VERSION}-linux-${MISE_ARCH}.tar.gz" "$MISE_TARBALL" &
pids+=($!)

if [[ -z "$BASE_IMAGE" ]]; then
	fetch "$UBUNTU_BASE_IMAGE_URL/$UBUNTU_BASE_IMAGE" "$WORK_DIR/$UBUNTU_BASE_IMAGE" &
	pids+=($!)
fi

for pid in "${pids[@]}"; do
	wait "$pid"
done

OBJECT_IMAGE="${BASE_IMAGE:-$WORK_DIR/$UBUNTU_BASE_IMAGE}"
COMMIT="$(git -C "$REPO_ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"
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
dev="$(cat "/sys/class/block/$(basename "$PART")/dev")"
mknod "$PART" b "${dev%%:*}" "${dev##*:}"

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
mount --bind /dev "$MOUNT/dev"
mount --bind /dev/pts "$MOUNT/dev/pts"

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

install -d "$MOUNT/opt/provision/tasks"
cp "$REPO_ROOT/mise.toml" "$REPO_ROOT/mise.base.toml" "$REPO_ROOT/mise.red.toml" "$MOUNT/opt/provision/"
cp "$REPO_ROOT/scripts/provision.sh" "$MOUNT/opt/provision/"
cp "$MISE_TARBALL" "$MOUNT/opt/provision/"
cp "$REPO_ROOT"/tasks/*.sh "$MOUNT/opt/provision/tasks/"

if [[ -n "$GITHUB_TOKEN" ]]; then
	printf 'export GITHUB_TOKEN=%q\n' "$GITHUB_TOKEN" >"$MOUNT/opt/provision/github-token.env"
	chmod 600 "$MOUNT/opt/provision/github-token.env"
fi

PROXY_CA_INSTALLED=0
if [[ -f /opt/proxy.pem ]]; then
	install -m 0644 /opt/proxy.pem "$MOUNT/usr/local/share/ca-certificates/local-proxy.crt"
	chroot "$MOUNT" update-ca-certificates >/dev/null 2>&1 || true
	PROXY_CA_INSTALLED=1
fi

echo "::group::provision $TYPE $ARCH"
CHROOT_ENV=(
	MISE_ENV="$TYPE"
	IMAGE_TYPE="$TYPE"
	IMAGE_ARCH="$ARCH"
	IMAGE_COMMIT="$COMMIT"
	IMAGE_BUILT_AT="$BUILT_AT"
)
if [[ "$PROXY_CA_INSTALLED" == 1 ]]; then
	CHROOT_ENV+=(
		SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt
		CURL_CA_BUNDLE=/etc/ssl/certs/ca-certificates.crt
		REQUESTS_CA_BUNDLE=/etc/ssl/certs/ca-certificates.crt
		GIT_SSL_CAINFO=/etc/ssl/certs/ca-certificates.crt
	)
fi
chroot "$MOUNT" /usr/bin/env "${CHROOT_ENV[@]}" /bin/bash /opt/provision/provision.sh
echo "::endgroup::"

if [[ "$PROXY_CA_INSTALLED" == 1 ]]; then
	rm -f "$MOUNT/usr/local/share/ca-certificates/local-proxy.crt"
	chroot "$MOUNT" update-ca-certificates --fresh >/dev/null 2>&1 || true
fi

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
