#!/usr/bin/env bash
set -euo pipefail

tempdir=$(mktemp -d)
trap 'rm -rf "${tempdir:-}"' EXIT

git clone --depth 1 https://github.com/ffuf/ffuf "$tempdir"
sed -i 's#Fuzz Faster U Fool#Mozilla/5.0 (Macintosh; Intel Mac OS X 10.15; rv:138.0) Gecko/20100101 Firefox/138.0#g' \
	"$tempdir/pkg/runner/simple.go"
grep -q 'Mozilla/5.0' "$tempdir/pkg/runner/simple.go"

(cd "$tempdir" && go build -o ffuf)
install -d "$HOME/.local/bin"
install -m 0755 "$tempdir/ffuf" "$HOME/.local/bin/ffuf"
