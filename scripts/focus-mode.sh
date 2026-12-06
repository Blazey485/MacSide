#!/bin/zsh
# Created by @Blazey485 — MacSide · https://github.com/Blazey485/MacSide
# SPDX-License-Identifier: MIT
# Turn on Focus (Do Not Disturb) and hide the other apps.
#
# macOS has no public API for switching Focus. The supported path is a
# Shortcuts shortcut with the built-in "Set Focus" action. If one of the
# well-known names exists we run it; otherwise we create a one-action shortcut
# file and open the Shortcuts import sheet once.
set -u
umask 077

# Only an explicit name or the dedicated shortcut is run. Generic names could
# match an unrelated (or malicious) shortcut in the user's library.
shortcut_names=(
    "${MACSIDE_FOCUS_SHORTCUT:-}"
    "MacSide Focus"
)

list="$(/usr/bin/shortcuts list 2>/dev/null || true)"
shortcut=""
for name in "${shortcut_names[@]}"; do
    [ -n "$name" ] || continue
    if print -r -- "$list" | /usr/bin/grep -Fxq -- "$name"; then
        shortcut="$name"
        break
    fi
done

dnd=no
if [ -n "$shortcut" ]; then
    if /usr/bin/shortcuts run "$shortcut" >/dev/null 2>&1; then
        dnd=yes
    else
        echo "The '$shortcut' shortcut could not run. Open Shortcuts and check it." >&2
        exit 1
    fi
else
    work="$HOME/.macside"
    /bin/mkdir -p "$work" 2>/dev/null || true
    /bin/chmod 700 "$work" 2>/dev/null || true
    if [ -L "$work" ] || [ ! -O "$work" ]; then
        echo "The MacSide folder is not private. Check its permissions." >&2
        exit 1
    fi
    json="$work/MacSide Focus.json"
    unsigned="$work/MacSide Focus.shortcut"
    signed="$work/MacSide Focus signed.shortcut"
    /bin/cat > "$json" <<'EOF'
{
  "WFQuickActionSurfaces": [],
  "WFWorkflowActions": [
    {
      "WFWorkflowActionIdentifier": "is.workflow.actions.dnd.set",
      "WFWorkflowActionParameters": { "Enabled": 1 }
    }
  ],
  "WFWorkflowImportQuestions": [],
  "WFWorkflowTypes": [],
  "WFWorkflowHasShortcutInputVariables": false,
  "WFWorkflowMinimumClientVersionString": "1113",
  "WFWorkflowMinimumClientVersion": 1113,
  "WFWorkflowClientVersion": "3514.0.4.200",
  "WFWorkflowHasOutputFallback": true,
  "WFWorkflowIcon": {
    "WFWorkflowIconGlyphNumber": 59782,
    "WFWorkflowIconStartColor": 4274264319
  },
  "WFWorkflowInputContentItemClasses": ["WFStringContentItem"],
  "WFWorkflowOutputContentItemClasses": ["WFStringContentItem"]
}
EOF
    if /usr/bin/plutil -convert binary1 -o "$unsigned" "$json" >/dev/null 2>&1 &&
        /usr/bin/shortcuts sign --mode anyone --input "$unsigned" \
            --output "$signed" >/dev/null 2>&1 &&
        [ -f "$signed" ] && [ -O "$signed" ] && [ ! -L "$signed" ]; then
        /usr/bin/open "$signed" >/dev/null 2>&1 || true
    else
        /usr/bin/open -a Shortcuts >/dev/null 2>&1 || true
    fi
    /usr/bin/osascript -e 'display notification "Click Add Shortcut once so Focus mode can turn on Do Not Disturb." with title "MacSide"' >/dev/null 2>&1 || true
    echo "Focus needs a one-time MacSide Focus shortcut. Shortcuts is opening; click Add Shortcut."
fi

# Hide every app except the frontmost one. This is a normal macOS shortcut,
# not a shell command. Accessibility permission may be needed.
hidden=no
if /usr/bin/osascript -e 'tell application "System Events" to keystroke "h" using {command down, option down}' >/dev/null 2>&1; then
    hidden=yes
fi

if [ "$dnd" = yes ]; then
    echo "Do Not Disturb is on. Other apps hidden: $hidden."
else
    echo "Focus shortcut setup opened. Other apps hidden: $hidden."
fi
exit 0
