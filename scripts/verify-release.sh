#!/bin/zsh
# Created by @Blazey485 — MacSide · https://github.com/Blazey485/MacSide
# SPDX-License-Identifier: MIT
# Fail-closed verification for downloaded MacSide release archives.
#
# Usage:
#   zsh scripts/verify-release.sh verify-release <zip> <dest> [manifest-url] [manifest-required]
#   zsh scripts/verify-release.sh verify-app <app> [expected-team-id]
#
# No Team ID is committed to this repo (local builds are ad-hoc signed), so
# MACSIDE_TEAM_ID is required. MACSIDE_MANIFEST_URL overrides the manifest
# location. All network fetches use HTTPS with curl -fsSL (certificates are
# always verified). This helper never extracts symlinks or paths outside the
# expected MacSide/ tree, and never executes anything from the archive.
set -eu

PROG="${0:t}"
die() {
    print -ru2 -- "$PROG: $*"
    exit 1
}

find_python() {
    local candidate path
    if [ -n "${MACSIDE_PYTHON:-}" ] && [ -x "$MACSIDE_PYTHON" ]; then
        printf '%s\n' "$MACSIDE_PYTHON"
        return 0
    fi
    for candidate in /usr/bin/python3 python3 /opt/homebrew/bin/python3 /usr/local/bin/python3; do
        path="$(command -v "$candidate" 2>/dev/null || true)"
        [ -n "$path" ] || continue
        if "$path" -c 'import sys; raise SystemExit(0 if sys.version_info >= (3, 8) else 1)' >/dev/null 2>&1; then
            printf '%s\n' "$path"
            return 0
        fi
    done
    return 1
}

# Verify a real, signed, notarized app bundle. The Team ID check is mandatory:
# an ad-hoc signature or an unexpected identity is never accepted.
verify_app() {
    local app="$1" team="${2:-${MACSIDE_TEAM_ID:-}}"
    local codesign actual path

    [ -n "$app" ] || die "no app bundle supplied"
    [ -n "$team" ] || die "MACSIDE_TEAM_ID is required (no Team ID is stored in this repo)"
    if [ -L "$app" ]; then die "app bundle path is a symlink: $app"; fi
    [ -d "$app" ] || die "app bundle is missing: $app"
    for path in "$app/Contents" "$app/Contents/MacOS" \
        "$app/Contents/Info.plist" "$app/Contents/MacOS/MacSide"; do
        if [ -L "$path" ]; then die "app bundle contains a symlink: $path"; fi
        [ -e "$path" ] || die "app bundle is incomplete: $path"
    done
    [ -f "$app/Contents/Info.plist" ] || die "Info.plist is not a regular file"

    codesign=/usr/bin/codesign
    if [ ! -x "$codesign" ]; then
        codesign="$(command -v codesign 2>/dev/null || true)"
    fi
    [ -n "$codesign" ] && [ -x "$codesign" ] || die "codesign is unavailable; refusing to install"
    "$codesign" --verify --deep --strict --verbose=2 "$app" >/dev/null 2>&1 \
        || die "code signature verification failed"
    actual="$("$codesign" -dvvv "$app" 2>&1 \
        | /usr/bin/awk -F= '/^TeamIdentifier=/ { gsub(/[[:space:]]+$/, "", $2); print $2; exit }')"
    [ "$actual" = "$team" ] || die "TeamIdentifier '$actual' does not match expected '$team'"

    # spctl is the local Gatekeeper/notarization assessment. Require it when the
    # tool exists (it does on every supported macOS version).
    if [ -x /usr/bin/spctl ]; then
        /usr/bin/spctl -a -vv -t install "$app" >/dev/null 2>&1 \
            || die "notarization assessment failed (spctl -a -vv -t install)"
    fi
}

MODE="${1:-}"
case "$MODE" in
    verify-app)
        verify_app "${2:-}" "${3:-${MACSIDE_TEAM_ID:-}}"
        ;;

    verify-release)
        ZIP="${2:-}"
        DEST="${3:-}"
        MANIFEST_URL="${4:-${MACSIDE_MANIFEST_URL:-}}"
        MANIFEST_REQUIRED="${5:-0}"
        [ -n "$ZIP" ] || die "no ZIP supplied"
        [ -n "$DEST" ] || die "no destination supplied"
        if [ -L "$ZIP" ]; then die "ZIP path is a symlink: $ZIP"; fi
        [ -f "$ZIP" ] || die "ZIP is missing: $ZIP"
        [ -n "${MACSIDE_TEAM_ID:-}" ] || die "MACSIDE_TEAM_ID is required (no Team ID is stored in this repo)"

        /bin/mkdir -p "$DEST" || die "could not create staging directory"
        /bin/chmod 700 "$DEST" || die "could not protect staging directory"

        PY="$(find_python)" || die "Python 3.8+ is required to validate the release archive"

        MANIFEST_FILE=""
        if [ -n "$MANIFEST_URL" ]; then
            case "$MANIFEST_URL" in
                https://*) ;;
                *) die "manifest URL must use HTTPS: $MANIFEST_URL" ;;
            esac
            MANIFEST_FILE="$DEST/.macside-manifest"
            if ! /usr/bin/curl -fsSL --connect-timeout 5 --max-time 30 \
                "$MANIFEST_URL" -o "$MANIFEST_FILE" >/dev/null 2>&1; then
                if [ "$MANIFEST_REQUIRED" = "1" ]; then
                    die "could not fetch the required SHA-256 manifest over HTTPS"
                fi
                # Older releases may not publish a manifest. The mandatory
                # signature/Team ID/notarization checks below still apply.
                MANIFEST_FILE=""
                print -ru2 -- "$PROG: no SHA-256 manifest available; requiring signature verification only"
            fi
        fi

        if ! "$PY" - "$ZIP" "$DEST" "$MANIFEST_FILE" <<'PY'
import hashlib
import json
import os
import re
import stat
import sys
import shutil
import zipfile

zip_path, dest, manifest_path = sys.argv[1:4]


def fail(message):
    print("verify-release: %s" % message, file=sys.stderr)
    raise SystemExit(1)


def clean_name(name):
    name = name.strip()
    if name.startswith(("/", "\\")) or re.match(r"^[A-Za-z]:", name):
        fail("absolute path in archive or manifest: %r" % name)
    parts = [p for p in name.replace("\\", "/").split("/") if p not in ("", ".")]
    if ".." in parts:
        fail("parent traversal in archive or manifest: %r" % name)
    return "/".join(parts)


if not os.path.isfile(zip_path) or os.path.islink(zip_path):
    fail("ZIP is not a regular file")
if not os.path.isdir(dest) or os.path.islink(dest):
    fail("staging directory is not a real directory")

dest_real = os.path.realpath(dest)
files = {}
directories = set()
try:
    archive = zipfile.ZipFile(zip_path)
except Exception as error:
    fail("cannot open ZIP: %s" % error)

for info in archive.infolist():
    raw = info.filename
    if not raw or "\x00" in raw:
        fail("invalid entry name in ZIP")
    name = clean_name(raw)
    # ditto's AppleDouble metadata is not part of the runtime.
    if name.startswith("__MACOSX/") or os.path.basename(name).startswith("._"):
        continue
    if name != "MacSide" and not name.startswith("MacSide/"):
        fail("unexpected path in ZIP: %r" % raw)
    mode = info.external_attr >> 16
    if info.create_system == 3 and mode:
        if stat.S_ISLNK(mode) or stat.S_ISBLK(mode) or stat.S_ISCHR(mode) \
                or stat.S_ISFIFO(mode) or stat.S_ISSOCK(mode):
            fail("symlink or special file in ZIP: %r" % raw)
    if info.is_dir():
        directories.add(name)
        continue
    files[name] = info
    parent = os.path.dirname(name)
    while parent and parent != "MacSide":
        directories.add(parent)
        parent = os.path.dirname(parent)

required = (
    "MacSide/macos/server.py",
    "MacSide/scripts/update.sh",
    "MacSide/MacSide.app/Contents/Info.plist",
    "MacSide/MacSide.app/Contents/MacOS/MacSide",
)
for name in required:
    if name not in files:
        fail("ZIP is missing required file: %s" % name)

# Create directories first; then write only regular files. No symlinks are
# created, so no copy can follow an attacker-controlled link.
for name in sorted(directories):
    target = os.path.join(dest, *name.split("/"))
    if os.path.commonpath((dest_real, os.path.realpath(target))) != dest_real:
        fail("entry escapes staging directory: %s" % name)
    os.makedirs(target, mode=0o755, exist_ok=True)

for name in sorted(files):
    info = files[name]
    target = os.path.join(dest, *name.split("/"))
    if os.path.commonpath((dest_real, os.path.realpath(target))) != dest_real:
        fail("entry escapes staging directory: %s" % name)
    if os.path.islink(target):
        fail("refusing to write through symlink: %s" % name)
    os.makedirs(os.path.dirname(target), exist_ok=True)
    try:
        with archive.open(info) as source, open(target, "wb") as output:
            shutil.copyfileobj(source, output, 1024 * 1024)
    except Exception as error:
        fail("could not extract %s: %s" % (name, error))
    permissions = (info.external_attr >> 16) & 0o777
    os.chmod(target, permissions or 0o644)

archive.close()

# A manifest is optional for older releases, but when present every usable
# entry must match. The ZIP itself and extracted runtime files are checked.
if manifest_path:
    try:
        with open(manifest_path, encoding="utf-8", errors="replace") as handle:
            text = handle.read()
    except Exception as error:
        fail("cannot read manifest: %s" % error)
    expected = {}
    stripped = text.strip()
    if stripped.startswith("{"):
        try:
            data = json.loads(stripped)
        except Exception as error:
            fail("invalid JSON manifest: %s" % error)
        items = data.get("files", data) if isinstance(data, dict) else {}
        if not isinstance(items, dict):
            fail("JSON manifest has no file map")
        for name, value in items.items():
            if isinstance(value, dict):
                value = value.get("sha256", "")
            expected[clean_name(str(name))] = str(value).lower()
    else:
        for line in text.splitlines():
            match = re.match(r"^\s*([0-9a-fA-F]{64})\s+\*?(.+?)\s*$", line)
            if match:
                expected[clean_name(match.group(2))] = match.group(1).lower()
    if not expected:
        fail("manifest contains no SHA-256 hashes")

    def digest(path):
        hasher = hashlib.sha256()
        with open(path, "rb") as handle:
            for chunk in iter(lambda: handle.read(1024 * 1024), b""):
                hasher.update(chunk)
        return hasher.hexdigest()

    checked = 0
    zip_name = os.path.basename(zip_path)
    for name, wanted in expected.items():
        if not re.fullmatch(r"[0-9a-f]{64}", wanted):
            fail("bad SHA-256 value for %s" % name)
        if name == zip_name:
            target = zip_path
        elif name.startswith("MacSide/") or name == "MacSide":
            target = os.path.join(dest, *name.split("/"))
        else:
            continue
        if not os.path.isfile(target) or os.path.islink(target):
            fail("manifest entry is missing from release: %s" % name)
        if digest(target) != wanted:
            fail("SHA-256 mismatch for %s" % name)
        checked += 1
    if checked == 0:
        fail("manifest does not describe this release")

PY
        then
        die "release archive failed validation"
    fi

    verify_app "$DEST/MacSide/MacSide.app" "${MACSIDE_TEAM_ID:-}"
    ;;

*)
    die "usage: verify-release.sh verify-release <zip> <dest> [manifest-url] | verify-app <app> [team-id]"
    ;;
esac
