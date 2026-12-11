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
: "${SOURCE_IMAGE:=}"
: "${KEEP_RAW:=0}"
: "${GITHUB_TOKEN:=}"

BASE_URL="https://cloud-images.ubuntu.com/${RELEASE}/current"
BASE_IMG="${RELEASE}-server-cloudimg-${ARCH}.img"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="$REPO_ROOT/$OUT"
WORK_DIR="$REPO_ROOT/$WORK"
QCOW2="$OUT_DIR/image-$TYPE-$ARCH.qcow2"
RAW="$OUT_DIR/image-$TYPE-$ARCH.img"
SRC_IMG="$WORK_DIR/image-$TYPE-$ARCH.qcow2"
TOOL_SCRIPT="$REPO_ROOT/scripts/download-$TYPE-tools.sh"
BUILD_EPOCH="$(date +%s)"
GITHUB_ENV_FILE=""

mkdir -p "$OUT_DIR" "$WORK_DIR"
cd "$WORK_DIR"

if [[ "$TYPE" == "base" ]]; then
    rm -f "$OUT_DIR/SHA256SUMS"
fi

if [[ -n "$SOURCE_IMAGE" ]]; then
    if [[ "$SOURCE_IMAGE" != /* ]]; then
        SOURCE_IMAGE="$REPO_ROOT/$SOURCE_IMAGE"
    fi
    if [[ ! -f "$SOURCE_IMAGE" ]]; then
        echo "source image not found: $SOURCE_IMAGE" >&2
        exit 1
    fi
    echo "::group::use source image ${SOURCE_IMAGE}"
    cp "$SOURCE_IMAGE" "$SRC_IMG"
    echo "::endgroup::"
else
    echo "::group::download ${BASE_IMG}"
    if [[ ! -f "$BASE_IMG" ]]; then
        curl -fsSLO --retry 3 --retry-delay 2 "${BASE_URL}/${BASE_IMG}"
    fi

    if [[ ! -f SHA256SUMS ]]; then
        curl -fsSL --retry 3 --retry-delay 2 "${BASE_URL}/SHA256SUMS" -o SHA256SUMS
    fi
    grep "$BASE_IMG" SHA256SUMS | sha256sum -c -
    echo "::endgroup::"

    cp "$BASE_IMG" "$SRC_IMG"
fi

qemu-img resize "$SRC_IMG" "$IMAGE_SIZE"

ARGS=(
    -a "$SRC_IMG"
    --smp "$SMP"
    --run-command 'growpart /dev/sda 1'
    --run-command 'resize2fs /dev/sda1'
    --run-command "printf 'Acquire::Retries \"10\";\nAcquire::ForceIPv4 \"true\";\nAcquire::http::Pipeline-Depth \"0\";\nAcquire::http::No-Cache \"true\";\nAcquire::http::Timeout \"60\";\n' > /etc/apt/apt.conf.d/80-retries"
)

if [[ "$INSTALL_TOOLS" == "1" && -f "$TOOL_SCRIPT" ]]; then
    TOKEN_ARGS=()
    if [[ -n "$GITHUB_TOKEN" ]]; then
        GITHUB_ENV_FILE="$WORK_DIR/github-token.env"
        printf 'export GITHUB_TOKEN=%q\n' "$GITHUB_TOKEN" >"$GITHUB_ENV_FILE"
        chmod 600 "$GITHUB_ENV_FILE"
        TOKEN_ARGS=(--copy-in "$GITHUB_ENV_FILE:/opt/provision/")
    fi

    CACHE_ARGS=()
    if [[ -f "$WORK_DIR/burp.jar" ]]; then
        CACHE_ARGS=(--copy-in "$WORK_DIR/burp.jar:/opt/provision/")
    fi

    PROXY_ARGS=()
    PROXY_RUN=()
    PROXY_CLEAN=()
    if [[ -f "$WORK_DIR/proxy.pem" ]]; then
        PROXY_ARGS+=(--copy-in "$WORK_DIR/proxy.pem:/opt/provision/")
        PROXY_RUN+=(--run-command 'install -m 0644 /opt/provision/proxy.pem /usr/local/share/ca-certificates/local-proxy.crt && update-ca-certificates')
        PROXY_CLEAN+=(--run-command 'rm -f /usr/local/share/ca-certificates/local-proxy.crt && update-ca-certificates --fresh >/dev/null')
    fi
    if [[ -f "$WORK_DIR/proxy.env" ]]; then
        PROXY_ARGS+=(--copy-in "$WORK_DIR/proxy.env:/opt/provision/")
    fi

    ARGS+=(
        --mkdir "/opt/provision"
        --copy-in "$TOOL_SCRIPT:/opt/provision/"
        "${TOKEN_ARGS[@]}"
        "${CACHE_ARGS[@]}"
        "${PROXY_ARGS[@]}"
        "${PROXY_RUN[@]}"
        --run-command "date -u -s @${BUILD_EPOCH}"
        --run-command 'getent hosts archive.ubuntu.com >/dev/null || { echo "libguestfs appliance cannot resolve DNS"; ip -4 addr; ip route; cat /etc/resolv.conf; exit 1; }'
        --run-command "if [ -f /opt/provision/proxy.env ]; then . /opt/provision/proxy.env; fi; if [ -f /opt/provision/github-token.env ]; then . /opt/provision/github-token.env; fi; export HOME=/root && chmod +x /opt/provision/download-$TYPE-tools.sh && /opt/provision/download-$TYPE-tools.sh"
        "${PROXY_CLEAN[@]}"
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
trap 'rm -rf "$XDG_RUNTIME_DIR"; [ -n "$GITHUB_ENV_FILE" ] && rm -f "$GITHUB_ENV_FILE"' EXIT

virt-customize "${ARGS[@]}"

qemu-img convert -p -O raw "$SRC_IMG" "$RAW"
qemu-img convert -p -c -O qcow2 "$SRC_IMG" "$QCOW2"
qemu-img resize "$QCOW2" "$IMAGE_SIZE"

zstd -T0 -3 --long=27 -f "$RAW" -o "$OUT_DIR/image-$TYPE-$ARCH.img.zst"
rm -f "$SRC_IMG"

qemu-img info "$RAW" | grep -E 'file format|virtual size|disk size'
qemu-img info "$QCOW2" | grep -E 'file format|virtual size|disk size'

if [[ "$KEEP_RAW" != "1" ]]; then
    rm -f "$RAW"
fi

(
    cd "$OUT_DIR"
    touch SHA256SUMS
    grep -v -F -e "  image-$TYPE-${ARCH}.img.zst" -e "  image-$TYPE-${ARCH}.qcow2" \
        SHA256SUMS >SHA256SUMS.tmp || true
    mv SHA256SUMS.tmp SHA256SUMS
    sha256sum "image-$TYPE-${ARCH}.img.zst" "image-$TYPE-${ARCH}.qcow2" >>"SHA256SUMS"
)

echo "::group::result"
ls -lh "$OUT_DIR"
cat "$OUT_DIR/SHA256SUMS"
echo "::endgroup::"
