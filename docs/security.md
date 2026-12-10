# Security

[← README](../README.md) · [All docs](README.md)

---

## Contents

| | Contents |
|---|---|
| 🔒 | [Transport encryption](#transport-encryption) |
| 🔑 | [Auth](#auth) |
| 🏷️ | [↳ The master token](#the-master-token) |
| 📱 | [↳ The phone browser](#the-phone-browser) |
| 🔐 | [↳ Encrypted auth](#encrypted-auth) |
| 🧪 | [↳ Plain Bearer for CLI and older integrations](#plain-bearer-for-cli-and-older-integrations) |
| 🚦 | [↳ Rejections and headers](#rejections-and-headers) |
| 🗂️ | [Runtime state](#runtime-state) |

---

MacSide is built for a **trusted LAN** and is designed so a phone never gets a
shell. Treat any network that other people can join as untrusted.

- The default transport is plain HTTP because the phone connects directly to
  the Mac on a private network.

- Optional HTTPS is available with `--tls-cert` / `--tls-key` (or
  `MACSIDE_TLS_CERT` / `MACSIDE_TLS_KEY`). A reverse proxy that terminates TLS
  in front of MacSide is also supported.

- Do not forward the port or expose it to the internet.

The server uses fixed argv and never runs a shell command supplied by the
phone. It does not serve arbitrary files.

Approved phones can run normal whitelisted buttons.

These admin-only actions require the master token (or an Admin/master device,
below): `unlock`, `shutdown`, `restart`, `sleep`, `empty_trash`, `screenshot`,
and `clipboard_get`.

Every approved device has a permission **status**, changed from the Mac app's
**Devices → Device permission** dropdown (or `POST /devices/status` by an
admin). The status is stored in `devices.json` and survives restarts:

- **Trusted** (default) — a normal paired device: whitelisted buttons,
  scenes, scripts, clips, layout, file/transfer, but no admin-only actions.
- **Spectate** — authenticated but view-only. The panel still loads
  (`/actions`, `/status`, and other read endpoints), but the server rejects
  every mutation from that device with `403`: actions, scenes, scripts,
  Terminal, file/transfer/clipboard writes, layout, and backups.
- **Admin/master** — full master-equivalent control. That device's saved
  secret satisfies every admin check above — including Terminal, script
  management, backup restore, and device management — without retyping the
  master token. Setting Admin asks for confirmation on the Mac.

Set a device back to Trusted, or remove it, to revoke elevated access.
Demotion and revocation take effect on the very next request, including on
an already-open keep-alive phone connection. Grant Admin only to a phone
you fully trust. Pending devices have no status rights until approved, and
approval always lands at Trusted.

The master token (or an approved device promoted to Admin) is also required to
**change** anything on the Mac: saving,
editing, approving, or deleting scripts; enabling Terminal or typing commands
(`/terminal`, `/terminal/enable`, `/terminal/save`); restoring backups
(`/backup/restore`); resetting (`/reset`); clearing history or clips; approving,
denying, revoking, or revoking-all devices; ping-phone; and screenshot
copy/save/delete. The full factory reset in the native app needs a confirmation
and is separate.

Any **approved** phone — not necessarily the master token — can run normal
whitelisted buttons, run phone-made scenes, save/delete phone-made scenes, add
or remove custom apps, run saved scripts, manage its own clips and layout, send
files, stage Mac→phone transfers, and save normal-layout changes.

Read-only listings require any **approved** device (Trusted, Spectate, or
Admin), not the master token: `GET /actions`, `/status`, `/now-playing`,
`/audio-outputs`, `/system-info`, `GET /clipboard`, `/activity`,
`GET /installed-apps`, `/custom-apps`, `GET /scripts`, `/transfer`.
`GET /backup` requires Trusted or Admin (not Spectate); `GET /devices` is
admin-only. Because Trusted devices are trusted, a Trusted phone can read
script contents, clip lists, activity, and system info; only **restoring** a
backup is master-token-only. `GET /clipboard` returns saved phone clips, not the Mac
clipboard; reading the live Mac clipboard is the admin-only `clipboard_get`
action.

Phone-made scenes can only chain existing no-input buttons. They cannot include
admin-only actions.

Trusted custom scripts and actions are **not sandboxed**. They run as your macOS
user. Saving a script requires the master token, its shebang must match the file
type, and its contents are pinned by SHA-256. A file edited outside MacSide stops
being runnable until you approve the new hash in **Settings → Scripts**.

Keep these private:

- the app state folder, and `.state` for terminal use

- the master token, pairing code, QR image, and device secrets

- screenshots, saved clips, scripts, and backups

- `backup-key`, which signs this Mac's backups

Clip notes are plain text on the Mac. Never store passwords or codes there.

File transfers: phone uploads (`/file`) are saved to
`~/Downloads/sent from phone/` (10 MB max, sanitized names). The destination
directory must resolve under `~/Downloads`, and files are created with
`O_CREAT|O_EXCL|O_NOFOLLOW` (retrying as `name (1).ext`), so a planted
symlink — at the folder or at a target filename — is never followed.
Mac→phone transfers
are staged as tokenized files with a short TTL, require auth, **constant-time
token check**, and are cleared after download.

Backups exclude the token and device approvals. Allow the server through the
firewall and local-network settings.

## Transport encryption

Plain HTTP is the default for the direct phone-to-Mac connection. The panel's
auth protocol encrypts the token and typed secrets end to end, but the page
itself and non-secret traffic are still visible to a network sniffer. Use
HTTPS when the network is not fully trusted:

```bash
python3 macos/server.py \
  --tls-cert /path/to/cert.pem \
  --tls-key /path/to/key.pem
```

- The listener speaks HTTPS and sends HSTS.

- The printed setup URL and the QR image use `https://`.

- A reverse proxy can terminate TLS instead. Forward `Host` unchanged and keep
  the MacSide listener on loopback or a private interface.

- The native app starts the server without TLS. Advanced TLS deployments use
  the terminal server or a reverse proxy.

---

## Auth

### The master token

The master token is random and URL-safe, made from 12 bytes, or about 96 bits.

It lives in the app state folder, or in `.state/token` for terminal use. The file
is `0600` and its parent folder is `0700`.

You can supply it with `MACSIDE_TOKEN`.

These flags are for testing and maintenance:

- `--token` — pass a token directly. Testing only.

- `--new-token` — rotate the token, then start.

- `--print-token` — print the token and exit.

Setup links use only a fragment. The new QR code carries a **short-lived pairing
code** (`#p=`) instead of the master token. The code expires after 10 minutes and
can only create a pending pairing request. `#t=<token>` links from older
versions still work, and `?t=` / `?p=` query strings are not accepted.

The token is not sent with the page request. Access logs suppress it, and
terminal startup hides the raw token and URL.

The app's server log and displayed URL stay masked until you press **Reveal**.

Rotation does not revoke devices. Use **Revoke all** in **Devices** to remove
every pending and approved phone at once.

The master token can approve and revoke devices. A device secret cannot.

### The phone browser

The browser's `localStorage` holds the master token only when you type it
manually, a random 32-hex device secret, and the device name, group, and theme.

Clearing browser data forgets the local credentials, but the server approval
stays until you revoke it.

Scanning the QR code sends a pairing request automatically, but it is never
approved automatically. The Mac asks for confirmation (or shows the pending row
in **Devices**), and the phone waits until you approve it. The pairing code is
only used for that request; the phone then keeps its own device secret.

A device moves from pending to approved, and revoking removes it. Approved
devices are saved in `devices.json`, in the app state folder or `.state/` for
terminal use, and survive restarts. Set `MACSIDE_DEVICE_TTL_DAYS` to a positive
number to make an approved device expire after that many days without use
(`0`, the default, disables expiry).

Pairing attempts are limited to 5 per 60 seconds per IP. Names are at most 40
characters. The device secret is 32–64 lowercase hex characters generated with
`crypto.getRandomValues` (CSPRNG; no `Math.random` fallback, fails closed).
`/pair/status` also requires a valid device secret or pairing code, so an
unauthenticated peer cannot burn CPU on polling.

### Encrypted auth

At startup the server makes an in-memory, ephemeral 2048-bit RSA key through
`/usr/bin/openssl`. If the key cannot be generated, the server refuses to start.

`/crypto` returns `rsa-oaep-sha256` along with `n` and `e`.

The phone encrypts with RSA-OAEP and SHA-256 (MGF1-SHA256).

`X-MacSide-Auth` carries the base64 ciphertext of `token\ntimestamp\nnonce`.

Requests that include encrypted secrets also send `enc:"rsa-oaep-sha256"` in the
JSON body, with a matching `X-MacSide-Enc: rsa-oaep-sha256` header, which is
validated.

The panel always uses a built-in BigInt RSA-OAEP-SHA256 implementation; it does
not call `crypto.subtle`. It needs `window.crypto.getRandomValues` (available on
plain HTTP) for the OAEP seed and the per-request nonce, plus `BigInt`. If
secure randomness, a public key, or `BigInt` is unavailable, the panel shows an
error and **fails closed**; there is no silent cleartext Bearer fallback. The
same app-layer encryption applies over HTTP or HTTPS; HTTPS adds transport
encryption. (Service worker / Add to Home Screen needs a secure context and is a
no-op on a plain-HTTP LAN.)

The native Mac app also uses encrypted auth for admin calls.

Timestamps are valid for ±120 seconds, and a nonce is single-use for 300
seconds. A server restart invalidates the key, and the client retries once.

Someone sniffing the network cannot reuse the token. For hostile networks, enable
HTTPS as described above.

The Unlock password and typed terminal commands are encrypted the same way. The
password is never saved.

### Plain Bearer for CLI and older integrations

`Authorization: Bearer <TOKEN_OR_DEVICE_SECRET>` is accepted only when the caller
also sends an explicit `X-MacSide-CLI: 1` header **and** the request comes from
this Mac (loopback or the Mac's own LAN address). A phone on the LAN cannot use
plain Bearer.

A phone panel cannot silently downgrade to this. Admin calls still need the
master token.

### Rejections and headers

- Five wrong auth attempts in 60 seconds trigger a 60-second block.

- A pending device gets `403`.

- A non-admin call gets `403`. A Spectate device attempting any mutation
  also gets `403` (with `"status": "spectate"`).

- Except for the open, throttled `/pair/request`, POSTs are authenticated
  from headers **before** the body is read, so unauthenticated peers cannot
  make the server buffer multi-megabyte bodies. Auth results are cached
  once per request (the encrypted token's nonce is single-use) and reset
  per keep-alive connection request, so demote/revoke applies immediately.

- An unknown route gets `404`.

- Rate-limited calls get `429`.

- Request line/headers/body socket reads are bounded by a 30 s read timeout
  (`REQUEST_READ_TIMEOUT`); `Content-Length` is capped; chunked bodies get `411`;
  an idle/stalled body gets `400`. (Bounds idle, not a complete slow-loris rate
  defense.)

State-changing POSTs must be same-origin. A request with an `Origin` header must
match the `Host`; a browser `Sec-Fetch-Site` value other than `same-origin` or
`none` is refused. There is no CORS, and preflight gets `405`. CLI clients send
no `Origin` and are unaffected.

Optional IPv4 allowlisting uses `--allow-ip`. Loopback plus bind is allowed
automatically. Anything else gets `403`.

Every response sets `X-Content-Type-Options: nosniff`, `Referrer-Policy:
no-referrer`, frame protection, a restrictive `Permissions-Policy`, and
`Cross-Origin-Resource-Policy` / `Cross-Origin-Opener-Policy`. API responses add
`Cache-Control: no-store` and a `default-src 'none'` CSP. HTML pages get a
script/style CSP built for the panel. HTTPS deployments also send
`Strict-Transport-Security`.

`.state` and the app state folder are Git-ignored, and no secrets are committed.
A CI workflow runs lint, server/crypto tests, shell syntax checks, and a secret
scan on every push and weekly.

**Tests isolate their own state.** Both test files point `MACSIDE_STATE_DIR`
and `HOME` (hence `~/.macside`) at throwaway directories before importing
`macos/server.py`, which captures those paths at import time — so a plain
`python3 tests/test-server.py` never writes the repo `.state/` or your real
`~/.macside`. A caller-provided `MACSIDE_STATE_DIR` is still respected.
Setting them explicitly also works:

```bash
HOME=$(mktemp -d) MACSIDE_STATE_DIR=$(mktemp -d) python3 tests/test-server.py
HOME=$(mktemp -d) MACSIDE_STATE_DIR=$(mktemp -d) python3 tests/test-crypto.py
```

---

## Runtime state

The native app stores state in
`~/Library/Application Support/MacSide/state/`. It holds:

- `token`, `pair-code`, `backup-key`

- `devices.json`

- `custom-apps.json`

- `layout.json`

- `activity.json`

- `clipboard.json`

- `custom-scenes.json`

- `screenshot.path` and a randomly named `screenshot-<hex>.png`

- `script-approvals.json`

- update markers

Terminal use keeps the same files in `./.state/`. `panel-qr.png` and
`release-etag` are written there when needed.

Both locations are private and are never touched by app updates.

Automatic backups live in `~/.macside/backup.json` and `~/.macside/backups/`.
Each backup carries an HMAC-SHA256 signature made with this Mac's private
`backup-key`. **Import file** rejects a backup that is unsigned or was edited
after it was downloaded. Local automatic snapshots from older versions may be
restored without a signature for compatibility, but a newly downloaded backup
must verify.

`.gitignore` also excludes:

- `.DS_Store`

- `__pycache__`

- `*.py[cod]`, `*.pyo`, `*.log`, `*.bak`

- `MacSide.zip`

Screenshots use a random filename and a private `0600` marker. The server only
serves the file when it is a regular, non-symlink PNG inside the private state
folder and owned by the same user. The panel offers copy, save, share, and
delete after capture. Screenshot content can be sensitive; delete it when done.

Scripts live in `~/.macside/scripts`, not in `.state` or the app update area.
Custom scripts are validated on save and pinned by SHA-256. A changed file is
listed with **Approve** instead of becoming a runnable button automatically.

Focus mode imports a locally generated Shortcuts file and only opens the signed
result from the private `~/.macside` folder. Audio output switching uses the
Homebrew `SwitchAudioSource` helper from a fixed path and refuses a binary that
another user could replace. Both are optional helpers documented in
[Permissions](permissions.md).
