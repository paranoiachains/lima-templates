#!/usr/bin/env bash
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"
export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$PATH"

for bin in curl tar jq; do
    if ! command -v "$bin" >/dev/null 2>&1; then
        echo "required binary not found: $bin" >&2
        exit 1
    fi
done

case "$(uname -s)" in
Linux) target="unknown-linux-gnu" ;;
Darwin) target="apple-darwin" ;;
*)
    echo "unsupported OS: $(uname -s)" >&2
    exit 1
    ;;
esac

case "$(uname -m)" in
x86_64 | amd64) arch="x86_64" ;;
aarch64 | arm64) arch="aarch64" ;;
*)
    echo "unsupported architecture: $(uname -m)" >&2
    exit 1
    ;;
esac

BIN_DIR="${BIN_DIR:-/usr/local/bin}"
OPT_DIR="${OPT_DIR:-/opt}"

if [[ "$(id -u)" -ne 0 ]] && ! command -v sudo >/dev/null 2>&1; then
    echo "sudo is required to install tools system-wide" >&2
    exit 1
fi

as_root() {
    if [[ "$(id -u)" -eq 0 ]]; then
        "$@"
    else
        sudo "$@"
    fi
}

install_bin() {
    local src=$1
    local name=${2:-$(basename "$src")}
    as_root install -d -m 0755 "$BIN_DIR"
    as_root install -m 0755 "$src" "$BIN_DIR/$name"
}

link_bin() {
    local target=$1
    local name=${2:-$(basename "$target")}
    as_root install -d -m 0755 "$BIN_DIR"
    as_root ln -sfn "$target" "$BIN_DIR/$name"
}

gh_curl() {
    local args=(-fsSL --http1.1 --connect-timeout 20
        --retry 10 --retry-delay 3 --retry-all-errors
        -H "Accept: application/vnd.github+json"
        -H "X-GitHub-Api-Version: 2022-11-28")
    if [[ -n "${GITHUB_TOKEN:-}" ]]; then
        args+=(-H "Authorization: Bearer ${GITHUB_TOKEN}")
    fi
    curl "${args[@]}" "$@"
}

apt() {
    apt-get update
    apt-get install -y \
        nmap git default-jre libxext6 libxrender1 libxtst6 \
        libxi6 python3 socat bind9-dnsutils ltrace valgrind \
        tk-dev libgdbm-dev uuid-dev gettext
}

kubectl() {
    kubectl_bin="$BIN_DIR/kubectl"

    if type -P kubectl >/dev/null 2>&1; then
        echo "kubectl already installed"
        return
    fi

    kubectl_version=$(curl -fsSL https://dl.k8s.io/release/stable.txt)
    case "$(uname -s)" in
    Linux) kubectl_os=linux ;;
    Darwin) kubectl_os=darwin ;;
    *)
        echo "unsupported OS: $(uname -s)" >&2
        return 1
        ;;
    esac

    case "$(uname -m)" in
    x86_64 | amd64) kubectl_arch=amd64 ;;
    aarch64 | arm64) kubectl_arch=arm64 ;;
    *)
        echo "unsupported architecture: $(uname -m)" >&2
        return 1
        ;;
    esac

    kubectl_url="https://dl.k8s.io/release/${kubectl_version}/bin/${kubectl_os}/${kubectl_arch}/kubectl"

    tmpdir=$(mktemp -d)
    trap 'rm -rf "$tmpdir"' EXIT

    echo "installing kubectl ${kubectl_version} (${kubectl_arch}, ${kubectl_os})..."
    curl -fL --http1.1 --connect-timeout 20 --retry 10 \
        --retry-delay 3 --retry-all-errors -o "$tmpdir/kubectl" "$kubectl_url"
    curl -fsSL --http1.1 --connect-timeout 20 --retry 10 \
        --retry-delay 3 --retry-all-errors -o "$tmpdir/kubectl.sha256" "${kubectl_url}.sha256"

    checksum=$(cat "$tmpdir/kubectl.sha256")
    if command -v sha256sum >/dev/null 2>&1; then
        echo "$checksum  $tmpdir/kubectl" | sha256sum --check
    else
        echo "$checksum  $tmpdir/kubectl" | shasum -a 256 --check
    fi

    install_bin "$tmpdir/kubectl" kubectl

    echo "kubectl installed!"
    "$kubectl_bin" version --client
}

burp_suite() {
    if ! command -v java >/dev/null 2>&1; then
        as_root apt-get update
        as_root apt-get install -y openjdk-21-jre
    fi

    if [[ -f /opt/burpsuite/burp.jar ]]; then
        echo "burpsuite already installed"
        return
    fi

    as_root install -d -m 0755 /opt/burpsuite

    tmpdir=$(mktemp -d)
    trap 'rm -rf "$tmpdir"' EXIT

    if [[ -f /opt/provision/burp.jar ]]; then
        echo "using cached burpsuite jar from /opt/provision..."
        jar=/opt/provision/burp.jar
    else
        echo "installing burpsuite jar..."
        jar="$tmpdir/burp.jar"
        curl -fL --http1.1 --retry 10 --retry-delay 3 --retry-all-errors \
            -o "$jar" \
            "https://portswigger.net/burp/releases/download?product=desktop&type=jar"
    fi
    as_root install -m 0644 "$jar" /opt/burpsuite/burp.jar

    cat >"$tmpdir/burpsuite" <<'EOF'
#!/bin/sh
export _JAVA_AWT_WM_NONREPARENTING=1
exec java -Dsun.java2d.uiScale=2 -jar /opt/burpsuite/burp.jar "$@"
EOF
    chmod 0755 "$tmpdir/burpsuite"
    as_root install -m 0755 "$tmpdir/burpsuite" /usr/local/bin/burpsuite

    echo "burpsuite installed!"
}

freerdp() {
    as_root apt-get update && as_root apt-get install -y freerdp-x11
}

openvpn() {
    as_root apt-get update && as_root apt-get install -y openvpn
}

ldap-utils() {
    as_root apt-get update && as_root apt-get install -y ldap-utils
}

pdtm() {
    export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$PATH"
    export PATH="$HOME/.pdtm/go/bin:$PATH"
    export SHELL="${SHELL:-/bin/bash}"
    mkdir -p "$HOME/.local/bin"

    if ! type -P pdtm >/dev/null 2>&1; then
        release_json=$(gh_curl \
            https://api.github.com/repos/projectdiscovery/pdtm/releases/latest)

        version=$(jq -r '.tag_name | sub("^v"; "")' <<<"$release_json")
        case "$(uname -m)" in
        x86_64 | amd64) asset="pdtm_${version}_linux_amd64.zip" ;;
        aarch64 | arm64) asset="pdtm_${version}_linux_arm64.zip" ;;
        *)
            echo "unsupported architecture: $(uname -m)" >&2
            exit 1
            ;;
        esac

        url=$(jq -r --arg asset "$asset" \
            '[.assets[] | select(.name == $asset) | .browser_download_url][0] // empty' \
            <<<"$release_json")
        if [[ -z "$url" ]]; then
            echo "no pdtm asset found for $asset" >&2
            exit 1
        fi

        tmpdir=$(mktemp -d)
        trap 'rm -rf "$tmpdir"' EXIT

        curl -fL --http1.1 --connect-timeout 20 --retry 10 \
            --retry-delay 3 --retry-all-errors -o "$tmpdir/pdtm.zip" "$url"
        unzip -q "$tmpdir/pdtm.zip" -d "$tmpdir"

        pdtm_binary=$(find "$tmpdir" -type f -name pdtm -print -quit)
        if [[ -z "$pdtm_binary" ]]; then
            echo "could not find the pdtm binary in the archive" >&2
            exit 1
        fi

        install_bin "$pdtm_binary"
    fi

    mkdir -p "$HOME/.config/zsh"
    grep -qF '.pdtm/go/bin' "$HOME/.config/zsh/exports.zsh" 2>/dev/null ||
        echo 'export PATH="$PATH:$HOME/.pdtm/go/bin"' >>"$HOME/.config/zsh/exports.zsh"

    "$BIN_DIR/pdtm" -ia
}

ffuf() {
    export PATH="$HOME/.go/bin:$PATH"

    if ! command -v go >/dev/null 2>&1; then
        echo "go isn't installed, skipping ffuf..." >&2
        return 0
    fi

    tempdir="$(mktemp -d)"
    trap 'rm -rf "$tempdir"' EXIT

    git clone --depth 1 https://github.com/ffuf/ffuf "$tempdir"

    sed -i 's#Fuzz Faster U Fool#Mozilla/5.0 (Macintosh; Intel Mac OS X 10.15; rv:138.0) Gecko/20100101 Firefox/138.0#g' \
        "$tempdir/pkg/runner/simple.go"

    grep -q 'Mozilla/5.0' "$tempdir/pkg/runner/simple.go" || {
        echo "ffuf UA patch failed" >&2
        exit 1
    }

    (cd "$tempdir" && go build -o ffuf)
    install_bin "$tempdir/ffuf"

    "$BIN_DIR/ffuf" -V
}

feroxbuster() {
    if ! type -P feroxbuster >/dev/null 2>&1; then
        release_json=$(gh_curl \
            https://api.github.com/repos/epi052/feroxbuster/releases/latest)

        case "$(uname -m)" in
        x86_64 | amd64) asset="x86_64-linux-feroxbuster.tar.gz" ;;
        aarch64 | arm64) asset="aarch64-linux-feroxbuster.zip" ;;
        *)
            echo "unsupported architecture: $(uname -m)" >&2
            exit 1
            ;;
        esac

        url=$(jq -r --arg asset "$asset" \
            '[.assets[] | select(.name == $asset) | .browser_download_url][0] // empty' \
            <<<"$release_json")
        if [[ -z "$url" ]]; then
            echo "no feroxbuster asset found for $asset" >&2
            exit 1
        fi

        tmpdir=$(mktemp -d)
        trap 'rm -rf "$tmpdir"' EXIT

        archive="$tmpdir/feroxbuster-archive"
        curl -fL --http1.1 --connect-timeout 20 --retry 10 \
            --retry-delay 3 --retry-all-errors -o "$archive" "$url"
        case "$asset" in
        *.tar.gz) tar -xzf "$archive" -C "$tmpdir" ;;
        *.zip) unzip -q "$archive" -d "$tmpdir" ;;
        esac

        ferox_binary=$(find "$tmpdir" -type f -name feroxbuster -print -quit)
        if [[ -z "$ferox_binary" ]]; then
            echo "could not find the feroxbuster binary in the archive" >&2
            exit 1
        fi

        install_bin "$ferox_binary"
    fi

    "$BIN_DIR/feroxbuster" --version
}

nxc() {
    if ! command -v uv >/dev/null 2>&1; then
        echo "uv isn't installed, skipping nxc/impacket..." >&2
        return 0
    fi

    if ! type -P netexec >/dev/null 2>&1 && ! type -P nxc >/dev/null 2>&1; then
        temp=$(mktemp -d)
        trap 'rm -rf $temp' EXIT

        git clone https://github.com/Pennyw0rth/NetExec --depth=1 $temp/nxc
        uv --system-certs tool install $temp/nxc
    fi
}

impacket() {
    if ! command -v uv >/dev/null 2>&1; then
        echo "uv isn't installed, skipping nxc/impacket..." >&2
        return 0
    fi

    if ! type -P secretsdump.py >/dev/null 2>&1; then
        uv --system-certs tool install impacket
    fi
}

seclists() {
    mkdir -p "$HOME/wordlists"

    if [[ ! -d "$HOME/wordlists/seclists/.git" ]]; then
        git clone --depth 1 \
            https://github.com/danielmiessler/SecLists.git \
            "$HOME/wordlists/seclists"
    fi
}

radare2() {
    if ! command -v uv >/dev/null 2>&1; then
        echo "uv isn't installed, skipping r2env/radare2..." >&2
        return 0
    fi

    if ! r2env --version >/dev/null 2>&1; then
        uv --system-certs tool install --force --with wget r2env
    fi

    [ -d "$HOME/.r2env" ] || r2env init

    mkdir -p "$HOME/.config/zsh"
    echo 'export PATH="$PATH:$HOME/.r2env/bin"' >>"$HOME/.config/zsh/exports.zsh"

    if [ ! -x "$HOME/.r2env/versions/radare2@git/bin/r2" ]; then
        r2env add radare2@git
    fi
}

kubectl
burp_suite
freerdp
openvpn
pdtm
ffuf
feroxbuster
nxc
impacket
radare2
seclists
ldap-utils
