#!/bin/zsh
# Created by @Blazey485 — MacSide · https://github.com/Blazey485/MacSide
# SPDX-License-Identifier: MIT
# Start MacSide, asking for macOS permissions first.
set -u

APP_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$APP_DIR" || exit 1

# Pull the newest version before starting. update.sh never overwrites local
# edits and never blocks startup when GitHub is unreachable.
/bin/zsh "$APP_DIR/scripts/update.sh" 2>/dev/null || true

# Ask for permissions in the background so the panel starts immediately.
/bin/zsh "$APP_DIR/scripts/request-permissions.sh" &

# Install Python 3.9+ with Homebrew if it is missing, then use that Python.
. "$APP_DIR/scripts/ensure-python.sh" || exit 1

# Install the optional helpers from Brewfile when Homebrew is available.
/bin/zsh "$APP_DIR/scripts/install-helpers.sh" || true

# -u keeps log lines immediate when stdout is piped to a file/app too.
exec "${MACSIDE_PYTHON:-/usr/bin/python3}" -u "$APP_DIR/macos/server.py" "$@"
