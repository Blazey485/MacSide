# HTTP API

[← README](../README.md) · [All docs](README.md)

The panel is a normal web page talking to a small HTTP API. This page lists the
routes and the rules around them.

---

## Contents

| | Contents |
|---|---|
| 🔓 | [No auth needed](#no-auth-needed) |
| 🔑 | [Auth rules](#auth-rules) |
| 📏 | [Request rules](#request-rules) |
| 🗺️ | [Endpoints](#endpoints) |
| 📝 | [Details](#details) |

---

## No auth needed

These routes are open:

`GET /`, `/index.html`, `/panel.html`, `/panel.css`, `/panel.js`, `/logo.png`,
`/Logo.png`, `/manifest.webmanifest`, `/sw.js`, `/favicon.ico`, `/health`,
`/crypto`, and `POST /pair/request`.

`GET /pair/status` needs no *full* token, but it is not anonymous: it requires a
valid device secret or short-lived pairing code, is per-IP throttled and
rate-limited, and an invalid supplied token counts toward lockout (see Details).

Everything else needs auth. Endpoints marked **admin** need the master token, or
an approved device whose Device permission is set to Admin/master in the Mac
app's Devices tab. Approved-device permissions are **Trusted** (default:
normal buttons, no admin), **Spectate** (read-only: data endpoints work,
every POST that changes or runs something is `403`), and **Admin/master**
(all admin checks pass). `GET /actions` reports both `role`
(`admin`/`device`/`spectate`) and `device_status`
(`admin`/`trusted`/`spectate`) for the calling device.

---

## Auth rules

- Phone requests use RSA-OAEP-SHA256 encrypted auth: `X-MacSide-Auth`, plus
  `X-MacSide-Enc` on encrypted secrets.

- A plain Bearer token from a CLI needs `X-MacSide-CLI: 1` **and** a request
  from this Mac (loopback or its own LAN address).

---

## Request rules

- `POST` bodies must be JSON objects. Chunked bodies get `411`.

- `Content-Length` is limited to 128 KB, or 2 MB for `/backup/restore`.

- Request body reads have a 30 s socket read timeout; a stalled/idle body gets `400`.

- Malformed bodies get `400`, and oversized ones get `413`.

- `OPTIONS` gets `405`.

- An action that ran successfully returns HTTP `200` with `ok`.

- Panel assets are fixed files only. There is no arbitrary file server. They are
  served with ETag revalidation and gzip when the client accepts it.

---

## Endpoints

| Method | Path | Purpose |
|---|---|---|
| `GET` | `/status` | online, volume, muted, battery, charging |
| `GET` | `/now-playing` | Spotify/Music state, title, artist, album, position, duration |
| `GET` | `/audio-outputs` | current output + exact output names |
| `GET` | `/system-info` | CPU cores/load/temps, GPU temp, fan speeds, memory (+ wired/compressed/free/swap), disk, uptime, IP, volume, mute, battery |
| `GET` | `/clipboard` | saved phone clips (newest first) |
| `POST` | `/clipboard` | `{text}` save clip, max 10 × 2000 chars |
| `POST` | `/file` | `{name,data}` (base64) save a file to `~/Downloads/sent from phone/`, max 10 MB |
| `GET` | `/transfer` | current Mac→phone transfer, or `null` |
| `POST` | `/transfer` | `{name,data,kind}` (base64) stage a file/folder zip for phone download, max 10 MB |
| `POST` | `/transfer/clear` | clear the current Mac→phone transfer |
| `GET` | `/transfer/download/<token>` | download the staged transfer (auth required) |
| `POST` | `/clipboard/delete` | `{id}` remove one clip |
| `POST` | `/clipboard/clear` | **admin** clear all clips |
| `GET` | `/backup` | current backup, timestamp, and older snapshots |
| `POST` | `/backup/restore` | **admin** restore `{source:"auto"\|"history"\|"previous",name?}` or `{backup:{...}}` |
| `GET` | `/actions` | role + `device_status`, crypto, groups, actions, scenes, layout; reload scripts |
| `POST` | `/action/<name>` | `{text?}`; secret `enc:"rsa-oaep-sha256"`; admin required for `unlock`, `sleep`, `shutdown`, `restart`, `empty_trash`, `screenshot`, `clipboard_get` |
| `POST` | `/scene/<name>` | run a whitelisted scene with no admin-only steps; stops on first failure |
| `POST` | `/scene/save` | `{name,label,icon,note,steps}` save/update a phone-made scene |
| `POST` | `/scene/delete` | `{name}` delete a phone-made scene (built-ins refused) |
| `GET` | `/activity` | last 100 runs (no typed text) |
| `POST` | `/activity/clear` | **admin** clear history |
| `GET` | `/installed-apps` | installed apps |
| `GET/POST` | `/custom-apps` | list / add verified app |
| `POST` | `/custom-apps/delete` | remove `custom_*` |
| `GET/POST` | `/scripts` | list with normal auth; save requires **admin** |
| `POST` | `/scripts/delete` | **admin** remove script + metadata |
| `POST` | `/scripts/approve` | **admin** approve a changed/imported script hash |
| `POST` | `/terminal` | **admin** `{mode:"blank"\|"saved",name?}` or `{mode:"command",text,enc}`; requires terminal access |
| `POST` | `/terminal/enable` | **admin** `{enabled:true\|false}` |
| `POST` | `/terminal/save` | **admin** save last encrypted command as a script |
| `POST` | `/layout` | `order`, `hidden`, `pinned` |
| `POST` | `/reset` | **admin** back up, then clear custom content and reset layout |
| `GET` | `/devices` | **admin** pending+approved |
| `POST` | `/pair/approve`, `/pair/deny`, `/pair/revoke` | **admin** `{secret}` (+`name?`) |
| `POST` | `/devices/revoke-all` | **admin** disconnect every pending and approved phone |
| `POST` | `/devices/status` | **admin** `{secret,status:"trusted"\|"spectate"\|"admin"}` set device permission (pending devices `404`, unknown status `400`) |
| `POST` | `/devices/role` | **admin** `{secret,role:"admin"\|"device"}` legacy alias: `admin` sets status admin, `device` sets status trusted |
| `POST` | `/ping-phone` | **admin** `{message?}`; next phone `/status` poll rings the browser |
| `GET` | `/screenshot/image` | **admin** staged PNG |
| `POST` | `/screenshot/copy`, `/screenshot/save`, `/screenshot/delete` | **admin** screenshot choices |

---

## Details

- `/pair/status` returns unknown, pending, or the approved device's status
  (`trusted`/`spectate`/`admin`). It requires a valid
  device secret or pairing code, so an unauthenticated peer cannot poll it.
  `/pair/request` takes `{secret,name}` and always creates a pending request; a
  QR/setup link can send its short-lived pairing code with the request, but the
  Mac still has to approve it.

- Downloaded backups carry an HMAC-SHA256 signature. `/backup/restore` refuses an
  uploaded backup that is unsigned or was edited; local automatic snapshots from
  older versions may still be restored without a signature.

- Admin endpoints are `POST`.

- Running a scene, screenshot copy/save/delete, activity clear, and clipboard
  clear accept `POST` with `{}`.

- `/scene/save` and `/scene/delete` need their named JSON fields.

- Admin-only buttons are refused for approved devices unless the Mac granted
  that device admin in the Devices tab, and scenes cannot chain them.

- For CLI and older integrations, a plain
  `Authorization: Bearer <TOKEN_OR_DEVICE_SECRET>` must include
  `X-MacSide-CLI: 1` and come from this Mac (loopback or its own LAN address).

- `?t=<token>` setup links are rejected. Use the short-lived `#p=` pairing code
  from the QR, or an older `#t=<token>` fragment link.
