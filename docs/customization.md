# Add your own buttons

[← README](../README.md) · [All docs](README.md)

There are three ways to add your own buttons: installed apps, custom scripts, and
Run in Terminal.

---

## Contents

| | Contents |
|---|---|
| 📱 | [Installed apps](#installed-apps) |
| 📜 | [Custom scripts](#custom-scripts) |
| >_ | [Run in Terminal](#run-in-terminal) |
| 🔘 | [Edit ACTIONS](#edit-actions) |

---

## Installed apps

Use the **Add more apps** button on the Apps tab, or **⋯ → Add or remove apps**
on the phone.

You can add an installed Mac app or a website URL (`http://` or `https://`).
Bare hosts such as `example.com`, LAN addresses such as `192.168.1.8:8080`, and
`localhost` links are accepted. Apps are checked with `/usr/bin/open -Ra`; URLs
open in your default browser.

It supports partial matching and resolves one exact match for you.

You can optionally set a label, tab, and icon. Your choices are saved in
`.state/custom-apps.json`.

Apps are opened with a fixed `open -a` call, with no shell involved. You can
remove an app from the same screen. Unknown or uninstalled apps fail.

---

## Custom scripts

Open **⋯ → Manage scripts** on the phone, or drop files in `~/.macside/scripts/`
on the Mac. Both `.sh` and `.py` files work.

Valid files become `script_*` actions after you approve them. A newly dropped or
edited file is listed with **Approve** instead of running automatically.

Scripts reload when the panel reloads, and on `/actions` and `/action`. You can
also use **Refresh scripts**, or save and delete from the phone.

Deleted scripts can no longer be called. No server restart is needed.

Symlinks, non-files, and invalid or unreadable names are ignored. A
`config.json` file is not treated as a script.

`~/.macside` sits outside the app, so updates never overwrite it.

### Creating and editing from the phone

The phone can create, edit, and delete scripts. Delete uses a two-tap
**Delete → Confirm?** check.

Each script can have an optional label, group, icon, and note. You can also set a
timeout from 1 to 300 seconds (default 60) and turn confirmation on or off.

### Filename rules

- The name stem is 1–64 characters.

- It starts with a letter or number.

- It uses only letters, numbers, spaces, `.`, `_`, and `-`.

- It ends in `.sh` or `.py`.

- No `/`, `\\`, `..`, or hidden names and paths.

### Size and safety limits

- The body is at most 16 KB of UTF-8, and the HTTP request at most 128 KB.

- Saves are atomic, and symlinks are refused.

- Files are written with `0600` and the folder with `0700`.

- Scripts run as a fixed `/bin/zsh file.sh` or `/usr/bin/python3 file.py`.

- A `.sh` file does not need to be executable.

- On save the shebang must match the extension, and Python is syntax-checked.

- A SHA-256 hash of the content is pinned. Editing the file outside MacSide stops
  it from running until you approve the new hash again.

- There is no shell interpolation, and **no phone input is passed to scripts**.

### Script metadata

An optional `config.json` per filename can set `label`, `group`, `icon`, `note`,
`timeout`, and `confirm`.

Defaults are a generated label, `Scripts`, `⚡️`, a note, 60 seconds, and
`false`. The file is written with `0600`.

Name collisions are disambiguated, and scripts cannot override built-ins.

> [!WARNING]
> Adding, editing, and deleting scripts (`POST /scripts` and
> `POST /scripts/delete`) requires the master token (admin), not just an approved
> device.
>
> `GET /scripts` only needs normal auth.
>
> Scripts run as your macOS user with **no sandbox**, so keep the master token
> private. Approved phones can still use normal whitelisted buttons. Revoke
> phones you no longer trust.

---

## Run in Terminal

The `>_` button at the top right of the panel opens **Run in Terminal**. It stays
hidden until Terminal access is enabled on the Mac.

### What the panel offers

- **Saved scripts** from Settings → Scripts appear as a list.

  With the master token you can tap **Run** to open a visible terminal on the Mac
  and run that saved script as your macOS user. The whole Terminal panel is
  admin-only; an ordinary approved phone does not see it.

- **Open blank Terminal** opens a blank terminal window or tab.

- **Typed commands** need the master token (the QR/admin token), not just an
  ordinary approved device.

  The command is encrypted in transit with RSA-OAEP-SHA256 and confirmed on the
  phone. It then runs in a **new Rex tab** with `--keep-open`.

  If Rex is not installed or not connected, MacSide falls back in this order:
  Ghostty → kitty → iTerm → Terminal.app.

  The command stays in the box after it runs. **Save command as script** (master
  token) can turn it into a reusable saved script: give it a name and it appears
  under Saved scripts for the master token.

  The **Run** button sits on the right, beside **Open blank Terminal**.

### Turning it on

It is **off by default**.

The easiest path is on the phone: open **Settings → Terminal access → Enable Run
in Terminal**, enter the master token, read the warning, and confirm.

The `>_` button appears immediately, with no restart. Use the same button again
to turn it off.

You can also enable it from the Mac with any one of these:

```bash
python3 macos/server.py --allow-terminal
zsh scripts/app-server.sh --allow-terminal
MACSIDE_ALLOW_TERMINAL=1 zsh scripts/launch.sh
touch "$HOME/Library/Application Support/MacSide/state/allow_terminal"
touch .state/allow_terminal
```

These Mac-side methods need a restart. The startup output prints
`Terminal: ENABLED` when it is active.

> [!WARNING]
> Typed commands are a remote shell. They break MacSide's whitelist-only
> guarantee for whoever holds the master token, and they run as your Mac user
> with no sandbox.
>
> Command text is never written to MacSide's logs, but it runs with your
> privileges. Keep the master token private, and use this only on a trusted LAN.
>
> With the Rex fallback, macOS may ask once for permission to control Terminal.

---

## Edit `ACTIONS`

For buttons that should ship with MacSide, add an entry to `ACTIONS` in
`macos/server.py`.

```python
"notes": {
    "label": "Notes", "group": "Apps", "icon": "📄",
    "cmd": ["/usr/bin/open", "-a", "Notes"], "done": "Opened Notes.",
    "confirm": True, "timeout": 60, "show_output": True,
    "input": {"label": "What to type", "target": "stdin", "multiline": True},
},
```

### Required fields

- `label` — non-empty.

- `group` — non-empty.

- `cmd` — a non-empty string list. It is fixed argv, run with `shell=False`.

  No pipes, redirects, expansion, or shell strings.

### Optional fields

- `icon`, `note`

- `confirm`, `confirm_text`, `confirm_ok`

- `timeout` — a positive number, default 20

- `done`, `show_output`

- `input` — with `input.target` set to `stdin` or `arg`

### Input rules

Phone text is at most 4000 characters, must be non-empty, and is passed as one
argv item. It never goes through a shell.

A `secret` input needs an encrypted value.

These placeholders are available: `{home}`, `{app}`, `{ts}`.

### Ordering

Tabs follow first appearance. Buttons follow their block order unless a layout
overrides it.

The source comments include app, URL, Shortcut, AppleScript, script, and text
examples.

Success output is capped at 4000 characters, and error output at 1500.

### Validate your change

```bash
python3 -m py_compile macos/server.py
PYTHONPATH=core python3 -c "import server; print(server.validate_actions(server.ACTIONS))"
```

### What needs a restart

- `ACTIONS` edits need a server restart.

- `panel.html`, `panel.css`, and `panel.js` only need a reload.

- Scripts, apps, and layout need nothing at all.
