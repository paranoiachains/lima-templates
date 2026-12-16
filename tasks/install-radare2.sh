#!/usr/bin/env bash
set -euo pipefail

if ! command -v r2env >/dev/null 2>&1; then
	uv --system-certs tool install --force --with wget r2env
fi

[ -x "$HOME/.r2env/versions/radare2@git/bin/r2" ] || "$HOME/.local/bin/r2env" add radare2@git

exports="$HOME/.config/zsh/exports.zsh"
mkdir -p "${exports%/*}"
for path in '.local/bin' '.pdtm/go/bin' '.r2env/versions/radare2@git/bin'; do
	grep -qF "$path" "$exports" 2>/dev/null ||
		echo "export PATH=\"\$PATH:\$HOME/$path\"" >>"$exports"
done
