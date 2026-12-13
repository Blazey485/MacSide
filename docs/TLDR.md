# MacSide — TL;DR

<div align="center">

<img src="../macos/Logo.png" alt="MacSide logo" width="130" />

<p>
  <a href="https://github.com/Blazey485/MacSide/releases/latest/download/MacSide.dmg"><img src="https://img.shields.io/badge/Download-MacSide.dmg-2ea44f?style=for-the-badge&amp;logo=apple" alt="Download MacSide.dmg" /></a>
  <a href="../README.md"><img src="https://img.shields.io/badge/Full-docs-7c3aed?style=for-the-badge&amp;logo=book" alt="Full README" /></a>
  <a href="INSTALL.md"><img src="https://img.shields.io/badge/Install-guide-0ea5e9?style=for-the-badge&amp;logo=download" alt="Install guide" /></a>
  <a href="README.md"><img src="https://img.shields.io/badge/Docs-index-6b7280?style=for-the-badge&amp;logo=books" alt="Docs index" /></a>
</p>

</div>

A tiny web panel on your Mac, controlled from a phone on the same Wi-Fi. **42 built-in actions, 3 scenes, 7 Mac control-center tabs, two-way file transfer, themes, backups, and more — all local.**

> [!TIP]
> **Fast path:** download the DMG → drag `MacSide.app` to Applications → press
> **Start** → scan the QR in the app. No Rex, no terminal, no cloud account.

| | Quick map |
|---|---|
| 📥 | [Download](#download) |
| 🧰 | [Optional helpers](#helpers) |
| ▶️ | [Start the server](#start-server) |
| 📱 | [Open on phone](#phone) |
| ✅ | [Approve device](#approve) |
| 🎛️ | [Use the panel](#panel) |
| 🛑 | [Stop or fix](#stop-fix) |

<a id="download"></a>

## 1. 📥 Download

> [!IMPORTANT]
> **Recommended (single app):** download [MacSide.dmg](https://github.com/Blazey485/MacSide/releases/latest/download/MacSide.dmg), open it, drag **MacSide.app** to **Applications**, and launch it. The DMG contains only the app and an Applications shortcut.

**One-line Terminal download:**

```bash
curl -fsSL 'https://github.com/Blazey485/MacSide/releases/latest/download/MacSide.dmg' -o MacSide.dmg && open MacSide.dmg
```

For scriptable installs, [MacSide.zip](https://github.com/Blazey485/MacSide/releases/latest/download/MacSide.zip) is also published. Releases are unsigned community builds (no Apple Developer account). Use `curl` to avoid browser quarantine; if needed, run `xattr -dr com.apple.quarantine /Applications/MacSide.app` or right-click → Open once.

---

<a id="helpers"></a>

## 2. 🧰 Optional helpers

<details>
<summary>Open when you want Privacy-mode Bluetooth / audio-output / terminal QR helpers</summary>

Optional helpers add Privacy mode's Bluetooth-off, audio-output switching, and terminal
QR codes. In `MacSide.app`, open the **Helpers** tab to **Install addons** or
**Uninstall addons**. You can also run:

```bash
./Brewfile
```

or double-click `install-helpers.command` in Finder. The app creates its own QR
code, so helpers are not needed to pair a phone.

</details>

---

<a id="start-server"></a>

## 3. ▶️ Start the server

Double-click **`MacSide.app`**. It lives in the menu bar — no window or Dock
tile until you open the control center. Approve any macOS permission popups. If
Python 3.9+ is missing, the app finds/installs it with Homebrew.

1. Click the MacSide icon in the menu bar and press **Start**. The port is
   `47829` by default; to change it, open **Open MacSide → Server**.
2. The masked setup URL appears in the popover, along with pending-device and
   safe-network status. Open **Open MacSide** and use the **Server** tab to scan
   the QR, or use **Copy URL**/**Open** there.
3. Press **Stop** in the popover when you are done. No Ctrl+C and no Rex tab.

Choose **Open MacSide** in the popover for the full window with Server, Devices,
Updates, Helpers, Permissions, Themes, and Wi-Fi. Closing that window leaves
MacSide in the menu bar; **Quit MacSide** in the Mac app menu or **⌘Q** quits and
stops the server.

The full window has seven tabs:

| Tab | What it does |
|---|---|
| 🖥️ **Server** | QR code, masked setup URL, and scrubbed server log. **Reveal** shows the master token; **Copy URL** and **Copy token** ask for confirmation first. |
| 📱 **Devices** | Approve pending phones; select a device and press **Remove device** to revoke access, or **Revoke all** to disconnect every phone. The **Device permission** dropdown sets the selected phone to **Trusted** (default), **Spectate** (view-only), or **Admin/master** (full control). Set `MACSIDE_DEVICE_TTL_DAYS` to expire unused approvals. **Launch at login** (same tab) is opt-in and asks for confirmation; it opens MacSide in the menu bar at login so safe Wi-Fi can start it in the background. |
| 🔄 **Updates** | Shows installed vs latest version and a clear status; **Check for updates**, install when offered, or turn on automatic updates at launch (checks and installs automatically). Token and device approvals are preserved. Downloads are verified against the release `SHA256SUMS` checksums and refused on any mismatch. |
| 🧰 **Helpers** | Install optional Homebrew addons from the bundled `Brewfile` or uninstall them. |
| 🛡️ **Permissions** | Request or re-check Screen Recording, Accessibility, Automation, Bluetooth, and Location Services; reset prompts; and open Privacy & Security. |
| 🎨 **Themes** | Pick a color card for the whole Mac app window, and a separate starting card for new phones. The selected card is highlighted; a phone that already chose a color keeps it. |
| 📶 **Wi-Fi** | Mark networks as safe, including **Mark current network safe**, and enable auto-start. Joining a safe network starts the server, brings the control center forward, and posts a **Trusted Wi-Fi detected** notification; pressing Stop keeps it stopped until you leave and rejoin. The popover can forget a safe network and show status. Only mark networks you trust. |

**Where state lives:** private state is in `~/Library/Application Support/MacSide/state`, outside
the app bundle. On first launch the app imports only a legacy `.state/` from
inside its own bundled runtime (`MacSide.app/Contents/Resources/MacSide/.state`);
it never takes tokens from parent folders. See the security notes in
[README.md](../README.md#security).

**Manual terminal path:** `cd /path/to/MacSide && zsh scripts/launch.sh` or
`python3 macos/server.py`. Use `--port 47830` if 47829 is busy, then use the new
URL/QR. `update.command` or `zsh scripts/update.sh` still updates manually.

---

<a id="phone"></a>

## 4. 📱 Open it on the phone

1. Connect the phone to the same Wi-Fi/LAN as the Mac.
2. Scan the QR in the app window, or open the copied URL
   (`http://<MAC-LAN-IP>:47829/#p=<PAIR-CODE>`).
3. Scanning sends a pairing request automatically. Approve it on the Mac
   (next section) and the phone opens by itself. If it opens to the lock
   screen instead, reveal/copy the master token in the app's **Server** tab
   and paste it once.

> [!NOTE]
> The pair code is in the URL fragment, expires after 10 minutes, and only
> creates a request — it is not the master token. Old `#t=<TOKEN>` links
> still work, but `?t=` / `?p=` query strings are not accepted.

**Make it a home-screen app:** iPhone Safari → **Share → Add to Home
Screen**; Android Chrome → **⋮ → Install app**. Name it **MacSide** and open
it from the home screen for a full-screen app. (The offline service worker
only registers on HTTPS/localhost; the shortcut still works on plain HTTP.)

**Reconnecting:** after the first approval, that browser saves a device
secret, so reopening the saved URL reconnects on its own — **no QR rescan
needed**. Scan again only for a new phone/browser, a changed LAN IP or port,
or admin access (the app's **Devices** tab handles approving and revoking
devices).

---

<a id="approve"></a>

## 5. ✅ Approve the phone (first time)

1. Scan the QR on the phone. It sends a pairing request automatically and waits.
2. On the Mac, confirm the **Approve** prompt (or open the **Devices** tab and
   select the pending row).
3. The phone opens by itself.

Approved phones stay approved until you select them and tap **Remove device** in
the same tab.

---

<a id="panel"></a>

## 6. 🎛️ Use the panel

### Everyday controls

- Big tiles run one predefined action. Small **i** badges explain a button before
  you tap **Run**, and can **Hide** it in one tap.
- The bottom bar has **Home · Set Mode · Settings · More · Backup**. **Home** holds
  the search bar and pinned buttons (with a **Hide pinned** button). The chips
  under the status strip are the sections — one tile grid per group, plus an
  **Admin** section holding **Restart**, **Shut down**, and **Empty trash** apart
  from the everyday buttons. **More** lists the other panels plus Guide,
  Customize view, Theme, Arrange, Your apps, and Your scripts. **Settings** holds
  the rare buttons (refresh scripts, audio outputs, clipboard, eject disks, and
  friends), which stay out of the section grids until you turn on **Show all
  buttons**. The **⛶** button in the top bar toggles fullscreen: the MacSide bar
  and navbar hide, search becomes a 🔍 icon at the bottom right, and the ⛶ down
  there takes you back.
- **More → Customize view** is per phone. Choose **Only pinned + status** to see
  pinned buttons in a 3-column grid and live Mac status, using the whole screen in
  landscape. Toggle pinned buttons or status chips separately, switch **Compact
  density** for smaller tiles, and hide groups like **Apps**, **System**, or
  **Media**.
- **Wi-Fi, Sleep, Empty trash, Quiet + lock, Restart, Shut down** and other
  destructive buttons ask for confirmation with a red button first.
- **Send note** is a normal notification, so Do Not Disturb can hide it.
  **Force note** shows the message as a dialog that appears during Do Not Disturb;
  it takes focus briefly and closes after 10 seconds.
- **Wake Mac** turns on the display without bypassing the lock screen.
  **Unlock Mac** asks for your login password once, encrypts it in the browser,
  and types it at the lock screen. It is never saved and is refused if already
  unlocked; a passive Wi-Fi sniffer sees ciphertext, not the password. **Only use
  Unlock on a secure, trusted Wi-Fi network.**
- **Previous / Next space** and **Mission Control** are in the Spaces group, and
  can be pinned to Home from their **i** badges.
- **Lock / Wi-Fi / Sleep** are pinned on Home by default.

### Admin & security

- **Unlock, Sleep, Shut down, Restart, Empty trash, Screenshot, and Read
  clipboard** need the master token (admin). Approved phones can still use
  normal whitelisted buttons; scenes cannot chain admin-only actions. You can
  also promote an approved phone to **Admin/master** with the Mac app's
  **Devices → Device permission** dropdown, giving it full master-token rights
  without retyping the token (set it back to **Trusted** to revoke; or set
  **Spectate** for a view-only phone that cannot run anything).
- The token is encrypted with RSA-OAEP and SHA-256 (MGF1-SHA256) before the phone
  sends it, so a Wi-Fi sniffer cannot reuse it; each request also has a one-time
  nonce. If encryption is unavailable the panel shows an error instead of
  silently sending cleartext; the native Mac app also encrypts its admin calls.
  For CLI/older integrations, plain Bearer needs an explicit `X-MacSide-CLI: 1`
  header **and** a request from this Mac (loopback or its own LAN address).

### Customizing, scripts & terminal

- Scripts are validated and pinned by SHA-256; a file edited outside MacSide must
  be approved in **Settings → Manage scripts** before it becomes a button.
  Backups are signed with a private key, and importing an unsigned or edited
  backup is refused. **Devices → Revoke all** disconnects every phone at once,
  and removing or demoting a device removes any admin grant. HTTPS is optional
  with `--tls-cert` / `--tls-key` or a TLS reverse proxy.
- Tap a button's **i** badge to run it, favorite/pin it to Home, hide it, or
  cancel. **Settings → Arrange buttons** reorders, pins, hides, or restores
  buttons too. Layout is shared and saved.
- **Settings → Add or remove apps** adds installed apps or website URLs as buttons.
  The **Add more apps** button on the Apps tab opens the same screen. Drop `.sh` or `.py`
  files into `~/.macside/scripts` for your own script buttons; reload to pick
  them up.
- **Settings → Manage scripts** writes, edits, and deletes `.sh`/`.py` scripts right on
  the phone, with optional label, tab, icon, note, timeout, and confirm. This now
  needs the master token (admin), not just an approved device; scripts still run
  as your macOS user, so keep the token private.
- The **>_** button at the top right opens **Run in Terminal** for the master
  token. It runs saved scripts in a new Rex tab (falling back to Ghostty,
  kitty, iTerm, then Terminal.app). Typing a command is allowed only with the
  master token; **Run** sits beside **Open blank Terminal**, and **Save command
  as script** turns the last command into a reusable button. It is hidden until
  you enable it in **Settings → Terminal access → Enable Run in Terminal**
  (master token), read the warning, and confirm — the button appears right away.
  You can also enable from the Mac with `--allow-terminal`,
  `MACSIDE_ALLOW_TERMINAL=1`, or an empty `allow_terminal` file in the app state
  folder (or `.state/` for terminal use), then restart MacSide. Typed commands
  and saved-script runs are both a remote shell, so the whole panel is
  admin-only; see [README.md](../README.md#run-in-terminal).

### Files, themes & status

- The filter field searches every action group, including the menu-only actions. The **◐**
  button (or **Settings → Change theme**) opens a picker showing all fourteen
  colors — the original six plus Violet, Dracula, Nord, Solarized, Gruvbox,
  Catppuccin, Tokyo Night, and Light (for weirdos) — with a preview of each. Tap one
  to use it. The Mac app's **Themes** tab can also choose the color a brand-new
  phone starts with; phones that already picked a color keep theirs.
- Status chips show volume, mute, battery, and whether the Mac is reachable.
  A green dot next to "Mac online" lights up while the Mac is running. They
  refresh immediately after an action, so Mute/unmute stays in sync.
- In **Actions → Media**, **Set volume** sits right after Next/Previous track.
  Tap the now-playing card for a popup with Play/pause, Next, and Previous.
- **Choose output** shows a button for each detected device; tap one to switch.
- **Send to Mac / Receive from Mac**: upload files from your phone to the Mac's `sent from phone` Downloads folder, or download files/folders the Mac staged for your phone (10 MB limit). On the Mac app, **Send to phone** lets you pick or drag-drop a file/folder to stage it for the phone.
- **Ping phone** on the Mac (menu bar or **Server** tab) vibrates and rings the phone while MacSide is open in its browser. A closed or locked browser cannot be reached, so this is best-effort, not a remote wake.

### More pages, backup & reset

- The bottom **More** tab keeps **Scenes** (routines built from safe buttons;
  admin-only actions cannot be included) and **Backup** (a private copy after
  every change) up front. **All panels**
  holds **Sound** (audio outputs and volume), **Find** (ping or a short note),
  **System** (live CPU/memory/temperatures/fans/disk/uptime), **Clips** (short notes on the Mac),
  **Stats** (most-used buttons), and **History** (recent runs). Home is the
  landing page. Do not save passwords in Clips.
- The **Help** button on the bottom bar opens the setup guide as a popup.
- **Settings → Reset everything to default** is at the very bottom. It asks for
  confirmation, saves a restore point, then clears custom apps, scripts, scenes,
  clips, and your layout. Find it again in Backup.
- If you delete something by mistake, open **Backup** and tap **Restore auto
  backup**, or pick an **Earlier copy** dated just before the delete. Restoring
  replaces the current lists, so **Download backup** first if unsure. Downloaded
  backups carry an HMAC signature, and importing a file that is unsigned or was
  edited is refused. You can
  also **Import file** to bring back a JSON copy you saved earlier. Restoring
  needs the master token.

---

<a id="stop-fix"></a>

## 7. 🛑 Stop or fix

- Press **Stop** in the menu bar popover, or use **Ctrl+C** if you launched manually.
- If the phone says **Offline**, the app server stopped, the Mac slept, or the network changed. Press **Start** again and reload the page.
- If startup reports an RSA key error, MacSide could not generate its ephemeral key and refuses to run rather than fall back to cleartext.
- For step-by-step fixes, see [Debugging](debugging.md). More detail: [README.md](../README.md) or the [docs index](README.md).

---

© 2026 Blazey485 · Created by @Blazey485 · AI-assisted development · Discord: blaz3y__<br>
MIT License · No cloud, no tracking, no phone app · Runs only on your trusted LAN.
