# Debugging

[← README](../README.md) · [All docs](README.md)

Quick fixes for common MacSide problems. Try these in order.

---

## Contents

| | Contents |
|---|---|
| 🛑 | [App won’t open (macOS blocks it)](#app-wont-open-macos-blocks-it) |
| 🧭 | [Nothing shows in the menu bar / app feels “stuck”](#nothing-shows-in-the-menu-bar--app-feels-stuck) |
| 🔌 | [Server won’t start / “port already in use”](#server-wont-start--port-already-in-use) |
| 📱 | [Phone can’t connect](#phone-cant-connect) |
| 🔑 | [401 / device stuck / need to re-pair](#401--device-stuck--need-to-re-pair) |
| 🚫 | [403 / “not allowed”](#403--not-allowed) |
| ⏳ | [429 / rate limited](#429--rate-limited) |
| 📸 | [Blank screenshot](#blank-screenshot) |
| 🔘 | [Buttons do nothing / missing behavior](#buttons-do-nothing--missing-behavior) |
| 🔄 | [Update/install problems (in-app)](#updateinstall-problems-in-app) |
| 📋 | [Where to look for logs](#where-to-look-for-logs) |
| 🆘 | [Reset everything (last resort)](#reset-everything-last-resort) |
| ❓ | [Still stuck?](#still-stuck) |

---

## App won’t open (macOS blocks it)

Releases are unsigned community builds.

- Right-click **MacSide.app** → **Open** → **Open** (first time).
- Or remove quarantine once:
  ```bash
  xattr -dr com.apple.quarantine /Applications/MacSide.app
  ```
- Prefer downloading with `curl` (avoids some browser quarantine flags).

---

## Nothing shows in the menu bar / app feels “stuck”

- Quit and reopen **MacSide.app**.
- If the control center window was closed, click the **menu bar icon** (top-right area) to open the popover, then choose **Open MacSide**.
- Check Activity Monitor for a runaway `MacSide` or Python process using the port (default `47829`).

---

## Server won’t start / “port already in use”

Only one process can listen on the chosen port.

```bash
lsof -nP -iTCP:47829 -sTCP:LISTEN
```

Stop the other process or pick a different port in the app (**Server** tab) or via `--port` when launching manually.

---

## Phone can’t connect

- Phone and Mac on the **same trusted Wi‑Fi/LAN** (no guest isolation/AP isolation blocking devices).
- Use the **current** Mac LAN IP and port shown in the app (IP can change after sleep/VPN/network switches).
- Server is **running** (Start in app or terminal).
- macOS **Firewall** allows incoming connections for the server/app if prompted.
- Test from another device on the same network:
  ```bash
  curl http://<MAC-LAN-IP>:47829/health
  ```
  You should see a small JSON/OK response.

---

## `401` / device stuck / need to re-pair

- **401**: rescan the QR or copy a fresh setup URL from the app (**Server** tab). A `#p=` pairing code expires after 10 minutes; older `#t=...` links must still carry the current token.
- Scanning the QR sends a pairing request automatically. If the Mac was not running, open **Devices** and **Approve** the pending row.
- If no approval prompt appeared, check that **MacSide.app** is running, then open **Devices** and approve the pending row.
- If you revoked access, the phone must request access again.
- Clearing browser data on the phone removes local saved credentials; the Mac side approval may still exist until revoked in **Devices**.

---

## `403` / “not allowed”

- Device is pending approval, removed, or not trusted — check **Devices**.
- Some actions require the **master token** (admin): e.g. Unlock, Sleep, Restart, Shut down, Empty Trash, Screenshot, Read clipboard, Terminal, Backup restore, and script management. Normal approved devices can still run most whitelisted buttons.

---

## `429` / rate limited

Too many failed attempts. Wait about a minute, then try again (pairing and auth are rate-limited per IP).

---

## Blank screenshot

- Grant **Screen Recording** permission to **MacSide.app** (or the terminal app if running manually): **System Settings → Privacy & Security → Screen Recording**.
- Restart MacSide after granting.

---

## Buttons do nothing / missing behavior

- **Unlock / Sleep / Restart / Shut down / spaces / media keys** often need **Accessibility** and/or **Automation** permissions (and sometimes target-app permissions like Finder). Use the app’s **Permissions** tab.
- **Wi‑Fi toggle** and **Privacy mode's Bluetooth-off** may need `blueutil` (Helpers tab / `Brewfile`).
- **Audio output switching** needs `switchaudio-osx`.
- **Current Wi‑Fi name** needs **Location Services** enabled for the app context where required.

---

## Update/install problems (in-app)

- **“GitHub rate limit reached …”**: too many unauthenticated GitHub API checks from this network (shared IPs hit the limit sooner). Wait a few minutes, then check again.
- **“Update refused: the download did not match the release SHA256SUMS checksums…”**: the download was corrupted/tampered or the release manifest is missing — nothing was installed. Re-check; if it persists, download `MacSide.zip` and `SHA256SUMS` manually from the release page and compare with `shasum -a 256`.
- **Download failed**: check internet, GitHub access, and that you’re not behind a blocking proxy.
- If an update says it needs restart, quit and reopen MacSide after the staged update finishes.

---

## Where to look for logs

- In the app: **Server** tab shows a scrubbed server log (tokens redacted).
- Manual runs: terminal output from `python3 macos/server.py` / `scripts/launch.sh`.
- App state (advanced): `~/Library/Application Support/MacSide/state/` (do not share contents publicly).

---

## Reset everything (last resort)

- **Phone side**: in Settings on the panel you can reset view/layout-related items; use **Reset everything to default** carefully (it can clear custom apps/scripts/scenes/clips/layout depending on feature). Back up first via **Backup** in the panel if needed.
- **Mac side**: you can move aside app state carefully:
  ```bash
  mv "$HOME/Library/Application Support/MacSide/state" "$HOME/Library/Application Support/MacSide/state.bak"
  ```
  Restart MacSide to generate fresh state (you’ll need to re-pair devices and may need a new token flow). Only do this if you understand it will remove saved devices/token/state.

---

## Still stuck?

- Recheck [Permissions](permissions.md) and [Security](security.md).
- For HTTP details, see [HTTP API](http-api.md).
- Open an issue on GitHub with: macOS version, MacSide version (from app), what you clicked, and the **scrubbed** log lines (no tokens).
