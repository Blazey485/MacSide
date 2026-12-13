#!/bin/zsh
# Created by @Blazey485 — MacSide · https://github.com/Blazey485/MacSide
# SPDX-License-Identifier: MIT
# Fail-closed verification for downloaded MacSide release archives.
#
# Usage:
#   zsh scripts/verify-release.sh verify-release <zip> <dest> [manifest-url]
#   zsh scripts/verify-release.sh verify-app <app>
#
# MacSide releases are unsigned community builds distributed only from
# GitHub Releases, so there is no Developer ID / Team ID to verify against.
# Integrity comes from the release's SHA256SUMS manifest instead, and it is
# ALWAYS required: the ZIP must have an entry in the manifest and its hash
# must match BEFORE anything is extracted, every file the manifest lists
# must match the extracted copy, and any extracted file the manifest does
# not list is refused. Bundle checks are structural (real bundle, no symlink
# tricks) plus a codesign verification of whatever signature the bundle
# carries (local builds are ad-hoc signed). MACSIDE_MANIFEST_URL overrides
# the manifest location. All network fetches use HTTPS with curl -fsSL
# (certificates are always verified, redirects stay on HTTPS, downloads are
# size-capped). This helper never extracts symlinks or paths outside the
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

# Verify the structure of an app bundle and that its signature (ad-hoc for
# local/GitHub builds) is intact. Identity is not checked: unsigned
# distribution means integrity is established by SHA256SUMS at download
# time, not by who signed the bundle.
verify_app() {
    local app="$1"
    local codesign path

    [ -n "$app" ] || die "no app bundle supplied"
    if [ -L "$app" ]; then die "app bundle path is a symlink: $app"; fi
    [ -d "$app" ] || die "app bundle is missing: $app"
    for path in "$app/Contents" "$app/Contents/MacOS" \
        "$app/Contents/Info.plist" "$app/Contents/MacOS/MacSide"; do
        if [ -L "$path" ]; then die "app bundle contains a symlink: $path"; fi
        [ -e "$path" ] || die "app bundle is incomplete: $path"
    done
    [ -f "$app/Contents/Info.plist" ] || die "Info.plist is not a regular file"
    [ -f "$app/Contents/MacOS/MacSide" ] || die "app executable is not a regular file"
    [ -x "$app/Contents/MacOS/MacSide" ] || die "app executable is not executable"

    codesign=/usr/bin/codesign
    if [ ! -x "$codesign" ]; then
        codesign="$(command -v codesign 2>/dev/null || true)"
    fi
    [ -n "$codesign" ] && [ -x "$codesign" ] || die "codesign is unavailable; refusing to install"
    "$codesign" --verify --deep --strict --verbose=2 "$app" >/dev/null 2>&1 \
        || die "code signature verification failed (the bundle must carry an intact signature; local builds are ad-hoc signed)"
}

MODE="${1:-}"
case "$MODE" in
    verify-app)
        verify_app "${2:-}"
        ;;

    verify-release)
        ZIP="${2:-}"
        DEST="${3:-}"
        # $5 (manifest-required) is accepted for caller compatibility but
        # ignored: a manifest is always required. There is deliberately no
        # fail-open mode in this helper.
        MANIFEST_URL="${4:-${MACSIDE_MANIFEST_URL:-}}"
        [ -n "$ZIP" ] || die "no ZIP supplied"
        [ -n "$DEST" ] || die "no destination supplied"
        if [ -L "$ZIP" ]; then die "ZIP path is a symlink: $ZIP"; fi
        [ -f "$ZIP" ] || die "ZIP is missing: $ZIP"
        [ -n "$MANIFEST_URL" ] || die "a SHA256SUMS manifest URL is required; refusing to install an unverifiable archive"

        /bin/mkdir -p "$DEST" || die "could not create staging directory"
        /bin/chmod 700 "$DEST" || die "could not protect staging directory"

        PY="$(find_python)" || die "Python 3.8+ is required to validate the release archive"

        case "$MANIFEST_URL" in
            https://*) ;;
            *) die "manifest URL must use HTTPS: $MANIFEST_URL" ;;
        esac
        MANIFEST_FILE="$DEST/.macside-manifest"
        if ! /usr/bin/curl -fsSL --proto-redir '=https' --max-filesize 10485760 \
            --connect-timeout 5 --max-time 30 \
            "$MANIFEST_URL" -o "$MANIFEST_FILE" >/dev/null 2>&1; then
            die "could not fetch the required SHA-256 manifest over HTTPS"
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


def digest(path):
    hasher = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            hasher.update(chunk)
    return hasher.hexdigest()


if not os.path.isfile(zip_path) or os.path.islink(zip_path):
    fail("ZIP is not a regular file")
if not os.path.isdir(dest) or os.path.islink(dest):
    fail("staging directory is not a real directory")

dest_real = os.path.realpath(dest)

# Parse the manifest and verify the ZIP itself BEFORE extracting anything.
# A tampered or mismatched download is refused while it is still just a file.
expected = {}
if manifest_path:
    try:
        with open(manifest_path, encoding="utf-8", errors="replace") as handle:
            text = handle.read()
    except Exception as error:
        fail("cannot read manifest: %s" % error)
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
            if not line.strip():
                continue
            match = re.match(r"^\s*([0-9a-fA-F]{64})\s+\*?(.+?)\s*$", line)
            if not match:
                fail("malformed line in SHA256SUMS manifest: %r" % line)
            expected[clean_name(match.group(2))] = match.group(1).lower()
    if not expected:
        fail("manifest contains no SHA-256 hashes")

    zip_name = os.path.basename(zip_path)
    if zip_name not in expected:
        fail("manifest has no entry for %s; refusing unverified archive" % zip_name)
    wanted = expected[zip_name]
    if not re.fullmatch(r"[0-9a-f]{64}", wanted):
        fail("bad SHA-256 value for %s" % zip_name)
    if digest(zip_path) != wanted:
        fail("SHA-256 mismatch for %s (download does not match the release manifest)" % zip_name)

files = {}
directories = set()
try:
    archive = zipfile.ZipFile(zip_path)
except Exception as error:
    fail("cannot open ZIP: %s" % error)

# Refuse expansion bombs before writing anything.
total_size = sum(info.file_size for info in archive.infolist() if not info.is_dir())
if total_size > 512 * 1024 * 1024:
    fail("archive expands beyond 512 MB; refusing to extract")

for info in archive.infolist():
    raw = info.filename
    if not raw or "\x00" in raw:
        fail("invalid entry name in ZIP")
    name = clean_name(raw)
    # ditto's AppleDouble metadata is not part of the runtime. Directory
    # entries clean to a bare "__MACOSX" (trailing slash stripped), so match
    # that too — make-release.sh zips always carry these entries.
    if name == "__MACOSX" or name.startswith("__MACOSX/") \
            or os.path.basename(name).startswith("._"):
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

# Every file the manifest lists under MacSide/ must match what was extracted,
# and every extracted file must be listed — a file smuggled into the ZIP but
# omitted from the manifest is refused, not installed unchecked. The ZIP
# entry was already verified above; unrelated entries (the release DMG line
# that CI appends) are skipped.
if expected:
    listed = {name for name in expected
              if name.startswith("MacSide/") or name == "MacSide"}
    unlisted = sorted(set(files) - listed)
    if unlisted:
        fail("ZIP contains files not listed in the SHA256SUMS manifest: %s"
             % ", ".join(unlisted[:5]))
    checked = 0
    zip_name = os.path.basename(zip_path)
    for name, wanted in sorted(expected.items()):
        if name == zip_name:
            continue
        if not re.fullmatch(r"[0-9a-f]{64}", wanted):
            fail("bad SHA-256 value for %s" % name)
        if name.startswith("MacSide/") or name == "MacSide":
            target = os.path.join(dest, *name.split("/"))
        else:
            continue
        if not os.path.isfile(target) or os.path.islink(target):
            fail("manifest entry is missing from release: %s" % name)
        if digest(target) != wanted:
            fail("SHA-256 mismatch for %s" % name)
        checked += 1
    if checked == 0:
        fail("manifest does not describe the extracted release files")

PY
        then
        die "release archive failed validation"
    fi

    verify_app "$DEST/MacSide/MacSide.app"
    ;;

*)
    die "usage: verify-release.sh verify-release <zip> <dest> [manifest-url] [manifest-required] | verify-app <app>"
    ;;
esac
