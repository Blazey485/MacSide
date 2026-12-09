# Permissions

[← README](../README.md) · [All docs](README.md)

macOS gives permissions per app. Grant them to **MacSide.app**, or to the
terminal app if you run the server by hand.

`scripts/request-permissions.sh` triggers the prompts, but it cannot grant
anything for you.

If you denied a permission, open **System Settings → Privacy & Security** and
change it there. Restart the app when needed.

No package or script can replace a permission. Also allow the server through the
firewall and local-network settings.

## What each permission is for

- **Screen Recording** — screenshots.

- **Accessibility** and **Automation** — System Events, used for Lock, Unlock,
  brightness, Spaces, Sleep, Restart, Shut down, Empty trash, Eject, Privacy
  mode, and media keys.

- **Automation** — also needs its target app allowed. Finder needs separate
  access for trash and eject. Unlock needs access while the Mac is locked.
  Dark/light mode and Shortcuts need their own target allowed.

- **Bluetooth** — used with `blueutil`.

- **Audio output switching** — uses `switchaudio-osx` from the fixed Homebrew
  path. MacSide refuses a binary that is a symlink outside Homebrew, not owned by
  you or root, or writable by another user.

- **QR image files** — optional, uses `qrencode`.

- **Location Services** — reads the current Wi-Fi network name.

  Without it, macOS hides the SSID. **Mark current network safe** then reports
  that Wi-Fi is not connected.

  Grant it in **System Settings → Privacy & Security → Location Services**. The
  app's **Permissions** tab has a button that takes you there.

---

## When the phone cannot connect

Check these in order:

- Phone and Mac are on the same LAN.

- The URL uses the Mac's current IP address.

- The server is running.

- The firewall allows the server.

- The network has no AP isolation and no VPN in the way.

You can test the server from the phone's browser or another device:

```bash
curl http://<MAC-LAN-IP>:47829/health
```

---

## Error codes and odd behavior

- **`401`** — rescan the QR code or pair again.

- **`403`** — the device is pending or not allowed. Check **Devices** in the app.

- **`429`** — too many attempts. Wait a minute and try again.

- **`404`** — check the URL and the port.

- **Blank screenshot** — Screen Recording is probably missing.

- **Wi-Fi drops for about 45 seconds** — expected while the network restarts.

- **Port already in use** — find the other process with
  `lsof -nP -iTCP:47829 -sTCP:LISTEN`.

- **QR image file** — a terminal launch writes `.state/panel-qr.png`.

- **Server not reachable after restart** — start it again and rescan.

- **Clipboard shows text only** — images and rich formats are not supported.
