#!/bin/zsh
# Created by @Blazey485 — MacSide · https://github.com/Blazey485/MacSide
# SPDX-License-Identifier: MIT
# Open a URL (or bare host) in the default browser.
# Tries https first for bare hosts, then falls back to http.
set -u

raw="${1:-}"
if [ -z "$raw" ]; then
    exit 2
fi

# Only web URLs are allowed. Reject control characters and any other scheme
# so a crafted custom button cannot make `open` launch a local file or app.
case "$raw" in
    *$'\n'*|*$'\r'*|*$'\t'*) echo "Invalid URL." >&2; exit 2 ;;
esac
case "$raw" in
    http://*|https://*) url="$raw" ;;
    *://*) echo "Only http:// and https:// URLs are supported." >&2; exit 2 ;;
    *) url="https://$raw" ;;
esac

# For a bare host, probe https without following redirects (a redirect could
# point at an internal service). If https is not reachable, use http.
case "$raw" in
    http://*|https://*) ;;
    *)
        if ! /usr/bin/curl -fsSI --max-time 5 --max-redirs 0 "$url" >/dev/null 2>&1; then
            url="http://$raw"
        fi
        ;;
esac

exec /usr/bin/open "$url"
