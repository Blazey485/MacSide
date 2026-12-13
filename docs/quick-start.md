# Quick start

[← README](../README.md) · [All docs](README.md)

This page takes you from a fresh download to a working phone panel. It should
take about five minutes.

---

## Contents

| | Contents |
|---|---|
| 🧰 | [What you need](#what-you-need) |
| 📥 | [Download (macOS)](#download-macos) |
| ▶️ | [Start the server](#start-the-server) |
| 📱 | [Connect your phone](#connect-your-phone) |

---

## What you need

- A Mac running **macOS 11 or newer**.

- **Python 3.9 or newer.** The built-in `/usr/bin/python3` is fine. The app
  looks for Python and can install it with Homebrew if it is missing.

- `/usr/bin/openssl` and `/bin/zsh`, which ship with macOS.

- A phone on the **same trusted Wi-Fi or LAN**, with a modern browser.

- **MacSide.app** is a normal menu bar app. It has an optional full window.
  From it you can start and stop the bundled server, show the QR code and setup
  URL, manage devices, reveal or copy the token, check for updates, and install
  the optional helpers.

- You do **not** need Rex or a QR utility for the normal setup.

### Optional helpers

These add extra features, and none are required to start:

- `blueutil` — Bluetooth control.

- `switchaudio-osx` — audio output switching.

- `qrencode` — QR image files from a terminal launch.

Install them from the app's **Helpers** tab, with `./Brewfile`, or by running
`install-helpers.command`.

The manual `scripts/launch.sh` path also installs them on its own, as long as
Homebrew is present.

---

## Download (macOS)

> [!IMPORTANT]
> **Recommended:** download
> [**MacSide.zip**](https://github.com/Blazey485/MacSide/releases/latest/download/MacSide.zip),
> open it, drag **MacSide.app** into **Applications**, then open **MacSide**.
>
> The DMG holds only the app, plus the Applications shortcut. There are no extra
> folders to manage.

**One-line install from Terminal:**

```bash
curl -fsSL 'https://github.com/Blazey485/MacSide/releases/latest/download/MacSide.dmg' -o MacSide.dmg && open MacSide.dmg
```

When the DMG opens, drag **MacSide.app** into **Applications** and launch it from
there. `curl -fsSL` checks HTTPS certificates and avoids the browser quarantine
flag.

**Scriptable ZIP (optional):** if you would rather have the full source and
runtime layout in a folder, use
[MacSide.zip](https://github.com/Blazey485/MacSide/releases/latest/download/MacSide.zip).

It contains `MacSide.app` with the complete runtime inside
`MacSide.app/Contents/Resources/MacSide/`, plus docs and command wrappers at the
top level. It has no Git history and no `.state/`.

### About unsigned builds

Releases are published as unsigned community builds, so no Apple Developer
account is needed. Downloading with `curl` avoids the browser quarantine flag.

If macOS still blocks the app after a browser download, do one of these:

- Run `xattr -dr com.apple.quarantine /Applications/MacSide.app` once.

- Right-click **MacSide.app** → **Open** → **Open**.

Automatic in-app updates are verified by checksum: the download must match
the release's `SHA256SUMS` manifest or the update is refused.

---

## Start the server

### The Mac app control center

**`MacSide.app` is a normal menu bar app.** Double-click it, run
`open MacSide.app`, or use the one-line download above.

There is no window and no Dock tile until you ask for one.

Click the MacSide icon in the menu bar for:

- **Start** and **Stop**.

- A pending-device count with **Approve**.

- Safe-network **Forget** and status controls.

- The masked setup URL.

- **Open MacSide**.

The QR code, **Reveal**, **Copy URL**, **Copy token**,
**Mark current network safe**, and auto-start live in the full control center.

It has seven tabs. Token controls live in the **Server** tab.

#### Server tab

Choose a port (the default is `47829`) and press **Start**. The bundled Python
server starts.

The QR code appears here. **Copy URL** and **Open** are also available.

The visible server log redacts tokens. The setup URL hides the token until you
press **Reveal**.

**Copy URL** and **Copy token** ask for confirmation first. Press **Stop** when
you are done.

This tab also holds the token controls: **Reveal** shows the master token,
**Copy token** copies it, and **Copy URL** copies the full phone link.

#### Devices tab

See trusted, spectate, admin, and pending devices, approve a pending phone, and
remove or revoke access. Select an approved device and use the **Device
permission** dropdown to set it to **Trusted** (default, normal buttons),
**Spectate** (view-only; the server refuses its actions), or **Admin/master**
(full master-token rights, confirmation required).

Changes apply to the running server right away.

#### Updates tab

Check GitHub for a newer release and install it, or turn on **Update automatically when MacSide opens** to have MacSide check and install new versions on its own at launch. Either way the download is verified against the release's `SHA256SUMS` checksums first; a mismatch refuses the update.

Token and device approvals are preserved across updates.

#### Helpers tab

Install the optional Homebrew addons from the bundled `Brewfile`, or uninstall
them.

Results appear in an in-app notice. `install-helpers.command` is also available
on its own.

#### Permissions tab

Request or re-check Screen Recording, Accessibility, Automation, Bluetooth, and
Location Services.

You can also reset prompts and open **Privacy & Security** from here.

#### Themes tab

Pick a preset card to recolor the whole Mac app window.

There is also a separate starting card for phones that have never chosen a
theme. The active card has an accent frame and a check mark.

Phones that already picked a color keep their saved choice.

#### Wi-Fi tab

Mark the networks you trust, including **Mark current network safe**, and turn
on auto-start.

MacSide checks the connected network every 10 seconds and starts the server on a
marked one. When it joins a trusted network it also brings the control center
forward and posts a **Trusted Wi-Fi detected** notification.

Turn on **Launch at login** in the Devices tab if you want MacSide to be running
in the menu bar after you log in, so safe Wi-Fi can start the server in the
background. It asks for confirmation before adding the login item.

A manual **Stop** keeps the server stopped until you leave that network and join
it again.

The menu bar popover can forget a saved safe network and show its status. The
**Mark current network safe** button and the auto-start switch are in the Wi-Fi
tab.

Only mark networks you trust. Auto-start makes the phone panel reachable on that
LAN.

### Closing the window

Closing the control center window does not quit MacSide. It stays in the menu
bar.

Use **Quit MacSide** in the Mac app menu, or **⌘Q**, to quit. Quitting also stops
the server.

### Where state lives

The app keeps state in `~/Library/Application Support/MacSide/state`, outside
the app bundle.

On first launch it imports only a legacy `.state/` folder from inside its own
bundled runtime, at
`MacSide.app/Contents/Resources/MacSide/.state`. That keeps older paired phones
paired.

It never reads tokens from parent folders.

Do not change the port while the server is running. A new IP or port needs a new
URL and a new QR code.

No Rex, separate terminal, or QR utility is needed for normal Mac-side setup.
Rex is only used by the optional **Run in Terminal** actions on the phone.

### Other terminals

The manual terminal path still works if you prefer it:

```bash
cd /path/to/MacSide
zsh scripts/launch.sh --port 47830   # update check, permissions, then server
# or: python3 macos/server.py --port 47830
```

Here is what `scripts/launch.sh` does:

1. Changes into the app directory.

2. Runs `scripts/update.sh`.

3. Starts `scripts/request-permissions.sh` in the background.

4. Runs `exec macos/server.py`.

`phone/panel.html`, `phone/panel.css`, and `phone/panel.js` are read fresh on every
request.

Only one process can use the chosen port. Stop the other server or pick a
different port.

A terminal launch prints the same URL and QR information that the app shows in
its window.

---

## Connect your phone

1. Join the same trusted Wi-Fi or LAN on the phone.

2. In the MacSide app's **Server** tab, scan the QR code or copy the setup URL:

   ```
   http://<MAC-LAN-IP>:47829/#p=<PAIR-CODE>
   ```

   The short-lived pair code lives in the URL fragment and expires after 10
   minutes. It is not the master token; the app masks the token until you press
   **Reveal**.

3. No external QR utility is needed. The app makes the QR code itself.

   A terminal launch also writes `.state/panel-qr.png` when `qrencode` is
   installed.

   `#p=<PAIR-CODE>` is the current link; old `#t=<TOKEN>` links still work. The
   old `?t=` / `?p=` query strings are no longer accepted. Keep the QR code,
   pair code, and master token private.

4. Scanning the QR sends a pairing request from the phone automatically.

   The Mac asks you to confirm it. Approve the prompt, or select the pending row
   in the app's **Devices** tab and press **Approve**. The phone opens by
   itself.

   Both sides must confirm: the phone requests access, and the Mac approves it.
   The pair code is only used for the request; the phone keeps a separate device
   secret afterwards.

### Home-screen shortcut

Open the URL in Safari on iPhone and tap **Share → Add to Home Screen**.

On Android Chrome, use **⋮ → Install app / Add to Home screen**.

Name it **MacSide**. It then opens full-screen like a normal app.

The browser saves a device secret after approval, so the shortcut reconnects
without rescanning the QR code.

If it lands on the lock screen, reveal or copy the master token from the app's
**Server** tab and paste it once.

Browsers only allow the optional offline service worker on HTTPS or localhost.
On a plain-HTTP LAN address the shortcut still works, just without an offline
cache.

The app shows the URL, token, bind status, QR code, and firewall notes. Terminal
launches print the same details.

Never commit `.state/` or the app state folder. Never share the token, QR code,
or device list.
