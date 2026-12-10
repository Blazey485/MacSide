# Project files

[← README](../README.md) · [All docs](README.md)

Here is how the repo and the bundled app are laid out.

```
MacSide/
├── MacSide.app/                          # native control center (window, QR, devices, updates)
│   └── Contents/Resources/MacSide/       # full bundled runtime
│       ├── phone/                        # phone panel (markup, styles, behavior, PWA)
│       ├── macos/                        # server + app source + logo
│       ├── scripts/                      # runtime helpers
│       ├── docs/                         # detailed topic guides
│       └── README.md, NAVIGATION.md, LICENSE, Brewfile
├── phone/                                # files served to the phone browser
│   ├── panel.html                        # phone UI markup
│   ├── panel.css                         # phone UI styles
│   ├── panel.js                          # phone UI behavior
│   ├── sw.js                             # service worker (home-screen shell cache)
│   ├── manifest.webmanifest              # PWA manifest
│   └── logo-192.png                      # icon served to the phone panel
├── macos/                                # Mac-side runtime
│   ├── server.py                         # server + ACTIONS + auth
│   ├── Logo.png                          # brand mark; app icon source
│   └── app/                              # MacSideApp.m source (build-time only)
├── scripts/                              # runtime helpers + launch/update/build scripts
├── start.command                         # optional double-click starter
├── update.command                        # manual updater
├── Brewfile                              # run it to install optional Homebrew helpers
├── install-helpers.command               # Finder double-click wrapper for Brewfile
├── README.md                             # short guide index, shown on GitHub
├── NAVIGATION.md                         # map of every folder and file, and what it does
├── LICENSE                               # MIT license
└── docs/                                 # detailed topic guides
    ├── TLDR.md                           # short quickstart (linked from README)
    └── INSTALL.md                        # pretty install guide
```

## The folders that matter

`phone/` holds everything served to the phone browser: the panel markup,
styles, behavior, service worker, PWA manifest, and panel icon.

`macos/` holds the Mac-side runtime: the Python server (`server.py`), the
native app source (`app/MacSideApp.m`, build-time only), and the brand logo
the app icon is generated from.

`scripts/` holds the helper scripts, plus the launch, update, and build scripts.

---

## Where your data lives

Native app state lives in `~/Library/Application Support/MacSide/state/`.

Terminal use generates `.state/` at the top level.

Your own scripts stay in `~/.macside/scripts/`, so updates never touch them.

---

## Repo extras

The repo also has `.github/workflows/release.yml` and `.gitignore`.

Runtime helpers use macOS tools only, with no third-party Python packages.
