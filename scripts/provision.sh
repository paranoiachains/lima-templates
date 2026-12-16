#!/usr/bin/env bash
set -euo pipefail

export HOME="/home/keira"
export PATH="$HOME/.local/bin:/usr/local/bin:/usr/local/sbin:/usr/sbin:/usr/bin:/sbin:/bin"
export MISE_ENV="$IMAGE_TYPE"
export MISE_JOBS="${MISE_JOBS:-$(nproc)}"
export MISE_HTTP_DOWNLOAD_TIMEOUT="${MISE_HTTP_DOWNLOAD_TIMEOUT:-21600}"
export MISE_TERMINAL_PROGRESS=false
export MISE_YES=1
export DEBIAN_FRONTEND=noninteractive

echo "provisioning $IMAGE_TYPE ($IMAGE_ARCH, commit $IMAGE_COMMIT, $MISE_JOBS jobs)"

chown -R root:root "$HOME/.local/opt/provision"

if [ -f "$HOME/.local/opt/provision/github-token.env" ]; then
	. "$HOME/.local/opt/provision/github-token.env"
fi

mkdir -p "$HOME/.local/bin"

if ! command -v curl >/dev/null 2>&1; then
	apt-get update
	apt-get install -y --no-install-recommends ca-certificates curl
fi

if ! command -v mise >/dev/null 2>&1; then
	echo "::group::install mise"
	curl -fsSL https://mise.run | MISE_INSTALL_PATH="$HOME/.local/bin/mise" sh
	echo "::endgroup::"
fi

mkdir -p "$HOME/.config/mise/conf.d"
awk '/^\[bootstrap(\.|\])/{skip=1; next} /^\[/{skip=0} !skip' \
	"$HOME/.local/opt/provision/mise.$IMAGE_TYPE.toml" >"$HOME/.config/mise/conf.d/$IMAGE_TYPE.toml"

cd "$HOME/.local/opt/provision"
mise trust >/dev/null 2>&1 || true
mise token github >/dev/null 2>&1 || true

echo "::group::bootstrap"
mise bootstrap --yes
echo "::endgroup::"

echo "::group::finalize"
mise reshim
chown -R keira:keira "$HOME"

cat >/etc/lima-image.json <<JSON
{"type":"$IMAGE_TYPE","arch":"$IMAGE_ARCH","commit":"$IMAGE_COMMIT","built_at":"$IMAGE_BUILT_AT","mise":"$(mise --version | awk '{print $1}')"}
JSON
echo "::endgroup::"

echo "::group::cleanup"
cloud-init clean --logs >/dev/null 2>&1 || true
: >/etc/machine-id
rm -f /var/lib/dbus/machine-id /etc/ssh/ssh_host_*
apt-get -y autoremove --purge >/dev/null
apt-get -y clean >/dev/null
rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/*
rm -f /root/.bash_history /home/*/.bash_history /home/*/.ssh/known_hosts
rm -f "$HOME/.local/opt/provision/github-token.env"
echo "::endgroup::"
