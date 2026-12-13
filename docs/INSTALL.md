# MacSide — Easy Install

<div align="center">

<img src="../macos/Logo.png" alt="MacSide logo" width="170" />

<p>
  <a href="https://github.com/Blazey485/MacSide/releases/latest/download/MacSide.dmg"><img src="https://img.shields.io/badge/Download-MacSide.dmg-2ea44f?style=for-the-badge&amp;logo=apple" alt="Download MacSide.dmg" /></a>
  <a href="../README.md"><img src="https://img.shields.io/badge/Full-guide-7c3aed?style=for-the-badge&amp;logo=book" alt="Full README" /></a>
  <a href="TLDR.md"><img src="https://img.shields.io/badge/TL%3BDR-0ea5e9?style=for-the-badge&amp;logo=rocket" alt="TLDR" /></a>
  <a href="README.md"><img src="https://img.shields.io/badge/Docs-index-6b7280?style=for-the-badge&amp;logo=books" alt="Docs index" /></a>
</p>

</div>

**One app. No cloud. No Apple Developer account. No Rex needed.**

> [!IMPORTANT]
> Releases are **unsigned community builds**. `curl` downloads avoid browser quarantine. If macOS blocks the app after a browser download, right-click `MacSide.app` → **Open** → **Open**, or run `xattr -dr com.apple.quarantine /Applications/MacSide.app` once.

| | Install map |
|---|---|
| 📥 | [Download](#download) |
| ▶️ | [Start MacSide](#start) |
| 📱 | [Connect your phone](#connect) |
| 🔐 | [Security notes](#security) |
| 🛑 | [Stop / fix](#stop) |

---

<a id="download"></a>

## 📥 Download

### Recommended: single-app DMG

```bash
curl -fsSL 'https://github.com/Blazey485/MacSide/releases/latest/download/MacSide.dmg' -o MacSide.dmg && open MacSide.dmg
```

When the DMG opens, drag **`MacSide.app`** to **Applications**, then open it from Applications. The DMG contains only the app and an Applications shortcut — no folders to manage.

### Verify the download

```bash
curl -fsSL 'https://github.com/Blazey485/MacSide/releases/latest/download/MacSide.zip' -o MacSide.zip
curl -fsSL 'https://github.com/Blazey485/MacSide/releases/latest/download/SHA256SUMS' -o SHA256SUMS
grep '  MacSide.zip$' SHA256SUMS | shasum -a 256 -c -
```

`shasum` should report **OK** for `MacSide.zip`. (Filter to the ZIP line: the full manifest also lists every file inside the ZIP, which only exists after extraction. Use `'  MacSide.dmg$'` instead when verifying the DMG.)

### Scriptable ZIP option

```bash
curl -fsSL 'https://github.com/Blazey485/MacSide/releases/latest/download/MacSide.zip' -o MacSide.zip && unzip -q MacSide.zip && cd MacSide && open MacSide.app
```

The ZIP includes the same `MacSide.app` plus the install guide and optional command wrappers.

---

<a id="start"></a>

## ▶️ Start MacSide

Open **`MacSide.app`** from Applications. It lives in the **menu bar** — there is no Dock tile until you open the control center. Leave it running while you use the phone.

1. Click the MacSide icon in the menu bar and press **Start**.
2. The masked phone address appears in the popover, along with pending-device
   and safe-network status.
3. Choose **Open MacSide** for the full window.
4. In the **Server** tab, scan the QR code, or use **Copy URL**/**Open** if you
   do not want to scan it.

<details>
<summary>Control center tabs</summary>

| Tab | What it does |
|---|---|
| 🖥️ **Server** | Change port, start/stop the server, reveal the token, view scrubbed logs. |
| 📱 **Devices** | Approve pending phones; select a device and press **Remove device** to revoke access, or **Revoke all** to disconnect every phone. Set `MACSIDE_DEVICE_TTL_DAYS` to expire unused approvals. **Launch at login** is an opt-in switch that asks for confirmation. |
| 🔄 **Updates** | Check/install updates or enable automatic checks. Token and device approvals are preserved. |
| 🧰 **Helpers** | Install optional Homebrew addons from the bundled `Brewfile` or uninstall them. |
| 🛡️ **Permissions** | Request or re-check Screen Recording, Accessibility, Automation, Bluetooth, and Location Services; reset prompts; and open Privacy & Security. |
| 🎨 **Themes** | Pick a color for the Mac app window and a starting color for new phones. |
| 📶 **Wi-Fi** | Mark trusted networks, including the current network, and enable auto-start. Joining a trusted network starts the server, opens the control center, and shows a notification. Stop keeps the server stopped until you leave and rejoin that network. The popover can forget a safe network and show status. |

In the **Server** tab, the QR code is shown and **Reveal** reveals the master token; the setup URL and server log hide it until then. The QR carries a short-lived pairing code, not the master token, so a screenshot of the QR stops working after 10 minutes. **Copy URL** and **Copy token** ask for confirmation first.

</details>

> [!NOTE]
> Private state lives in `~/Library/Application Support/MacSide/state`, outside the app bundle. On first launch the app imports only a legacy `.state/` from inside its own bundled runtime; it never takes tokens from parent folders.

<details>
<summary>Optional helpers and Python</summary>

Privacy mode's Bluetooth-off, audio-output switching, and terminal QR codes need optional Homebrew helpers. The app creates its own QR, so helpers are **not** required to pair a phone.

```bash
./Brewfile
```

You can also use **Install addons** in the app's **Helpers** tab or double-click `install-helpers.command`. If Python 3.9+ is missing, the app finds or installs it with Homebrew.

</details>

---

<a id="connect"></a>

## 📱 Connect your phone

1. Join the **same Wi-Fi/LAN** as the Mac.
2. Scan the QR in MacSide, or open the copied `http://...` address.
3. The link uses `#p=<short-lived pairing code>`. Old `#t=<token>` links still
   work, but `?t=` / `?p=` query strings are not accepted.
4. The phone sends a pairing request automatically. On the Mac, approve the
   prompt (or open **Devices**, select the pending request, and press
   **Approve device**). The phone opens by itself.

> [!WARNING]
> Keep the QR code, address, and master token private. A pairing link only creates
> a request that you must approve, but anyone who can approve devices on the Mac
> can grant LAN access.

For a home-screen shortcut: iPhone Safari → **Share → Add to Home Screen**; Android Chrome → **⋮ → Install app**.

---

<a id="security"></a>

## 🔐 Security notes

- The phone encrypts the token and secret inputs (Unlock password, typed commands) with **RSA-OAEP-SHA256 (MGF1-SHA256)**. If encryption is unavailable, the panel stops instead of sending cleartext. The panel has a BigInt fallback for plain HTTP, where WebCrypto is restricted.
- The native Mac app encrypts admin calls. The server refuses to start if it cannot generate its RSA key.
- Plain Bearer auth is only allowed with `X-MacSide-CLI: 1` **and** a request from the Mac itself — no silent fallback over the LAN.
- **Saving/deleting scripts** and **Unlock / Sleep / Restart / Shut down / Empty trash / Screenshot / Read clipboard / Terminal / Backup** require the master token (admin). Approved phones can still run normal whitelisted buttons; scenes cannot chain admin-only actions.
- Scripts are validated on save (matching shebang, Python syntax) and pinned by SHA-256. A file edited outside MacSide must be approved before it becomes a button.
- Backups are signed with a private HMAC key; importing an unsigned or edited backup is refused.
- HTTPS is optional with `--tls-cert` / `--tls-key` or a TLS reverse proxy. Use it if the LAN is not fully trusted.
- Releases are unsigned community builds; verify downloads with `SHA256SUMS`. In-app updates require the release manifest and refuse any download whose checksum does not match — no signing identity is involved.

---

<a id="stop"></a>

## 🛑 Stop or fix

- Press **Stop** in the MacSide menu bar popover.
- Quit MacSide from the Mac app menu or **⌘Q** also stops the server.
- Manual terminal launch? Press **Ctrl+C** there. The phone page will show **Offline**.
- If macOS blocks the app: right-click `MacSide.app` → **Open** → **Open**, or remove quarantine once with `xattr -dr com.apple.quarantine /Applications/MacSide.app`.

<details>
<summary>Run in Terminal (optional)</summary>

The **>_** button in the phone panel runs saved scripts in a new Rex tab (or Ghostty, kitty, iTerm, then Terminal.app). Typed commands need the master token and are a remote shell — use only on a trusted LAN.

Enable it on the phone via **Settings → Terminal access → Enable Run in Terminal**, read the warning, and confirm. Or from the Mac:

```bash
python3 macos/server.py --allow-terminal
zsh scripts/app-server.sh --allow-terminal
MACSIDE_ALLOW_TERMINAL=1 zsh scripts/launch.sh
touch "$HOME/Library/Application Support/MacSide/state/allow_terminal"
touch .state/allow_terminal
```

Those need a MacSide restart. See [README.md](../README.md#run-in-terminal).

</details>

## More help

Open the **Help** button in the phone panel, or read [README.md](../README.md), [TLDR.md](TLDR.md), and the [docs index](README.md). For common problems, see **[Debugging](debugging.md)**. To show only pinned buttons and Mac status, use **Settings → Customize view → Only pinned + status** on the phone.

---

© 2026 Blazey485 · Created by @Blazey485 · AI-assisted development · Discord: blaz3y__<br>
MIT License · No cloud, no tracking, no phone app · Runs only on your trusted LAN.
