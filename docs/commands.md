# Commands

[← README](../README.md) · [All docs](README.md)

Short reference for the common commands. Run them from the repo folder.

---

## Contents

| | Contents |
|---|---|
| 🚀 | [Open the app](#open-the-app) |
| 🖥️ | [Run the server by hand](#run-the-server-by-hand) |
| 📜 | [Launch scripts](#launch-scripts) |
| 🔄 | [Updates and builds](#updates-and-builds) |
| 🧪 | [Tests](#tests) |
| 🌐 | [Check your network](#check-your-network) |
| 🧰 | [Helper scripts](#helper-scripts) |

---

## Open the app

```bash
open MacSide.app                # normal control center
```

---

## Run the server by hand

```bash
python3 macos/server.py               # auto LAN IP, port 47829
python3 macos/server.py --port 47830  # different port, rescan QR
```

Binding and tokens:

```bash
python3 macos/server.py --host 127.0.0.1      # local testing only
python3 macos/server.py --host 0.0.0.0        # all interfaces; trusted LAN; warning
python3 macos/server.py --new-token           # rotate token, then start
python3 macos/server.py --print-token         # print token, then exit; startup hides it
python3 macos/server.py --token <TOKEN>       # testing only; history risk
python3 macos/server.py --allow-ip <IP>[,<IP>]  # repeatable; IPv4 only
python3 macos/server.py --allow-terminal      # master-token-only remote shell
python3 macos/server.py --tls-cert cert.pem --tls-key key.pem  # HTTPS
MACSIDE_TOKEN=<TOKEN> python3 macos/server.py
MACSIDE_DEVICE_TTL_DAYS=30 python3 macos/server.py  # expire unused phones
```

---

## Launch scripts

```bash
zsh scripts/launch.sh --port 47830     # passes args to macos/server.py
zsh scripts/launch.sh                  # update + permissions + server
zsh scripts/app-server.sh --port 47830 # bundled runtime with app state dir
```

---

## Updates and builds

```bash
zsh scripts/app-update.sh check      # app update check (JSON)
zsh scripts/app-update.sh install    # stage app/runtime update
zsh scripts/update.sh                # manual legacy update
zsh scripts/request-permissions.sh   # prompts
zsh scripts/build-app.sh             # build universal app + bundled runtime
zsh scripts/make-release.sh [out.zip]
```

`build-app.sh` creates `MacSide.app/Contents/Info.plist` on a fresh clone (the
`MacSide.app/` bundle is git-ignored); releases then set every key explicitly.
It compiles every `.m` file under `macos/app/` recursively (sorted; arm64 +
x86_64, ARC, macOS 11.0 minimum) — the native app source is split into
per-segment files sharing `appdelegate.h` (see [Project files](project-files.md)
for the layout). On a fresh checkout `python3 -m compileall -q macos`,
`zsh -n scripts/*.sh`, and the tests below are what CI runs.

---

## Tests

```bash
HOME=$(mktemp -d) MACSIDE_STATE_DIR=$(mktemp -d) python3 tests/test-server.py
HOME=$(mktemp -d) MACSIDE_STATE_DIR=$(mktemp -d) python3 tests/test-crypto.py
npm install --no-audit --no-fund && npm run lint
```

The tests isolate themselves: both files point `MACSIDE_STATE_DIR` and
`HOME` (hence `~/.macside`) at throwaway directories before importing the
server, so they never touch the repo `.state/` or your real `~/.macside`.
A caller-provided `MACSIDE_STATE_DIR` is respected.

---

## Check your network

```bash
/usr/sbin/ipconfig getifaddr en0     # example; interface may differ
```

---

## Helper scripts

These live in `scripts/`:

`app-server.sh`, `app-swap.sh`, `app-update.sh`, `audio-output.sh`,
`force-note.sh`, `lan-ip.sh`, `media-control.sh`, `notify-mac.sh`,
`open-terminal.sh`, `ping-mac.sh`, `privacy-mode.sh`, `screenshot.sh`,
`set-clipboard.sh`, `space.sh`, `toggle-wifi.sh`,
`unlock.sh`, `launch.sh`, `update.sh`, and `request-permissions.sh`.

The phone can never pass an arbitrary script path.

The release ZIP includes these helpers. `build-app.sh`, `make-icon.py`,
`make-release.sh`, and `sign-and-notarize.sh` are repo-only build tools.
