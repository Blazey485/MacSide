#!/bin/zsh
# Created by @Blazey485 — MacSide · https://github.com/Blazey485/MacSide
# SPDX-License-Identifier: MIT
# Capture to a private staging file. The panel offers copy/save/share/delete
# after the capture, so nothing is written to the Desktop without a choice.
#
# The server passes its state directory as the first argument (the native app
# keeps it outside the signed bundle). A random filename avoids a predictable
# path, and the 0600 marker lets the server find it without guessing.
set -eu
umask 077

state_dir="${1:-${0:A:h:h}/.state}"
/bin/mkdir -p "$state_dir"
/bin/chmod 700 "$state_dir" 2>/dev/null || true

# Refuse to write into a directory we do not own or one replaced by a symlink.
if [ ! -O "$state_dir" ] || [ -L "$state_dir" ]; then
    echo "The MacSide state directory is not private. Check its permissions." >&2
    exit 1
fi

# Remove the previous capture first, but only if it is one of our own files.
marker="$state_dir/screenshot.path"
if [ -f "$marker" ]; then
    previous="$(/bin/cat "$marker" 2>/dev/null || true)"
    case "$previous" in
        "$state_dir"/screenshot-*.png)
            /bin/rm -f -- "$previous"
            ;;
    esac
fi
/bin/rm -f -- "$state_dir/screenshot.png" 2>/dev/null || true

rand="$(/usr/bin/openssl rand -hex 16 2>/dev/null || /usr/bin/uuidgen | /usr/bin/tr -d '-')"
path="$state_dir/screenshot-$rand.png"
if ! /usr/sbin/screencapture -x "$path" >/dev/null 2>&1; then
    echo "Screen Recording permission is missing. Allow it in System Settings > Privacy & Security, then restart MacSide." >&2
    exit 1
fi
/bin/chmod 600 "$path"

tmp="$state_dir/screenshot.path.tmp"
/bin/printf '%s\n' "$path" > "$tmp"
/bin/chmod 600 "$tmp"
/bin/mv -f "$tmp" "$marker"
echo "$path"
