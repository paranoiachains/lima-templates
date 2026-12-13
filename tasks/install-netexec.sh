#!/usr/bin/env bash
set -euo pipefail

if ! command -v netexec >/dev/null 2>&1 && ! command -v nxc >/dev/null 2>&1; then
	temp=$(mktemp -d)
	trap 'rm -rf "${temp:-}"' EXIT
	git clone https://github.com/Pennyw0rth/NetExec --depth=1 "$temp/nxc"
	uv --system-certs tool install "$temp/nxc"
fi

for file in "$HOME/.local/bin"/*; do
	[ -e "$file" ] || continue
	sudo ln -sfn "$file" "/usr/local/bin/$(basename "$file")"
done
