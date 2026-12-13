#!/bin/zsh
# Created by @Blazey485 — MacSide · https://github.com/Blazey485/MacSide
# SPDX-License-Identifier: MIT
# Build a drag-to-Applications DMG containing MacSide.app.
#
# The app bundle itself is already self-contained; this script only packages it
# in the familiar "drop into Applications" installer layout. Releases are
# unsigned community builds (no Apple Developer account needed); the DMG is
# listed in SHA256SUMS by the release workflow for checksum verification.
set -eu

APP_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP="$APP_DIR/MacSide.app"
OUT="${1:-$APP_DIR/MacSide.dmg}"
HELPER="$APP_DIR/scripts/verify-release.sh"
case "$OUT" in
    /*) ;;
    *) OUT="$APP_DIR/$OUT" ;;
esac

# Same staleness rule as make-release.sh (shared in scripts/lib/app-stale.sh):
# any bundled source newer than the compiled binary triggers a rebuild.
SKIP_APP_BUILD="${MACSIDE_SKIP_APP_BUILD:-${MACSIDE_SKIP_LAUNCHER_BUILD:-0}}"
if [ "$SKIP_APP_BUILD" != "1" ]; then
    . "$APP_DIR/scripts/lib/app-stale.sh"
    if macside_app_is_stale "$APP_DIR"; then
        /bin/zsh "$APP_DIR/scripts/build-app.sh"
    fi
fi

# Sanity-check the bundle structure/signature before packaging (see
# make-release.sh); identity is never gated on.
[ -f "$HELPER" ] || { echo "make-dmg: verification helper is missing." >&2; exit 1; }
/bin/zsh "$HELPER" verify-app "$APP" || exit 1

TMP="$(/usr/bin/mktemp -d /tmp/macside-dmg.XXXXXX)"
trap '/bin/rm -rf "$TMP"' EXIT
STAGE="$TMP/stage"
/bin/mkdir -p "$STAGE"
/usr/bin/ditto "$APP" "$STAGE/MacSide.app"
/bin/ln -s /Applications "$STAGE/Applications"

# Keep the download small and clean; the full runtime is already inside the app.
/bin/rm -f "$OUT"
/usr/bin/hdiutil create -volname MacSide -srcfolder "$STAGE" -ov -format UDZO "$OUT" >/dev/null
echo "$OUT"
