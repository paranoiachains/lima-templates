#!/usr/bin/env bash
set -euo pipefail

export PATH="$HOME/.pdtm/go/bin:$PATH"
export SHELL="${SHELL:-/bin/bash}"

pdtm -ia
