#!/bin/zsh
# Created by @Blazey485 — MacSide · https://github.com/Blazey485/MacSide
# SPDX-License-Identifier: MIT
# Shared staleness check for the committed MacSide.app bundle.
#
# build-app.sh compiles MacSide.app and copies the whole runtime into
# Contents/Resources/MacSide, so the compiled binary's mtime is the marker for
# "everything bundled is current". Any bundled source newer than that binary
# means the bundle must be rebuilt.
#
#   . "$APP_DIR/scripts/lib/app-stale.sh"
#   if macside_app_is_stale "$APP_DIR"; then /bin/zsh "$APP_DIR/scripts/build-app.sh"; fi
#
# Returns 0 when the bundle is stale (rebuild needed), 1 when it is current.

macside_app_is_stale() {
    local app_dir="$1"
    local bin="$app_dir/MacSide.app/Contents/MacOS/MacSide"
    local src

    # Nothing built yet.
    [ -x "$bin" ] || return 0

    # Top-level files build-app.sh copies into Resources.
    for src in README.md TLDR.md INSTALL.md Brewfile LICENSE \
        install-helpers.command start.command update.command; do
        if [ -e "$app_dir/$src" ] && [ "$app_dir/$src" -nt "$bin" ]; then
            return 0
        fi
    done

    # Everything under phone/ and macos/ (panel, server, native app),
    # scripts/ and docs/. A single -newer hit is enough; -quit stops at
    # the first one.
    if [ -n "$(/usr/bin/find "$app_dir/phone" "$app_dir/macos" "$app_dir/scripts" "$app_dir/docs" \
        -type f \
        ! -path '*/__pycache__/*' \
        ! -name '.DS_Store' \
        ! -name '._*' \
        -newer "$bin" -print -quit 2>/dev/null)" ]; then
        return 0
    fi

    return 1
}
