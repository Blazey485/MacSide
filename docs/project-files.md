# Project files

[← README](../README.md) · [All docs](README.md)

Here is how the repo and the bundled app are laid out.

```
MacSide/
├── MacSide.app/                          # native control center (window, QR, devices, updates)
│   └── Contents/Resources/MacSide/       # full bundled runtime
│       ├── core/                         # server + phone panel + app source
│       ├── scripts/                      # runtime helpers
│       ├── docs/                         # detailed topic guides
│       └── README.md, TLDR.md, INSTALL.md, Brewfile
├── scripts/                              # runtime helpers + launch/update/build scripts
├── start.command                         # optional double-click starter
├── update.command                        # manual updater
├── Brewfile                              # run it to install optional Homebrew helpers
├── install-helpers.command               # Finder double-click wrapper for Brewfile
├── README.md                             # short guide index, shown on GitHub
├── TLDR.md                               # short quickstart
├── INSTALL.md                            # pretty install guide
├── NAVIGATION.md                         # map of every folder and file, and what it does
├── docs/                                 # detailed topic guides
└── core/                                 # runtime files, in one folder
    ├── server.py                         # server + ACTIONS + auth
    ├── panel.html                        # phone UI markup
    ├── panel.css                         # phone UI styles
    ├── panel.js                          # phone UI behavior
    ├── logo-192.png                     # brand mark served to the phone panel; app icon source
    ├── app/                              # MacSideApp.m source (build-time only)
    ├── launcher/                         # legacy launcher source (build-time only)
    └── LICENSE
```

## The two folders that matter

`core/` holds everything the server needs at runtime. That is the Python server,
the phone panel, and the logo.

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
