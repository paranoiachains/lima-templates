#!/usr/bin/env bash
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
sudo apt-get update -qq
sudo apt-get install -y --no-install-recommends \
    zsh build-essential pkg-config cmake ninja-build \
    python3-dev python3-venv libssl-dev libffi-dev \
    zip unzip p7zip-full rsync libpcap-dev zlib1g-dev
