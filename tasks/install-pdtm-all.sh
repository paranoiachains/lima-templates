#!/usr/bin/env bash
set -euo pipefail

export SHELL="${SHELL:-/bin/bash}"

pdtm -ia -bp "$HOME/.local/bin"
