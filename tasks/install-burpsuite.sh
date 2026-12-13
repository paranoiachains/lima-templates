#!/usr/bin/env bash
set -euo pipefail

if [ -f /opt/burpsuite/burp.jar ]; then
	echo "burpsuite already installed"
else
	sudo install -d -m 0755 /opt/burpsuite
	tmpdir=$(mktemp -d)
	trap 'rm -rf "${tmpdir:-}"' EXIT

	if [ -f /opt/provision/burp.jar ]; then
		jar=/opt/provision/burp.jar
	else
		jar="$tmpdir/burp.jar"
		curl -fL --http1.1 --connect-timeout 20 --retry 10 --retry-delay 3 \
			--retry-all-errors -o "$jar" \
			"https://portswigger.net/burp/releases/download?product=desktop&type=jar"
	fi
	sudo install -m 0644 "$jar" /opt/burpsuite/burp.jar
fi

tmpdir=$(mktemp -d)
trap 'rm -rf "${tmpdir:-}"' EXIT
cat >"$tmpdir/burpsuite" <<'WRAPPER'
#!/bin/sh
export _JAVA_AWT_WM_NONREPARENTING=1
exec java -Dsun.java2d.uiScale=2 -jar /opt/burpsuite/burp.jar "$@"
WRAPPER
chmod 0755 "$tmpdir/burpsuite"
install -d "$HOME/.local/bin"
install -m 0755 "$tmpdir/burpsuite" "$HOME/.local/bin/burpsuite"
