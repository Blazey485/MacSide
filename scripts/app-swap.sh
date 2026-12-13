#!/bin/zsh
# Created by @Blazey485 — MacSide · https://github.com/Blazey485/MacSide
# SPDX-License-Identifier: MIT
# Replace a running MacSide.app with a staged update on next launch.
# The staged bundle was checksum-verified against the release SHA256SUMS at
# download time; here it is re-checked structurally (and its signature must
# verify) so a tampered staging path can never be swapped into place.
set -eu

CURRENT="${1:-}"
NEW="${2:-}"
STATE="${3:-}"
HELPER="${0:h}/verify-release.sh"

[ -d "$CURRENT" ] || exit 0
[ -d "$NEW" ] || exit 0
[ -n "$STATE" ] || exit 0
[ -f "$HELPER" ] || { echo "app-swap: verification helper is missing." >&2; exit 1; }

if [ -L "$NEW" ]; then echo "app-swap: staged bundle path is a symlink." >&2; exit 1; fi
/bin/zsh "$HELPER" verify-app "$NEW" || exit 1

/bin/mkdir -p "$STATE/backups" || exit 1
BACKUP="$STATE/backups/app-before-update-$(/bin/date +%Y%m%d%H%M%S)"
/bin/rm -rf "$BACKUP" || exit 1
/usr/bin/ditto "$CURRENT" "$BACKUP" >/dev/null 2>&1 || exit 1

STAGE="${CURRENT}.macside-new"
OLD="${CURRENT}.macside-old"
/bin/rm -rf "$STAGE" "$OLD" || exit 1
/usr/bin/ditto "$NEW" "$STAGE" >/dev/null 2>&1 || {
    /bin/rm -rf "$STAGE" || true
    exit 1
}
# Verify the copy that will actually be swapped in, not just its source.
/bin/zsh "$HELPER" verify-app "$STAGE" || {
    /bin/rm -rf "$STAGE" || true
    exit 1
}

/bin/mv "$CURRENT" "$OLD" || {
    /bin/rm -rf "$STAGE" || true
    exit 1
}
if ! /bin/mv "$STAGE" "$CURRENT"; then
    /bin/mv "$OLD" "$CURRENT" || true
    exit 1
fi

# Swap succeeded: consume the marker and clean up staging leftovers so a
# stale pending update can never be replayed. The staged source copy inside
# the state dir is removed (the swapped-in copy is the one that lives on);
# expected-team-id is a leftover from pre-checksum releases and is dropped.
/bin/rm -rf "$OLD" 2>/dev/null || true
/bin/rm -f "$STATE/update/app-update.json" "$STATE/update/expected-team-id" 2>/dev/null || true
case "$NEW" in
    "$STATE"/update/*) /bin/rm -rf "$NEW" 2>/dev/null || true ;;
esac
/usr/bin/open -n "$CURRENT" >/dev/null 2>&1 || true
exit 0
