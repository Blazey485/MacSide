#!/bin/zsh
# Created by @Blazey485 — MacSide · https://github.com/Blazey485/MacSide
# SPDX-License-Identifier: MIT
# Run the bundled MacSide server. The native app sets MACSIDE_STATE_DIR so
# tokens and device approvals live outside the app bundle and survive updates.
set -u

APP_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$APP_DIR" || exit 1

if [ -n "${MACSIDE_STATE_DIR:-}" ]; then
    /bin/mkdir -p "$MACSIDE_STATE_DIR"
    /bin/chmod 700 "$MACSIDE_STATE_DIR"
    export MACSIDE_STATE_DIR
fi

. "$APP_DIR/scripts/ensure-python.sh" || exit 1
# -u: the Mac app reads our stdout from a pipe, where Python would
# otherwise block-buffer the startup banner until an unrelated log
# line happens to flush it, leaving "Server output" empty.
exec "${MACSIDE_PYTHON:-/usr/bin/python3}" -u "$APP_DIR/macos/server.py" "$@"
