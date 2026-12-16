#!/usr/bin/env bash
set -euo pipefail

cd "$HOME"
bash "$HOME/.local/opt/provision/dotfiles/load.sh" pull
mkdir -p "$HOME/.go/bin"
rm -f "$HOME/.zshrc" "$HOME/.zcompdump" "$HOME"/.bash* "$HOME/.profile"
