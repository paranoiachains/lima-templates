#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="${REPO_ROOT:-/opt/provision}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=mise-helpers.sh
source "$SCRIPT_DIR/mise-helpers.sh"

for bin in curl tar; do
	if ! command -v "$bin" >/dev/null 2>&1; then
		echo "required binary not found: $bin" >&2
		exit 1
	fi
done

if [[ "$(id -u)" -ne 0 ]] && ! command -v sudo >/dev/null 2>&1; then
	echo "sudo is required to install tools system-wide" >&2
	exit 1
fi

install_mise
mise_run "$REPO_ROOT" install-base-tools
