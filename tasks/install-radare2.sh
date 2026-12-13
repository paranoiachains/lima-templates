#!/usr/bin/env bash
set -euo pipefail

if ! command -v r2env >/dev/null 2>&1; then
	uv --system-certs tool install --force --with wget r2env
fi

[ -d "$HOME/.r2env" ] || "$HOME/.local/bin/r2env" init
[ -x "$HOME/.r2env/versions/radare2@git/bin/r2" ] || "$HOME/.local/bin/r2env" add radare2@git
