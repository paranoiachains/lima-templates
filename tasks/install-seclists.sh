#!/usr/bin/env bash
set -euo pipefail

if [ ! -d /opt/seclists/.git ]; then
	git clone --depth 1 https://github.com/danielmiessler/SecLists.git /opt/seclists
fi
sudo chmod -R a+rX /opt/seclists
