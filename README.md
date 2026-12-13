# MacSide

<div align="center">

<img src="macos/Logo.png" alt="MacSide logo" width="170" />

<h3>Control your Mac from your phone — locally.</h3>

<p>
  <a href="https://github.com/Blazey485/MacSide/releases/latest/download/MacSide.dmg"><img src="https://img.shields.io/badge/Download-MacSide.dmg-2ea44f?style=for-the-badge&amp;logo=apple" alt="Download MacSide.dmg" /></a>
  <a href="https://github.com/Blazey485/MacSide/releases/latest"><img src="https://img.shields.io/badge/Release-latest-blue?style=for-the-badge&amp;logo=github" alt="Latest release" /></a>
  <a href="#quick-start"><img src="https://img.shields.io/badge/Start-here-7c3aed?style=for-the-badge&amp;logo=rocket" alt="Quick start" /></a>
  <a href="docs/TLDR.md"><img src="https://img.shields.io/badge/TL%3BDR-0ea5e9?style=for-the-badge&amp;logo=rocket" alt="TL;DR" /></a>
</p>

<p>
  <img src="https://img.shields.io/badge/macOS-11%2B-blue?style=flat-square" alt="macOS 11+" />
  <img src="https://img.shields.io/badge/runtime-stdlib%20only-green?style=flat-square" alt="stdlib only" />
  <img src="https://img.shields.io/badge/network-Trusted%20LAN-orange?style=flat-square" alt="Trusted LAN" />
  <img src="https://img.shields.io/badge/cloud-none-lightgrey?style=flat-square" alt="No cloud" />
</p>

</div>

> [!IMPORTANT]
> **⏱️ TL;DR — start here:** [TL;DR](docs/TLDR.md) has the whole MacSide setup on one page. Prefer step-by-step? Follow the [install guide](docs/INSTALL.md).

A local, whitelist-only control panel for **macOS**, driven from a phone browser.

MacSide runs a small HTTP server on the Mac. The phone opens a page of large
buttons served from `phone/panel.html`, `panel.css`, and `panel.js`. Each button
runs one predefined action. The panel does **not** expose arbitrary shell
commands, argv, or arbitrary file access. **No phone app, no cloud, no
third-party Python packages.** Trusted LAN only; do not expose the port to the
internet. macOS only; Windows is unsupported.

> [!TIP]
> The panel is built for portrait phones: promoted search, pinned favorites,
> and one section per button group fit one thumb — no browser Desktop mode needed.

<table>
  <tr>
    <td align="center">🧩<br /><b>Whitelist-only</b><br />Predefined buttons, not a remote shell</td>
    <td align="center">📱<br /><b>Phone browser</b><br />No app store or cloud account</td>
    <td align="center">🖥️<br /><b>Native control center</b><br />Menu-bar app manages the server</td>
    <td align="center">🔐<br /><b>Encrypted admin auth</b><br />RSA-OAEP-SHA256, fail-closed</td>
  </tr>
</table>

<table align="center">
  <tr>
    <td align="center">📱<br /><b>Phone browser</b><br /><small>same trusted LAN</small></td>
  </tr>
  <tr>
    <td align="center">⬇️<br /><small>QR + short-lived code</small></td>
  </tr>
  <tr>
    <td align="center">🖥️<br /><b>MacSide.app</b><br /><small>menu-bar control center</small></td>
  </tr>
  <tr>
    <td align="center">⬇️</td>
  </tr>
  <tr>
    <td align="center">⚙️<br /><b>Bundled Python server</b><br /><small>localhost / LAN</small></td>
  </tr>
  <tr>
    <td align="center">⬇️</td>
  </tr>
  <tr>
    <td align="center">✅<br /><b>Whitelisted macOS actions</b><br /><small>admin gate for dangerous ones</small></td>
  </tr>
</table>

## What you can do

MacSide ships **42 built-in actions** + **3 built-in scenes** + a full native Mac control
center — **50+ features** across phone controls, Mac-to-phone/phone-to-Mac file transfer, scenes, clips, backup, themes, and device management. Grouped by category:

| Category | Count | Examples |
|---|---:|---|
| 🧩 Apps | 5 | VSCodium, Spotify, Discord, Firefox, Terminal |
| ⚙️ System | 22 | Lock, Wake, Unlock, Wi-Fi, Dark/light, Brightness, Screenshot, Sleep, Empty trash, Eject, Quiet + lock, Restart, Shut down, … |
| 🪟 Spaces | 3 | Previous, Next, Mission Control |
| 🎵 Media | 9 | Play/pause, Next/Prev track, Set volume, Mute, output switching |
| 📤 Send to Mac | 4 | Read clipboard, Send to clipboard, Send files, Receive from Mac |
| 🎬 Scenes | 3 built-in | Disco time, Focus mode, Leave desk (+ up to 12 of your own) |
| 🧩 Custom | ∞ | Your own apps, scripts, scenes, clips |

Plus on the Mac side: **7 control-center tabs** (Server, Devices, Updates,
Helpers, Permissions, Themes, Wi-Fi), menu-bar popover, **Send to phone** (file/folder picker, drag-drop, zip), QR + pairing code reveal,
device approval, auto-start on safe Wi-Fi, 14 themes, backup/restore with history,
activity stats, clips, screenshot staging, and Run in Terminal.

## Guides

Guides are split for **App users** (MacSide.app/DMG) and **Developers/ZIP/terminal** workflows in the **[Docs index](docs/README.md)**.

| | Guide | What it covers |
|---|---|---|
| 📚 | **[Docs index](docs/README.md)** | All guides, split by audience. |
| 🧭 | **[Navigation](NAVIGATION.md)** | Every folder and file in the repo, explained — including the per-segment Mac app sources (`macos/app/`). |
| ⚡ | **[TL;DR](docs/TLDR.md)** | The whole setup on one page. Start here if you're in a hurry. |
| 📥 | **[Install guide](docs/INSTALL.md)** | Download badges, step-by-step install, and stop/fix notes. |
| 🚀 | **[Quick start](docs/quick-start.md)** | Install, start the server, pair your phone (App users). |
| 🎛️ | **[Using the panel](docs/panel.md)** | Buttons, groups, themes, view options. |
| 🧩 | **[Add your own buttons](docs/customization.md)** | Apps, custom scripts, Run in Terminal. |
| 🛡️ | **[Permissions](docs/permissions.md)** | macOS permissions and fixes. |
| 🔄 | **[Updates and releases](docs/updates-and-releases.md)** | Releases, downloads, checksum-verified in-app updates. |
| 🧰 | **[Debugging](docs/debugging.md)** | Common problems and fixes. |
| 🔐 | **[Security](docs/security.md)** | Auth, encryption, runtime state. |
| 🌐 | **[HTTP API](docs/http-api.md)** | Endpoints and auth rules (Developers/ZIP). |
| ⌨️ | **[Commands](docs/commands.md)** | Scripts and CLI commands (Developers/ZIP). |
| 📁 | **[Project files](docs/project-files.md)** | Repo and bundle layout (Developers/ZIP). |

<a id="quick-start"></a>
<a id="requirements"></a>
<a id="download-macos"></a>
<a id="start"></a>
<a id="mac-app-control-center"></a>
<a id="other-terminals"></a>
<a id="connect-phone"></a>
<a id="home-screen-shortcut"></a>
<a id="using-the-panel"></a>
<a id="built-in-actions"></a>
<a id="extra-pages"></a>
<a id="add-your-own-buttons"></a>
<a id="installed-apps"></a>
<a id="custom-scripts"></a>
<a id="run-in-terminal"></a>
<a id="edit-actions"></a>
<a id="security"></a>
<a id="auth"></a>
<a id="runtime-state"></a>
<a id="http-api"></a>
<a id="permissions"></a>
<a id="updates-and-releases"></a>
<a id="commands"></a>
<a id="project-files"></a>

## Limitations

**macOS only**, trusted LAN, no remote desktop, HTTP by default (optional HTTPS or
reverse proxy), no sandbox. See [Security](docs/security.md) for trust boundaries.

## License

**MIT**. See [LICENSE](LICENSE).

---

© 2026 Blazey485 · Created by @Blazey485 · AI-assisted development · Discord: blaz3y__
MIT License · No cloud, no tracking, no phone app · Runs only on your trusted LAN.
