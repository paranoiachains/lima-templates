#!/usr/bin/env bash
set -euo pipefail

target="$HOME/.local/opt/seclists"
if [ ! -d "$target/.git" ]; then
	mkdir -p "${target%/*}"
	git clone --depth 1 https://github.com/danielmiessler/SecLists.git "$target"
fi
sudo chmod -R a+rX "$target"
