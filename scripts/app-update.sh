#!/bin/zsh
# Created by @Blazey485 — MacSide · https://github.com/Blazey485/MacSide
# SPDX-License-Identifier: MIT
# Native-app update helper. Checks GitHub for a newer MacSide release and can
# install it by replacing only the bundled runtime files, preserving state.
#
# MacSide is distributed unsigned from GitHub Releases only, so installs are
# verified by integrity, not identity: the release's SHA256SUMS manifest is
# required, and the downloaded MacSide.zip must match its manifest hash
# before anything is extracted or installed. Any network problem, API error,
# malformed response, missing asset, or checksum mismatch fails closed with
# a human-readable JSON message; the running app is never half-updated.
set -u

APP_DIR="$(cd "$(dirname "$0")/.." && pwd)"
REPO_API="${MACSIDE_UPDATE_API:-https://api.github.com/repos/Blazey485/MacSide/releases/latest}"
RELEASE_URL_EXPLICIT="${MACSIDE_RELEASE_URL:-}"
RELEASE_URL="${RELEASE_URL_EXPLICIT:-https://github.com/Blazey485/MacSide/releases/latest/download/MacSide.zip}"
MODE="${1:-check}"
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
case "$MANIFEST_URL" in
    https://*|"") ;;
    *) print -r -- '{"ok":false,"message":"MACSIDE_MANIFEST_URL must use HTTPS."}'; exit 1 ;;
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

json_error() {
    "$PY" - "$1" <<'PY'
import json
import sys
print(json.dumps({"ok": False, "message": sys.argv[1]}))
PY
}

CURRENT="$(version_from_plist "$VERSION_PLIST")"

TMP="$(/usr/bin/mktemp -d /tmp/macside-app-update.XXXXXX)" || exit 1
/bin/chmod 700 "$TMP" || exit 1
trap '/bin/rm -rf "$TMP"' EXIT

# Fetch the latest-release JSON. The HTTP status is kept so offline, rate
# limiting, and API errors can be reported distinctly instead of collapsing
# into one vague "could not reach GitHub" failure.
LATEST_JSON="$TMP/latest.json"
HTTP_CODE="$(/usr/bin/curl -sSL --connect-timeout 5 --max-time 20 \
    -H 'Accept: application/vnd.github+json' -H 'User-Agent: MacSide-Updater' \
    -o "$LATEST_JSON" -w '%{http_code}' "$REPO_API" 2>/dev/null)"
CURL_STATUS=$?
if [ "$CURL_STATUS" -ne 0 ] || [ -z "$HTTP_CODE" ] || [ "$HTTP_CODE" = "000" ]; then
    json_error "Could not reach GitHub. Check your internet connection and try again."
    exit 1
fi
case "$HTTP_CODE" in
    403|429)
        json_error "GitHub rate limit reached (HTTP $HTTP_CODE). Wait a few minutes, then check again."
        exit 1
        ;;
    2*) ;;
    *)
        json_error "GitHub returned an error (HTTP $HTTP_CODE) while looking for the latest MacSide release."
        exit 1
        ;;
esac

# Parse the release once: latest version (numeric dotted prefix of the tag),
# whether it is newer than the installed version, the release page URL and
# notes summary, and the tag-specific MacSide.zip / SHA256SUMS asset URLs.
# Using the fetched release's own asset URLs (instead of
# releases/latest/download) means what gets installed is the release that
# was checked, even if a newer tag appears in between.
PARSED_JSON="$TMP/parsed.json"
"$PY" - "$LATEST_JSON" "$CURRENT" "$PARSED_JSON" <<'PY'
import json
import re
import sys

src, current, out_path = sys.argv[1:4]

def fail(message):
    with open(out_path, "w", encoding="utf-8") as handle:
        json.dump({"ok": False, "message": message}, handle)

def version_parts(text):
    match = re.match(r"v?(\d+(?:\.\d+)*)", str(text or "").strip())
    if not match:
        return None, ""
    numeric = match.group(1)
    return [int(p) for p in numeric.split(".")], numeric

try:
    with open(src, encoding="utf-8") as handle:
        data = json.load(handle)
except Exception:
    fail("GitHub returned an unexpected response (not valid JSON). Nothing was downloaded.")
    raise SystemExit(0)
if not isinstance(data, dict):
    fail("GitHub returned an unexpected response. Nothing was downloaded.")
    raise SystemExit(0)

latest_parts, latest = version_parts(data.get("tag_name") or data.get("name"))
if latest_parts is None:
    fail("GitHub did not return a usable version number. Nothing was downloaded.")
    raise SystemExit(0)
current_parts, _ = version_parts(current)
if current_parts is None:
    current_parts = [0]

width = max(len(latest_parts), len(current_parts))
available = (latest_parts + [0] * (width - len(latest_parts)) >
             current_parts + [0] * (width - len(current_parts)))

def asset_url(name):
    for asset in data.get("assets") or []:
        if not isinstance(asset, dict) or asset.get("name") != name:
            continue
        url = asset.get("browser_download_url") or ""
        if isinstance(url, str) and url.startswith("https://"):
            return url
    return ""

page_url = data.get("html_url") or ""
if not (isinstance(page_url, str) and page_url.startswith("https://")):
    page_url = "https://github.com/Blazey485/MacSide/releases"

notes = data.get("body") or ""
if not isinstance(notes, str):
    notes = str(notes)

with open(out_path, "w", encoding="utf-8") as handle:
    json.dump({
        "ok": True,
        "current": current,
        "latest": latest,
        "available": available,
        "url": page_url,
        "notes": notes[:2000],
        "zip_url": asset_url("MacSide.zip"),
        "manifest_url": asset_url("SHA256SUMS"),
    }, handle)
PY
[ -f "$PARSED_JSON" ] || { json_error "Could not read GitHub's release information."; exit 1; }

PARSED_OK="$("$PY" -c 'import json,sys
try:
    print("1" if json.load(open(sys.argv[1])).get("ok") else "0")
except Exception:
    print("0")' "$PARSED_JSON")"
if [ "$PARSED_OK" != "1" ]; then
    "$PY" - "$PARSED_JSON" <<'PY'
import json
import sys
try:
    print(json.dumps({"ok": False, "message": json.load(open(sys.argv[1])).get("message", "GitHub returned an unexpected response.")}))
except Exception:
    print('{"ok":false,"message":"GitHub returned an unexpected response."}')
PY
    exit 1
fi

json_field() {
    "$PY" - "$PARSED_JSON" "$1" <<'PY'
import json
import sys
try:
    value = json.load(open(sys.argv[1])).get(sys.argv[2], "")
except Exception:
    value = ""
if isinstance(value, bool):
    print("1" if value else "0")
else:
    print(value)
PY
}
LATEST="$(json_field latest)"
HAS_UPDATE="$(json_field available)"
RELEASE_PAGE_URL="$(json_field url)"
[ -z "$MANIFEST_URL" ] && MANIFEST_URL="$(json_field manifest_url)"
if [ -z "$RELEASE_URL_EXPLICIT" ]; then
    RELEASE_URL="$(json_field zip_url)"
fi

if [ "$MODE" = "check" ]; then
    "$PY" - "$PARSED_JSON" <<'PY'
import json
import sys
data = json.load(open(sys.argv[1]))
available = bool(data.get("available"))
print(json.dumps({
    "ok": True,
    "current": data.get("current", ""),
    "latest": data.get("latest", ""),
    "available": available,
    "message": ("Version %s is available." % data.get("latest", "")) if available else "MacSide is up to date.",
    "url": data.get("url", ""),
    "notes": data.get("notes", ""),
}))
PY
    exit 0
fi

if [ "$MODE" != "install" ]; then
    json_error "Unknown update mode."
    exit 1
fi

if [ "$HAS_UPDATE" != "1" ]; then
    print -r -- '{"ok":true,"available":false,"message":"MacSide is already up to date."}'
    exit 0
fi

# Fail closed before downloading anything: without the release's SHA256SUMS
# manifest there is no integrity check to run, and without the zip asset
# there is nothing whose hash the manifest could describe.
if [ -z "$MANIFEST_URL" ]; then
    json_error "Update refused: this release has no SHA256SUMS manifest, so the download cannot be verified. Nothing was installed."
    exit 1
fi
if [ -z "$RELEASE_URL" ]; then
    json_error "Update refused: this release has no MacSide.zip download. Nothing was installed."
    exit 1
fi
[ -f "$HELPER" ] || {
    json_error "Update verification helper is missing."
    exit 1
}

if ! /usr/bin/curl -fsSL --connect-timeout 5 --max-time 120 \
    "$RELEASE_URL?t=$(/bin/date +%s)" -o "$TMP/MacSide.zip" >/dev/null 2>&1; then
    json_error "Could not download the update. Check your internet connection and try again."
    exit 1
fi

# Verify before extraction or execution: the ZIP's hash must match the
# release SHA256SUMS manifest, ZIP entry safety is enforced, every file the
# manifest lists must match, and the extracted app bundle must be structurally
# sound with an intact (ad-hoc) signature.
if ! /bin/zsh "$HELPER" verify-release "$TMP/MacSide.zip" "$TMP/unpacked" "$MANIFEST_URL" 1; then
    json_error "Update refused: the download did not match the release SHA256SUMS checksums, or failed safety checks. Nothing was installed."
    exit 1
fi

SRC="$TMP/unpacked/MacSide"
[ -d "$SRC" ] || {
    json_error "The update package is missing MacSide runtime files."
    exit 1
}

BACKUP=""
STAGED=""
MARKER_WRITTEN=0
restore_runtime() {
    [ -n "$BACKUP" ] && [ -d "$BACKUP" ] || return 0
    /usr/bin/find "$RUNTIME_DIR" -mindepth 1 -maxdepth 1 ! -name MacSide.app \
        -exec /bin/rm -rf {} + 2>/dev/null || true
    for name in phone macos core scripts docs; do
        if [ -d "$BACKUP/$name" ]; then
            /usr/bin/ditto "$BACKUP/$name" "$RUNTIME_DIR/$name" >/dev/null 2>&1 || true
        fi
    done
    for name in README.md NAVIGATION.md Brewfile LICENSE install-helpers.command start.command update.command; do
        if [ -e "$BACKUP/$name" ]; then
            /bin/cp -p "$BACKUP/$name" "$RUNTIME_DIR/$name" >/dev/null 2>&1 || true
        fi
    done
}
fail_install() {
    restore_runtime
    # A rolled-back runtime must not leave a pending app-swap marker behind:
    # on the next launch the staged shell would otherwise be swapped in over
    # the restored (old) runtime.
    if [ "$MARKER_WRITTEN" = "1" ]; then
        /bin/rm -f "$STATE_DIR/update/app-update.json" 2>/dev/null || true
    fi
    if [ -n "$STAGED" ]; then
        /bin/rm -rf "$STAGED" 2>/dev/null || true
    fi
    json_error "$1"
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
for name in README.md NAVIGATION.md Brewfile LICENSE install-helpers.command start.command update.command; do
    if [ -e "$SRC/$name" ]; then
        if [ -L "$RUNTIME_DIR/$name" ]; then fail_install "Refusing to write through a symlink."; fi
        /bin/cp -p "$SRC/$name" "$RUNTIME_DIR/$name" >/dev/null 2>&1 \
            || fail_install "Could not install $name."
    fi
done
/bin/chmod +x "$RUNTIME_DIR/Brewfile" "$RUNTIME_DIR"/*.command "$RUNTIME_DIR"/scripts/*.sh 2>/dev/null || true

# Stage the full native app too. On next launch MacSide swaps the bundle, so
# the app shell itself updates as well as the bundled runtime. The staged
# bundle is re-checked structurally, and its Info.plist version must be the
# release that was checked — a mismatch means the wrong bundle was staged.
if [ -d "$SRC/MacSide.app" ]; then
    STAGED="$STATE_DIR/update/MacSide-new.app"
    /bin/rm -rf "$STAGED" || fail_install "Could not clear the staged app bundle."
    /usr/bin/ditto "$SRC/MacSide.app" "$STAGED" >/dev/null 2>&1 \
        || fail_install "Could not stage the updated app bundle."
    if ! /bin/zsh "$HELPER" verify-app "$STAGED"; then
        fail_install "Staged app bundle failed verification."
    fi
    STAGED_VERSION="$(version_from_plist "$STAGED/Contents/Info.plist")"
    VERSION_MATCH="$("$PY" - "$STAGED_VERSION" "$LATEST" <<'PY'
import re
import sys

def parts(text):
    match = re.match(r"v?(\d+(?:\.\d+)*)", str(text or "").strip())
    return [int(p) for p in match.group(1).split(".")] if match else None

staged, latest = parts(sys.argv[1]), parts(sys.argv[2])
if staged is None or latest is None:
    print("0")
else:
    width = max(len(staged), len(latest))
    print("1" if staged + [0] * (width - len(staged)) == latest + [0] * (width - len(latest)) else "0")
PY
)"
    if [ "$VERSION_MATCH" != "1" ]; then
        fail_install "Staged app version $STAGED_VERSION does not match the checked release $LATEST; refusing to stage it."
    fi
    if ! "$PY" - "$STAGED" "$LATEST" > "$STATE_DIR/update/app-update.json" <<'PY'
import json
import sys
print(json.dumps({
    "bundle": sys.argv[1],
    "version": sys.argv[2],
    "needs_restart": True,
    "verified": True,
    "checksum_verified": True,
}))
PY
    then
        fail_install "Could not record the staged app update."
    fi
    MARKER_WRITTEN=1
fi

if ! "$PY" - "$LATEST" > "$STATE_DIR/update/installed.json" <<'PY'
import json
import sys
print(json.dumps({"ok": True, "available": True, "version": sys.argv[1], "needs_restart": True, "checksum_verified": True}))
PY
then
    fail_install "Could not record the installed version."
fi
/bin/cat "$STATE_DIR/update/installed.json" || exit 1
