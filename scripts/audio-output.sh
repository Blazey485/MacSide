#!/bin/zsh
# Created by @Blazey485 — MacSide · https://github.com/Blazey485/MacSide
# SPDX-License-Identifier: MIT
# Read, list, or switch the Mac's audio output without opening System Settings.
# Usage: audio-output.sh current | current-name | next | list | set <exact-name>
set -eu

mode="${1:-}"
case "$mode" in
    current|current-name|next|list) ;;
    set) [ "$#" -ge 2 ] || { echo "Usage: audio-output.sh set <exact-name>" >&2; exit 2; } ;;
    *) echo "Usage: audio-output.sh current|current-name|next|list|set" >&2; exit 2 ;;
esac

# Only two fixed Homebrew locations are accepted. Searching PATH would let a
# malicious binary earlier in PATH run with the server's privileges.
SAS=""
for candidate in /opt/homebrew/bin/SwitchAudioSource /usr/local/bin/SwitchAudioSource; do
    if [ -x "$candidate" ] && [ ! -d "$candidate" ]; then
        SAS="$candidate"
        break
    fi
done
if [ -z "$SAS" ]; then
    echo "SwitchAudioSource is missing. Install it with: brew install switchaudio-osx" >&2
    exit 1
fi
# Homebrew installs a symlink into its Cellar, so follow it and check the
# target. Refuse anything another user could replace.
SAS_TARGET="$SAS"
if [ -L "$SAS" ]; then
    SAS_TARGET="$(/usr/bin/readlink "$SAS" 2>/dev/null || true)"
    case "$SAS_TARGET" in
        /*) ;;
        *) SAS_TARGET="$(/usr/bin/dirname "$SAS")/$SAS_TARGET" ;;
    esac
fi
if [ ! -f "$SAS_TARGET" ] || { [ ! -O "$SAS_TARGET" ] &&
        [ "$(/usr/bin/stat -f %Su "$SAS_TARGET" 2>/dev/null)" != "root" ]; }; then
    echo "SwitchAudioSource is not owned by you or root. Reinstall it." >&2
    exit 1
fi
if [ "$(/usr/bin/stat -f %Sp "$SAS_TARGET" 2>/dev/null | /usr/bin/cut -c6)" = "w" ]; then
    echo "SwitchAudioSource is writable by other users. Reinstall it." >&2
    exit 1
fi

if [ "$mode" = list ]; then
    "$SAS" -a -t output 2>&1
    exit 0
fi

if [ "$mode" = current-name ]; then
    "$SAS" -c -t output 2>/dev/null || "$SAS" -c 2>/dev/null
    exit 0
fi

if [ "$mode" = next ]; then
    "$SAS" -t output -n 2>&1
    exit 0
fi

if [ "$mode" = set ]; then
    target="$2"
    if ! "$SAS" -a -t output 2>/dev/null | /usr/bin/grep -Fx -- "$target" >/dev/null; then
        echo "Unknown output: $target" >&2
        exit 2
    fi
    "$SAS" -t output -s "$target" 2>&1
    exit 0
fi

current="$("$SAS" -c -t output 2>/dev/null || "$SAS" -c 2>/dev/null || true)"
if [ -z "$current" ]; then
    echo "Could not read the current audio output." >&2
    exit 1
fi
echo "Current output: $current"
echo "Available outputs: $("$SAS" -a -t output 2>/dev/null | /usr/bin/tr '\n' ',' | /usr/bin/sed 's/,$//')"
