<div align="center">

# 🧭 MacSide — Navigation

<h3>Every folder and file in this repo, and what it does.</h3>

<p>
  <a href="README.md"><img src="https://img.shields.io/badge/Back_to-README-blue?style=flat-square" alt="Back to README" /></a>
  <a href="docs/TLDR.md"><img src="https://img.shields.io/badge/TL%3BDR-0ea5e9?style=flat-square" alt="TL;DR" /></a>
  <a href="docs/INSTALL.md"><img src="https://img.shields.io/badge/Install-guide-2ea44f?style=flat-square" alt="Install guide" /></a>
  <img src="https://img.shields.io/badge/runtime-stdlib%20only-green?style=flat-square" alt="stdlib only" />
  <img src="https://img.shields.io/badge/network-Trusted%20LAN-orange?style=flat-square" alt="Trusted LAN" />
</p>

<sub>New here? Start with <b><a href="docs/TLDR.md">TL;DR</a></b> to run MacSide, or <b><a href="docs/quick-start.md">Quick start</a></b> for the guided version.<br />
Working on the code? This page is the map — <a href="#macos">macos/</a> runs on the Mac, <a href="#phone">phone/</a> runs in the browser, <a href="#scripts">scripts/</a> does the actions and builds, <a href="#docs">docs/</a> explains everything.</sub>

</div>

---

<a id="jump-to"></a>

## 🗺️ Jump to a folder

<table align="center">
  <tr>
    <td align="center">📂<br /><b><a href="#root">Root</a></b><br /><small>entry points, docs, dev config</small></td>
    <td align="center">📱<br /><b><a href="#phone">phone/</a> + <a href="#macos">macos/</a></b><br /><small>panel UI + Mac runtime</small></td>
    <td align="center">🔧<br /><b><a href="#scripts">scripts/</a></b><br /><small>actions, launch, updates, builds</small></td>
    <td align="center">📚<br /><b><a href="#docs">docs/</a></b><br /><small>topic guides by audience</small></td>
  </tr>
  <tr>
    <td align="center">🧪<br /><b><a href="#tests">tests/</a></b><br /><small>server and crypto checks</small></td>
    <td align="center">⚙️<br /><b><a href="#github">.github/</a></b><br /><small>CI and release automation</small></td>
    <td align="center">🙈<br /><b><a href="#local-only">Not in git</a></b><br /><small>generated and private files</small></td>
    <td align="center">🧹<br /><b><a href="#conventions">Conventions</a></b><br /><small>headers, version, style rules</small></td>
  </tr>
</table>

<a id="flow"></a>

## 🔀 How the pieces fit together

<table align="center">
  <tr>
    <td align="center">📱<br /><b>Phone browser</b><br /><small>phone/panel.html, panel.css, panel.js</small></td>
  </tr>
  <tr><td align="center">⬇️<br /><small>QR + short-lived pairing code</small></td></tr>
  <tr>
    <td align="center">🖥️<br /><b>MacSide.app</b> <small>(macos/app/)</small><br /><small>menu-bar control center, devices, themes, updates</small></td>
  </tr>
  <tr><td align="center">⬇️</td></tr>
  <tr>
    <td align="center">⚙️<br /><b>macos/server.py</b><br /><small>whitelist of predefined actions, RSA-OAEP encrypted auth, pairing</small></td>
  </tr>
  <tr><td align="center">⬇️<br /><small>fixed script names only — the phone never picks a path or command</small></td></tr>
  <tr>
    <td align="center">🔧<br /><b>scripts/*.sh</b><br /><small>lock, screenshot, media, Wi-Fi, scenes, and friends</small></td>
  </tr>
  <tr><td align="center">⬇️</td></tr>
  <tr>
    <td align="center">✅<br /><b>macOS does the thing</b><br /><small>dangerous actions sit behind the admin gate</small></td>
  </tr>
</table>

---

<a id="root"></a>

## 📂 Root — entry points, docs, and dev config

| File | What it does |
|---|---|
| [`README.md`](README.md) | 🪟 The GitHub landing page: what MacSide is, feature table, and the index of all guides. |
| [`NAVIGATION.md`](NAVIGATION.md) | 🧭 **This page.** A map of every folder and file in the repo. |
| [`start.command`](start.command) | 🚀 Double-click starter (Finder). Prefers the Rex launcher app, falls back to Terminal, then runs `scripts/launch.sh`. |
| [`update.command`](update.command) | 🔄 Double-click updater. Fetches the newest MacSide version from GitHub via `scripts/update.sh`. |
| [`install-helpers.command`](install-helpers.command) | 🧰 Finder double-click wrapper that runs `scripts/install-helpers.sh` to install the optional Homebrew helpers. |
| [`Brewfile`](Brewfile) | 🍺 Optional Homebrew helpers (for example `blueutil` for Privacy mode's Bluetooth-off). Safe to skip — MacSide runs without them. |
| [`package.json`](package.json) | 📦 Dev tooling only (ESLint). Also the **single source of truth for the version** — `scripts/build-app.sh` reads it. The shipped app has no dependencies. Run `npm test` or `npm run check` here. |
| [`bun.lock`](bun.lock) | 🔒 Lockfile for the dev dependencies in `package.json` (used with `bun install`). CI installs with npm instead — both work. |
| [`eslint.config.js`](eslint.config.js) | 🔍 Lint config for `phone/panel.js` and `phone/sw.js`, with an explicit list of browser globals so new undeclared globals fail loudly. |
| [`.editorconfig`](.editorconfig) | 📏 Editor conventions: UTF-8, LF line endings, final newline, 2-space indent for web files, 4-space for Python and shell. Guidance only, not enforced by CI. |
| [`.gitignore`](.gitignore) | 🙈 Keeps private runtime state, the built app, release archives, logs, and Finder noise out of git. See [Not in git](#local-only) below. |
| [`LICENSE`](LICENSE) | ⚖️ MIT license text, at the root so every copy (repo, app bundle, release ZIP) carries it in the obvious place. |

---

<a id="phone"></a>

## 📱 `phone/` — the phone side

Everything served to the phone browser lives here. The server reads these files fresh on every request, and they are copied into the app bundle and the release ZIP as-is.

| File | What it does |
|---|---|
| [`phone/panel.html`](phone/panel.html) | 📱 Phone panel markup: pinned favorites on Home, one section (tab + tile grid) per button group — dangerous actions in their own **Admin** section — promoted search, and the bottom nav (Home / Set Mode / Settings / More / Backup). |
| [`phone/panel.css`](phone/panel.css) | 🎨 Phone panel styles, including all 14 themes (Dark, OLED, Nord, Dracula, and friends) and the Comfortable/Compact density tokens. |
| [`phone/panel.js`](phone/panel.js) | 🖱️ Phone panel behaviour: section tabs and group pages, search, live tile-state subtitles, view/density options, and building the encrypted auth header before every request. |
| [`phone/sw.js`](phone/sw.js) | 📲 Minimal service worker for the Add-to-Home-Screen shortcut. Caches only the static shell — API calls always go to the live server. |
| [`phone/manifest.webmanifest`](phone/manifest.webmanifest) | 🏠 PWA manifest (name, icons, start URL) so the panel installs nicely as a home-screen shortcut. |
| [`phone/logo-192.png`](phone/logo-192.png) | 🔹 The 192px icon actually served to the phone panel and PWA manifest. |

---

<a id="macos"></a>

## 🖥️ `macos/` — the Mac side

The server, the native app source, and the brand logo. The server and app run from here; `scripts/` (top-level, shared) does the actual macOS actions.

| File | What it does |
|---|---|
| [`macos/server.py`](macos/server.py) | ⚙️ The heart of MacSide: a Python-stdlib-only HTTP(S) server. Holds the whitelist of predefined **ACTIONS**, encrypted admin auth (RSA-OAEP-SHA256, fail-closed), device pairing and permission levels (trusted / spectate / admin), file transfer, scenes, clips, backup, and themes endpoints. Serves the `phone/` files and runs the `scripts/` helpers. |
| [`macos/Logo.png`](macos/Logo.png) | 🖼️ The full brand mark. Shown in the README and used as the source for the macOS app icon (padded to a square by `scripts/make-icon.py` at build time). |
| [`macos/app/`](macos/app/) | 🖥️ Source of the native menu-bar control-center app, split into per-segment files sharing `appdelegate.h`: window, QR pairing, device approval, theme picker, updates, and popover (layout table below). Compiled by `scripts/build-app.sh` — build-time only, never served. |

> 💡 **Naming note:** `Logo.png` (capital L, the big brand/source image) and `logo-192.png` (the small served icon) look alike on purpose — one is the artwork, the other is the resized copy the phone gets.

### 🧩 Native app source layout (`macos/app/`)

One `MacSideAppDelegate`, split into per-segment category implementations sharing `appdelegate.h` — every delegate property lives in the header, so no segment file owns delegate state. `scripts/build-app.sh` compiles every `.m` under `macos/app/` (recursive, sorted; arm64 + x86_64, ARC, macOS 11.0 minimum) into the single `MacSide` binary.

| File | Segment |
|---|---|
| [`appdelegate.h`](macos/app/appdelegate.h) | 🧭 Shared header: widget-class interfaces, the delegate `@interface` with all properties, per-segment category declarations, defaults-key/view-identifier constants, theme-accessor declarations |
| [`app.m`](macos/app/app.m) | 🚀 Core: `main()`, lifecycle, `+initialize`, state/runtime paths, process helpers, notifications, `dealloc` |
| [`controls.m`](macos/app/controls.m) | 🎛️ Widget classes, label/button/field/text-view factories, in-app notices/alerts, log append/redaction |
| [`window.m`](macos/app/window.m) | 🪟 Window shell, tab container, bottom bar (Guide, Quit & reopen), responsive layout |
| [`guide.m`](macos/app/guide.m) | 📖 Guide text and the show/dismiss guide overlay |
| [`menubar.m`](macos/app/menubar.m) | 🔔 Menu-bar status item/menu and popover |
| [`topNavbar/topbar.m`](macos/app/topNavbar/topbar.m) | 🔝 Port label/field, Start, Stop, Refresh devices, Send to phone, port disclaimer |
| [`tabs/server.m`](macos/app/tabs/server.m) | 🖥️ Server tab: start/stop, token, setup URL and QR, ping phone |
| [`tabs/devices.m`](macos/app/tabs/devices.m) | 📱 Devices tab and table, approve/remove, pairing auth flow |
| [`tabs/updates.m`](macos/app/tabs/updates.m) | 🔄 Updates tab: check/install flow, status and log, pending-update swap on launch |
| [`tabs/helpers.m`](macos/app/tabs/helpers.m) | 🧰 Helpers tab: install/uninstall addons |
| [`tabs/permissions.m`](macos/app/tabs/permissions.m) | ✅ Permissions tab: checkmarks, permission requests, output log |
| [`tabs/themes.m`](macos/app/tabs/themes.m) | 🎨 Themes tab, theme palettes (the single definition site), `applyMacTheme`, swatches/cards |
| [`tabs/wifi.m`](macos/app/tabs/wifi.m) | 📶 Wi-Fi tab: safe networks, launch-at-login, auto-start status |

---

<a id="scripts"></a>

## 🔧 `scripts/` — actions, launch, updates, and builds

Thirty-odd small scripts in two flavours: **runtime helpers** the server and app call (the phone can only trigger fixed, whitelisted names — never a path or command of its choosing), and **repo-only build tools** that never ship to users. `scripts/lib/` holds shared-library code sourced by the others.

### 🚀 Launch and setup (runtime)

| File | What it does |
|---|---|
| [`scripts/launch.sh`](scripts/launch.sh) | Terminal starter: asks for macOS permissions, pulls the newest version, then starts `macos/server.py`. Arguments pass straight through to the server. |
| [`scripts/app-server.sh`](scripts/app-server.sh) | Runs the bundled server the way the native app does, with `MACSIDE_STATE_DIR` pointing at app state outside the bundle so tokens and approvals survive updates. |
| [`scripts/ensure-python.sh`](scripts/ensure-python.sh) | Sourced by the starter scripts. Makes sure a usable Python 3 exists, using only the shell so it works before Python does. |
| [`scripts/request-permissions.sh`](scripts/request-permissions.sh) | Triggers the macOS permission prompts the panel buttons need (a script can prompt, never grant). |
| [`scripts/install-helpers.sh`](scripts/install-helpers.sh) | Runs the `Brewfile` automatically from the starters. Homebrew is optional — when missing, it skips cleanly and startup continues. |

### 📱 Phone-action helpers (runtime, whitelisted)

| File | What it does |
|---|---|
| [`scripts/lock.sh`](scripts/lock.sh) | 🔒 Locks the Mac immediately via the native screen-saver entry point. |
| [`scripts/unlock.sh`](scripts/unlock.sh) | 🔑 Wakes the Mac and types a one-time password at the lock screen. The password arrives on stdin and is never written to disk. |
| [`scripts/privacy-mode.sh`](scripts/privacy-mode.sh) | 🕶️ Mutes audio, switches Bluetooth off, then locks. Wi-Fi stays on so the panel remains reachable after unlocking. |
| [`scripts/focus-mode.sh`](scripts/focus-mode.sh) | 🌙 Turns on Focus (Do Not Disturb) and hides the other apps. Scene helper — macOS has no public Focus API, so this uses the supported path. |
| [`scripts/space.sh`](scripts/space.sh) | 🪟 Switches macOS Spaces (previous, next, Mission Control) using fixed key names only. |
| [`scripts/media-control.sh`](scripts/media-control.sh) | 🎵 Sends one fixed media command (play/pause, next/prev track) to whichever music app is running. Commands come from the server whitelist, never the phone. |
| [`scripts/audio-output.sh`](scripts/audio-output.sh) | 🔊 Reads, lists, or switches the audio output device without opening System Settings. |
| [`scripts/toggle-wifi.sh`](scripts/toggle-wifi.sh) | 📶 Toggles Wi-Fi power. Can disconnect the phone panel if Wi-Fi is the only link — you have been warned. |
| [`scripts/wifi-ssid.sh`](scripts/wifi-ssid.sh) | 📡 Prints the connected Wi-Fi network name, or nothing when Wi-Fi is off. The app uses it to recognise marked "safe" networks for auto-start. |
| [`scripts/lan-ip.sh`](scripts/lan-ip.sh) | 🌐 Prints the first LAN IPv4 address, preferring the usual Wi-Fi interfaces. This is the address in the pairing QR code. |
| [`scripts/screenshot.sh`](scripts/screenshot.sh) | 📸 Captures to a private staging file. The panel then offers copy, save, share, or delete — nothing lands on the Desktop unasked. |
| [`scripts/set-clipboard.sh`](scripts/set-clipboard.sh) | 📋 Copies phone-supplied stdin to the Mac clipboard. No shell interpretation. |
| [`scripts/notify-mac.sh`](scripts/notify-mac.sh) | 🔔 Shows a short notification on the Mac. Phone text travels as one argv item into AppleScript, never as script source. |
| [`scripts/force-note.sh`](scripts/force-note.sh) | 📝 Shows a phone note as a modal dialog, which (unlike a notification) still appears under Focus/Do Not Disturb. Argv-safe like `notify-mac.sh`. |
| [`scripts/ping-mac.sh`](scripts/ping-mac.sh) | 📍 Find-My-style ping: loud sound plus notification at full volume, then restores your previous volume. Fixed sound only. |
| [`scripts/open-url.sh`](scripts/open-url.sh) | 🔗 Opens a URL (or bare host, trying `https` first) in the default browser. Web URLs only — other schemes and control characters are rejected so a custom button cannot launch local files or apps. |
| [`scripts/open-terminal.sh`](scripts/open-terminal.sh) | 💻 Brings the preferred terminal forward: Rex, then kitty, Ghostty, iTerm, then Terminal. Activates only — creates no new session. |
| [`scripts/encrypt-auth.py`](scripts/encrypt-auth.py) | 🔐 Small CLI helper that encrypts one short string with the server RSA public key (OAEP-SHA256) — handy for testing the auth path by hand. |

### 🔄 Updates (runtime)

| File | What it does |
|---|---|
| [`scripts/update.sh`](scripts/update.sh) | Manual updater for git checkouts and release-ZIP installs. Skips local edits, offline machines, and broken downloads — never blocks startup. |
| [`scripts/app-update.sh`](scripts/app-update.sh) | Native-app updater: checks GitHub for a newer release and can install it by replacing only the bundled runtime files, preserving your state. |
| [`scripts/app-swap.sh`](scripts/app-swap.sh) | Replaces a running `MacSide.app` with a staged update on next launch. Re-checks the staged bundle's structure and signature first (it was checksum-verified at download time), so a tampered staging path can never be swapped in. |
| [`scripts/lib/app-stale.sh`](scripts/lib/app-stale.sh) | 📚 Shared library (sourced, not run directly): checks whether a built `MacSide.app` bundle is stale relative to the sources. |

### 🏗️ Build and release (repo-only — not shipped to users)

| File | What it does |
|---|---|
| [`scripts/build-app.sh`](scripts/build-app.sh) | 🏗️ Builds the universal `MacSide.app` from the per-segment sources under `macos/app/` and bundles `phone/`, `macos/`, `scripts/`, `docs/`, and the root guides into `Contents/Resources/MacSide`. Reads the version from `package.json`. |
| [`scripts/make-icon.py`](scripts/make-icon.py) | 🖼️ Pads `macos/Logo.png` to a transparent square PNG so `build-app.sh` can generate the macOS icon set without stretching it. |
| [`scripts/make-release.sh`](scripts/make-release.sh) | 📦 Builds `MacSide.zip` with only the files needed to run MacSide, plus `SHA256SUMS` (every packaged file and the ZIP itself — updaters verify against it fail-closed). Releases are unsigned; the bundle is sanity-checked structurally before packaging. |
| [`scripts/make-dmg.sh`](scripts/make-dmg.sh) | 💿 Builds the drag-to-Applications disk image containing `MacSide.app`. Packaging only — the app bundle is already self-contained. |
| [`scripts/sign-and-notarize.sh`](scripts/sign-and-notarize.sh) | ✍️ Developer ID signs and notarizes `MacSide.app`, then rebuilds the release ZIP and checksum manifest. For the maintainer release flow. |
| [`scripts/verify-release.sh`](scripts/verify-release.sh) | 🛡️ Fail-closed verification of downloaded release archives: requires the `SHA256SUMS` manifest, checks the ZIP hash before extraction and every listed file after, rejects traversal, symlinks, and unexpected paths, requires the expected files, and sanity-checks the app bundle structure/signature. |

---

<a id="docs"></a>

## 📚 `docs/` — topic guides, split by audience

| File | Audience | What it covers |
|---|---|---|
| [`docs/README.md`](docs/README.md) | Everyone | 📚 The docs index: every guide split into **app users** and **developers / ZIP / terminal** readers, with a suggested reading order. |
| [`docs/TLDR.md`](docs/TLDR.md) | Everyone | ⚡ The whole setup on one page. Start here if you are in a hurry. (Linked prominently from the README.) |
| [`docs/INSTALL.md`](docs/INSTALL.md) | App users | 📥 Step-by-step install guide, including download badges and stop/fix notes. |
| [`docs/quick-start.md`](docs/quick-start.md) | App users | 🚀 Install, start the server, and pair your phone. |
| [`docs/panel.md`](docs/panel.md) | App users | 🎛️ Buttons, groups, themes, and view options in the phone panel. |
| [`docs/customization.md`](docs/customization.md) | App users | 🧩 Add your own buttons: apps, custom scripts, scenes, clips, and Run in Terminal. |
| [`docs/permissions.md`](docs/permissions.md) | App users | 🛡️ macOS permissions MacSide needs, and how to fix denied ones. |
| [`docs/debugging.md`](docs/debugging.md) | Everyone | 🧰 Common problems and fixes, from pairing hiccups to permission denials. |
| [`docs/security.md`](docs/security.md) | Everyone | 🔐 Auth, encryption, trust boundaries, and where runtime state lives. The deep-dive version for developers. |
| [`docs/updates-and-releases.md`](docs/updates-and-releases.md) | App users | 🔄 Releases, downloads, and in-app updates (checksum-verified, with optional automatic install at launch). |
| [`docs/commands.md`](docs/commands.md) | Developers | ⌨️ Script and CLI reference: running the server by hand, launch scripts, builds, and tests. |
| [`docs/http-api.md`](docs/http-api.md) | Developers | 🌐 HTTP endpoints and auth rules, for anyone automating against the server. |
| [`docs/project-files.md`](docs/project-files.md) | Developers | 📁 Repo and app-bundle layout. For the file-by-file map, see this page. |

---

<a id="tests"></a>

## 🧪 `tests/` — checks that the server behaves

Both test files isolate themselves (throwaway `HOME` and `MACSIDE_STATE_DIR`) before importing the server, so running them never touches your real state. Run them with `npm test`.

| File | What it does |
|---|---|
| [`tests/test-server.py`](tests/test-server.py) | 🧪 Server regression tests: status/info caches, debounced auto-backups, pairing rate-limiting, device permission persistence (trusted / spectate / admin), hardening response headers, and phone-theme sync across `panel.js`, `panel.css`, and the Mac app. |
| [`tests/test-crypto.py`](tests/test-crypto.py) | 🔐 Encrypted-auth regression test: proves the server decrypts exactly what the browser (and openssl) encrypts, rejects tampered or truncated ciphertexts, parses the auth header correctly, and records the per-request cost. |

---

<a id="github"></a>

## ⚙️ `.github/` — automation

| File | What it does |
|---|---|
| [`.github/workflows/security.yml`](.github/workflows/security.yml) | 🛡️ Runs on every push and pull request, plus a weekly schedule: web-panel lint, Python compile check, `zsh -n` syntax check on every script, both test suites, and a scan that rejects committed secrets or private keys. |
| [`.github/workflows/release.yml`](.github/workflows/release.yml) | 📦 Runs on `v*` tags: builds the universal app, produces the ZIP, DMG, and checksum manifest (unsigned community release), and publishes the GitHub Release. |

---

<a id="local-only"></a>

## 🙈 Not in git — generated and private files

These exist on disk while you run or build MacSide, but are deliberately **never committed** (see `.gitignore`):

| Path | What it is |
|---|---|
| `.state/` | 🔑 Private terminal-run state: pairing token and QR material. |
| `MacSide.app/` | 🏗️ The built app bundle. Regenerated by `scripts/build-app.sh` on every build — not a source of truth. |
| `node_modules/` | 📦 Dev dependencies from `bun install` or `npm install` (ESLint only). |
| `__pycache__/` | 🐍 Python bytecode cache, created automatically. |
| `MacSide.zip` and `MacSide.dmg` | 📦 Built release archives, published as GitHub release assets. |
| `SHA256SUMS` | 🔏 Release checksum manifest, likewise published as an asset rather than kept in source. |
| `.DS_Store` | 🗂️ Finder folder metadata. Ignored everywhere; tidied away from the repo root. |
| `~/Library/Application Support/MacSide/state/` | 🖥️ Native-app state (outside the repo entirely), so it survives app updates. |
| `~/.macside/` | 👤 Your own scripts and state (outside the repo), so updates never overwrite them. |

---

<a id="conventions"></a>

## 🧹 Repo conventions (the tidiness rules)

<table align="center">
  <tr>
    <td align="center">🏷️<br /><b>Headers</b><br /><small>Every source file opens with<br />“Created by @Blazey485 — MacSide”<br />plus an SPDX MIT line.</small></td>
    <td align="center">🔢<br /><b>One version</b><br /><small><code>package.json</code> is the single<br />source of truth; the build reads it.</small></td>
    <td align="center">🚫<br /><b>Stdlib only</b><br /><small>The shipped app needs zero<br />third-party Python packages.</small></td>
    <td align="center">🔒<br /><b>Whitelist only</b><br /><small>The phone triggers fixed actions;<br />never arbitrary shell or paths.</small></td>
  </tr>
</table>

- **LF line endings and final newlines** everywhere (see `.editorconfig`).
- **Docs are split by audience:** if you installed the app, follow `docs/quick-start.md`; if you run from source or build releases, add `docs/commands.md` and `docs/project-files.md`.
- **Big files, deliberately:** `macos/server.py` and `phone/panel.js` are large single files kept whole so the runtime needs no build step for the server/panel — the test suites in `tests/` are the safety net while editing them. The native app source is split per segment under `macos/app/`.

---

<div align="center">

### 🧭 Lost? Pick a door:

<a href="README.md"><img src="https://img.shields.io/badge/README-2962ff?style=for-the-badge" alt="README" /></a>
<a href="docs/TLDR.md"><img src="https://img.shields.io/badge/TL%3BDR-0ea5e9?style=for-the-badge" alt="TL;DR" /></a>
<a href="docs/INSTALL.md"><img src="https://img.shields.io/badge/Install-2ea44f?style=for-the-badge" alt="Install guide" /></a>
<a href="docs/README.md"><img src="https://img.shields.io/badge/All_guides-7c3aed?style=for-the-badge" alt="All guides" /></a>

<sub>MacSide · MIT · No cloud, no tracking, no phone app · Runs only on your trusted LAN.</sub>

</div>
