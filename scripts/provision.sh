#!/usr/bin/env bash
set -euo pipefail

export PATH="/usr/local/bin:/usr/local/sbin:/usr/sbin:/usr/bin:/sbin:/bin"
export HOME="/home/keira"
export MISE_ENV="$IMAGE_TYPE"
export MISE_JOBS="${MISE_JOBS:-$(nproc)}"
export MISE_HTTP_DOWNLOAD_TIMEOUT="${MISE_HTTP_DOWNLOAD_TIMEOUT:-21600}"
export MISE_TERMINAL_PROGRESS=true
export MISE_YES=1
export DEBIAN_FRONTEND=noninteractive

echo "provisioning $IMAGE_TYPE ($IMAGE_ARCH, commit $IMAGE_COMMIT, $MISE_JOBS jobs)"

if [ -f /opt/provision/github-token.env ]; then
	. /opt/provision/github-token.env
fi

if ! command -v mise >/dev/null 2>&1; then
	echo "::group::install mise"
	tar -xzf /opt/provision/mise.tar.gz -C /tmp
	install -m 0755 /tmp/mise/bin/mise /usr/local/bin/mise
	rm -rf /tmp/mise
	echo "::endgroup::"
fi

mkdir -p "$HOME/.config/mise/conf.d"
awk '/^\[bootstrap(\.|\])/{skip=1; next} /^\[/{skip=0} !skip' \
	"/opt/provision/mise.$IMAGE_TYPE.toml" >"$HOME/.config/mise/conf.d/$IMAGE_TYPE.toml"

cd /opt/provision
mise trust >/dev/null 2>&1 || true
mise token github >/dev/null 2>&1 || true

echo "::group::accounts"
mise bootstrap --yes --only accounts
echo "::endgroup::"

echo "::group::bootstrap"
mise bootstrap --yes --skip accounts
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
rm -f /opt/provision/github-token.env /opt/provision/mise.tar.gz /opt/provision/burp.jar
echo "::endgroup::"
