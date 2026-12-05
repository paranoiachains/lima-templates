#!/usr/bin/env bash
set -euo pipefail

if ! command -v wget curl tar jq &>/dev/null; then
    echo 'required bins are not installed'
    exit 1
fi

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

ripgrep() {
    if [[ -f "$HOME/.local/bin/rg" ]]; then
        echo "ripgrep already installed"
        return
    fi

    release_json=$(curl -fsSL \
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

    mkdir -p "$HOME/.local/bin"
    install -m 0755 "$rg_binary" "$HOME/.local/bin/rg"
    echo "ripgrep installed!"
    "$HOME/.local/bin/rg" --version
}

rust() {
    if [[ -d "$HOME/.cargo" ]]; then
        echo "rust already installed"
        return
    fi

    echo "installing rust..."

    tmpdir=$(mktemp -d)
    trap 'rm -rf "$tmpdir"' exit

    rustup_init="$tmpdir/rustup-init.sh"
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs -o "$rustup_init"
    chmod +x "$rustup_init"

    RUSTUP_LOG=error "$rustup_init" -y -q
}

go() {
    if [[ -f "$HOME/.local/bin/go" ]]; then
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

    install_dir="$HOME/.local/opt/$version"
    mkdir -p "$HOME/.local/bin" "$HOME/.local/opt"
    if [[ ! -d "$install_dir" ]]; then
        mv "$tmpdir/go" "$install_dir"
    fi

    ln -sfn "$install_dir/bin/go" "$HOME/.local/bin/go"
    ln -sfn "$install_dir/bin/gofmt" "$HOME/.local/bin/gofmt"
    echo "go installed!"
    "$HOME/.local/bin/go" version
}

nodejs() {
    if [[ -d "$HOME/.nvm" ]]; then
        echo "nvm already installed"
        return
    fi
    release_json=$(curl -fsSL --retry 3 \
        https://api.github.com/repos/nvm-sh/nvm/releases/latest)

    version=$(jq -r '.tag_name' <<<"$release_json")
    tmpdir=$(mktemp -d)
    trap 'rm -rf "$tmpdir"' exit

    echo "installing nvm $version..."
    install_script="$tmpdir/install.sh"

    curl -fL --retry 3 -o "$install_script" \
        "https://raw.githubusercontent.com/nvm-sh/nvm/$version/install.sh"
    if [[ -z "${NVM_DIR:-}" ]]; then
        if [[ -n "${XDG_CONFIG_HOME:-}" ]]; then
            NVM_DIR="$XDG_CONFIG_HOME/nvm"
        else
            NVM_DIR="$HOME/.nvm"
        fi
    fi
    export NVM_DIR

    SHELL=zsh bash "$install_script"
    if [[ ! -s "$NVM_DIR/nvm.sh" ]]; then
        echo "could not find nvm.sh after installing nvm" >&2
        exit 1
    fi

    echo "nvm installed!"
}

neovim() (
    if [[ -f "$HOME/.local/bin/nvim" ]]; then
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

    release_json=$(curl -fsSL --retry 3 \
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
    install_dir="$HOME/.local/opt/nvim-$version"

    mkdir -p "$HOME/.local/bin" "$HOME/.local/opt" || return 1
    if [[ ! -d "$install_dir" ]]; then
        mv "$nvim_dir" "$install_dir" || return 1
    fi

    ln -sfn "$install_dir/bin/nvim" "$HOME/.local/bin/nvim" || return 1
    echo "nvim installed!"
    "$HOME/.local/bin/nvim" --version
)

fd() {
    if [[ -f "$HOME/.local/bin/fd" ]]; then
        echo "fd already installed"
        return
    fi

    release_json=$(curl -fsSL \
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

    mkdir -p "$HOME/.local/bin"
    install -m 0755 "$fd_binary" "$HOME/.local/bin/fd"
    echo "fd installed!"
    "$HOME/.local/bin/fd" --version
}

uv() {
    if [[ -f "$HOME/.local/bin/uv" ]]; then
        echo "uv already installed"
        return
    fi

    release_json=$(curl -fsSL \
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
    mkdir -p "$HOME/.local/bin"
    install -m 0755 "$uv_binary" "$HOME/.local/bin/uv"
    if [[ -n "$uvx_binary" ]]; then
        install -m 0755 "$uvx_binary" "$HOME/.local/bin/uvx"
    fi
    echo "uv installed!"
    "$HOME/.local/bin/uv" --version
}

starship() {
    if [[ -f "$HOME/.local/bin/starship" ]]; then
        echo "starship already installed"
        return
    fi

    release_json=$(curl -fsSL \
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

    mkdir -p "$HOME/.local/bin"
    install -m 0755 "$starship_binary" "$HOME/.local/bin/starship"
    echo "starship installed!"
    "$HOME/.local/bin/starship" --version
}

tmux() {
    if [[ -f "$HOME/.local/bin/tmux" ]]; then
        echo "tmux already installed"
        return
    fi

    release_json=$(curl -fsSL \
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

    mkdir -p "$HOME/.local/bin"
    install -m 0755 "$tmux_binary" "$HOME/.local/bin/tmux"
    echo "tmux installed!"
    "$HOME/.local/bin/tmux" -V
}

kubectl() {
    kubectl_version=$(curl -fsSL https://dl.k8s.io/release/latest.txt)
    case "$(uname -m)" in
    x86_64 | amd64) kubectl_arch=amd64 ;;
    aarch64 | arm64) kubectl_arch=arm64 ;;
    *)
        echo "unsupported architecture: $(uname -m)" >&2
        exit 1
        ;;
    esac

    kubectl_url="https://dl.k8s.io/release/${kubectl_version}/bin/linux/${kubectl_arch}/kubectl"
    curl -fL --retry 3 -o /tmp/kubectl "$kubectl_url"
    curl -fsSL -o /tmp/kubectl.sha256 "${kubectl_url}.sha256"
    echo "$(cat /tmp/kubectl.sha256)  /tmp/kubectl" | sha256sum --check
    install -m 0755 /tmp/kubectl /usr/local/bin/kubectl
    rm -f /tmp/kubectl /tmp/kubectl.sha256

    echo "kubectl installed!"
    kubectl version --client

}

ripgrep
rust
neovim
go
fd
uv
nodejs
tmux
starship
kubectl
