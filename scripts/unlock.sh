#!/bin/zsh
# Created by @Blazey485 — MacSide · https://github.com/Blazey485/MacSide
# SPDX-License-Identifier: MIT
# Wake the Mac and type a one-time password at the lock screen.
#
# The password arrives on stdin from the phone and is never written to disk.
# It is refused unless the Mac is actually locked, so it cannot be typed into
# a random app if the panel is used by mistake.
set -u

PASSWORD="$(/bin/cat)"
if [ -z "$PASSWORD" ]; then
    echo "No password supplied." >&2
    exit 1
fi

LOCKED=0
if /usr/sbin/ioreg -n Root -d1 2>/dev/null \
    | /usr/bin/grep -Eq '"IOConsoleLocked"[[:space:]]*=[[:space:]]*(Yes|true)'; then
    LOCKED=1
elif /usr/sbin/ioreg -n Root -d1 -a 2>/dev/null \
    | /usr/bin/grep -q 'CGSSessionScreenIsLocked'; then
    LOCKED=1
fi

if [ "$LOCKED" -ne 1 ]; then
    echo "Mac is not locked. Refusing to type the password." >&2
    exit 1
fi

/usr/bin/caffeinate -u -t 2 >/dev/null 2>&1 || true
/bin/sleep 1

# Re-check right before typing. The login screen can disappear between the
# first check and the keystroke (TOCTOU); if it did, refuse instead of typing
# the password into whatever app is now frontmost.
LOCKED=0
if /usr/sbin/ioreg -n Root -d1 2>/dev/null \
    | /usr/bin/grep -Eq '"IOConsoleLocked"[[:space:]]*=[[:space:]]*(Yes|true)'; then
    LOCKED=1
elif /usr/sbin/ioreg -n Root -d1 -a 2>/dev/null \
    | /usr/bin/grep -q 'CGSSessionScreenIsLocked'; then
    LOCKED=1
fi
if [ "$LOCKED" -ne 1 ]; then
    echo "Mac unlocked while waiting. Refusing to type the password." >&2
    exit 1
fi

# Pass the password as one argv item. Embedding it in AppleScript source would
# break on quotes and backslashes; argv keeps it literal. The script also
# verifies loginwindow is still frontmost immediately before typing.
/usr/bin/osascript - "$PASSWORD" >/dev/null <<'APPLESCRIPT'
on run argv
    tell application "System Events"
        try
            tell process "loginwindow" to set frontmost to true
        end try
        delay 0.4
        try
            set frontName to name of first application process whose frontmost is true
        on error
            set frontName to ""
        end try
        if frontName is not "loginwindow" then error "The login screen is not frontmost."
        keystroke (item 1 of argv)
        key code 36
    end tell
end run
APPLESCRIPT
STATUS=$?

unset PASSWORD
if [ "$STATUS" -ne 0 ]; then
    echo "Could not type the password. Check Accessibility permission." >&2
    exit 1
fi

echo "Sent the password to the lock screen."
