#!/usr/bin/env bash
set -euo pipefail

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
CARGO_HOME="${CARGO_HOME:-$OPT_DIR/cargo}"
RUSTUP_HOME="${RUSTUP_HOME:-$OPT_DIR/rustup}"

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
    local args=(-fsSL --retry 3 --retry-delay 2
        -H "Accept: application/vnd.github+json"
        -H "X-GitHub-Api-Version: 2022-11-28")
    if [[ -n "${GITHUB_TOKEN:-}" ]]; then
        args+=(-H "Authorization: Bearer ${GITHUB_TOKEN}")
    fi
    curl "${args[@]}" "$@"
}

apt() {
    export DEBIAN_FRONTEND=noninteractive
    apt-get update
    apt-get install -y pkg-config cmake ninja-build \
        python3-dev libssl-dev libffi-dev zlib1g-dev \
        zip unzip p7zip-full rsync
}

zsh() {
    if type -P zsh >/dev/null 2>&1; then
        echo "zsh already installed"
        return
    fi

    echo "installing zsh..."

    case "$target" in
    unknown-linux-gnu)
        if ! command -v apt-get >/dev/null 2>&1; then
            echo "apt-get is required to install zsh" >&2
            exit 1
        fi
        as_root env DEBIAN_FRONTEND=noninteractive apt-get update -qq
        as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends zsh
        ;;
    apple-darwin)
        if ! command -v brew >/dev/null 2>&1; then
            echo "Homebrew is required to install zsh" >&2
            exit 1
        fi
        brew install zsh
        ;;
    esac

    echo "zsh installed!"
    "$(type -P zsh)" --version
}

ripgrep() {
    if [[ -x "$BIN_DIR/rg" ]]; then
        echo "ripgrep already installed"
        return
    fi

    release_json=$(gh_curl \
        https://api.github.com/repos/BurntSushi/ripgrep/releases/latest)

    version=$(jq -r '.tag_name' <<<"$release_json")
    suffix="${arch}-${target}.tar.gz"
    url=$(jq -r --arg suffix "$suffix" \
        '[.assets[] | select(.name | endswith($suffix)) | .browser_download_url][0] // empty' \
        <<<"$release_json")

    if [[ -z "$url" ]]; then
        echo "no ripgrep asset found for $suffix" >&2
        exit 1
    fi

    tmpdir=$(mktemp -d)
    trap 'rm -rf "$tmpdir"' exit

    echo "installing ripgrep $version ($arch, $target)..."
    archive="$tmpdir/ripgrep.tar.gz"

    curl -fL --retry 3 -o "$archive" "$url"

    tar -xzf "$archive" -C "$tmpdir"

    rg_binary=$(find "$tmpdir" -type f -name rg -print -quit)
    if [[ -z "$rg_binary" ]]; then
        echo "could not find the rg binary in the archive" >&2
        exit 1
    fi

    install_bin "$rg_binary" rg
    echo "ripgrep installed!"
    "$BIN_DIR/rg" --version
}

rust() {
    if [[ -x "$CARGO_HOME/bin/rustc" ]]; then
        echo "rust already installed"
        return
    fi

    echo "installing rust..."

    tmpdir=$(mktemp -d)
    trap 'rm -rf "$tmpdir"' exit

    rustup_init="$tmpdir/rustup-init.sh"
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs -o "$rustup_init"
    chmod +x "$rustup_init"

    as_root install -d -m 0755 "$RUSTUP_HOME" "$CARGO_HOME"
    as_root env RUSTUP_HOME="$RUSTUP_HOME" CARGO_HOME="$CARGO_HOME" \
        RUSTUP_LOG=error "$rustup_init" -y -q --no-modify-path

    toolchain_dir=$(find "$RUSTUP_HOME/toolchains" -mindepth 1 -maxdepth 1 -type d -print -quit)
    if [[ -z "$toolchain_dir" ]]; then
        echo "could not find the Rust toolchain" >&2
        exit 1
    fi

    for tool_bin in "$toolchain_dir"/bin/*; do
        [[ -e "$tool_bin" ]] || continue
        link_bin "$tool_bin"
    done

    rustup_wrapper="$tmpdir/rustup-wrapper"
    cat >"$rustup_wrapper" <<EOF
#!/bin/sh
export RUSTUP_HOME="$RUSTUP_HOME"
export CARGO_HOME="$CARGO_HOME"
exec "$CARGO_HOME/bin/rustup" "\$@"
EOF
    chmod +x "$rustup_wrapper"
    install_bin "$rustup_wrapper" rustup

    as_root rm -rf "$RUSTUP_HOME/downloads" "$RUSTUP_HOME/tmp"

    echo "rust installed!"
    "$BIN_DIR/rustc" --version
}

go() {
    if [[ -x "$BIN_DIR/go" ]]; then
        echo "go already installed"
        return
    fi

    release_json=$(curl -fsSL "https://go.dev/dl/?mode=json")

    version=$(jq -r '[.[] | select(.stable == true)][0].version' <<<"$release_json")
    case "$target" in
    apple-darwin) go_os="darwin" ;;
    unknown-linux-gnu) go_os="linux" ;;
    esac

    case "$arch" in
    x86_64) go_arch="amd64" ;;
    aarch64) go_arch="arm64" ;;
    esac

    suffix="${go_os}-${go_arch}.tar.gz"
    url=$(jq -r --arg version "$version" --arg suffix "$suffix" '
        [.[] | select(.version == $version) | .files[]
            | select(.filename | endswith($suffix))
            | "https://go.dev/dl/" + .filename][0] // empty
    ' <<<"$release_json")

    if [[ -z "$url" ]]; then
        echo "no go asset found for $suffix" >&2
        exit 1
    fi

    tmpdir=$(mktemp -d)
    trap 'rm -rf "$tmpdir"' exit

    echo "installing go $version ($arch, $target)..."
    archive="$tmpdir/go.tar.gz"

    curl -fL --retry 3 -o "$archive" "$url"

    tar -xzf "$archive" -C "$tmpdir"

    go_binary="$tmpdir/go/bin/go"
    if [[ ! -f "$go_binary" ]]; then
        echo "could not find the go binary in the archive" >&2
        exit 1
    fi

    install_dir="$OPT_DIR/go/$version"
    as_root install -d -m 0755 "$(dirname "$install_dir")"
    if [[ ! -d "$install_dir" ]]; then
        as_root mv "$tmpdir/go" "$install_dir"
    fi

    link_bin "$install_dir/bin/go" go
    link_bin "$install_dir/bin/gofmt" gofmt
    echo "go installed!"
    "$BIN_DIR/go" version
}

neovim() (
    if [[ -x "$BIN_DIR/nvim" ]]; then
        echo "nvim already installed"
        return
    fi

    case "$target" in
    apple-darwin)
        target="macos"
        ;;
    unknown-linux-gnu)
        target="linux"
        ;;
    esac

    if [[ "$arch" == "aarch64" ]]; then
        arch="arm64"
    fi

    case "$target/$arch" in
    macos/arm64 | macos/x86_64 | linux/arm64 | linux/x86_64) ;;
    *)
        echo "unsupported platform: $target/$arch" >&2
        return 1
        ;;
    esac

    release_json=$(gh_curl \
        https://api.github.com/repos/neovim/neovim/releases/tags/nightly) || return 1

    version=$(jq -er '
        .body
        | split("\n")
        | map(select(startswith("NVIM ")))
        | .[0]
        | sub("^NVIM "; "")
    ' <<<"$release_json") || {
        echo "could not retrieve the nightly version" >&2
        return 1
    }

    suffix="nvim-${target}-${arch}.tar.gz"
    url=$(jq -r --arg suffix "$suffix" \
        '[.assets[] | select(.name == $suffix) | .browser_download_url][0] // empty' \
        <<<"$release_json")

    if [[ -z "$url" ]]; then
        echo "no neovim asset found for $suffix" >&2
        return 1
    fi

    tmpdir=$(mktemp -d) || return 1
    trap 'rm -rf "$tmpdir"' EXIT

    echo "installing neovim $version ($arch, $target)..."
    archive="$tmpdir/neovim.tar.gz"

    curl -fL --retry 3 -o "$archive" "$url" || return 1
    tar -xzf "$archive" -C "$tmpdir" || return 1

    nvim_binary=$(find "$tmpdir" -type f -path '*/bin/nvim' -print -quit)
    if [[ -z "$nvim_binary" ]]; then
        echo "could not find the nvim binary in the archive" >&2
        return 1
    fi

    nvim_dir=${nvim_binary%/bin/nvim}
    install_dir="$OPT_DIR/nvim/$version"

    as_root install -d -m 0755 "$(dirname "$install_dir")" || return 1
    if [[ ! -d "$install_dir" ]]; then
        as_root mv "$nvim_dir" "$install_dir" || return 1
    fi

    link_bin "$install_dir/bin/nvim" nvim || return 1
    echo "nvim installed!"
    "$BIN_DIR/nvim" --version
)

fd() {
    if [[ -x "$BIN_DIR/fd" ]]; then
        echo "fd already installed"
        return
    fi

    release_json=$(gh_curl \
        https://api.github.com/repos/sharkdp/fd/releases/latest)

    version=$(jq -r '.tag_name' <<<"$release_json")
    suffix="${arch}-${target}.tar.gz"
    url=$(jq -r --arg suffix "$suffix" \
        '[.assets[] | select(.name | endswith($suffix)) | .browser_download_url][0] // empty' \
        <<<"$release_json")

    if [[ -z "$url" ]]; then
        echo "no fd asset found for $suffix" >&2
        exit 1
    fi

    tmpdir=$(mktemp -d)
    trap 'rm -rf "$tmpdir"' exit

    echo "installing fd $version ($arch, $target)..."
    archive="$tmpdir/fd.tar.gz"

    curl -fL --retry 3 -o "$archive" "$url"

    tar -xzf "$archive" -C "$tmpdir"

    fd_binary=$(find "$tmpdir" -type f -name fd -print -quit)
    if [[ -z "$fd_binary" ]]; then
        echo "could not find the fd binary in the archive" >&2
        exit 1
    fi

    install_bin "$fd_binary" fd
    echo "fd installed!"
    "$BIN_DIR/fd" --version
}

uv() {
    if [[ -x "$BIN_DIR/uv" ]]; then
        echo "uv already installed"
        return
    fi

    release_json=$(gh_curl \
        https://api.github.com/repos/astral-sh/uv/releases/latest)

    version=$(jq -r '.tag_name' <<<"$release_json")
    suffix="${arch}-${target}.tar.gz"
    url=$(jq -r --arg suffix "$suffix" \
        '[.assets[] | select(.name | endswith($suffix)) | .browser_download_url][0] // empty' \
        <<<"$release_json")

    if [[ -z "$url" ]]; then
        echo "no uv asset found for $suffix" >&2
        exit 1
    fi

    tmpdir=$(mktemp -d)
    trap 'rm -rf "$tmpdir"' exit

    echo "installing uv $version ($arch, $target)..."
    archive="$tmpdir/uv.tar.gz"

    curl -fL --retry 3 -o "$archive" "$url"

    tar -xzf "$archive" -C "$tmpdir"

    uv_binary=$(find "$tmpdir" -type f -name uv -print -quit)
    if [[ -z "$uv_binary" ]]; then
        echo "could not find the uv binary in the archive" >&2
        exit 1
    fi

    uvx_binary=$(find "$tmpdir" -type f -name uvx -print -quit)
    install_bin "$uv_binary" uv
    if [[ -n "$uvx_binary" ]]; then
        install_bin "$uvx_binary" uvx
    fi
    echo "uv installed!"
    "$BIN_DIR/uv" --version
}

starship() {
    if [[ -x "$BIN_DIR/starship" ]]; then
        echo "starship already installed"
        return
    fi

    release_json=$(gh_curl \
        https://api.github.com/repos/starship/starship/releases/latest)

    version=$(jq -r '.tag_name' <<<"$release_json")
    starship_target="$target"
    if [[ "$target/$arch" == "unknown-linux-gnu/aarch64" ]]; then
        starship_target="unknown-linux-musl"
    fi
    suffix="${arch}-${starship_target}.tar.gz"
    url=$(jq -r --arg suffix "$suffix" \
        '[.assets[] | select(.name | endswith($suffix)) | .browser_download_url][0] // empty' \
        <<<"$release_json")

    if [[ -z "$url" ]]; then
        echo "no starship asset found for $suffix" >&2
        exit 1
    fi

    tmpdir=$(mktemp -d)
    trap 'rm -rf "$tmpdir"' exit

    echo "installing starship $version ($arch, $target)..."
    archive="$tmpdir/starship.tar.gz"

    curl -fL --retry 3 -o "$archive" "$url"

    tar -xzf "$archive" -C "$tmpdir"

    starship_binary=$(find "$tmpdir" -type f -name starship -print -quit)
    if [[ -z "$starship_binary" ]]; then
        echo "could not find the starship binary in the archive" >&2
        exit 1
    fi

    install_bin "$starship_binary" starship
    echo "starship installed!"
    "$BIN_DIR/starship" --version
}

tmux() {
    if [[ -x "$BIN_DIR/tmux" ]]; then
        echo "tmux already installed"
        return
    fi

    release_json=$(gh_curl \
        https://api.github.com/repos/tmux/tmux-builds/releases/latest)

    version=$(jq -r '.tag_name | sub("^v"; "")' <<<"$release_json")
    case "$target" in
    apple-darwin) tmux_target="macos" ;;
    unknown-linux-gnu) tmux_target="linux" ;;
    esac

    case "$arch" in
    x86_64) tmux_arch="x86_64" ;;
    aarch64) tmux_arch="arm64" ;;
    esac

    suffix="tmux-${version}-${tmux_target}-${tmux_arch}.tar.gz"
    url=$(jq -r --arg suffix "$suffix" \
        '[.assets[] | select(.name == $suffix) | .browser_download_url][0] // empty' \
        <<<"$release_json")

    if [[ -z "$url" ]]; then
        echo "no tmux asset found for $suffix" >&2
        exit 1
    fi

    tmpdir=$(mktemp -d)
    trap 'rm -rf "$tmpdir"' exit

    echo "installing tmux $version ($arch, $target)..."
    archive="$tmpdir/tmux.tar.gz"

    curl -fL --retry 3 -o "$archive" "$url"

    tar -xzf "$archive" -C "$tmpdir"

    tmux_binary=$(find "$tmpdir" -type f -name tmux -print -quit)
    if [[ -z "$tmux_binary" ]]; then
        echo "could not find the tmux binary in the archive" >&2
        exit 1
    fi

    install_bin "$tmux_binary" tmux
    echo "tmux installed!"
    "$BIN_DIR/tmux" -V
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
    curl -fL --retry 3 -o "$tmpdir/kubectl" "$kubectl_url"
    curl -fsSL -o "$tmpdir/kubectl.sha256" "${kubectl_url}.sha256"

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

apt
zsh
ripgrep
rust
neovim
go
fd
uv
tmux
starship
kubectl
