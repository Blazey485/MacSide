#!/bin/zsh
# Created by @Blazey485 — MacSide · https://github.com/Blazey485/MacSide
# SPDX-License-Identifier: MIT
# Play a loud sound and show a notification so you can find the Mac, emulating
# Apple's Find My. Sets the output volume to 100% for the ping, then restores
# the previous volume. Fixed sound only; no input from the phone.
set -u

SOUND=/System/Library/Sounds/Ping.aiff
[ -f "$SOUND" ] || SOUND=/System/Library/Sounds/Glass.aiff
[ -f "$SOUND" ] || SOUND=/System/Library/Sounds/Sosumi.aiff

# Wake the display and keep the Mac awake long enough to play the sound.
/usr/bin/caffeinate -u -t 30 >/dev/null 2>&1 &
CAFFEINE_PID=$!

# Remember the current volume so we can restore it afterwards.
OLD_VOLUME="$(/usr/bin/osascript -e 'output volume of (get volume settings)' 2>/dev/null || echo "")"
case "$OLD_VOLUME" in
    ''|*[!0-9]*) OLD_VOLUME="" ;;
esac

# Max out the volume for the ping.
/usr/bin/osascript -e 'set volume output volume 100' >/dev/null 2>&1 || true

if [ -x /usr/bin/afplay ] && [ -f "$SOUND" ]; then
    i=0
    while [ "$i" -lt 6 ]; do
        /usr/bin/afplay "$SOUND" || true
        i=$((i + 1))
    done
fi

/usr/bin/osascript \
    -e 'display notification "Your phone is pinging this Mac." with title "MacSide" sound name "Ping"' \
    >/dev/null 2>&1 || true

# Restore the previous volume (if we captured one).
if [ -n "$OLD_VOLUME" ]; then
    /usr/bin/osascript -e "set volume output volume $OLD_VOLUME" >/dev/null 2>&1 || true
fi

wait "$CAFFEINE_PID" 2>/dev/null || true

echo "Played a loud sound and showed a notification on the Mac."