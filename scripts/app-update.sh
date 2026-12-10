#!/bin/zsh
# Created by @Blazey485 — MacSide · https://github.com/Blazey485/MacSide
# SPDX-License-Identifier: MIT
# Native-app update helper. Checks GitHub for a newer MacSide release and can
# install it by replacing only the bundled runtime files, preserving state.
set -u

APP_DIR="$(cd "$(dirname "$0")/.." && pwd)"
REPO_API="${MACSIDE_UPDATE_API:-https://api.github.com/repos/Blazey485/MacSide/releases/latest}"
RELEASE_URL="${MACSIDE_RELEASE_URL:-https://github.com/Blazey485/MacSide/releases/latest/download/MacSide.zip}"
MODE="${1:-check}"
TEAM_ID="${MACSIDE_TEAM_ID:-}"
MANIFEST_URL="${MACSIDE_MANIFEST_URL:-}"
HELPER="${0:h}/verify-release.sh"

# Updates are only accepted over TLS. Never use -k or a plaintext URL.
case "$REPO_API" in
    https://*) ;;
    *) print -r -- '{"ok":false,"message":"MACSIDE_UPDATE_API must use HTTPS."}'; exit 1 ;;
esac
case "$RELEASE_URL" in
    https://*) ;;
    *) print -r -- '{"ok":false,"message":"MACSIDE_RELEASE_URL must use HTTPS."}'; exit 1 ;;
esac

# In the installed app, APP_DIR is Contents/Resources/MacSide. When run from a
# checkout, target that checkout's bundled app instead of the repo root.
case "$APP_DIR" in
    */Contents/Resources/MacSide)
        BUNDLE_ROOT="${APP_DIR}/../.."
        RUNTIME_DIR="$APP_DIR"
        ;;
    *)
        BUNDLE_ROOT="$APP_DIR/MacSide.app/Contents"
        RUNTIME_DIR="$BUNDLE_ROOT/Resources/MacSide"
        ;;
esac
VERSION_PLIST="${BUNDLE_ROOT}/Info.plist"
STATE_DIR="${MACSIDE_STATE_DIR:-${HOME}/Library/Application Support/MacSide/state}"

PY="$(/usr/bin/python3)"
if ! "$PY" -c 'import sys; raise SystemExit(0 if sys.version_info >= (3, 9) else 1)' >/dev/null 2>&1; then
    . "$RUNTIME_DIR/scripts/ensure-python.sh" || exit 1
    PY="${MACSIDE_PYTHON:-/usr/bin/python3}"
fi

version_from_plist() {
    "$PY" - "$1" <<'PY'
import plistlib
import sys
try:
    with open(sys.argv[1], "rb") as handle:
        value = plistlib.load(handle).get("CFBundleShortVersionString", "0")
    print(str(value))
except Exception:
    print("0")
PY
}

version_key() {
    "$PY" - "$1" <<'PY'
import re
import sys
parts = [int(x) for x in re.findall(r"\d+", sys.argv[1])]
while len(parts) < 3:
    parts.append(0)
print("%06d%06d%06d" % tuple(parts[:3]))
PY
}

CURRENT="$(version_from_plist "$VERSION_PLIST")"
CURRENT_KEY="$(version_key "$CURRENT")"

TMP="$(/usr/bin/mktemp -d /tmp/macside-app-update.XXXXXX)" || exit 1
/bin/chmod 700 "$TMP" || exit 1
trap '/bin/rm -rf "$TMP"' EXIT

LATEST_JSON="$TMP/latest.json"
if ! /usr/bin/curl -fsSL --connect-timeout 5 --max-time 20 \
    "$REPO_API?t=$(/bin/date +%s)" -o "$LATEST_JSON" >/dev/null 2>&1; then
    print -r -- '{"ok":false,"message":"Could not reach GitHub. Check your internet connection."}'
    exit 0
fi

LATEST="$("$PY" - "$LATEST_JSON" <<'PY'
import json
import sys
try:
    with open(sys.argv[1], encoding="utf-8") as handle:
        data = json.load(handle)
    print(str(data.get("tag_name") or data.get("name") or "").lstrip("v"))
except Exception:
    print("")
PY
)"
if [ -z "$LATEST" ]; then
    print -r -- '{"ok":false,"message":"GitHub did not return a version."}'
    exit 0
fi

# If a SHA256SUMS release asset exists, use it as the expected-hash manifest.
# MACSIDE_MANIFEST_URL wins; the helper enforces HTTPS and verifies every hash.
if [ -z "$MANIFEST_URL" ]; then
    MANIFEST_URL="$("$PY" - "$LATEST_JSON" <<'PY'
import json
import sys
try:
    with open(sys.argv[1], encoding="utf-8") as handle:
        data = json.load(handle)
    for asset in data.get("assets") or []:
        if asset.get("name") == "SHA256SUMS":
            url = asset.get("browser_download_url") or ""
            if isinstance(url, str) and url.startswith("https://"):
                print(url)
            break
except Exception:
    pass
PY
)"
fi
MANIFEST_REQUIRED=0
[ -z "$MANIFEST_URL" ] || MANIFEST_REQUIRED=1

LATEST_KEY="$(version_key "$LATEST")"
if [ "$LATEST_KEY" -gt "$CURRENT_KEY" ]; then
    HAS_UPDATE=1
else
    HAS_UPDATE=0
fi

if [ "$MODE" = "check" ]; then
    "$PY" - "$CURRENT" "$LATEST" "$HAS_UPDATE" <<'PY'
import json
import sys
current, latest, available = sys.argv[1:4]
print(json.dumps({
    "ok": True,
    "current": current,
    "latest": latest,
    "available": available == "1",
    "message": ("Version %s is available." % latest) if available == "1" else "MacSide is up to date.",
}))
PY
    exit 0
fi

if [ "$MODE" != "install" ]; then
    print -r -- '{"ok":false,"message":"Unknown update mode."}'
    exit 1
fi

if [ "$HAS_UPDATE" -ne 1 ]; then
    print -r -- '{"ok":true,"available":false,"message":"MacSide is already up to date."}'
    exit 0
fi

ALLOW_UNSIGNED_UPDATES="${MACSIDE_ALLOW_UNSIGNED_UPDATES:-0}"
if [ -z "$TEAM_ID" ] && [ "$ALLOW_UNSIGNED_UPDATES" != "1" ]; then
    print -r -- '{"ok":false,"message":"MACSIDE_TEAM_ID must be set to install verified updates (or enable unverified updates)."}'
    exit 1
fi
[ -f "$HELPER" ] || {
    print -r -- '{"ok":false,"message":"Update verification helper is missing."}'
    exit 1
}

if ! /usr/bin/curl -fsSL --connect-timeout 5 --max-time 120 \
    "$RELEASE_URL?t=$(/bin/date +%s)" -o "$TMP/MacSide.zip" >/dev/null 2>&1; then
    print -r -- '{"ok":false,"message":"Could not download the update."}'
    exit 0
fi

# Verify before extraction or execution: SHA-256 manifest when provided, ZIP
# entry safety, code signature, Team ID, and notarization assessment.
if [ "$ALLOW_UNSIGNED_UPDATES" != "1" ] || [ -n "$TEAM_ID" ]; then
    if ! /bin/zsh "$HELPER" verify-release "$TMP/MacSide.zip" "$TMP/unpacked" "$MANIFEST_URL" "$MANIFEST_REQUIRED"; then
        print -r -- '{"ok":false,"message":"Update refused: signature, Team ID, notarization, or SHA-256 manifest verification failed."}'
        exit 1
    fi
else
    print -r -- "Unverified update: skipping signature/Team ID verification." >&2
    /bin/mkdir -p "$TMP/unpacked" || exit 1
    if ! /usr/bin/ditto -x -k "$TMP/MacSide.zip" "$TMP/unpacked" >/dev/null 2>&1; then
        if ! /usr/bin/unzip -q "$TMP/MacSide.zip" -d "$TMP/unpacked" >/dev/null 2>&1; then
            print -r -- '{"ok":false,"message":"Could not extract the update package."}'
            exit 1
        fi
    fi
fi

SRC="$TMP/unpacked/MacSide"
[ -d "$SRC" ] || {
    print -r -- '{"ok":false,"message":"The update package is missing MacSide runtime files."}'
    exit 1
}

BACKUP=""
restore_runtime() {
    [ -n "$BACKUP" ] && [ -d "$BACKUP" ] || return 0
    /usr/bin/find "$RUNTIME_DIR" -mindepth 1 -maxdepth 1 ! -name MacSide.app \
        -exec /bin/rm -rf {} + 2>/dev/null || true
    for name in phone macos core scripts docs; do
        if [ -d "$BACKUP/$name" ]; then
            /usr/bin/ditto "$BACKUP/$name" "$RUNTIME_DIR/$name" >/dev/null 2>&1 || true
        fi
    done
    for name in README.md TLDR.md INSTALL.md Brewfile LICENSE install-helpers.command start.command update.command; do
        if [ -e "$BACKUP/$name" ]; then
            /bin/cp -p "$BACKUP/$name" "$RUNTIME_DIR/$name" >/dev/null 2>&1 || true
        fi
    done
}
fail_install() {
    restore_runtime
    print -r -- "{\"ok\":false,\"message\":\"$1\"}"
    exit 1
}

/bin/mkdir -p "$STATE_DIR/backups" "$STATE_DIR/update" || exit 1
BACKUP="$STATE_DIR/backups/runtime-before-$CURRENT-$(/bin/date +%Y%m%d%H%M%S)"
/bin/rm -rf "$BACKUP" || exit 1
/usr/bin/ditto "$RUNTIME_DIR" "$BACKUP" >/dev/null 2>&1 || exit 1

# Replace runtime files first; the running native app keeps executing from its
# own bundle until the next launch, so nothing is swapped underneath it.
if ! /usr/bin/find "$RUNTIME_DIR" -mindepth 1 -maxdepth 1 ! -name MacSide.app \
    -exec /bin/rm -rf {} + 2>/dev/null; then
    fail_install "Could not clear the old runtime files."
fi
/usr/bin/ditto "$SRC/phone" "$RUNTIME_DIR/phone" >/dev/null 2>&1 \
    || fail_install "Could not install the updated phone panel files."
/usr/bin/ditto "$SRC/macos" "$RUNTIME_DIR/macos" >/dev/null 2>&1 \
    || fail_install "Could not install the updated macOS runtime files."
/usr/bin/ditto "$SRC/scripts" "$RUNTIME_DIR/scripts" >/dev/null 2>&1 \
    || fail_install "Could not install the updated helper scripts."
/usr/bin/ditto "$SRC/docs" "$RUNTIME_DIR/docs" >/dev/null 2>&1 \
    || fail_install "Could not install the updated docs."
for name in README.md TLDR.md INSTALL.md Brewfile LICENSE install-helpers.command start.command update.command; do
    if [ -e "$SRC/$name" ]; then
        if [ -L "$RUNTIME_DIR/$name" ]; then fail_install "Refusing to write through a symlink."; fi
        /bin/cp -p "$SRC/$name" "$RUNTIME_DIR/$name" >/dev/null 2>&1 \
            || fail_install "Could not install $name."
    fi
done
/bin/chmod +x "$RUNTIME_DIR/Brewfile" "$RUNTIME_DIR"/*.command "$RUNTIME_DIR"/scripts/*.sh 2>/dev/null || true

# Stage the full native app too. On next launch MacSide swaps the bundle, so
# the app shell itself updates as well as the bundled runtime.
if [ -d "$SRC/MacSide.app" ]; then
    STAGED="$STATE_DIR/update/MacSide-new.app"
    /bin/rm -rf "$STAGED" || fail_install "Could not clear the staged app bundle."
    /usr/bin/ditto "$SRC/MacSide.app" "$STAGED" >/dev/null 2>&1 \
        || fail_install "Could not stage the updated app bundle."
    if [ "$ALLOW_UNSIGNED_UPDATES" != "1" ] || [ -n "$TEAM_ID" ]; then
        if ! /bin/zsh "$HELPER" verify-app "$STAGED" "$TEAM_ID"; then
            /bin/rm -rf "$STAGED" || true
            fail_install "Staged app bundle failed signature verification."
        fi
        if ! "$PY" - "$STAGED" "$LATEST" "$TEAM_ID" > "$STATE_DIR/update/app-update.json" <<'PY'
import json
import sys
print(json.dumps({
    "bundle": sys.argv[1],
    "version": sys.argv[2],
    "needs_restart": True,
    "team_id": sys.argv[3],
    "verified": True,
}))
PY
        then
            fail_install "Could not record the staged app update."
        fi
        printf '%s\n' "$TEAM_ID" > "$STATE_DIR/update/expected-team-id" \
            || fail_install "Could not record the expected Team ID."
    else
        # Unverified: stage app bundle but do not verify; do not set app-update.json swap.
        print -r -- "Unverified update: staged app bundle without signature verification; app bundle swap will be skipped." >&2
        /bin/rm -rf "$STAGED" || true
    fi
fi

if ! "$PY" - "$LATEST" > "$STATE_DIR/update/installed.json" <<'PY'
import json
import sys
print(json.dumps({"ok": True, "available": True, "version": sys.argv[1], "needs_restart": True}))
PY
then
    fail_install "Could not record the installed version."
fi
/bin/cat "$STATE_DIR/update/installed.json" || exit 1
