#!/bin/zsh
# Created by @Blazey485 — MacSide · https://github.com/Blazey485/MacSide
# SPDX-License-Identifier: MIT
# Update MacSide from GitHub. Works for git checkouts and release ZIP installs.
# Safe by design: skips local edits, offline machines and broken downloads.
set -u

RELEASE_URL="${MACSIDE_RELEASE_URL:-https://github.com/Blazey485/MacSide/releases/latest/download/MacSide.zip}"
TEAM_ID="${MACSIDE_TEAM_ID:-}"
MANIFEST_URL="${MACSIDE_MANIFEST_URL:-}"

case "$RELEASE_URL" in
    https://*) ;;
    *) echo "MACSIDE_RELEASE_URL must use HTTPS." >&2; exit 1 ;;
esac

APP_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$APP_DIR" || exit 0

# --apply SOURCE DEST [ETAG] is run from a freshly unpacked release, so this
# script can replace itself without being edited while it is executing. The
# caller only sets MACSIDE_UPDATE_VERIFIED after signature/manifest checks.
if [ "${1:-}" = "--apply" ]; then
    SRC="${2:-}"
    DST="${3:-}"
    ETAG="${4:-}"
    [ -d "$SRC" ] && [ -d "$DST" ] || exit 0
    [ "${MACSIDE_UPDATE_VERIFIED:-}" = "1" ] || {
        echo "MacSide update refused: no verified download marker." >&2
        exit 1
    }
    [ -n "$TEAM_ID" ] || { echo "MACSIDE_TEAM_ID is required." >&2; exit 1; }

    HELPER="${0:h}/verify-release.sh"
    [ -f "$HELPER" ] || { echo "Update verification helper is missing." >&2; exit 1; }
    /bin/zsh "$HELPER" verify-app "$SRC/MacSide.app" "$TEAM_ID" || exit 1
    if [ -d "$SRC/MacSide.app" ]; then
        for p in "$DST/core" "$DST/phone" "$DST/macos" "$DST/scripts" "$DST/MacSide.app"; do
            if [ -L "$p" ]; then echo "Refusing to write through symlink: $p" >&2; exit 1; fi
        done
    fi

    /bin/mkdir -p "$DST/phone" "$DST/macos" || exit 1
    for name in panel.html panel.css panel.js logo-192.png manifest.webmanifest sw.js; do
        if [ -f "$SRC/phone/$name" ]; then
            if [ -L "$DST/phone/$name" ]; then exit 1; fi
            /bin/cp "$SRC/phone/$name" "$DST/phone/$name" || exit 1
        fi
    done
    for name in server.py Logo.png; do
        if [ -f "$SRC/macos/$name" ]; then
            if [ -L "$DST/macos/$name" ]; then exit 1; fi
            /bin/cp "$SRC/macos/$name" "$DST/macos/$name" || exit 1
        fi
    done
    if [ -d "$SRC/docs" ]; then
        [ -L "$DST/docs" ] && exit 1
        /usr/bin/ditto "$SRC/docs" "$DST/docs" >/dev/null 2>&1 || exit 1
    fi
    for name in README.md TLDR.md INSTALL.md NAVIGATION.md LICENSE Brewfile install-helpers.command; do
        if [ -f "$SRC/$name" ]; then
            if [ -L "$DST/$name" ]; then exit 1; fi
            /bin/cp -p "$SRC/$name" "$DST/$name" || exit 1
        fi
    done
    # Older releases kept the whole runtime in core/ (and even older ones kept
    # docs and the Brewfile there too). The layout is now phone/ + macos/ with
    # LICENSE at the root; remove the stale folder on upgrade.
    /bin/rm -rf "$DST/core" || exit 1
    for name in start.command update.command; do
        if [ -L "$DST/$name" ]; then exit 1; fi
        /bin/cp "$SRC/$name" "$DST/$name" || exit 1
    done

    # Stage the signed app first and swap only after it verifies in place. A
    # failed swap restores the previous bundle instead of leaving a half-apply.
    if [ -d "$SRC/MacSide.app" ]; then
        STAGED="$DST/.MacSide-new.app"
        OLD="$DST/.MacSide-old.app"
        /bin/rm -rf "$STAGED" "$OLD" || exit 1
        /usr/bin/ditto "$SRC/MacSide.app" "$STAGED" >/dev/null 2>&1 || exit 1
        /bin/zsh "$HELPER" verify-app "$STAGED" "$TEAM_ID" || {
            /bin/rm -rf "$STAGED" || true
            exit 1
        }
        if [ -d "$DST/MacSide.app" ]; then
            /bin/mv "$DST/MacSide.app" "$OLD" || {
                /bin/rm -rf "$STAGED" || true
                exit 1
            }
        fi
        if ! /bin/mv "$STAGED" "$DST/MacSide.app"; then
            if [ -d "$OLD" ]; then /bin/mv "$OLD" "$DST/MacSide.app" || true; fi
            exit 1
        fi
        /bin/rm -rf "$OLD" || true
    fi

    /bin/mkdir -p "$DST/scripts" || exit 1
    for file in "$SRC"/scripts/*(.N); do
        if [ -L "$DST/scripts/${file:t}" ]; then exit 1; fi
        /bin/cp "$file" "$DST/scripts/${file:t}" || exit 1
    done
    if [ -n "$ETAG" ]; then
        /bin/mkdir -p "$DST/.state" || exit 1
        printf '%s\n' "$ETAG" > "$DST/.state/release-etag" || exit 1
    fi
    echo "MacSide updated from release ZIP."
    exit 0
fi

# A normal invocation must not inherit a marker from an earlier shell.
unset MACSIDE_UPDATE_VERIFIED

GIT_BIN=/usr/bin/git
if [ ! -x "$GIT_BIN" ] || ! "$GIT_BIN" --version >/dev/null 2>&1; then
    GIT_BIN="$(command -v git 2>/dev/null || true)"
fi

if [ -n "$GIT_BIN" ] && "$GIT_BIN" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    # README tells people to edit server.py. Never overwrite those edits.
    if [ -n "$("$GIT_BIN" status --porcelain 2>/dev/null)" ]; then
        echo "MacSide update skipped: local changes in this folder."
        exit 0
    fi

    BEFORE="$("$GIT_BIN" rev-parse HEAD 2>/dev/null || true)"
    [ -n "$BEFORE" ] || exit 0

    UPSTREAM="$("$GIT_BIN" rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null || true)"
    if [ -n "$UPSTREAM" ]; then
        GIT_TERMINAL_PROMPT=0 "$GIT_BIN" -c http.lowSpeedLimit=1000 \
            -c http.lowSpeedTime=5 pull --ff-only --quiet >/dev/null 2>&1 || {
            echo "MacSide update skipped: could not reach GitHub."
            exit 0
        }
    else
        BRANCH="$("$GIT_BIN" symbolic-ref --short HEAD 2>/dev/null || true)"
        [ -n "$BRANCH" ] || exit 0
        GIT_TERMINAL_PROMPT=0 "$GIT_BIN" -c http.lowSpeedLimit=1000 \
            -c http.lowSpeedTime=5 pull --ff-only --quiet origin "$BRANCH" >/dev/null 2>&1 || {
            echo "MacSide update skipped: no upstream or could not reach GitHub."
            exit 0
        }
    fi

    AFTER="$("$GIT_BIN" rev-parse HEAD 2>/dev/null || true)"
    if [ -n "$AFTER" ] && [ "$AFTER" != "$BEFORE" ]; then
        echo "MacSide updated: $("$GIT_BIN" log -1 --format='%h %s')"
    fi
    exit 0
fi

# No Git history: this came from a release ZIP. Check the asset's ETag first
# so an unchanged release does not re-download on every launch.
TMP="$(/usr/bin/mktemp -d /tmp/macside-update.XXXXXX)" || exit 1
/bin/chmod 700 "$TMP" || exit 1
trap '/bin/rm -rf "$TMP"' EXIT

if [ -z "$TEAM_ID" ]; then
    echo "MacSide update refused: set MACSIDE_TEAM_ID to the expected Developer Team ID." >&2
    exit 1
fi
HELPER="${0:h}/verify-release.sh"
if [ ! -f "$HELPER" ]; then
    echo "MacSide update refused: verification helper is missing." >&2
    exit 1
fi
MANIFEST_REQUIRED=0
[ -z "$MANIFEST_URL" ] || MANIFEST_REQUIRED=1
[ -n "$MANIFEST_URL" ] || MANIFEST_URL="${RELEASE_URL%/*}/SHA256SUMS"

# Fail fast when the check itself cannot run: offline must skip the download
# entirely instead of falling through to a full fetch below (up to 60 s before
# the server can start). The 2 s connect timeout caps what a blackholed
# network costs. An empty ETag has nothing to compare either, so it must not
# trigger a re-download on every launch.
HEAD_HEADERS="$(/usr/bin/curl -fsSLI --connect-timeout 2 --max-time 15 "$RELEASE_URL" 2>/dev/null)" || {
    echo "MacSide update check skipped (offline)."
    exit 0
}
ETAG="$(printf '%s\n' "$HEAD_HEADERS" | /usr/bin/awk 'tolower($1) == "etag:" { gsub(/\r/, ""); print $2 }' \
    | /usr/bin/tail -1)"
if [ -z "$ETAG" ]; then
    echo "MacSide update check skipped (release has no ETag)."
    exit 0
fi
SAVED=""
if [ -f "$APP_DIR/.state/release-etag" ]; then
    SAVED="$(/bin/cat "$APP_DIR/.state/release-etag")" || exit 1
fi
if [ "$ETAG" = "$SAVED" ]; then
    exit 0
fi

if ! /usr/bin/curl -fsSL --connect-timeout 5 --max-time 60 \
    "$RELEASE_URL" -o "$TMP/MacSide.zip" >/dev/null 2>&1; then
    echo "MacSide update skipped: could not reach GitHub."
    exit 0
fi

# Verify before unpacking or executing the downloaded script: manifest hashes,
# ZIP entry safety, code signature, Team ID and notarization assessment.
if ! /bin/zsh "$HELPER" verify-release "$TMP/MacSide.zip" "$TMP/unpacked" "$MANIFEST_URL" "$MANIFEST_REQUIRED"; then
    echo "MacSide update refused: signature, Team ID, notarization, or SHA-256 manifest verification failed." >&2
    exit 1
fi

SRC="$TMP/unpacked/MacSide"
[ -d "$SRC" ] || exit 1
MACSIDE_UPDATE_VERIFIED=1
MACSIDE_TEAM_ID="$TEAM_ID"
export MACSIDE_UPDATE_VERIFIED MACSIDE_TEAM_ID
exec /bin/zsh "$SRC/scripts/update.sh" --apply "$SRC" "$APP_DIR" "$ETAG"
