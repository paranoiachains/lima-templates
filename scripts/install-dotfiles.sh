#!/usr/bin/env bash
set -eux -o pipefail

REPO='https://github.com/paranoiachains/dotfiles.git'

git clone "$REPO" "$HOME/dotfiles"

"$HOME/dotfiles/load.sh" pull
