#!/bin/zsh
# Created by @Blazey485 — MacSide · https://github.com/Blazey485/MacSide
# SPDX-License-Identifier: MIT
# Build the native MacSide control-panel app and bundle the full project into
# Contents/Resources/MacSide. The Python runtime stays stdlib-only.
set -eu

APP_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP="$APP_DIR/MacSide.app"
LOGO="$APP_DIR/macos/Logo.png"
OUT="$APP/Contents/MacOS/MacSide"
RESOURCES="$APP/Contents/Resources/MacSide"
ICON="$APP/Contents/Resources/MacSide.icns"
PLIST="$APP/Contents/Info.plist"
# Single source of truth for the release version: package.json. Falls back to
# the last hardcoded value if package.json is missing or unparsable.
VERSION="$(/usr/bin/python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["version"])' "$APP_DIR/package.json" 2>/dev/null || echo 3.1.0)"

[ -f "$APP_DIR/macos/app/app.m" ] || { echo "Missing $APP_DIR/macos/app/app.m" >&2; exit 1; }
[ -f "$LOGO" ] || { echo "Missing $LOGO" >&2; exit 1; }
# The native source lives in per-segment .m files under macos/app/
# (tabs/, topNavbar/, and flat files sharing appdelegate.h).
SOURCES=()
for srcfile in ${(f)"$(/usr/bin/find "$APP_DIR/macos/app" -type f -name '*.m' | /usr/bin/sort)"}; do
    [ -n "$srcfile" ] && SOURCES+=("$srcfile")
done
[ ${#SOURCES[@]} -gt 0 ] || { echo "No native sources found under $APP_DIR/macos/app" >&2; exit 1; }
/bin/mkdir -p "${OUT:h}" "$RESOURCES"

# A fresh clone has no built bundle, so create the metadata file before the
# plutil edits below. Released builds set every user-visible key explicitly.
if [ ! -f "$PLIST" ]; then
    /bin/mkdir -p "$APP/Contents"
    /usr/bin/plutil -create xml1 "$PLIST"
    /usr/bin/plutil -insert CFBundleExecutable -string MacSide "$PLIST"
    /usr/bin/plutil -insert CFBundleName -string MacSide "$PLIST"
    /usr/bin/plutil -insert CFBundleDisplayName -string MacSide "$PLIST"
    /usr/bin/plutil -insert CFBundlePackageType -string APPL "$PLIST"
    /usr/bin/plutil -insert CFBundleInfoDictionaryVersion -string 6.0 "$PLIST"
fi

TMP="$(/usr/bin/mktemp -d /tmp/macside-app.XXXXXX)"
trap '/bin/rm -rf "$TMP"' EXIT

/usr/bin/clang -O2 -fobjc-arc -framework Foundation -framework AppKit -framework QuartzCore -framework ApplicationServices \
    -framework ServiceManagement -framework UserNotifications \
    -arch arm64 -arch x86_64 -mmacosx-version-min=11.0 \
    "${SOURCES[@]}" -o "$TMP/MacSide"
/bin/cp "$TMP/MacSide" "$OUT"
/bin/chmod 755 "$OUT"

# Build the app icon from the same logo the phone panel uses. Pad it to a
# transparent square first so the slightly non-square source is not stretched.
/usr/bin/python3 "$APP_DIR/scripts/make-icon.py" "$LOGO" "$TMP/icon-base.png"
ICONSET="$TMP/MacSide.iconset"
/bin/mkdir -p "$ICONSET"
resample_icon() {
    /usr/bin/sips -z "$1" "$1" "$TMP/icon-base.png" --out "$ICONSET/$2.png" >/dev/null
}
resample_icon 16 icon_16x16
resample_icon 32 icon_16x16@2x
resample_icon 32 icon_32x32
resample_icon 64 icon_32x32@2x
resample_icon 128 icon_128x128
resample_icon 256 icon_128x128@2x
resample_icon 256 icon_256x256
resample_icon 512 icon_256x256@2x
resample_icon 512 icon_512x512
resample_icon 1024 icon_512x512@2x
/usr/bin/iconutil -c icns "$ICONSET" -o "$ICON"

# Menu bar agent: no Dock tile by default. The window opens on demand from the
# menu bar popover.
/usr/bin/plutil -replace LSUIElement -bool YES "$PLIST"
/usr/bin/plutil -replace CFBundleIdentifier -string local.macside.app "$PLIST"
/usr/bin/plutil -replace CFBundleShortVersionString -string "$VERSION" "$PLIST"
/usr/bin/plutil -replace CFBundleVersion -string "$VERSION" "$PLIST"
/usr/bin/plutil -replace LSMinimumSystemVersion -string 11.0 "$PLIST"
/usr/bin/plutil -replace NSHighResolutionCapable -bool YES "$PLIST"
/usr/bin/plutil -replace CFBundleIconFile -string MacSide.icns "$PLIST"
/usr/bin/plutil -replace NSAppleEventsUsageDescription -string "MacSide controls System Events for Lock, Brightness, Sleep, and shortcuts." "$PLIST"
/usr/bin/plutil -replace NSScreenCaptureUsageDescription -string "MacSide captures the screen only when you press the Screenshot button." "$PLIST"
/usr/bin/plutil -replace NSLocationUsageDescription -string "MacSide needs Location Services to identify the current Wi-Fi network for safe-network auto-start." "$PLIST"

# Copy only source/runtime files. State, git metadata, old archives, and the
# app bundle itself never go inside the app.
/bin/rm -rf "$RESOURCES"
/usr/bin/ditto "$APP_DIR/phone" "$RESOURCES/phone"
/usr/bin/ditto "$APP_DIR/macos" "$RESOURCES/macos"
/usr/bin/ditto "$APP_DIR/scripts" "$RESOURCES/scripts"
/usr/bin/ditto "$APP_DIR/docs" "$RESOURCES/docs"
for name in README.md NAVIGATION.md LICENSE Brewfile install-helpers.command start.command update.command; do
    [ -e "$APP_DIR/$name" ] && /bin/cp -p "$APP_DIR/$name" "$RESOURCES/$name"
done
/bin/chmod +x "$RESOURCES/Brewfile" "$RESOURCES"/*.command "$RESOURCES"/scripts/*.sh 2>/dev/null || true
/usr/bin/find "$RESOURCES" -name '__pycache__' -type d -exec /bin/rm -rf {} + 2>/dev/null || true
/usr/bin/find "$RESOURCES" -name '.DS_Store' -type f -exec /bin/rm -f {} + 2>/dev/null || true
[ -d "$RESOURCES/.state" ] && /bin/rm -rf "$RESOURCES/.state" || true

# Rebuild in place can leave stale quarantine/LaunchServices state on macOS.
# Remove it and seal the bundle with an ad-hoc signature so Spotlight and
# `open` do not reject a freshly rebuilt app as "Cannot be opened."
if command -v /usr/bin/xattr >/dev/null 2>&1; then
    /usr/bin/xattr -cr "$APP" || true
fi
if command -v /usr/bin/codesign >/dev/null 2>&1; then
    # Use a stable bundle-identifier requirement so macOS TCC grants survive
    # rebuilds. The default ad-hoc requirement is a cdhash, which changes every
    # time the app is rebuilt and wipes Accessibility/Screen Recording access.
    /usr/bin/codesign --force --deep --sign - --timestamp=none \
        -r '=designated => identifier "local.macside.app"' "$APP"
    /usr/bin/codesign --verify --deep --strict "$APP"
fi
LSREG=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
if [ -x "$LSREG" ]; then
    "$LSREG" -f "$APP" >/dev/null 2>&1 || true
fi

echo "Built $OUT"
/usr/bin/file "$OUT" | /usr/bin/sed 's/^/  /'
echo "Bundled runtime at $RESOURCES"
