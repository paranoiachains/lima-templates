#!/usr/bin/env bash
set -euo pipefail

source /opt/provision/build.env

export PATH="/usr/local/bin:/usr/local/sbin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"
export HOME="/home/keira"
export MISE_ENV="$IMAGE_TYPE"
export MISE_JOBS="${MISE_JOBS:-4}"
export MISE_HTTP_DOWNLOAD_TIMEOUT="${MISE_HTTP_DOWNLOAD_TIMEOUT:-21600}"
export MISE_TERMINAL_PROGRESS=true
export MISE_YES=1

stamp() { date -u +%FT%TZ; }

echo "==> $(stamp) provisioning $IMAGE_TYPE ($IMAGE_ARCH, commit $IMAGE_COMMIT)"

if [ -f /opt/provision/github-token.env ]; then
    . /opt/provision/github-token.env
fi

if ! command -v mise >/dev/null 2>&1; then
    echo "==> $(stamp) installing mise"
    if [ -f /opt/provision/mise.tar.gz ]; then
        tar -xzf /opt/provision/mise.tar.gz -C /tmp
        install -m 0755 /tmp/mise/bin/mise /usr/local/bin/mise
    else
        curl -fL --progress-bar https://mise.run |
            MISE_INSTALL_PATH=/usr/local/bin/mise sh
    fi
fi

echo "==> $(stamp) linking config"
mkdir -p "$HOME/.config/mise/conf.d"
cp "/opt/provision/mise.$IMAGE_TYPE.toml" "$HOME/.config/mise/conf.d/$IMAGE_TYPE.toml"

cd /opt/provision
mise trust >/dev/null 2>&1 || true
mise token github || true

echo "==> $(stamp) mise bootstrap"
mise bootstrap --yes

echo "==> $(stamp) finalizing"
mise reshim
chown -R keira:keira "$HOME"

cat >/etc/lima-image.json <<JSON
{"type":"$IMAGE_TYPE","arch":"$IMAGE_ARCH","commit":"$IMAGE_COMMIT","built_at":"$IMAGE_BUILT_AT","mise":"$(mise --version | awk '{print $1}')"}
JSON

echo "==> $(stamp) done"
