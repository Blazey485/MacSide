# Using the panel

[← README](../README.md) · [All docs](README.md)

The phone panel is the page you open after pairing. This guide covers the
layout, the groups, and every built-in button.

---

## Contents

| | Contents |
|---|---|
| 🎛️ | [The bottom bar](#the-bottom-bar) |
| 👁️ | [Customizing the view](#customizing-the-view) |
| 🎨 | [Themes](#themes) |
| 🔍 | [Searching and arranging buttons](#searching-and-arranging-buttons) |
| 📊 | [Live status](#live-status) |
| ⚙️ | [More and Settings](#more-and-settings) |
| 🛡️ | [Confirmation and admin rules](#confirmation-and-admin-rules) |
| 🔘 | [Built-in actions](#built-in-actions) |
| 📋 | [What each action does](#what-each-action-does) |
| 🗂️ | [Extra pages](#extra-pages) |
| 🌐 | [Endpoints behind the panel](#endpoints-behind-the-panel) |

---

## The bottom bar

A bottom navbar is the primary navigation. It has five items:
**Home · Set Mode · Settings · More · Backup**.

- **Home** is the main screen: the search bar and your pinned buttons as big
  tiles. Use **Hide pinned** here, or open **Customize view** from More, to
  hide the pinned row.

- **Sections** are the chips under the status strip: one per button group
  (Apps, System, Spaces, Media, Send to Mac), plus **Admin** for **Restart**,
  **Shut down**, and **Empty trash**, which sit apart from the everyday
  groups and still ask you to confirm. Each section is its own tile grid.

- **Set Mode** and **Backup** open those pages directly.

- **More** lists the other panels (Sound, Find, System, Clips, Stats,
  History) plus tools: Guide, Customize view, Theme, Arrange buttons, Your
  apps, Your scripts, and Devices (admins only).

- **Settings** opens the settings sheet: rare buttons and setup tools.

---

## Customizing the view

**More → Customize view** is saved per phone.

Turn on **Only pinned + status** to get a screen with a 3-column pinned grid and
live Mac status. Landscape uses the same top-bar layout as portrait, stretched
across the full width.

You can also hide whole groups, such as **Apps**, **System**, and **Media** —
hidden groups disappear from Home and from search results.

Pinned buttons and status chips each have their own toggle, and **Compact
density** shrinks tiles and controls for a denser Home. **Show all groups**
brings every group back.

---

## Themes

There are fourteen themes: **Standard, OLED, Contrast, Ocean, Sunset,
Forest, Violet, Dracula, Nord, Solarized, Gruvbox, Catppuccin, Tokyo Night,
Light (for weirdos)**. Each phone saves its own choice.

Tap **◐** in the search bar, or use **More → Theme**, to open a picker with a
color preview for each theme. Tap one to apply it.

The app's **Themes** tab only sets the default for phones that have never chosen
a color. An existing phone color is never overwritten.

---

## Searching and arranging buttons

The search bar on Home searches visible group, label, name, and note across
every group. Hidden items are excluded and pinned items are included. A search
with no matches says so and offers **Clear search**.

Tap **i** on a button to see its note, to run it, to favorite or unfavorite it,
or to hide it.

**More → Arrange buttons** lets you reorder buttons, pin as many as you like,
hide or restore them, and reset to the default.

The layout lives in `.state/layout.json` and is shared by all phones.

---

## Live status

The status chips show:

- online or offline

- volume

- mute

- battery and charging

The UI polls every 3 seconds. The server caches status for 4 seconds, now-playing
for 5 seconds, and system info for 10 seconds, so repeated polls do not spawn
duplicate commands.

Static panel assets (HTML, CSS, JS, logo, manifest, service worker) are cached in
memory keyed by file mtime, gzipped once, and revalidated with an ETag, so a
reload costs a small 304 instead of re-downloading the full bundle. Live API
data keeps `no-store`.

A successful action clears the cache and refreshes the chips right away, so
Mute/unmute and volume changes stay in sync.

Tiles mirror live state too: volume tiles show the current percentage (or
"Muted"), the battery tile shows its charge, media tiles show the current
track, and audio tiles show the current output device.

The Media group adds a tappable now-playing card for Spotify and Music. Tap it to
open playback controls.

The panel keeps the screen awake when the browser supports a wake lock.

---

## More and Settings

**More** is a page: the other panels (**Sound**, **Find**, **System**,
**Clips**, **Stats**, **History**) plus shortcut buttons for the Guide,
Customize view, Theme, Arrange buttons, Your apps, Your scripts, and Devices.

Phones open Home by default.

**Settings** (bottom bar) holds:

- approve devices (master token)

- arrange buttons

- apps

- manage scripts (master token)

- theme

- **Customize view**

- **Show all buttons** (saved per phone)

Approved phones can still use ordinary whitelisted buttons.

The **⛶** button in the top bar toggles fullscreen. In fullscreen the MacSide
bar and bottom navbar hide, and search becomes a 🔍 icon at the bottom right
(tap it to open the search bar); the ⛶ button down there exits fullscreen.
Tap it again to return to normal.

See [Extra pages](#extra-pages) for the full list.

---

## Confirmation and admin rules

These buttons ask you to confirm first: **Unlock**, **Wi-Fi**, **Sleep**,
**Empty trash**, **Quiet + lock**, **Restart**, and **Shut down**. Custom scripts
can opt in to confirmation.

**Refresh scripts** lives in Settings.

**Unlock**, **Sleep**, **Screenshot**, **Empty trash**, **Restart**,
**Shut down**, **Read clipboard**, **Backup restore**, **Terminal**, and script
management require the master token (admin). Approved phones can still run
ordinary buttons, and one promoted to **Admin (master)** by the Mac app can use
the admin buttons with its own saved device secret.

**Read clipboard** shows a warning first: the Mac clipboard can contain
passwords, codes, or private text, and reading it puts that content on the phone.

Approved devices can be removed one at a time, or all at once with **Revoke
all** (master token) in the Devices view. Set `MACSIDE_DEVICE_TTL_DAYS` to make
an unused approval expire automatically. On the Mac's **Devices** tab, the
**Device permission** dropdown sets the selected phone's status: **Trusted**
(default, normal buttons), **Spectate** (view-only — the panel loads but the
server refuses every action/scene/script/file/clipboard change), or
**Admin/master** (full master-token access without retyping the token;
confirmation required). The table's Status column shows the same value, and
changes apply to the running server immediately.

Default pinned buttons on a fresh install: **Lock, Wi-Fi, Sleep**.
Favorite more from **i** or Arrange. Saved layouts keep your choices.

---

## Built-in actions

The shipped `ACTIONS` list has **42 buttons**.

Restart the server after editing `macos/server.py`, then reload the page. The
internal names are in `GET /actions`.

Buttons marked **(menu)** are hidden from Home's groups by default; find most
of them under **Settings**. **Restart**, **Shut down**, and **Empty
trash** instead live in the **Admin** section tab.

### Apps (5)

VSCodium, Spotify, Discord, Firefox, and Terminal.

Terminal uses the first one it finds, in this order: Rex, kitty, Ghostty, iTerm,
or Terminal. It does not start a new session.

### System (22)

System Settings (menu), Refresh scripts (menu), Find my Mac, Send note (menu),
Force note (menu), Lock, Wake, Unlock, Wi-Fi, Dark/light,
Brightness (one tile: 0/25/50/75/100 presets plus a slider that sends the
brightness keys), Battery (menu), LAN address (menu), Screenshot,
Sleep, Empty trash (menu), Eject disks (menu), Quiet + lock (menu), Focus mode,
Restart (menu), and Shut down (menu).

### Spaces (3)

Previous, Next, and Mission Control.

Previous and Next use the built-in **Move left/right a space** shortcut, which is
**Ctrl+Left/Right** by default. Enable it in System Settings.

There is no direct switching to a numbered Desktop.

### Media (9)

Play/pause, Next track, Previous track, **Set volume** (fourth in the group),
Next output (menu), Current output (menu), Output list (menu), Choose output
(menu), and Mute/unmute.

**Choose output** opens a button for each detected device.

Tap the now-playing card in Media to open a popup with Play/pause, Next, and
Previous.

Spotify, Music, and iTunes use their own controls; anything else uses the media
keys.

Audio output needs `switchaudio-osx`. Exact volume runs 0–100 through a slider.

### Send to Mac (4)

Read clipboard, Send to clipboard (both under the menu), Send files
(upload files from the phone to the Mac's `sent from phone` Downloads folder),
and Receive from Mac (download a file/folder the Mac staged for the phone).

Clipboard contents may include secrets, and **Send to clipboard** replaces what
is there. Nothing is passed through a shell.

---

## What each action does

- **Send note** is a normal notification, so Focus or Do Not Disturb can hide it
  unless Script Editor is allowed.

- **Force note** uses a dialog instead. It shows even during Focus, briefly takes
  focus, and closes after 10 seconds.

- **Wake** does not bypass the lock.

- **Unlock** asks for your login password once. The password is encrypted, needs
  Accessibility, only works when the Mac is locked, and is never saved.

  Only use Unlock on a secure, trusted Wi-Fi network.

- **Screenshot** saves a staged PNG instead of putting it on the Desktop. You can
  send it to the Mac clipboard or Downloads, keep it on the phone, or delete it.
  It needs Screen Recording.

- **Wi-Fi** is remote-safe and restores after about 45 seconds if there is no
  wired fallback.

- **Quiet + lock** keeps Wi-Fi on.

- **Sleep** makes the Mac unreachable until you wake it.

- **Restart** and **Shut down** leave the server not running afterward.

- **Empty trash** is permanent.

- All actions run as your macOS user.

---

## Extra pages

Home is the landing page. **Scenes** and **Backup** have their own bottom-nav
items. The rest live on the **More** page.

- **Home:** search and pinned buttons; each group is its own section tab
  (with **Admin** last). The live status chips stay pinned above it.

- **Scenes:** whitelisted mini-routines defined in `macos/server.py`, plus scenes
  built on the phone.

  A scene may only call existing actions. It never accepts commands from the
  phone. Admin-only buttons cannot be chained into a scene.

  Built in: Disco time, Focus mode, Leave desk.

  Focus mode turns on Do Not Disturb through a Shortcuts shortcut named
  **MacSide Focus** and hides the other apps. macOS has no public API for Focus,
  so the first run opens Shortcuts once to add that small shortcut.

  **Make a scene** lets any approved phone save up to 12 scenes, each with up to
  8 steps chosen from no-input buttons.

  These are refused: `unlock`, `sleep`, `restart`, `shutdown`, `empty_trash`,
  `screenshot`, `clipboard_get`, and `reload_scripts`.

  Custom scenes live in `.state/custom-scenes.json` and can be edited or deleted
  from the same page.

  Scenes stop at the first failed step. Password and input steps are not allowed.

- **Sound:** volume slider, next output, and a tap-to-switch list of exact audio
  output names.

  Needs `switchaudio-osx` (`brew install switchaudio-osx`).

- **Find:** a big **Ping my Mac** button plays a sound three times and shows a
  notification.

  **Write a note** sends a short message, trimmed to 180 characters, as one argv
  item to AppleScript. Nothing is unlocked or changed.

- **System:** read-only live CPU load, CPU/GPU temperatures, fan speeds (when
  the Mac has fans), memory with wired/compressed/free/swap breakdown, disk,
  uptime, macOS version, computer name, LAN IP, audio output, and battery.
  The page refreshes every 5 seconds while open (also under **Mac stats** on
  Home); temperatures come from the SMC and show `--` when no sensor can be
  read. Cached for 5 seconds.

- **Clips:** save short notes on the Mac, up to 10 of them at 2000 characters
  each, and copy any of them back to the Mac clipboard with one tap.

  Clips are stored in a private file. **Never put passwords or codes here.** The
  master token can clear the list.

- **Stats:** bar charts of the most-used buttons and the last 7 days, computed
  from the activity log. Includes a refresh button.

- **Backup:** every change to layout, apps, scenes, clips, or scripts writes a
  private snapshot to `~/.macside/backup.json` and keeps the last 9 older copies
  in `~/.macside/backups/`.

  Backups hold up to 30 scripts.

  To recover something, open **Backup** and tap **Restore auto backup**, or pick
  an **Earlier copy** dated just before the mistaken delete.

  Restoring first snapshots the pre-restore state, then replaces the current
  lists. Download a copy first if you are unsure.

  **Download backup** keeps a JSON file off the Mac. It carries an HMAC-SHA256
  signature; **Import file** refuses a file that is unsigned or was edited after
  download. Automatic snapshots from older versions are still restorable.

  The master token is required to restore. Tokens, approved devices, and
  activity history are never backed up or changed.

- **Settings → Reset everything to default** is a confirmed, admin-only button at
  the bottom of the Settings popup.

  It saves a restore point first, then clears custom apps, scripts, scenes,
  clips, and the saved layout. You can undo it from Backup.

- **History:** the last 100 button and scene runs, with device name, time, and
  success.

  Text you typed is never stored. The master token can clear the history.

The standalone guide opens from **More → Guide** as a popup with setup,
no-Rex behavior, a connection checklist, and everyday tips.

---

## Endpoints behind the panel

`GET /actions` includes `scenes` with `step_names` and a `custom` flag.

`GET /now-playing` powers the Media card with state, title, artist, album,
position, and duration.

`/audio-outputs` powers Sound. `/system-info` powers System (Mac stats),
including CPU cores, temperatures, volume, and mute. `/clipboard` powers Clips.

New phones get a full-screen Home Screen shortcut through
`phone/manifest.webmanifest`, plus the Apple mobile web-app meta tags.

`phone/sw.js` adds an offline shell where the browser allows service workers, on
HTTPS or localhost.
