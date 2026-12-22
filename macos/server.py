#!/usr/bin/env python3
# Created by @Blazey485 — MacSide · https://github.com/Blazey485/MacSide
# SPDX-License-Identifier: MIT
"""
MacSide - a tiny, whitelist-only control panel for your Mac.

The phone only needs a browser. This server can run ONLY the actions listed
in ACTIONS below. There is no shell, no arbitrary command input, and no file
server. It binds to one LAN IP and requires a bearer token.

Run:
    python3 macos/server.py

Useful:
    python3 macos/server.py --new-token       rotate the token, then start
    python3 macos/server.py --print-token     print the current token, then exit
    python3 macos/server.py --host 127.0.0.1  local test only (phone cannot reach it)
    python3 macos/server.py --port 47830

Everything you can change is in the ACTIONS block. Restart after editing.
"""

import argparse
import base64
import ctypes
import errno
import gzip
import hashlib
import hmac
import ipaddress
import json
import os
import re
import secrets
import shlex
import signal
import shutil
import socket
import ssl
import struct
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import unquote, urlparse

MACOS_DIR = Path(__file__).resolve().parent
APP_DIR = MACOS_DIR.parent
PHONE_DIR = APP_DIR / "phone"
PANEL_FILE = PHONE_DIR / "panel.html"
PANEL_CSS = PHONE_DIR / "panel.css"
PANEL_JS = PHONE_DIR / "panel.js"
PANEL_LOGO = PHONE_DIR / "logo-192.png"
PANEL_MANIFEST = PHONE_DIR / "manifest.webmanifest"
PANEL_SW = PHONE_DIR / "sw.js"
PANEL_FILES = (
    PANEL_FILE,
    PANEL_CSS,
    PANEL_JS,
    PANEL_LOGO,
    PANEL_MANIFEST,
    PANEL_SW,
)

# Shell assets (HTML/CSS/JS/manifest) change only when the project is updated,
# but they used to be re-read from disk on every request and sent with
# `Cache-Control: no-store`, so every panel open re-downloaded ~466 KB raw with
# no compression and no way for the browser to say "I already have this".
# They are now kept in memory (keyed by mtime), gzipped once, and revalidated
# with an ETag: a reload costs a few hundred bytes of 304 instead of 466 KB.
# Live API data keeps `no-store` (see _send_json) -- only static files change.
ASSET_CACHE_CONTROL = "no-cache"
_asset_cache = {}
_asset_lock = threading.Lock()
_panel_cache = {"key": None, "entry": None}


def load_asset(path):
    """Return a cached {raw, gzip, etag, etag_gz} snapshot of a static file."""
    try:
        mtime = path.stat().st_mtime_ns
    except OSError:
        return None
    key = str(path)
    with _asset_lock:
        entry = _asset_cache.get(key)
        if entry is not None and entry["mtime"] == mtime:
            return entry
    try:
        raw = path.read_bytes()
    except OSError:
        return None
    digest = hashlib.sha256(raw).hexdigest()[:32]
    entry = {
        "mtime": mtime,
        "raw": raw,
        "gzip": gzip.compress(raw, 6),
        "etag": '"%s"' % digest,
        "etag_gz": '"%s-gz"' % digest,
    }
    with _asset_lock:
        _asset_cache[key] = entry
    return entry
# The bundled Mac app keeps user data outside its writable app bundle. CLI
# users still get the traditional APP_DIR/.state directory unless they set
# MACSIDE_STATE_DIR explicitly.
STATE_DIR = Path(os.environ.get("MACSIDE_STATE_DIR") or APP_DIR / ".state").expanduser()
if not STATE_DIR.is_absolute():
    STATE_DIR = (APP_DIR / STATE_DIR).resolve()
TOKEN_FILE = STATE_DIR / "token"
QR_PNG = STATE_DIR / "panel-qr.png"
SHOT_FILE = STATE_DIR / "screenshot.png"
SHOT_MARKER = STATE_DIR / "screenshot.path"
SHOT_FILE_RE = re.compile(r"^screenshot(?:-[0-9a-f]{16,64})?\.png$")
CUSTOM_APPS_FILE = STATE_DIR / "custom-apps.json"
ACTIVITY_FILE = STATE_DIR / "activity.json"
CLIPBOARD_FILE = STATE_DIR / "clipboard.json"
CUSTOM_SCENES_FILE = STATE_DIR / "custom-scenes.json"
# User-owned scripts live outside the app so updates never overwrite them.
MACSIDE_HOME = Path.home() / ".macside"
SCRIPT_DIR = MACSIDE_HOME / "scripts"
SCRIPT_CONFIG = SCRIPT_DIR / "config.json"
# Approved script contents are pinned by SHA-256. A file edited outside
# MacSide stops being runnable until the Mac admin approves the new content.
SCRIPT_APPROVALS = STATE_DIR / "script-approvals.json"
SCRIPT_HASH_RE = re.compile(r"^[0-9a-f]{64}$")
# Automatic snapshots live beside the scripts, also safe from app updates.
BACKUP_FILE = MACSIDE_HOME / "backup.json"
BACKUP_HISTORY_DIR = MACSIDE_HOME / "backups"
BACKUP_FORMAT = "macside-backup-v1"
BACKUP_KEY_FILE = STATE_DIR / "backup-key"
BACKUP_SIG_RE = re.compile(r"^[0-9a-f]{64}$")
BACKUP_META_KEYS = ("label", "group", "icon", "note", "timeout", "confirm")
DEVICES_FILE = STATE_DIR / "devices.json"
# Device permission model (approved devices only; "status" is the single
# source of truth, the legacy "role" key in devices.json is derived from it):
#   trusted  - normal paired device: whitelisted actions, no admin actions
#   spectate - authenticated read-only: can load the panel/status, server
#              rejects every mutation (actions, scenes, scripts, terminal,
#              file/transfer/clipboard writes, admin endpoints)
#   admin    - master-equivalent device: admin actions and device management
DEVICE_STATUSES = ("trusted", "spectate", "admin")
LAYOUT_FILE = STATE_DIR / "layout.json"
UI_FILE = STATE_DIR / "ui.json"
TERMINAL_FLAG = STATE_DIR / "allow_terminal"
# Phone themes are set as defaults by the Mac app. A phone that already chose
# a color keeps its own saved choice; these only apply to new phones.
PHONE_THEMES = (
    "standard", "oled", "contrast", "ocean", "sunset", "forest",
    "violet", "dracula", "nord", "solarized", "gruvbox",
    "catppuccin", "tokyonight", "light",
)
DEFAULT_PHONE_THEME = "standard"
PANEL_THEME_MARKER = (
    b'<meta name="macside-default-theme" content="standard" />'
)
DEFAULT_PINNED = ["lock", "wifi_toggle", "sleep"]
DEVICE_SECRET_RE = re.compile(r"^[0-9a-f]{32,64}$")
MAX_DEVICE_NAME_CHARS = 40
PAIR_LIMIT = 5
PAIR_WINDOW = 60
# The QR carries a short-lived pairing code, never the master token. It only
# proves that the scanning phone saw a fresh QR; the Mac still approves every
# request. A code that leaks from a screenshot stops working after this window.
PAIR_CODE_TTL = 600
PAIR_CODE_PREFIX = "p_"
PAIR_CODE_FILE = STATE_DIR / "pair-code"
# Optional: revoke approved devices that have not been seen for this many
# days. 0 (the default) disables expiry; set MACSIDE_DEVICE_TTL_DAYS to opt in.
try:
    DEVICE_TTL_DAYS = max(0, int(os.environ.get("MACSIDE_DEVICE_TTL_DAYS", "0") or "0"))
except ValueError:
    DEVICE_TTL_DAYS = 0
DEVICE_TTL_SECONDS = DEVICE_TTL_DAYS * 86400

APP_SEARCH_DIRS = (
    Path("/Applications"),
    Path("/Applications/Utilities"),
    Path.home() / "Applications",
    Path("/System/Applications"),
    Path("/System/Applications/Utilities"),
)
CUSTOM_ID_PREFIX = "custom_"
MAX_APP_NAME_CHARS = 200
MAX_CUSTOM_LABEL_CHARS = 60
MAX_CUSTOM_GROUP_CHARS = 40
MAX_CUSTOM_ICON_CHARS = 16

# Unusual fixed port: fewer collisions and no casual port scanning.
DEFAULT_PORT = 47829
DEFAULT_TIMEOUT = 20
MAX_BODY_BYTES = 128 * 1024
# Socket timeout for reading request line/headers/body; bounds idle stalls.
REQUEST_READ_TIMEOUT = 30
MAX_BACKUP_BODY_BYTES = 2 * 1024 * 1024
MAX_FILE_BODY_BYTES = 14 * 1024 * 1024
MAX_TRANSFER_BYTES = 10 * 1024 * 1024
MAX_TRANSFER_BODY_BYTES = 14 * 1024 * 1024
TRANSFER_TTL_SECONDS = 15 * 60
TRANSFER_DIR = STATE_DIR / "transfers"
MAX_TEXT_CHARS = 4000
MAX_ACTIVITY_ENTRIES = 100
MAX_CLIPS = 10
MAX_CLIP_CHARS = 2000
MAX_CUSTOM_SCENES = 12
MAX_SCENE_STEPS = 8
MAX_BACKUP_SCRIPTS = 30
MAX_BACKUP_HISTORY = 9
BACKUP_NAME_RE = re.compile(r"\d{20}\.json")
# Actions that change the lock-screen/session state or expose private data.
# A paired device may run ordinary buttons, but these need the master token.
ADMIN_ACTIONS = {
    "unlock",
    "shutdown",
    "restart",
    "sleep",
    "empty_trash",
    "screenshot",
    "clipboard_get",
}
# Phone-made scenes may only chain safe, no-input buttons. Admin-only buttons
# are never allowed in a scene, even one saved with the master token.
CUSTOM_SCENE_DENY = {"reload_scripts"} | ADMIN_ACTIONS
# Scripts are small on purpose; the HTTP body also has to fit MAX_BODY_BYTES
# after JSON escaping, which can expand each character up to six times.
MAX_SCRIPT_BYTES = 16 * 1024
# Typed Terminal commands are encrypted, but still keep them small.
MAX_TERMINAL_BYTES = 4 * 1024

# Application-layer encryption for sensitive input (currently the unlock
# password). HTTPS is still the real answer, but a passive sniffer on the LAN
# cannot read the password from the HTTP body. The key pair is ephemeral: a
# restart invalidates anything captured earlier.
OPENSSL_BIN = "/usr/bin/openssl"
# WebCrypto's subtle API is unavailable on a plain-HTTP LAN page, so the phone
# uses a small BigInt implementation of RSA-OAEP with SHA-256 instead. It hides
# the password from passive observers; it is not a replacement for HTTPS.
SECRET_SCHEME = "rsa-oaep-sha256"
RSA_PRIVATE_PEM = b""
RSA_N_HEX = ""
RSA_E_HEX = ""

# The phone encrypts the bearer token with this same key before every request,
# so a passive sniffer on the LAN never sees a reusable token. A timestamp and
# one-time nonce inside the encrypted value stop a captured request from being
# replayed. Plain Authorization headers still work for scripts and CLI use.
AUTH_SKEW_SECONDS = 120
AUTH_NONCE_TTL = 300
# Minimum gap between /pair/status polls from one IP. The panel polls every
# 3 s; this only exists to stop a flood (the endpoint needs no token at all).
_PAIR_STATUS_MIN_GAP = 0.75
AUTH_HEADER = "X-MacSide-Auth"
AUTH_CHALLENGE = (
    'Bearer realm="MacSide", error_description="Browsers must send '
    'X-MacSide-Auth encrypted with ' + SECRET_SCHEME + '; CLI clients may '
    'send Bearer with X-MacSide-CLI: 1 from loopback"'
)


def public_crypto():
    return {"scheme": SECRET_SCHEME, "n": RSA_N_HEX, "e": RSA_E_HEX}


def _der_tlv(data, pos):
    """Read one DER tag-length-value item. Returns (tag, value, next_pos)."""
    if pos + 2 > len(data):
        raise ValueError("short DER item")
    tag = data[pos]
    length = data[pos + 1]
    pos += 2
    if length & 0x80:
        count = length & 0x7F
        if not count or count > 4 or pos + count > len(data):
            raise ValueError("bad DER length")
        length = int.from_bytes(data[pos:pos + count], "big")
        pos += count
    if pos + length > len(data):
        raise ValueError("DER value out of bounds")
    return tag, data[pos:pos + length], pos + length


def _rsa_numbers_from_spki(der):
    """Extract modulus and exponent from a SubjectPublicKeyInfo DER blob."""
    _, outer, _ = _der_tlv(der, 0)
    _, _, alg_end = _der_tlv(outer, 0)
    _, bit_string, _ = _der_tlv(outer, alg_end)
    if not bit_string or bit_string[0] != 0:
        raise ValueError("unexpected BIT STRING")
    _, key_seq, _ = _der_tlv(bit_string[1:], 0)
    _, modulus, pos = _der_tlv(key_seq, 0)
    _, exponent, _ = _der_tlv(key_seq, pos)
    return int.from_bytes(modulus, "big"), int.from_bytes(exponent, "big")


def _init_secret_crypto():
    """Generate an in-memory RSA key pair using the system openssl binary.

    Called once from main() before the server accepts requests, so --help and
    --print-token never pay for key generation.
    """
    global RSA_PRIVATE_PEM, RSA_N_HEX, RSA_E_HEX
    try:
        made = subprocess.run(
            [OPENSSL_BIN, "genpkey", "-algorithm", "RSA",
             "-pkeyopt", "rsa_keygen_bits:2048"],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=30,
        )
        if made.returncode != 0 or not made.stdout:
            raise SystemExit(
                "FATAL: %s could not generate the RSA key: %s"
                % (OPENSSL_BIN, made.stderr.decode("utf-8", "replace").strip())
            )
        private = made.stdout.strip() + b"\n"
        pub = subprocess.run(
            [OPENSSL_BIN, "pkey", "-pubout", "-outform", "DER"],
            input=private,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=10,
        )
        if pub.returncode != 0 or not pub.stdout:
            raise SystemExit(
                "FATAL: %s could not read the RSA public key: %s"
                % (OPENSSL_BIN, pub.stderr.decode("utf-8", "replace").strip())
            )
        modulus, exponent = _rsa_numbers_from_spki(pub.stdout)
    except SystemExit:
        raise
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        raise SystemExit("FATAL: RSA key setup failed: %s" % exc)
    RSA_PRIVATE_PEM = private
    RSA_N_HEX = format(modulus, "x")
    RSA_E_HEX = format(exponent, "x")

# A minimal, fixed environment for every whitelisted action or script. Keys
# such as MACSIDE_TOKEN, MACSIDE_ALLOW_TERMINAL, and REX_SESSION are MacSide's
# own secrets and must never be handed to a phone-triggered command.
_ACTION_ENV_KEYS = (
    "PATH", "HOME", "USER", "LOGNAME", "SHELL", "TERM", "TMPDIR",
    "LANG", "LC_ALL", "TZ", "SSH_AUTH_SOCK", "XDG_RUNTIME_DIR",
)


def action_env():
    """Return the only environment variables whitelisted commands receive."""
    env = {key: os.environ[key] for key in _ACTION_ENV_KEYS if key in os.environ}
    env.setdefault("PATH", "/usr/bin:/bin:/usr/sbin:/sbin")
    env.setdefault("HOME", str(Path.home()))
    return env


def log_detail(message):
    """Log server-side detail without sending raw errors to the phone."""
    print("[%s] %s" % (time.strftime("%H:%M:%S"), message), flush=True)


def decrypt_secret(encoded):
    """Decrypt a browser RSA-OAEP ciphertext. Return None on any failure."""
    if not RSA_PRIVATE_PEM or not isinstance(encoded, str):
        return None
    if not encoded or len(encoded) > MAX_TEXT_CHARS:
        return None
    try:
        ciphertext = base64.b64decode(encoded, validate=True)
    except (ValueError, TypeError):
        return None
    if not ciphertext or len(ciphertext) > 2048:
        return None

    # A pure-Python RSA-OAEP implementation was measured against this path:
    # process spawn costs ~2.6 ms and openssl's RSA math ~3 ms, while Python's
    # pow() needs ~10 ms for the same CRT exponentiation (Python 3.9, no asm),
    # so forking openssl is the faster option. The timeout is deliberately
    # short: a real decrypt takes under 10 ms, and this bounds how long a
    # flood of junk ciphertexts can pin a handler thread.
    #
    # Feed the private key through /dev/fd so it never touches the filesystem.
    read_fd, write_fd = os.pipe()
    try:
        os.write(write_fd, RSA_PRIVATE_PEM)
        os.close(write_fd)
        write_fd = -1
        proc = subprocess.run(
            [OPENSSL_BIN, "pkeyutl", "-decrypt", "-inkey", "/dev/fd/%d" % read_fd,
             "-pkeyopt", "rsa_padding_mode:oaep",
             "-pkeyopt", "rsa_oaep_md:sha256",
             "-pkeyopt", "rsa_mgf1_md:sha256"],
            input=ciphertext,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            pass_fds=(read_fd,),
            timeout=3,
        )
    except (OSError, subprocess.SubprocessError):
        return None
    finally:
        if write_fd >= 0:
            os.close(write_fd)
        os.close(read_fd)

    if proc.returncode != 0:
        return None
    try:
        return proc.stdout.decode("utf-8")
    except UnicodeDecodeError:
        return None


def decrypt_auth_header(encoded):
    """Decrypt 'token\\ntimestamp\\nnonce' from the phone.

    Returns (token, timestamp, nonce), or None if anything is malformed.
    """
    value = decrypt_secret(encoded)
    if not value:
        return None
    parts = value.split("\n")
    if len(parts) != 3:
        return None
    token, when, nonce = parts
    if not token or len(token) > 200:
        return None
    if not re.fullmatch(r"[0-9a-f]{16,64}", nonce):
        return None
    try:
        return token, int(when), nonce
    except ValueError:
        return None

# How hard it is to guess the token from another device on the LAN.
FAIL_LIMIT = 5
FAIL_WINDOW = 60
BLOCK_SECONDS = 60

# =============================================================================
# WHITELIST - the only things this server can ever run.
#
# Each action is a dict:
#   "name": {
#       "label":   "Text on the button",
#       "group":   "Tab name",
#       "icon":    "emoji",
#       "cmd":     ["/absolute/path", "arg", ...],   # argv list, NEVER a shell string
#       "confirm": True,           # optional: ask before running
#       "note":    "What it does",  # optional; built-ins use ACTION_NOTES
#       "timeout": 60,             # optional: seconds, default 20
#       "done":    "Message shown in the panel after success",
#       "show_output": True,       # optional: return stdout to the panel
#       "input": {                 # optional: ask the panel for text
#           "label": "What to type",
#           "placeholder": "...",
#           "target": "stdin",     # "stdin" or "arg" (one argv item, never a shell)
#           "multiline": True,
#       },
#   }
#
# Placeholders usable inside cmd: {home}, {app}, {state}, and {ts} (timestamp).
# Add/remove actions here, then restart the server. The panel builds its tabs
# and buttons from this dict automatically.
# =============================================================================

ACTIONS = {
    # ---------------------------------------------------------------- Apps --
    "vscodium": {
        "label": "VSCodium",
        "group": "Apps",
        "icon": "\U0001f9e9",
        "cmd": ["/usr/bin/open", "-a", "VSCodium"],
        "done": "Opened VSCodium.",
    },
    "spotify": {
        "label": "Spotify",
        "group": "Apps",
        "icon": "\U0001f3b5",
        "cmd": ["/usr/bin/open", "-a", "Spotify"],
        "done": "Opened Spotify.",
    },
    "discord": {
        "label": "Discord",
        "group": "Apps",
        "icon": "\U0001f3ae",
        "cmd": ["/usr/bin/open", "-a", "Discord"],
        "done": "Opened Discord.",
    },
    "firefox": {
        "label": "Firefox",
        "group": "Apps",
        "icon": "\U0001f9e0",
        "cmd": ["/usr/bin/open", "-a", "Firefox"],
        "done": "Opened Firefox.",
    },
    "terminal": {
        "label": "Terminal",
        "group": "Apps",
        "icon": "\U0001f5a5\ufe0f",
        "cmd": ["/bin/zsh", "{app}/scripts/open-terminal.sh"],
        "done": "Opened a terminal.",
    },

    # -------------------------------------------------------------- System --
    "settings": {
        "label": "System Settings",
        "group": "System",
        "icon": "\u2699\ufe0f",
        "cmd": ["/usr/bin/open", "-a", "System Settings"],
        "done": "Opened System Settings.",
    },
    "reload_scripts": {
        "label": "Refresh scripts",
        "group": "System",
        "icon": "\U0001f504",
        "cmd": ["/usr/bin/true"],
        "show_output": False,
        "done": "Scanned ~/.macside/scripts for new buttons.",
    },
    "ping_mac": {
        "label": "Find my Mac",
        "group": "System",
        "icon": "\U0001f514",
        "cmd": ["/bin/zsh", "{app}/scripts/ping-mac.sh"],
        "timeout": 15,
        "done": "Played a sound and showed a notification on the Mac.",
    },
    "notify_mac": {
        "label": "Send note",
        "group": "System",
        "icon": "\U0001f4ac",
        "cmd": ["/bin/zsh", "{app}/scripts/notify-mac.sh"],
        "input": {
            "label": "Short message for the Mac",
            "placeholder": "e.g. I am in the kitchen",
            "target": "arg",
        },
        "timeout": 10,
        "done": "Showed the note on the Mac.",
    },
    "force_note": {
        "label": "Force note",
        "group": "System",
        "icon": "\U0001f6a8",
        "cmd": ["/bin/zsh", "{app}/scripts/force-note.sh"],
        "input": {
            "label": "Short message for the Mac",
            "placeholder": "e.g. Please check the door",
            "target": "arg",
        },
        "timeout": 15,
        "done": "Showed the note as a dialog on the Mac.",
    },
    "lock": {
        "label": "Lock Mac",
        "group": "System",
        "icon": "\U0001f512",
        "cmd": ["/bin/zsh", "{app}/scripts/lock.sh"],
        "timeout": 10,
        "done": "Sent the lock command; approve Accessibility if macOS asks.",
    },
    "wake": {
        "label": "Wake Mac",
        "group": "System",
        "icon": "\U0001f4a1",
        "cmd": ["/usr/bin/caffeinate", "-u", "-t", "2"],
        "timeout": 10,
        "done": "Woke the Mac display. The lock screen is unchanged.",
    },
    "unlock": {
        "label": "Unlock Mac",
        "group": "System",
        "icon": "\U0001f513",
        "note": (
            "Only use Unlock on a secure, trusted Wi-Fi network. Only approve "
            "phones and networks you trust."
        ),
        "cmd": ["/bin/zsh", "{app}/scripts/unlock.sh"],
        "confirm": True,
        "confirm_text": (
            "Type your Mac login password to unlock it. Only use this on a "
            "secure, trusted Wi-Fi network. The password is encrypted, sent "
            "over this LAN connection, and never saved. It is refused if the "
            "Mac is already unlocked."
        ),
        "confirm_ok": "Unlock",
        "input": {
            "label": "Mac login password",
            "placeholder": "Password (not saved)",
            "target": "stdin",
            "secret": True,
        },
        "timeout": 20,
        "done": "Sent the unlock keystrokes.",
    },
    # ------------------------------------------------------------- Spaces --
    "space_prev": {
        "label": "Previous space",
        "group": "Spaces",
        "icon": "\u25c0\ufe0f",
        "cmd": ["/bin/zsh", "{app}/scripts/space.sh", "prev"],
        "timeout": 10,
        "done": "Moved to the previous space.",
    },
    "space_next": {
        "label": "Next space",
        "group": "Spaces",
        "icon": "\u25b6\ufe0f",
        "cmd": ["/bin/zsh", "{app}/scripts/space.sh", "next"],
        "timeout": 10,
        "done": "Moved to the next space.",
    },
    "mission_control": {
        "label": "Mission Control",
        "group": "Spaces",
        "icon": "\U0001f5c2\ufe0f",
        "cmd": ["/usr/bin/open", "-a", "Mission Control"],
        "timeout": 10,
        "done": "Opened Mission Control.",
    },
    # -------------------------------------------------------------- Media --
    "play_pause": {
        "label": "Play / pause",
        "group": "Media",
        "icon": "\u25b6\ufe0f",
        "cmd": ["/bin/zsh", "{app}/scripts/media-control.sh", "play_pause"],
        "done": "Toggled playback.",
    },
    "next_track": {
        "label": "Next track",
        "group": "Media",
        "icon": "\u23ed\ufe0f",
        "cmd": ["/bin/zsh", "{app}/scripts/media-control.sh", "next"],
        "done": "Skipped to the next track.",
    },
    "previous_track": {
        "label": "Previous track",
        "group": "Media",
        "icon": "\u23ee\ufe0f",
        "cmd": ["/bin/zsh", "{app}/scripts/media-control.sh", "previous"],
        "done": "Went back to the previous track.",
    },
    "volume_set": {
        "label": "Set volume",
        "group": "Media",
        "icon": "\U0001f39a\ufe0f",
        "cmd": [
            "/usr/bin/osascript",
            "-e",
            "on run argv",
            "-e",
            "set volume output volume (item 1 of argv as integer)",
            "-e",
            "end run",
        ],
        "input": {
            "label": "Volume (0 to 100)",
            "placeholder": "50",
            "target": "arg",
            "kind": "number",
            "range": {"min": 0, "max": 100, "value": 50},
        },
        "timeout": 10,
        "done": "Set the volume.",
    },
    "audio_output_next": {
        "label": "Next output",
        "group": "Media",
        "icon": "\U0001f3a7",
        "cmd": ["/bin/zsh", "{app}/scripts/audio-output.sh", "next"],
        "show_output": True,
        "done": "Switched audio output.",
    },
    "audio_output_current": {
        "label": "Current output",
        "group": "Media",
        "icon": "\U0001f50a",
        "cmd": ["/bin/zsh", "{app}/scripts/audio-output.sh", "current"],
        "show_output": True,
        "done": "Read the current audio output.",
    },
    "audio_output_list": {
        "label": "Output list",
        "group": "Media",
        "icon": "\U0001f4cb",
        "cmd": ["/bin/zsh", "{app}/scripts/audio-output.sh", "list"],
        "show_output": True,
        "done": "Listed the audio outputs.",
    },
    "audio_output_select": {
        "label": "Choose output",
        "group": "Media",
        "icon": "\U0001f5a3\ufe0f",
        "cmd": ["/bin/zsh", "{app}/scripts/audio-output.sh", "set"],
        "input": {
            "label": "Choose an output",
            "placeholder": "Select an output from the list",
            "target": "arg",
        },
        "done": "Switched audio output.",
    },

    # ---------------------------------------------------------- Clipboard --
    "clipboard_get": {
        "label": "Read clipboard",
        "group": "Send to Mac",
        "subgroup": "Clipboard",
        "icon": "\U0001f4cb",
        "cmd": ["/usr/bin/pbpaste"],
        "show_output": True,
        "done": "Read the Mac clipboard.",
    },
    "clipboard_set": {
        "label": "Send to clipboard",
        "group": "Send to Mac",
        "subgroup": "Clipboard",
        "icon": "\U0001f4e5",
        "cmd": ["/bin/zsh", "{app}/scripts/set-clipboard.sh"],
        "input": {
            "label": "Text to copy to the Mac",
            "placeholder": "Paste or type the text here",
            "target": "stdin",
            "multiline": True,
        },
        "done": "Copied text to the Mac clipboard.",
    },
    "send_file": {
        "label": "Send files",
        "group": "Send to Mac",
        "subgroup": "Send files",
        "icon": "\U0001f4e4",
        "cmd": ["/bin/zsh", "-c", "echo 'Use the Send files button in the panel.'"],
        "timeout": 20,
        "confirm": False,
        "show_output": False,
        "note": "Files save to a folder named \"sent from phone\" in your Downloads (up to 10 MB each). For larger files use AirDrop (Mac/iPhone) or LocalSend (Android/Windows/Linux).",
        "done": "Files sent to the Mac.",
    },

    "volume_mute": {
        "label": "Mute / unmute",
        "group": "Media",
        "icon": "\U0001f507",
        "cmd": [
            "/usr/bin/osascript",
            "-e", "set s to get volume settings",
            "-e", "set volume output muted (not (output muted of s))",
        ],
        "done": "Toggled mute.",
    },
    "wifi_toggle": {
        "label": "Wi-Fi toggle",
        "group": "System",
        "icon": "\U0001f4e1",
        "cmd": ["/bin/zsh", "{app}/scripts/toggle-wifi.sh"],
        "confirm": True,
        "confirm_text": "Change Wi-Fi power? Turning Wi-Fi off can disconnect this phone from the panel. Wi-Fi restores itself after about 45 seconds.",
        "confirm_ok": "Change Wi-Fi",
        "timeout": 20,
        "done": "Changed Wi-Fi power.",
    },
    "appearance_toggle": {
        "label": "Dark / light mode",
        "group": "System",
        "icon": "\U0001f319",
        "cmd": [
            "/usr/bin/osascript",
            "-e",
            'tell application "System Events" to tell appearance preferences to set dark mode to not dark mode',
        ],
        "timeout": 10,
        "done": "Toggled dark mode.",
    },
    "brightness_up": {
        "label": "Brightness up",
        "group": "System",
        "icon": "\U0001f506",
        "cmd": [
            "/usr/bin/osascript",
            "-e", 'tell application "System Events" to key code 144',
        ],
        "timeout": 10,
        "done": "Raised brightness.",
    },
    "brightness_down": {
        "label": "Brightness down",
        "group": "System",
        "icon": "\U0001f505",
        "cmd": [
            "/usr/bin/osascript",
            "-e", 'tell application "System Events" to key code 145',
        ],
        "timeout": 10,
        "done": "Lowered brightness.",
    },
    "battery_status": {
        "label": "Battery",
        "group": "System",
        "icon": "\U0001f50b",
        "cmd": ["/usr/bin/pmset", "-g", "batt"],
        "show_output": True,
        "done": "Battery status.",
    },
    "lan_ip": {
        "label": "LAN address",
        "group": "System",
        "icon": "\U0001f4cd",
        "cmd": ["/bin/zsh", "{app}/scripts/lan-ip.sh"],
        "show_output": True,
        "done": "Found the LAN IP.",
    },
    "screenshot": {
        "label": "Screenshot",
        "group": "System",
        "icon": "\U0001f4f8",
        "cmd": ["/bin/zsh", "{app}/scripts/screenshot.sh", "{state}"],
        "show_output": False,
        "done": "Screenshot captured.",
    },
    "sleep": {
        "label": "Sleep Mac",
        "group": "System",
        "icon": "\U0001f4a4",
        "cmd": ["/usr/bin/pmset", "sleepnow"],
        "confirm": True,
        "confirm_text": "Put the Mac to sleep? The panel is unreachable until the Mac wakes.",
        "confirm_ok": "Sleep",
        "timeout": 10,
        "done": "Mac is sleeping.",
    },
    "empty_trash": {
        "label": "Empty trash",
        "group": "System",
        "icon": "\U0001f5d1\ufe0f",
        "cmd": ["/usr/bin/osascript", "-e", 'tell application "Finder" to empty trash'],
        "confirm": True,
        "confirm_text": "Permanently delete everything in the Trash? This cannot be undone.",
        "confirm_ok": "Empty Trash",
        "timeout": 20,
        "done": "Trash emptied.",
    },
    "eject_disks": {
        "label": "Eject disks",
        "group": "System",
        "icon": "\u23cf\ufe0f",
        "cmd": [
            "/usr/bin/osascript",
            "-e", 'tell application "Finder"',
            "-e", "try",
            "-e", "eject (every disk whose ejectable is true)",
            "-e", "end try",
            "-e", "end tell",
        ],
        "timeout": 15,
        "done": "Ejected removable disks.",
    },
    "privacy_mode": {
        "label": "Quiet + lock",
        "group": "System",
        "icon": "\U0001f926",
        "cmd": ["/bin/zsh", "{app}/scripts/privacy-mode.sh"],
        "confirm": True,
        "confirm_text": "Mute audio, turn Bluetooth off, and lock the screen?",
        "confirm_ok": "Privacy mode",
        "timeout": 20,
        "done": "Muted, Bluetooth off, screen locked.",
    },
    "focus_assist": {
        "label": "Focus mode",
        "group": "System",
        "icon": "\U0001f9d8",
        "cmd": ["/bin/zsh", "{app}/scripts/focus-mode.sh"],
        "confirm": True,
        "confirm_text": "Turn on Do Not Disturb and hide the other apps? Add the one-time MacSide Focus shortcut if prompted.",
        "confirm_ok": "Start focus",
        "timeout": 30,
        "done": "Focus mode is on. Other apps are hidden.",
    },
    "restart": {
        "label": "Restart Mac",
        "group": "System",
        "icon": "\U0001f504",
        "cmd": ["/usr/bin/osascript", "-e", 'tell application "System Events" to restart'],
        "confirm": True,
        "confirm_text": "Restart the Mac? MacSide must be started again after it boots.",
        "confirm_ok": "Restart",
        "timeout": 10,
        "done": "Restarting the Mac.",
    },
    "shutdown": {
        "label": "Shut down",
        "group": "System",
        "icon": "\u23fb",
        "cmd": ["/usr/bin/osascript", "-e", 'tell application "System Events" to shut down'],
        "confirm": True,
        "confirm_text": "Shut down the Mac? MacSide will not run until the next boot.",
        "confirm_ok": "Shut down",
        "timeout": 10,
        "done": "Shutting down the Mac.",
    },
}

# Short explanations shown in the info popup and confirmation dialog.
# Custom apps get their own note in custom_app_action().
ACTION_NOTES = {
    "vscodium": "Opens VSCodium on the Mac.",
    "spotify": "Opens Spotify on the Mac.",
    "discord": "Opens Discord on the Mac.",
    "firefox": "Opens Firefox on the Mac.",
    "terminal": "Activates an already-open terminal window: Rex, kitty, Ghostty, iTerm, then Terminal.app.",
    "settings": "Opens System Settings. It does not change any setting by itself.",
    "ping_mac": "Plays a short sound and shows a notification on the Mac so you can find it. It does not unlock or change anything.",
    "notify_mac": "Shows a short note as a notification on the Mac. Do Not Disturb/Focus can hide it. The phone text is passed as one argument, never as a shell command, and is trimmed to 180 characters.",
    "force_note": "Shows the note as an on-screen dialog that appears even with Do Not Disturb on. It briefly takes focus and closes after 10 seconds. Text is passed as one argument and trimmed to 180 characters.",
    "reload_scripts": "Rescans ~/.macside/scripts for buttons. New scripts are also detected automatically when the panel reloads.",
    "lock": "Locks the Mac screen immediately. Needs Accessibility permission for System Events.",
    "wake": "Wakes the Mac display without bypassing the lock screen. Touch ID or Apple Watch unlock can still work.",
    "unlock": "Wakes the display and types a one-time password at the lock screen. Needs Accessibility permission. The password is encrypted before it leaves the phone and is never saved.",
    "space_prev": "Moves left one Space (Control+Left). Needs Accessibility permission and the default Mission Control shortcut enabled in System Settings → Keyboard → Keyboard Shortcuts → Mission Control.",
    "space_next": "Moves right one Space (Control+Right). Needs Accessibility permission and the default Mission Control shortcut enabled in System Settings → Keyboard → Keyboard Shortcuts → Mission Control.",
    "mission_control": "Opens Mission Control so you can pick any Space or window. No Accessibility permission needed.",
    "wifi_toggle": "Turns Wi-Fi on or off. If Wi-Fi is the only network path, it restores itself after about 45 seconds.",
    "appearance_toggle": "Switches between Dark Mode and Light Mode.",
    "brightness_up": "Sends the macOS brightness-up key. Needs Accessibility permission.",
    "brightness_down": "Sends the macOS brightness-down key. Needs Accessibility permission.",
    "battery_status": "Shows charge percentage, power source, and estimated time remaining.",
    "lan_ip": "Shows the Mac's current private LAN IPv4 address.",
    "screenshot": "Captures the Mac screen to a temporary file, then offers Copy to clipboard, Save to Downloads, Copy to phone, or Delete. Needs Screen Recording permission.",
    "sleep": "Puts the Mac to sleep (pmset). The server is unreachable until the Mac wakes.",
    "empty_trash": "Permanently empties the Finder Trash. This cannot be undone.",
    "eject_disks": "Ejects all ejectable disks and volumes.",
    "privacy_mode": "Mutes audio, turns Bluetooth off, and locks the screen. Wi-Fi stays on so the panel stays reachable.",
    "focus_assist": "Turns on Do Not Disturb through a Shortcuts shortcut and hides every app except the frontmost one. The first run offers to add the small MacSide Focus shortcut.",
    "restart": "Restarts the Mac. MacSide must be started again after the restart.",
    "shutdown": "Shuts the Mac down. MacSide must be started again after the next boot.",
    "play_pause": "Toggles play/pause in the running music app: Spotify, Music, or iTunes.",
    "next_track": "Skips to the next track in the running music app.",
    "previous_track": "Goes back to the previous track in the running music app.",
    "audio_output_next": "Cycles to the next audio output: speakers, headphones, AirPlay, or virtual devices. Needs SwitchAudioSource.",
    "audio_output_current": "Shows the current audio output and every available output device.",
    "audio_output_list": "Lists audio outputs by name. Use a name with Choose output. Needs SwitchAudioSource.",
    "audio_output_select": "Shows a button for each audio output and switches to the one you tap. Needs SwitchAudioSource.",
    "clipboard_get": "Shows the current Mac clipboard text. Clipboards often hold passwords or codes; anyone with panel access can read this.",
    "clipboard_set": "Replaces the Mac clipboard with text from the phone. The previous clipboard contents are lost.",
    "volume_mute": "Toggles output mute on or off without changing the volume level.",
    "volume_set": "Sets the Mac output volume to a number from 0 to 100.",
}

# Whitelisted mini-routines. A scene may only call existing actions; it never
# accepts commands from the phone. Steps with text input are intentionally not
# allowed here, so a scene cannot request a password or arbitrary text.
SCENES = {
    "disco_time": {
        "label": "Disco time",
        "group": "Scenes",
        "icon": "\U0001faa9",
        "note": "Opens Spotify for music.",
        "steps": ["spotify"],
        "confirm": True,
        "confirm_text": "Start Disco time? Opens Spotify.",
        "confirm_ok": "Start disco",
        "done": "Disco time is ready.",
    },
    "focus_mode": {
        "label": "Focus mode",
        "group": "Scenes",
        "icon": "\U0001f9d8",
        "note": "Turns on Do Not Disturb and hides other apps.",
        "steps": ["focus_assist"],
        "confirm": True,
        "confirm_text": "Turn on Do Not Disturb and hide the other apps?",
        "confirm_ok": "Start focus",
        "done": "Focus mode is on. Other apps are hidden.",
    },
    "leave_desk": {
        "label": "Leave desk",
        "group": "Scenes",
        "icon": "\U0001f9f3",
        "note": "Ejects removable disks and locks the Mac.",
        "steps": ["eject_disks", "lock"],
        "confirm": True,
        "confirm_text": "Eject disks and lock the Mac? Unlock with Touch ID, Apple Watch, or your password.",
        "confirm_ok": "Leave desk",
        "done": "Disks ejected and Mac locked.",
    },
}

# =============================================================================
# COPY-PASTE EXAMPLES - remove the leading "# " to enable one.
#
# Open an app:
# "notes": {
#     "label": "Notes", "group": "Apps", "icon": "\U0001f5d2\ufe0f",
#     "cmd": ["/usr/bin/open", "-a", "Notes"],
# },
#
# Open a URL:
# "calendar": {
#     "label": "Calendar", "group": "Web", "icon": "\U0001f4c5",
#     "cmd": ["/usr/bin/open", "https://calendar.google.com"],
# },
#
# Run a macOS Shortcut (create it in Shortcuts.app first, use its exact name):
# "shortcut_demo": {
#     "label": "My Shortcut", "group": "Mac", "icon": "\u26a1\ufe0f",
#     "cmd": ["/usr/bin/shortcuts", "run", "My Shortcut Name"],
#     "timeout": 60,
# },
#
# Run pre-written AppleScript:
# "dark_mode": {
#     "label": "Toggle dark mode", "group": "Mac", "icon": "\U0001f317",
#     "cmd": ["/usr/bin/osascript", "-e",
#             'tell application "System Events" to tell appearance preferences to set dark mode to not dark mode'],
# },
#
# Run a shell script (absolute path; the script is the trust boundary):
# "backup": {
#     "label": "Backup", "group": "Mac", "icon": "\U0001f4be",
#     "cmd": ["/bin/zsh", "/Users/you/bin/backup.sh"],
#     "confirm": True,
#     "timeout": 300,
# },
#
# Ask for text and pass it to a command as one argument:
# "say_custom": {
#     "label": "Say something", "group": "Mac", "icon": "\U0001f5e3\ufe0f",
#     "cmd": ["/usr/bin/say", "-f", "/dev/stdin"],
#     "input": {"label": "What should it say?", "target": "stdin", "multiline": False},
# },
# =============================================================================

# =============================================================================
# Helpers
# =============================================================================

def clip(text, limit):
    """Trim long command output so a broken action cannot flood the panel."""
    text = text or ""
    if len(text) <= limit:
        return text
    return text[:limit].rstrip() + "\n... (truncated)"


def is_private_ipv4(value):
    try:
        addr = ipaddress.ip_address(value)
    except ValueError:
        return False
    return (
        addr.version == 4
        and addr.is_private
        and not addr.is_loopback
        and not addr.is_link_local
    )


def detect_lan_ip():
    """Return (best_guess, all_candidates) for the Mac's private IPv4 LAN IP."""
    candidates = set()
    try:
        for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
            ip = info[4][0]
            if is_private_ipv4(ip):
                candidates.add(ip)
    except OSError:
        pass

    # Connecting a UDP socket sends no packets; it just asks the kernel which
    # local address would be used for the default route.
    default_ip = None
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        sock.connect(("192.0.2.1", 9))  # TEST-NET-1, never routed
        default_ip = sock.getsockname()[0]
    except OSError:
        pass
    finally:
        sock.close()

    if default_ip and is_private_ipv4(default_ip):
        return default_ip, sorted(candidates)
    if candidates:
        return sorted(candidates)[0], sorted(candidates)
    return None, sorted(candidates)


def _private_dir(path):
    """Create a directory that only this user can read."""
    path.mkdir(mode=0o700, parents=True, exist_ok=True)
    try:
        os.chmod(path, 0o700)
    except OSError:
        pass


def generate_token():
    # 16 URL-safe characters, about 96 bits. The panel stores it after the
    # first QR scan, so it does not need to be short enough to type often.
    return secrets.token_urlsafe(12)


def write_token_file(token):
    STATE_DIR.mkdir(mode=0o700, parents=True, exist_ok=True)
    try:
        os.chmod(STATE_DIR, 0o700)
    except OSError:
        pass
    TOKEN_FILE.write_text(token + "\n", encoding="utf-8")
    try:
        os.chmod(TOKEN_FILE, 0o600)
    except OSError:
        pass


def load_token(force_new=False, override=None):
    if override:
        return override.strip()

    if force_new:
        token = generate_token()
        write_token_file(token)
        return token

    env_token = os.environ.get("MACSIDE_TOKEN", "").strip()
    if env_token:
        return env_token

    STATE_DIR.mkdir(mode=0o700, parents=True, exist_ok=True)
    try:
        os.chmod(STATE_DIR, 0o700)
    except OSError:
        pass

    if TOKEN_FILE.exists():
        token = TOKEN_FILE.read_text(encoding="utf-8").strip()
        if token:
            try:
                os.chmod(TOKEN_FILE, 0o600)
            except OSError:
                pass
            return token

    token = generate_token()
    write_token_file(token)
    return token


def validate_actions(actions):
    """Fail fast with a readable error if the ACTIONS block is malformed."""
    if not isinstance(actions, dict) or not actions:
        raise ValueError("ACTIONS must be a non-empty dict.")

    groups = []
    for name, spec in actions.items():
        if not isinstance(name, str) or not name:
            raise ValueError("Every action needs a non-empty string name.")
        if not isinstance(spec, dict):
            raise ValueError('Action "%s" must be a dict.' % name)

        label = spec.get("label")
        group = spec.get("group")
        cmd = spec.get("cmd")

        if not isinstance(label, str) or not label.strip():
            raise ValueError('Action "%s" needs a non-empty "label".' % name)
        if not isinstance(group, str) or not group.strip():
            raise ValueError('Action "%s" needs a non-empty "group".' % name)
        if not isinstance(cmd, list) or not cmd:
            raise ValueError('Action "%s" needs a non-empty "cmd" list.' % name)
        if not all(isinstance(part, str) and part for part in cmd):
            raise ValueError('Action "%s" has a non-string or empty argv item.' % name)

        if group not in groups:
            groups.append(group)

        input_spec = spec.get("input")
        if input_spec is not None:
            if not isinstance(input_spec, dict):
                raise ValueError('Action "%s": "input" must be a dict.' % name)
            if input_spec.get("target") not in ("stdin", "arg"):
                raise ValueError(
                    'Action "%s": input.target must be "stdin" or "arg".' % name
                )

        timeout = spec.get("timeout", DEFAULT_TIMEOUT)
        if not isinstance(timeout, (int, float)) or timeout <= 0:
            raise ValueError('Action "%s": timeout must be a positive number.' % name)

    return groups


def format_cmd(cmd):
    timestamp = time.strftime("%Y%m%d-%H%M%S")
    home = str(Path.home())
    app_dir = str(APP_DIR)
    return [
        str(part)
        .replace("{home}", home)
        .replace("{app}", app_dir)
        .replace("{state}", str(STATE_DIR))
        .replace("{ts}", timestamp)
        for part in cmd
    ]


def execute_action(spec, text):
    """Run one whitelisted argv list. Never uses a shell."""
    cmd = format_cmd(spec["cmd"])
    input_spec = spec.get("input")
    stdin_data = None

    if input_spec:
        if text is None or not text.strip():
            return {
                "ok": False,
                "message": "This action needs some text.",
                "output": None,
                "duration_ms": 0,
            }
        text = text[:MAX_TEXT_CHARS]
        if input_spec.get("kind") == "number":
            bounds = input_spec.get("range") or {}
            low = bounds.get("min", 0)
            high = bounds.get("max", 100)
            try:
                value = int(text.strip())
            except (TypeError, ValueError):
                return {
                    "ok": False,
                    "message": "Enter a whole number from %s to %s." % (low, high),
                    "output": None,
                    "duration_ms": 0,
                }
            if not isinstance(low, int) or not isinstance(high, int) or low > high:
                low, high = 0, 100
            if value < low or value > high:
                return {
                    "ok": False,
                    "message": "Choose a value from %d to %d." % (low, high),
                    "output": None,
                    "duration_ms": 0,
                }
            text = str(value)
        if input_spec.get("target") == "stdin":
            stdin_data = text
        else:
            cmd.append(text)

    timeout = spec.get("timeout", DEFAULT_TIMEOUT)
    started = time.monotonic()
    run_kwargs = {
        "stdout": subprocess.PIPE,
        "stderr": subprocess.PIPE,
        "stdin": subprocess.PIPE if stdin_data is not None else subprocess.DEVNULL,
        "text": True,
        "errors": "replace",
        "cwd": str(Path.home()),
        "env": action_env(),
        # Give each action its own process group so a timeout can kill any
        # children it spawned instead of leaving them running on the Mac.
        "start_new_session": True,
    }

    try:
        proc = subprocess.Popen(cmd, **run_kwargs)
        stdout_data, stderr_data = proc.communicate(
            input=stdin_data, timeout=timeout
        )
    except subprocess.TimeoutExpired:
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except (ProcessLookupError, PermissionError):
            try:
                proc.kill()
            except OSError:
                pass
        try:
            proc.communicate()
        except OSError:
            pass
        return {
            "ok": False,
            "message": "The action timed out on the Mac.",
            "output": None,
            "duration_ms": int((time.monotonic() - started) * 1000),
        }
    except FileNotFoundError as exc:
        log_detail("action command not found %s: %s" % (cmd[0], exc))
        return {
            "ok": False,
            "message": "That action is unavailable on this Mac.",
            "output": None,
            "duration_ms": int((time.monotonic() - started) * 1000),
        }
    except OSError as exc:
        log_detail("could not start %s: %s" % (cmd[0], exc))
        return {
            "ok": False,
            "message": "The action could not be started on the Mac.",
            "output": None,
            "duration_ms": int((time.monotonic() - started) * 1000),
        }

    elapsed = int((time.monotonic() - started) * 1000)

    if proc.returncode != 0:
        detail = (stderr_data or stdout_data or "").strip()
        log_detail(
            "action %s failed (status %d): %s"
            % (cmd[0], proc.returncode, clip(detail, 1000))
        )
        short = clip(detail, 160).replace("\n", " ").strip()
        msg = "The action failed on the Mac. Open MacSide → Server tab → Server output for details."
        if short:
            msg = "The action failed on the Mac: %s. See Server tab → Server output." % short
        return {
            "ok": False,
            "message": msg,
            "output": None,
            "duration_ms": elapsed,
        }

    output = None
    if spec.get("show_output"):
        output = clip((stdout_data or "").strip() or "(empty)", 4000)

    return {
        "ok": True,
        "message": spec.get("done") or "Done.",
        "output": output,
        "duration_ms": elapsed,
    }


def applescript_string(value):
    """Escape a Python string for use inside an AppleScript literal."""
    return (
        value.replace("\\", "\\\\")
        .replace('"', '\\"')
        .replace("\r\n", "\\n")
        .replace("\r", "\\n")
        .replace("\n", "\\n")
    )


def read_encrypted_command(payload):
    """Reassemble the phone's encrypted command. Returns (text, error)."""
    if payload.get("enc") != SECRET_SCHEME:
        return None, "An encrypted command is required."
    encrypted = payload.get("text")
    parts = encrypted if isinstance(encrypted, list) else [encrypted]
    if not parts or len(parts) > 64:
        return None, "Too many encrypted chunks."
    command_parts = []
    for part in parts:
        if not isinstance(part, str) or len(part) > MAX_TEXT_CHARS:
            return None, "Could not decrypt the command."
        value = decrypt_secret(part)
        if not value:
            return None, "Could not decrypt the command."
        command_parts.append(value)
    command = "".join(command_parts)
    if not command.strip() or "\x00" in command:
        return None, "Enter a non-empty command."
    try:
        size = len(command.encode("utf-8"))
    except UnicodeError:
        size = MAX_TERMINAL_BYTES + 1
    if size > MAX_TERMINAL_BYTES:
        return None, "Command is too long (4 KB max)."
    return command, None


def saved_command_filename(label):
    """Make a fresh, valid script filename from a phone-supplied label."""
    stem = re.sub(r"[^A-Za-z0-9 _.-]", "", label or "").strip(" .-_")[:36]
    stem = stem.replace(" ", "_") or "terminal_command"
    stamp = time.strftime("%Y%m%d_%H%M%S")
    base = stem + "_" + stamp
    if not valid_script_filename(base + ".sh"):
        base = "terminal_command_" + stamp
    candidate = base + ".sh"
    number = 2
    while (SCRIPT_DIR / candidate).exists():
        candidate = "%s_%d.sh" % (base, number)
        number += 1
    return candidate


def find_rex_binary():
    """Find Rex without relying on it being on PATH."""
    bundled = (
        Path.home()
        / "Library/Application Support/com.superlogical.rex/RexServer/Versions"
        / "Current/Rex Server.app/Contents/MacOS/rex"
    )
    if bundled.is_file() and os.access(str(bundled), os.X_OK):
        return str(bundled)
    return shutil.which("rex")


def rex_session_choices(binary):
    """Candidate Rex sessions: ours first, then the MacSide session, then any."""
    choices = []
    own = os.environ.get("REX_SESSION", "").strip()
    if own:
        choices.append(own)
    try:
        proc = subprocess.run(
            [binary, "ls", "--json"],
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            errors="replace",
            timeout=6,
            cwd=str(Path.home()),
            env=action_env(),
        )
        if proc.returncode == 0:
            data = json.loads(proc.stdout)
            for session in data.get("sessions", []):
                if (
                    session.get("label") == "MacSide"
                    and session.get("session_id") not in choices
                ):
                    choices.append(str(session["session_id"]))
    except (OSError, subprocess.TimeoutExpired, ValueError, TypeError):
        pass
    choices.append("")
    return choices


def _select_rex_session(binary, session_id):
    """Best effort: show the new tab in the Rex app."""
    if not session_id:
        return
    try:
        proc = subprocess.run(
            [binary, "client", "ls", "--json"],
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            errors="replace",
            timeout=6,
            cwd=str(Path.home()),
            env=action_env(),
        )
        if proc.returncode != 0:
            return
        for client in json.loads(proc.stdout).get("clients", []):
            info = client.get("info") or {}
            if (
                info.get("kind") == "app"
                and client.get("connection_state") == "connected"
                and client.get("client_id")
            ):
                subprocess.run(
                    [
                        binary,
                        "-C",
                        str(client["client_id"]),
                        "do",
                        "session.select",
                        "session_id=" + session_id,
                    ],
                    stdin=subprocess.DEVNULL,
                    capture_output=True,
                    text=True,
                    errors="replace",
                    timeout=6,
                    cwd=str(Path.home()),
                    env=action_env(),
                )
                return
    except (OSError, subprocess.TimeoutExpired, ValueError, AttributeError):
        pass


def _run_in_rex(binary, session_id, command, blank):
    """Open a new Rex tab (window) with the command; never use a shell string."""
    args = [
        binary,
        "run",
        "--keep-open",
        "--shell=none",
        "--label",
        "MacSide Terminal",
        "--json",
    ]
    if session_id:
        args.extend(["-s", session_id])
    if blank:
        inner = ["/bin/zsh", "-li"]
    else:
        inner = ["/bin/zsh", "-lic", command]
    args.extend(["--"])
    args.extend(inner)
    try:
        # Bring Rex forward so the new tab is visible.
        subprocess.run(
            ["/usr/bin/open", "-a", "Rex"],
            stdin=subprocess.DEVNULL,
            capture_output=True,
            timeout=5,
            env=action_env(),
        )
        proc = subprocess.run(
            args,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            errors="replace",
            timeout=12,
            cwd=str(Path.home()),
            env=action_env(),
        )
    except (OSError, subprocess.TimeoutExpired):
        return False
    if proc.returncode != 0:
        return False
    selected = session_id
    if not selected:
        try:
            selected = str(json.loads(proc.stdout).get("session_id") or "")
        except (ValueError, AttributeError):
            selected = ""
    _select_rex_session(binary, selected)
    return True


def _run_in_fallback_terminal(command, blank):
    """Ghostty -> kitty -> iTerm -> Terminal.app when Rex is unavailable."""
    home = str(Path.home())

    def launch(args):
        try:
            proc = subprocess.run(
                args,
                stdin=subprocess.DEVNULL,
                capture_output=True,
                text=True,
                errors="replace",
                timeout=12,
                cwd=home,
                env=action_env(),
            )
            return proc.returncode == 0
        except (OSError, subprocess.TimeoutExpired):
            return False

    def installed(name):
        return launch(["/usr/bin/open", "-Ra", name])

    if blank:
        if installed("Ghostty") and launch(
            ["/usr/bin/open", "-na", "Ghostty", "--args", "--working-directory=" + home]
        ):
            return {"ok": True, "message": "Opened a blank Ghostty window."}
        if installed("kitty") and launch(
            ["/usr/bin/open", "-na", "kitty", "--args", "-d", home]
        ):
            return {"ok": True, "message": "Opened a blank kitty window."}
        if installed("iTerm") and launch(["/usr/bin/open", "-a", "iTerm"]):
            return {"ok": True, "message": "Opened a blank iTerm window."}
        if launch(["/usr/bin/open", "-a", "Terminal"]):
            return {"ok": True, "message": "Opened a blank Terminal window."}
        return {"ok": False, "message": "Could not open a terminal on the Mac."}

    # Fallback terminals close when the child exits, so hand the shell back
    # after the command finishes. The extra shell uses a separate argv item;
    # nothing is ever interpolated into a shell string on the Mac.
    keep_open = command.rstrip() + "\nexec /bin/zsh -li"
    if installed("Ghostty") and launch(
        [
            "/usr/bin/open",
            "-na",
            "Ghostty",
            "--args",
            "--working-directory=" + home,
            "-e",
            "/bin/zsh",
            "-lic",
            keep_open,
        ]
    ):
        return {"ok": True, "message": "Opened in a new Ghostty window."}
    if installed("kitty") and launch(
        ["/usr/bin/open", "-na", "kitty", "--args", "--hold", "/bin/zsh", "-lic", keep_open]
    ):
        return {"ok": True, "message": "Opened in a new kitty window."}
    if installed("iTerm"):
        script = (
            'on run argv\n'
            'tell application "iTerm" to activate\n'
            'tell application "iTerm" to create window with default profile command (item 1 of argv)\n'
            'end run'
        )
        if launch(
            [
                "/usr/bin/osascript",
                "-e",
                script,
                "/bin/zsh -lic " + shlex.quote(keep_open),
            ]
        ):
            return {"ok": True, "message": "Opened in a new iTerm window."}
    script = (
        'tell application "Terminal"\n'
        "activate\n"
        'do script "%s"\n'
        "end tell" % applescript_string(command)
    )
    if launch(["/usr/bin/osascript", "-e", script]):
        return {"ok": True, "message": "Opened in a new Terminal window."}
    return {"ok": False, "message": "Could not open a terminal on the Mac."}


def run_in_terminal(command, blank=False):
    """Open a new Rex tab, or the best available terminal, on the Mac."""
    rex = find_rex_binary()
    if rex:
        for session_id in rex_session_choices(rex):
            if _run_in_rex(rex, session_id, command, blank):
                return {"ok": True, "message": "Opened a new tab in Rex."}
    return _run_in_fallback_terminal(command, blank)


def print_qr(url):
    qr = shutil.which("qrencode")
    if not qr:
        print("  (No QR code: qrencode is missing. Open the URL above on the phone,")
        print("   or run ./Brewfile with Homebrew to enable QR codes.)")
        return
    try:
        subprocess.run(
            [qr, "-t", "ANSIUTF8", "-m", "1", "-l", "M", url],
            check=False,
        )
    except OSError:
        pass


def write_qr_png(url):
    qr = shutil.which("qrencode")
    if not qr:
        return None
    try:
        STATE_DIR.mkdir(mode=0o700, parents=True, exist_ok=True)
        subprocess.run(
            [qr, "-o", str(QR_PNG), "-s", "10", "-m", "2", "-l", "M", url],
            check=False,
            capture_output=True,
        )
        if QR_PNG.exists():
            os.chmod(QR_PNG, 0o600)
            return QR_PNG
    except OSError:
        pass
    return None


def screenshot_path():
    """Return the staged screenshot path, but only if it is one of ours.

    The capture script writes a random filename and records it in a 0600
    marker. Never trust the marker blindly: the file must be a regular,
    non-symlink PNG inside the private state directory and owned by this user.
    """
    candidates = []
    try:
        raw = SHOT_MARKER.read_text(encoding="utf-8").strip()
    except OSError:
        raw = ""
    if raw:
        candidates.append(Path(raw))
    candidates.append(SHOT_FILE)
    state_dir = STATE_DIR.resolve()
    uid = os.getuid()
    for path in candidates:
        try:
            if path.is_symlink() or not path.is_file():
                continue
            resolved = path.resolve()
            if resolved.parent != state_dir:
                continue
            if not SHOT_FILE_RE.fullmatch(resolved.name):
                continue
            stat = resolved.stat()
            if stat.st_uid != uid or stat.st_size <= 0:
                continue
            os.chmod(resolved, 0o600)
            return resolved
        except OSError:
            continue
    return None


def screenshot_ready():
    return screenshot_path() is not None


def screenshot_copy_clipboard():
    """Put the staged PNG on the Mac clipboard. Fixed argv, no phone input."""
    shot = screenshot_path()
    if shot is None:
        return {"ok": False, "message": "Capture a screenshot first."}
    cmd = [
        "/usr/bin/osascript",
        "-e", "on run argv",
        "-e", "set p to item 1 of argv",
        "-e", "set the clipboard to (read (POSIX file p) as «class PNGf»)",
        "-e", "end run",
        str(shot),
    ]
    try:
        proc = subprocess.run(
            cmd,
            capture_output=True,
            text=True,
            errors="replace",
            timeout=10,
            stdin=subprocess.DEVNULL,
            cwd=str(Path.home()),
            env=action_env(),
        )
    except (OSError, subprocess.SubprocessError):
        return {"ok": False, "message": "Could not copy the image to the clipboard."}
    if proc.returncode != 0:
        detail = clip((proc.stderr or proc.stdout or "").strip(), 500)
        log_detail("screenshot clipboard copy failed: %s" % detail)
        return {"ok": False, "message": "Clipboard copy failed on the Mac."}
    return {"ok": True, "message": "Screenshot copied to the Mac clipboard."}


def screenshot_save_downloads():
    """Copy the staged PNG into ~/Downloads with a timestamped name."""
    shot = screenshot_path()
    if shot is None:
        return {"ok": False, "message": "Capture a screenshot first."}
    folder = Path.home() / "Downloads"
    stamp = time.strftime("%Y%m%d-%H%M%S")
    name = "MacSide-%s.png" % stamp
    target = folder / name
    suffix = 1
    while target.exists():
        name = "MacSide-%s-%d.png" % (stamp, suffix)
        target = folder / name
        suffix += 1
    try:
        folder.mkdir(mode=0o700, parents=True, exist_ok=True)
        shutil.copy2(str(shot), str(target))
        os.chmod(target, 0o600)
    except OSError as exc:
        log_detail("could not save screenshot to Downloads: %s" % exc)
        return {"ok": False, "message": "Could not save the screenshot to Downloads."}
    return {
        "ok": True,
        "message": "Saved to Downloads/%s" % name,
        "name": name,
        "path": str(target),
    }


def screenshot_delete():
    shot = screenshot_path()
    if shot is None:
        return {"ok": True, "message": "There is no saved screenshot to delete."}
    try:
        shot.unlink()
        if SHOT_MARKER.exists():
            SHOT_MARKER.unlink()
    except OSError as exc:
        log_detail("could not delete the screenshot: %s" % exc)
        return {"ok": False, "message": "Could not delete the screenshot."}
    return {"ok": True, "message": "Temporary screenshot deleted."}


def firewall_is_on():
    try:
        out = subprocess.run(
            ["/usr/libexec/ApplicationFirewall/socketfilterfw", "--getglobalstate"],
            capture_output=True,
            text=True,
            timeout=3,
            env=action_env(),
        ).stdout.lower()
        return "enabled" in out
    except (OSError, subprocess.SubprocessError):
        return False


def installed_app_names():
    """Return sorted app names from the usual macOS app folders."""
    names = set()
    for directory in APP_SEARCH_DIRS:
        try:
            for path in directory.glob("*.app"):
                if path.stem:
                    names.add(path.stem)
        except OSError:
            pass
    return sorted(names)


def app_exists(name):
    """Ask Launch Services whether an app exists, without launching it."""
    if not name or "\x00" in name:
        return False
    try:
        proc = subprocess.run(
            ["/usr/bin/open", "-Ra", name],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=3,
            env=action_env(),
        )
        return proc.returncode == 0
    except (OSError, subprocess.SubprocessError):
        return name in installed_app_names()


def fuzzy_app_matches(query):
    """Find installed apps matching a short or partial name."""
    query = (query or "").strip().lower()
    if not query:
        return []
    names = installed_app_names()
    exact = [name for name in names if name.lower() == query]
    if exact:
        return exact
    contains = [name for name in names if query in name.lower()]
    if contains:
        return contains
    words = query.split()
    return [name for name in names if all(word in name.lower() for word in words)]


def clean_custom_text(value, default, limit):
    """Return a safe trimmed string, the default, or None if invalid."""
    if value is None or value == "":
        return default
    if not isinstance(value, str):
        return None
    value = value.strip()
    if not value:
        return default
    if any(ord(char) < 32 for char in value):
        return None
    if len(value) > limit:
        return None
    return value


def custom_action_id(app):
    slug = re.sub(r"[^a-z0-9]+", "_", app.lower()).strip("_")
    return CUSTOM_ID_PREFIX + (slug or "app")


def is_website(value):
    """Return True if value is a URL or bare host meant to open in the browser."""
    if not isinstance(value, str) or any(ch.isspace() for ch in value):
        return False
    value = value.strip()
    if not value:
        return False
    explicit_scheme = "://" in value
    try:
        parsed = urlparse(value if explicit_scheme else "https://" + value)
    except ValueError:
        return False
    if parsed.scheme not in ("http", "https") or not parsed.netloc:
        return False
    host = parsed.hostname or ""
    if not host:
        return False
    if host == "localhost":
        return True
    # IPv4 addresses are valid LAN targets, including ones with a port.
    if re.fullmatch(r"\d{1,3}(?:\.\d{1,3}){3}", host):
        return all(0 <= int(part) <= 255 for part in host.split("."))
    # Dotted hostnames look like a website even without a scheme. Single-label
    # hosts (e.g. "nas") need an explicit http:// or https:// to disambiguate
    # them from an installed app name.
    if "." in host:
        return True
    return explicit_scheme


def normalize_custom_entry(entry, verify_app=False):
    """Validate one saved custom-app entry."""
    if not isinstance(entry, dict):
        return None
    app = clean_custom_text(entry.get("app"), None, MAX_APP_NAME_CHARS)
    if not app:
        return None
    if is_website(app):
        if verify_app:
            # URLs are not installed apps; accept them without launching open -Ra.
            pass
    elif verify_app and not app_exists(app):
        return None
    label = clean_custom_text(entry.get("label"), app, MAX_CUSTOM_LABEL_CHARS)
    group = clean_custom_text(entry.get("group"), "Apps", MAX_CUSTOM_GROUP_CHARS)
    icon = clean_custom_text(entry.get("icon"), "\U0001f680", MAX_CUSTOM_ICON_CHARS)
    if label is None or group is None or icon is None:
        return None
    return {"app": app, "label": label, "group": group, "icon": icon}


def load_custom_apps():
    """Load saved custom apps. Bad entries are skipped, never fatal."""
    if not CUSTOM_APPS_FILE.exists():
        return {}
    try:
        data = json.loads(CUSTOM_APPS_FILE.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}
    if not isinstance(data, dict):
        return {}
    result = {}
    for app_id, entry in data.items():
        if not isinstance(app_id, str) or not app_id.startswith(CUSTOM_ID_PREFIX):
            continue
        suffix = app_id[len(CUSTOM_ID_PREFIX):]
        if not re.fullmatch(r"[A-Za-z0-9_-]+", suffix):
            continue
        clean = normalize_custom_entry(entry)
        if clean:
            result[app_id] = clean
    return result


def save_custom_apps(data):
    """Atomically write custom apps with private permissions."""
    STATE_DIR.mkdir(mode=0o700, parents=True, exist_ok=True)
    try:
        os.chmod(STATE_DIR, 0o700)
    except OSError:
        pass
    tmp = CUSTOM_APPS_FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(data, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    os.chmod(tmp, 0o600)
    os.replace(tmp, CUSTOM_APPS_FILE)


def default_layout():
    """Fresh layout: default quick bar, nothing hidden, no custom order."""
    return {"order": [], "hidden": [], "pinned": list(DEFAULT_PINNED)}


def load_layout():
    """Load the saved phone-editable layout. Bad files fall back to defaults."""
    data = default_layout()
    if not LAYOUT_FILE.exists():
        return data
    try:
        saved = json.loads(LAYOUT_FILE.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return data
    if not isinstance(saved, dict):
        return data
    for key in ("order", "hidden", "pinned"):
        values = saved.get(key)
        if isinstance(values, list):
            data[key] = [value for value in values if isinstance(value, str)]
    return data


def save_layout(data):
    """Atomically write the layout with private permissions."""
    STATE_DIR.mkdir(mode=0o700, parents=True, exist_ok=True)
    try:
        os.chmod(STATE_DIR, 0o700)
    except OSError:
        pass
    tmp = LAYOUT_FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(data, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    os.chmod(tmp, 0o600)
    os.replace(tmp, LAYOUT_FILE)


_ui_prefs_cache = {"mtime": None, "data": None}
_ui_prefs_lock = threading.Lock()


def load_ui_prefs():
    """Read Mac-app-owned UI defaults, ignoring bad or stale values."""
    try:
        mtime = UI_FILE.stat().st_mtime_ns
    except OSError:
        mtime = None
    with _ui_prefs_lock:
        if _ui_prefs_cache["mtime"] == mtime and _ui_prefs_cache["data"] is not None:
            return dict(_ui_prefs_cache["data"])
    data = {}
    if mtime is not None:
        try:
            loaded = json.loads(UI_FILE.read_text(encoding="utf-8"))
            if isinstance(loaded, dict):
                data = loaded
        except (OSError, ValueError):
            pass
    theme = data.get("phone_theme")
    if not isinstance(theme, str) or theme not in PHONE_THEMES:
        theme = DEFAULT_PHONE_THEME
    result = {"phone_theme": theme}
    with _ui_prefs_lock:
        _ui_prefs_cache["mtime"] = mtime
        _ui_prefs_cache["data"] = result
    return dict(result)


def load_activity():
    """Return recent, sanitized activity entries. Never include input text."""
    if not ACTIVITY_FILE.exists():
        return []
    try:
        loaded = json.loads(ACTIVITY_FILE.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return []
    if not isinstance(loaded, list):
        return []
    result = []
    for item in loaded[-MAX_ACTIVITY_ENTRIES:]:
        if not isinstance(item, dict):
            continue
        result.append(
            {
                "at": int(item.get("at") or 0),
                "device": clip(str(item.get("device") or "Unknown"), 60),
                "name": clip(str(item.get("name") or "Action"), 80),
                "kind": "scene" if item.get("kind") == "scene" else "action",
                "ok": bool(item.get("ok", True)),
                "duration_ms": int(item.get("duration_ms") or 0),
            }
        )
    return result


def save_activity(entries):
    """Atomically write the capped activity log with private permissions."""
    STATE_DIR.mkdir(mode=0o700, parents=True, exist_ok=True)
    try:
        os.chmod(STATE_DIR, 0o700)
    except OSError:
        pass
    cleaned = entries[-MAX_ACTIVITY_ENTRIES:]
    tmp = ACTIVITY_FILE.with_suffix(".tmp")
    tmp.write_text(
        json.dumps(cleaned, indent=2, sort_keys=True, ensure_ascii=False) + "\n",
        encoding="utf-8",
    )
    os.chmod(tmp, 0o600)
    os.replace(tmp, ACTIVITY_FILE)


def load_clips():
    """Return saved phone clips, newest first. Text is never written to the log."""
    if not CLIPBOARD_FILE.exists():
        return []
    try:
        loaded = json.loads(CLIPBOARD_FILE.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return []
    if not isinstance(loaded, list):
        return []
    result = []
    for item in loaded[:MAX_CLIPS]:
        if not isinstance(item, dict):
            continue
        text = clip(str(item.get("text") or ""), MAX_CLIP_CHARS).strip()
        if not text:
            continue
        result.append(
            {
                "id": clip(str(item.get("id") or ""), 40),
                "text": text,
                "at": int(item.get("at") or 0),
            }
        )
    return result


def save_clips(entries):
    """Atomically write the capped clip list with private permissions."""
    STATE_DIR.mkdir(mode=0o700, parents=True, exist_ok=True)
    try:
        os.chmod(STATE_DIR, 0o700)
    except OSError:
        pass
    tmp = CLIPBOARD_FILE.with_suffix(".tmp")
    tmp.write_text(
        json.dumps(entries[:MAX_CLIPS], indent=2, sort_keys=True, ensure_ascii=False)
        + "\n",
        encoding="utf-8",
    )
    os.chmod(tmp, 0o600)
    os.replace(tmp, CLIPBOARD_FILE)


def load_custom_scenes():
    """Return phone-made scenes, sanitized. Steps are stored as action names."""
    if not CUSTOM_SCENES_FILE.exists():
        return []
    try:
        loaded = json.loads(CUSTOM_SCENES_FILE.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return []
    if not isinstance(loaded, list):
        return []
    result = []
    for item in loaded[:MAX_CUSTOM_SCENES]:
        if not isinstance(item, dict):
            continue
        name = clip(str(item.get("name") or ""), 40)
        if not re.fullmatch(r"[a-z0-9_-]{1,40}", name):
            continue
        steps = item.get("steps")
        if not isinstance(steps, list):
            continue
        clean_steps = []
        for step in steps:
            step_name = clip(str(step), 60)
            if (
                step_name
                and step_name not in clean_steps
                and step_name not in ADMIN_ACTIONS
                and step_name != "reload_scripts"
            ):
                clean_steps.append(step_name)
        if not clean_steps:
            continue
        result.append(
            {
                "name": name,
                "label": clip(str(item.get("label") or name), 48),
                "group": "Scenes",
                "icon": clip(str(item.get("icon") or ""), 8) or "\u2728",
                "note": clip(str(item.get("note") or ""), 160),
                "steps": clean_steps[:MAX_SCENE_STEPS],
                "confirm": True,
                "done": "Custom scene finished.",
            }
        )
    return result


def save_custom_scenes(entries):
    """Atomically write phone-made scenes with private permissions."""
    STATE_DIR.mkdir(mode=0o700, parents=True, exist_ok=True)
    try:
        os.chmod(STATE_DIR, 0o700)
    except OSError:
        pass
    tmp = CUSTOM_SCENES_FILE.with_suffix(".tmp")
    tmp.write_text(
        json.dumps(
            entries[:MAX_CUSTOM_SCENES],
            indent=2,
            sort_keys=True,
            ensure_ascii=False,
        )
        + "\n",
        encoding="utf-8",
    )
    os.chmod(tmp, 0o600)
    os.replace(tmp, CUSTOM_SCENES_FILE)


def all_scenes():
    """Built-in scenes plus validated phone-made scenes."""
    scenes = dict(SCENES)
    for entry in load_custom_scenes():
        scenes[entry["name"]] = entry
    return scenes


def backup_payload():
    """User-created content only. Never includes the token, approvals, or log."""
    scripts = []
    for item in list_scripts():
        meta = {}
        for key in BACKUP_META_KEYS:
            if key in item:
                meta[key] = item[key]
        scripts.append(
            {"filename": item["name"], "content": item["content"], "meta": meta}
        )
    payload = {
        "format": BACKUP_FORMAT,
        "saved_at": int(time.time()),
        "layout": load_layout(),
        "custom_apps": load_custom_apps(),
        "custom_scenes": load_custom_scenes(),
        "clips": load_clips(),
        "scripts": scripts,
    }
    return sign_backup(payload)


def backup_key():
    """Return this Mac's private backup-signing key, creating it on first use."""
    try:
        raw = BACKUP_KEY_FILE.read_text(encoding="utf-8").strip()
        if BACKUP_SIG_RE.fullmatch(raw):
            return bytes.fromhex(raw)
    except OSError:
        pass
    _private_dir(STATE_DIR)
    key = secrets.token_hex(32)
    tmp = BACKUP_KEY_FILE.with_suffix(".tmp")
    tmp.write_text(key + "\n", encoding="utf-8")
    os.chmod(tmp, 0o600)
    os.replace(tmp, BACKUP_KEY_FILE)
    return bytes.fromhex(key)


def backup_signature_bytes(payload):
    body = {key: value for key, value in payload.items() if key != "sig"}
    return json.dumps(
        body, sort_keys=True, separators=(",", ":"), ensure_ascii=False
    ).encode("utf-8")


def sign_backup(payload):
    """Attach an HMAC so an edited backup file can be detected on restore."""
    payload = dict(payload)
    payload.pop("sig", None)
    digest = hmac.new(
        backup_key(), backup_signature_bytes(payload), hashlib.sha256
    ).hexdigest()
    payload["sig"] = digest
    return payload


def backup_signature_ok(payload):
    if not isinstance(payload, dict):
        return False
    signature = payload.get("sig")
    if not isinstance(signature, str) or not BACKUP_SIG_RE.fullmatch(signature):
        return False
    try:
        expected = hmac.new(
            backup_key(), backup_signature_bytes(payload), hashlib.sha256
        ).hexdigest()
    except OSError:
        return False
    return hmac.compare_digest(signature, expected)


def _write_private_json(path, payload):
    MACSIDE_HOME.mkdir(mode=0o700, parents=True, exist_ok=True)
    try:
        os.chmod(MACSIDE_HOME, 0o700)
    except OSError:
        pass
    tmp = path.with_suffix(".tmp")
    tmp.write_text(
        json.dumps(payload, indent=2, sort_keys=True, ensure_ascii=False) + "\n",
        encoding="utf-8",
    )
    os.chmod(tmp, 0o600)
    os.replace(tmp, path)


def prune_backup_history():
    """Keep the newest few snapshots, oldest first by timestamp filename."""
    try:
        names = sorted(
            path.name for path in BACKUP_HISTORY_DIR.iterdir()
            if path.is_file() and BACKUP_NAME_RE.fullmatch(path.name)
        )
    except OSError:
        return
    for name in names[:-MAX_BACKUP_HISTORY]:
        try:
            (BACKUP_HISTORY_DIR / name).unlink()
        except OSError:
            pass


# How long a burst of mutations waits before one snapshot is written.
_SNAPSHOT_DEBOUNCE = 1.5


def write_auto_backup():
    """Snapshot content on every change, keeping a short restore history."""
    payload = backup_payload()
    try:
        if BACKUP_FILE.exists():
            raw = BACKUP_FILE.read_text(encoding="utf-8")
            BACKUP_HISTORY_DIR.mkdir(mode=0o700, parents=True, exist_ok=True)
            try:
                os.chmod(BACKUP_HISTORY_DIR, 0o700)
            except OSError:
                pass
            path = BACKUP_HISTORY_DIR / ("%020d.json" % time.time_ns())
            path.write_text(raw, encoding="utf-8")
            os.chmod(path, 0o600)
    except (OSError, ValueError, TypeError):
        pass
    _write_private_json(BACKUP_FILE, payload)
    prune_backup_history()
    return payload["saved_at"]


def normalize_backup_payload(payload, require_signature=True):
    """Validate imported data strictly. Returns (clean, error)."""
    if not isinstance(payload, dict) or payload.get("format") != BACKUP_FORMAT:
        return None, "That file is not a MacSide backup."
    if require_signature and not backup_signature_ok(payload):
        return None, (
            "This backup is not signed by this Mac. Download a fresh backup "
            "here and try that file instead."
        )
    required = ("layout", "custom_apps", "custom_scenes", "clips", "scripts")
    if any(key not in payload for key in required):
        return None, "That backup file is incomplete."
    clean = {
        "layout": {}, "custom_apps": {}, "custom_scenes": [], "clips": [], "scripts": []
    }
    layout = payload.get("layout")
    if isinstance(layout, dict):
        for key in ("order", "hidden", "pinned"):
            values = layout.get(key)
            if isinstance(values, list):
                clean["layout"][key] = [
                    value[:80] for value in values if isinstance(value, str)
                ]
    apps = payload.get("custom_apps")
    if isinstance(apps, dict):
        for app_id, entry in apps.items():
            if not isinstance(app_id, str) or not app_id.startswith(CUSTOM_ID_PREFIX):
                continue
            normalized = normalize_custom_entry(entry, verify_app=False)
            if normalized:
                clean["custom_apps"][app_id] = normalized
    scenes = payload.get("custom_scenes")
    if isinstance(scenes, list):
        clean["custom_scenes"] = [
            entry for entry in scenes[:MAX_CUSTOM_SCENES] if isinstance(entry, dict)
        ]
    clips_data = payload.get("clips")
    if isinstance(clips_data, list):
        for item in clips_data[:MAX_CLIPS]:
            if not isinstance(item, dict):
                continue
            text = clip(str(item.get("text") or ""), MAX_CLIP_CHARS).strip()
            if not text:
                continue
            try:
                at = int(item.get("at") or 0)
            except (TypeError, ValueError):
                at = 0
            clean["clips"].append(
                {
                    "id": clip(str(item.get("id") or secrets.token_hex(6)), 40),
                    "text": text,
                    "at": at,
                }
            )
    scripts = payload.get("scripts")
    if isinstance(scripts, list):
        seen = set()
        for item in scripts[:MAX_BACKUP_SCRIPTS]:
            if not isinstance(item, dict):
                continue
            filename, content = item.get("filename"), item.get("content")
            if not valid_script_filename(filename) or filename in seen:
                continue
            if not isinstance(content, str):
                continue
            if len(content.encode("utf-8", "ignore")) > MAX_SCRIPT_BYTES:
                continue
            content, error = validate_script_content(filename, content)
            if error:
                continue
            seen.add(filename)
            clean["scripts"].append(
                {
                    "filename": filename,
                    "content": content,
                    "meta": item.get("meta") if isinstance(item.get("meta"), dict) else {},
                }
            )
    return clean, None


def read_auto_backup(name=None):
    """Read and validate an on-Mac snapshot for restore."""
    if name is not None:
        if not isinstance(name, str) or not BACKUP_NAME_RE.fullmatch(name):
            return None
        path = BACKUP_HISTORY_DIR / name
    else:
        path = BACKUP_FILE
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None
    clean, error = normalize_backup_payload(data, require_signature=False)
    return clean if not error else None


def list_auto_backups():
    """Available history snapshots, newest first, with Unix timestamps."""
    result = []
    try:
        paths = [
            path for path in BACKUP_HISTORY_DIR.iterdir()
            if path.is_file() and BACKUP_NAME_RE.fullmatch(path.name)
        ]
    except OSError:
        return result
    for path in sorted(paths, key=lambda item: item.name, reverse=True):
        result.append(
            {"name": path.name, "at": int(path.name[:-5]) // 1000000000}
        )
    return result[:MAX_BACKUP_HISTORY]


def sanitize_custom_scene(payload, actions):
    """Validate a phone-made scene. Returns (entry, error), never a shell path."""
    if not isinstance(payload, dict):
        return None, "Send the scene as a JSON object."
    name = clip(str(payload.get("name") or ""), 40)
    if not re.fullmatch(r"[a-z0-9_-]{1,40}", name):
        return None, "Use a short name with letters, numbers, - or _."
    if name in SCENES:
        return None, "That name belongs to a built-in scene."
    label = clip(str(payload.get("label") or ""), 48).strip()
    if not label:
        return None, "Give the scene a label."
    raw_steps = payload.get("steps")
    if not isinstance(raw_steps, list) or not raw_steps:
        return None, "Pick at least one button."
    steps = []
    for raw in raw_steps:
        step = clip(str(raw), 60)
        if step and step not in steps:
            steps.append(step)
    steps = steps[:MAX_SCENE_STEPS]
    for step in steps:
        spec = actions.get(step)
        if not spec or spec.get("input") or step in CUSTOM_SCENE_DENY:
            return None, "One of those buttons cannot go in a scene."
    return {
        "name": name,
        "label": label,
        "group": "Scenes",
        "icon": clip(str(payload.get("icon") or ""), 8) or "\u2728",
        "note": clip(str(payload.get("note") or ""), 160),
        "steps": steps,
        "confirm": True,
        "done": "Custom scene finished.",
    }, None


def normalize_layout(data, known_names):
    """Drop unknown and duplicate names from a saved layout."""
    result = {"order": [], "hidden": [], "pinned": []}
    if not isinstance(data, dict):
        data = {}
    for key in ("order", "hidden", "pinned"):
        values = data.get(key)
        if not isinstance(values, list):
            continue
        seen = set()
        for value in values:
            if not isinstance(value, str) or value not in known_names or value in seen:
                continue
            seen.add(value)
            result[key].append(value)
    return result


def device_expired(entry, now=None):
    """True when an optional device lifetime has run out."""
    if DEVICE_TTL_SECONDS <= 0:
        return False
    if not isinstance(entry, dict):
        return False
    if now is None:
        now = int(time.time())
    try:
        seen = int(entry.get("last_seen") or entry.get("at") or 0)
    except (TypeError, ValueError):
        seen = 0
    return seen > 0 and now - seen > DEVICE_TTL_SECONDS


def normalized_device_status(entry):
    """Single source of truth for an approved entry's permission.

    An explicit valid "status" wins; a legacy "role": "admin" (written by
    the old /devices/role endpoint, which load_devices used to drop) still
    maps to admin; anything else is trusted. Never validates pending
    entries — callers check the bucket first.
    """
    if not isinstance(entry, dict):
        return "trusted"
    status = entry.get("status")
    if status in DEVICE_STATUSES:
        return status
    if entry.get("role") == "admin":
        return "admin"
    return "trusted"


def load_devices():
    """Load paired devices. Bad entries are skipped, never fatal."""
    data = {"pending": {}, "approved": {}}
    if not DEVICES_FILE.exists():
        return data
    try:
        loaded = json.loads(DEVICES_FILE.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return data
    if not isinstance(loaded, dict):
        return data
    now = int(time.time())
    for bucket in ("pending", "approved"):
        values = loaded.get(bucket)
        if not isinstance(values, dict):
            continue
        for secret, entry in values.items():
            if not isinstance(secret, str) or not DEVICE_SECRET_RE.fullmatch(secret):
                continue
            if not isinstance(entry, dict):
                continue
            name = clean_custom_text(
                entry.get("name"), "Unnamed device", MAX_DEVICE_NAME_CHARS
            )
            if name is None:
                name = "Unnamed device"
            try:
                at = int(entry.get("at", 0))
            except (TypeError, ValueError):
                at = 0
            try:
                last_seen = int(entry.get("last_seen") or at)
            except (TypeError, ValueError):
                last_seen = at
            # Pending entries carry no rights whatever their stored status
            # says (device_status() returns "pending" by bucket); approved
            # entries are normalized so status/role survive a reload and a
            # hand-edited bogus status cannot mint privileges.
            status = (
                normalized_device_status(entry)
                if bucket == "approved"
                else "trusted"
            )
            clean = {
                "name": name,
                "at": at,
                "last_seen": last_seen,
                "status": status,
                "role": "admin" if status == "admin" else "device",
            }
            if device_expired(clean, now):
                continue
            data[bucket][secret] = clean
    return data


def save_devices(data):
    """Atomically write paired devices with private permissions."""
    STATE_DIR.mkdir(mode=0o700, parents=True, exist_ok=True)
    try:
        os.chmod(STATE_DIR, 0o700)
    except OSError:
        pass
    tmp = DEVICES_FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(data, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    os.chmod(tmp, 0o600)
    os.replace(tmp, DEVICES_FILE)


def mask_secret(secret):
    """Short display form; never print a full device secret to the terminal."""
    return "%s...%s" % (secret[:4], secret[-4:])


_pair_code_lock = threading.Lock()
_pair_code = {"value": "", "expires": 0.0}


def current_pair_code():
    """Return the current short-lived QR code, rotating it when expired."""
    now = time.time()
    with _pair_code_lock:
        if _pair_code["value"] and now < _pair_code["expires"]:
            return _pair_code["value"]
        value = PAIR_CODE_PREFIX + secrets.token_urlsafe(24)
        _pair_code["value"] = value
        _pair_code["expires"] = now + PAIR_CODE_TTL
        try:
            STATE_DIR.mkdir(mode=0o700, parents=True, exist_ok=True)
            try:
                os.chmod(STATE_DIR, 0o700)
            except OSError:
                pass
            tmp = PAIR_CODE_FILE.with_suffix(".tmp")
            tmp.write_text(value + "\n", encoding="utf-8")
            os.chmod(tmp, 0o600)
            os.replace(tmp, PAIR_CODE_FILE)
        except OSError:
            pass
        return value


def pair_code_ok(value):
    """Constant-time check for an unexpired QR pairing code."""
    if not isinstance(value, str) or not value.startswith(PAIR_CODE_PREFIX):
        return False
    now = time.time()
    with _pair_code_lock:
        candidate = _pair_code["value"]
        expires = _pair_code["expires"]
    if not candidate or now >= expires:
        return False
    return hmac.compare_digest(value.encode("utf-8"), candidate.encode("utf-8"))


def is_pair_code(value):
    return isinstance(value, str) and value.startswith(PAIR_CODE_PREFIX)


def _notifications_disabled():
    """True when MACSIDE_DISABLE_NOTIFICATIONS=1 (tests set this).

    The test suite posts real /file uploads to an in-process server; without
    this switch each test run banners "File received" on the host Mac.
    """
    return os.environ.get("MACSIDE_DISABLE_NOTIFICATIONS", "").strip() == "1"


def notify_pair_request(name, secret):
    """Terminal launches have no app watcher, so ask via a Mac notification.

    The native app sets MACSIDE_STATE_DIR and shows its own Approve/Deny alert,
    so skip the duplicate banner there. Best-effort only: never fail the request.
    """
    if os.environ.get("MACSIDE_STATE_DIR", "").strip() or _notifications_disabled():
        return
    message = "%s wants to connect (%s). Approve it in MacSide." % (
        name,
        mask_secret(secret),
    )
    try:
        subprocess.Popen(
            [
                "/usr/bin/osascript",
                "-e",
                "on run argv",
                "-e",
                'display notification (item 1 of argv) with title "MacSide pairing request"',
                "-e",
                "end run",
                message,
            ],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
    except Exception:
        pass


def custom_app_action(entry):
    """Turn a stored app entry into a fixed, whitelist-safe action."""
    app = entry["app"]
    if is_website(app):
        return {
            "label": entry["label"],
            "group": entry["group"],
            "icon": entry["icon"],
            "cmd": ["/bin/zsh", "{app}/scripts/open-url.sh", app],
            "done": "Opened %s." % entry["label"],
            "note": "Opens %s in your default browser (https, then http)." % app,
        }
    return {
        "label": entry["label"],
        "group": entry["group"],
        "icon": entry["icon"],
        "cmd": ["/usr/bin/open", "-a", app],
        "done": "Opened %s." % entry["label"],
        "note": "Opens the installed app %s on the Mac." % app,
    }


def merge_custom_actions(base_actions, custom_apps):
    result = dict(base_actions)
    for app_id, entry in custom_apps.items():
        if app_id not in base_actions:
            result[app_id] = custom_app_action(entry)
    return result


# Phone-supplied filenames go straight through this regex. No path separator,
# no leading dot, and a mandatory .sh/.py suffix mean there is no traversal.
SCRIPT_FILE_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9 _.-]{0,63}\.(?:sh|py)$")


def valid_script_filename(name):
    return (
        isinstance(name, str)
        and bool(SCRIPT_FILE_RE.fullmatch(name))
        and ".." not in name
    )


def clean_script_meta(entry):
    """Sanitize phone-supplied button metadata for a script."""
    entry = entry if isinstance(entry, dict) else {}

    def text(key, default, limit, collapse=False):
        value = entry.get(key)
        if not isinstance(value, str):
            return default
        value = " ".join(value.split()) if collapse else value.strip()
        return value[:limit] or default

    timeout = entry.get("timeout")
    if isinstance(timeout, str) and timeout.strip().isdigit():
        # HTML number inputs submit text.
        timeout = int(timeout.strip())
    if (
        isinstance(timeout, bool)
        or not isinstance(timeout, (int, float))
        or not 1 <= timeout <= 300
    ):
        timeout = 60
    return {
        "label": text("label", "", MAX_CUSTOM_LABEL_CHARS, True),
        "group": text("group", "Scripts", MAX_CUSTOM_GROUP_CHARS, True),
        "icon": text("icon", "\u26a1\ufe0f", MAX_CUSTOM_ICON_CHARS, True),
        "note": text("note", "", 300),
        "timeout": int(timeout),
        "confirm": bool(entry.get("confirm", False)),
    }


def script_meta_for(filename, entry):
    """Effective button metadata, filling in friendly defaults."""
    meta = clean_script_meta(entry)
    if not meta["label"]:
        stem = Path(filename).stem.replace("_", " ").replace("-", " ")
        meta["label"] = (stem[:1].upper() + stem[1:])[:MAX_CUSTOM_LABEL_CHARS]
    if not meta["note"]:
        meta["note"] = "Runs your script %s from ~/.macside/scripts." % filename
    return meta


def load_script_config():
    try:
        loaded = json.loads(SCRIPT_CONFIG.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}
    return loaded if isinstance(loaded, dict) else {}


def save_script_config(config):
    _private_dir(SCRIPT_DIR)
    tmp = SCRIPT_CONFIG.with_suffix(".tmp")
    tmp.write_text(
        json.dumps(config, indent=2, sort_keys=True) + "\n", encoding="utf-8"
    )
    os.chmod(tmp, 0o600)
    os.replace(tmp, SCRIPT_CONFIG)


def save_script_file(filename, content):
    """Write one script atomically; never follow an existing symlink."""
    _private_dir(SCRIPT_DIR)
    path = SCRIPT_DIR / filename
    if path.is_symlink():
        raise ValueError("Refusing to overwrite a symbolic link.")
    tmp = SCRIPT_DIR / (filename + ".tmp")
    tmp.write_text(content, encoding="utf-8")
    os.chmod(tmp, 0o600)
    os.replace(tmp, path)


def script_hash(content):
    return hashlib.sha256(content.encode("utf-8")).hexdigest()


def validate_script_content(filename, content):
    """Check a phone-supplied script before it is written. Returns (text, error)."""
    if not isinstance(content, str) or not content.strip():
        return None, "The script is empty."
    if content.startswith("\ufeff"):
        content = content[1:]
    if "\x00" in content:
        return None, "The script contains a NUL byte."
    if any(ord(ch) < 32 and ch not in "\n\t\r" for ch in content):
        return None, "The script contains unsupported control characters."
    try:
        content.encode("utf-8")
    except UnicodeError:
        return None, "The script is not valid UTF-8 text."
    lines = content.splitlines()
    if lines and lines[0].startswith("#!"):
        parts = lines[0][2:].strip().split()
        interpreter = ""
        if parts:
            interpreter = parts[0].rsplit("/", 1)[-1]
            if interpreter == "env" and len(parts) > 1:
                interpreter = parts[1].rsplit("/", 1)[-1]
        allowed = (
            {"python3", "python"} if filename.endswith(".py")
            else {"zsh", "bash", "sh"}
        )
        if interpreter not in allowed:
            return None, (
                "The shebang must name %s for a %s file."
                % (" or ".join(sorted(allowed)), filename.rsplit(".", 1)[-1])
            )
    if filename.endswith(".py"):
        try:
            compile(content, filename, "exec")
        except SyntaxError as exc:
            return None, "Python syntax error on line %s." % (exc.lineno or "?")
    return content, None


def script_file_hash(path):
    try:
        return hashlib.sha256(path.read_bytes()).hexdigest()
    except OSError:
        return ""


def load_script_approvals():
    try:
        loaded = json.loads(SCRIPT_APPROVALS.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}
    if not isinstance(loaded, dict):
        return {}
    result = {}
    for name, digest in loaded.items():
        if (
            valid_script_filename(name)
            and isinstance(digest, str)
            and SCRIPT_HASH_RE.fullmatch(digest)
        ):
            result[name] = digest
    return result


def save_script_approvals(approvals):
    try:
        _private_dir(STATE_DIR)
        tmp = SCRIPT_APPROVALS.with_suffix(".tmp")
        tmp.write_text(
            json.dumps(approvals, indent=2, sort_keys=True) + "\n",
            encoding="utf-8",
        )
        os.chmod(tmp, 0o600)
        os.replace(tmp, SCRIPT_APPROVALS)
    except OSError as exc:
        log_detail("could not save script approvals: %s" % exc)


def ensure_script_approvals():
    """First run: trust scripts already in the folder, then pin their hashes."""
    if SCRIPT_APPROVALS.exists():
        return load_script_approvals()
    approvals = {}
    try:
        for path in SCRIPT_DIR.iterdir():
            if path.is_file() and not path.is_symlink() and valid_script_filename(path.name):
                digest = script_file_hash(path)
                if digest:
                    approvals[path.name] = digest
    except OSError:
        pass
    save_script_approvals(approvals)
    return approvals


def approve_script(filename, content=None):
    """Record the current (or just-written) content as runnable."""
    if content is None:
        try:
            content = (SCRIPT_DIR / filename).read_text(encoding="utf-8")
        except (OSError, UnicodeDecodeError):
            return False
    approvals = load_script_approvals()
    approvals[filename] = script_hash(content)
    save_script_approvals(approvals)
    return True


def forget_script(filename):
    approvals = load_script_approvals()
    if filename in approvals:
        approvals.pop(filename)
        save_script_approvals(approvals)


def script_action_name(filename, used):
    slug = re.sub(r"[^a-z0-9]+", "_", Path(filename).stem.lower()).strip("_")
    name = "script_" + (slug or "script")
    if name in used or name in ACTIONS:
        name = name + "_" + hashlib.sha1(filename.encode("utf-8")).hexdigest()[:6]
    return name


def list_scripts():
    """Scripts in the folder with their contents and approval state."""
    config = load_script_config()
    approvals = load_script_approvals()
    try:
        paths = sorted(SCRIPT_DIR.iterdir())
    except OSError:
        return []
    result = []
    used = set()
    for path in paths:
        if (
            not path.is_file()
            or path.is_symlink()
            or not valid_script_filename(path.name)
        ):
            continue
        try:
            content = path.read_text(encoding="utf-8")
        except (OSError, UnicodeDecodeError):
            continue
        digest = script_file_hash(path)
        approved = bool(digest) and approvals.get(path.name) == digest
        name = script_action_name(path.name, used)
        used.add(name)
        item = script_meta_for(path.name, config.get(path.name))
        item.update(
            {
                "name": path.name,
                "action": name,
                "content": content,
                "approved": approved,
            }
        )
        result.append(item)
    return result


def script_signature():
    """Cheap change detector for the user's script folder."""
    try:
        return tuple(sorted(
            (path.name, path.stat().st_mtime_ns)
            for path in SCRIPT_DIR.iterdir() if path.is_file()
        ))
    except OSError:
        return ()


def load_custom_scripts():
    """Turn trusted scripts in ~/.macside/scripts into fixed whitelist actions.

    The phone never supplies a path or any script text: it only gets a button
    whose argv was built here from a filename that already exists on the Mac.
    """
    actions = {}
    try:
        _private_dir(SCRIPT_DIR)
        paths = sorted(
            path for path in SCRIPT_DIR.iterdir()
            if path.is_file() and not path.is_symlink()
            and valid_script_filename(path.name)
        )
    except OSError:
        return actions

    config = load_script_config()
    approvals = load_script_approvals()
    used = set()
    for path in paths:
        digest = script_file_hash(path)
        if not digest or approvals.get(path.name) != digest:
            # Edited outside the panel or never approved. It stays listed but
            # is not exposed as a runnable button until the Mac admin approves.
            continue
        name = script_action_name(path.name, used)
        used.add(name)
        meta = script_meta_for(path.name, config.get(path.name))
        if path.suffix.lower() == ".py":
            cmd = ["/usr/bin/python3", str(path)]
        else:
            cmd = ["/bin/zsh", str(path)]
        actions[name] = {
            "label": meta["label"],
            "group": meta["group"],
            "icon": meta["icon"],
            "cmd": cmd,
            "confirm": meta["confirm"],
            "note": meta["note"],
            "timeout": meta["timeout"],
            "done": "Ran %s." % meta["label"],
        }
    return actions


def _cached_snapshot(state, lock, gate, ttl, build):
    """Return a cached snapshot, refreshing it at most once at a time.

    `state` is a dict with "at" (monotonic time) and "data". The phone polls
    faster than some of these TTLs, so a thread that finds a stale snapshot
    while another thread is already rebuilding it gets the previous value back
    instead of spawning a second set of commands (thundering herd with several
    phones connected).
    """
    with lock:
        cached = state["data"]
        if cached is not None and time.monotonic() - state["at"] < ttl:
            return cached
    if not gate.acquire(blocking=False):
        with lock:
            cached = state["data"]
        if cached is not None:
            return cached
        # First refresh ever: wait for the thread that is already doing it.
        gate.acquire()
    try:
        with lock:
            cached = state["data"]
            if cached is not None and time.monotonic() - state["at"] < ttl:
                return cached
        data = build()
        with lock:
            state["at"] = time.monotonic()
            state["data"] = data
        return data
    finally:
        gate.release()


# The phone polls /status every 3 s (panel.js), so a TTL shorter than that
# means the cache is always stale on arrival and never saves a single command.
_STATUS_TTL = 4.0
_status_cache = {"at": 0.0, "data": None}
_status_lock = threading.Lock()
_status_gate = threading.Lock()

# "Ping phone" is best-effort: the phone only sees it while the panel is open
# and polling /status. The latest ping is advertised for a short window so a
# phone that reconnects right after the tap still rings, then it goes quiet.
_PING_TTL = 20.0
_phone_ping = {"id": 0, "message": "", "at": 0.0}
_phone_ping_lock = threading.Lock()


def send_phone_ping(message=""):
    """Queue a short ring/toast for the next phone /status poll."""
    with _phone_ping_lock:
        _phone_ping["id"] += 1
        _phone_ping["message"] = clip(str(message or "").strip(), 80)
        _phone_ping["at"] = time.time()
        return dict(_phone_ping)


def phone_ping_state():
    """Return the latest ping id and whether it is still fresh enough to ring."""
    with _phone_ping_lock:
        active = bool(
            _phone_ping["id"]
            and (time.time() - _phone_ping["at"]) <= _PING_TTL
        )
        return {
            "id": _phone_ping["id"],
            "message": _phone_ping["message"],
            "active": active,
        }


def short_output(cmd, timeout=2):
    """Run a fixed read-only command; return stdout or None on any failure."""
    try:
        proc = subprocess.run(
            cmd,
            capture_output=True,
            text=True,
            errors="replace",
            timeout=timeout,
            stdin=subprocess.DEVNULL,
            cwd=str(Path.home()),
            env=action_env(),
        )
    except (OSError, subprocess.SubprocessError):
        return None
    if proc.returncode != 0:
        return None
    return proc.stdout or ""


_transfer_lock = threading.Lock()
_transfer = None


def _transfer_dir():
    TRANSFER_DIR.mkdir(parents=True, exist_ok=True)
    return TRANSFER_DIR


def _transfer_public(transfer):
    if not transfer:
        return None
    return {
        "ok": True,
        "token": transfer["token"],
        "name": transfer["name"],
        "size": transfer["size"],
        "kind": transfer.get("kind", "file"),
        "created_at": transfer["created_at"],
        "expires_at": transfer["expires_at"],
    }


def _transfer_clear_locked():
    global _transfer
    if not _transfer:
        return
    path = _transfer.get("path")
    if path:
        try:
            Path(path).unlink(missing_ok=True)
        except Exception:
            pass
        try:
            parent = Path(path).parent
            if parent != TRANSFER_DIR and parent.exists():
                parent.rmdir()
        except Exception:
            pass
    _transfer = None


def clear_transfer():
    with _transfer_lock:
        _transfer_clear_locked()


def get_transfer():
    now = time.time()
    with _transfer_lock:
        global _transfer
        if not _transfer:
            return None
        if now >= _transfer.get("expires_at", 0):
            _transfer_clear_locked()
            return None
        path = Path(_transfer.get("path", ""))
        if not path.exists():
            _transfer_clear_locked()
            return None
        return _transfer_public(_transfer)


def stage_transfer(name, file_bytes, kind="file"):
    if not isinstance(file_bytes, (bytes, bytearray)):
        raise ValueError("Missing file data.")
    if len(file_bytes) > MAX_TRANSFER_BYTES:
        raise ValueError("File too large (max 10 MB).")
    safe_name = os.path.basename(str(name or "").strip())
    if not safe_name:
        raise ValueError("Missing file name.")
    if "/" in safe_name or "\\" in safe_name or ".." in safe_name or safe_name.startswith("."):
        raise ValueError("Invalid file name.")
    stem, suffix = os.path.splitext(safe_name)
    stem = re.sub(r"[^A-Za-z0-9 _().-]", "_", stem).strip(" ._-") or "file"
    suffix = re.sub(r"[^A-Za-z0-9.]", "", suffix).strip(".")
    if suffix:
        suffix = "." + suffix[:16]
    max_stem = 80 - len(suffix)
    stem = stem[:max_stem].rstrip(" ._-") or "file"
    safe_name = stem + suffix

    token = secrets.token_urlsafe(24)
    now = time.time()
    folder = _transfer_dir() / token
    folder.mkdir(parents=True, exist_ok=True)
    path = folder / safe_name
    path.write_bytes(file_bytes)

    transfer = {
        "token": token,
        "name": safe_name,
        "size": len(file_bytes),
        "kind": "folder" if kind == "folder" else "file",
        "path": str(path),
        "created_at": now,
        "expires_at": now + TRANSFER_TTL_SECONDS,
    }
    with _transfer_lock:
        _transfer_clear_locked()
        global _transfer
        _transfer = transfer
    return _transfer_public(transfer)


def _parse_pmset_battery(text):
    """Parse `pmset -g batt` output into status fields.

    Returns (percent, charging, seconds, source):
    - percent: int 0..100 or None (desktop/no battery)
    - charging: bool or None (existing semantics preserved: AC Power
      text or a charging/charged/full marker counts as charging)
    - seconds: int seconds remaining (to full when charging, to empty
      when discharging) or None ("not charging", full, unknown)
    - source: "ac" | "battery" | None
    Pure function so the sample-line cases are unit-testable.
    """
    if not text:
        return None, None, None, None
    lowered = text.lower()
    match = re.search(r"(\d{1,3})%", text)
    percent = min(100, max(0, int(match.group(1)))) if match else None
    charging = bool(
        re.search(r";\s*(?:charging|charged|full)\b", lowered)
        or "ac power" in lowered
    )
    if "ac power" in lowered:
        source = "ac"
    elif "battery power" in lowered:
        source = "battery"
    else:
        source = None
    seconds = None
    remaining = re.search(r"(\d+):(\d{2})\s+remaining", lowered)
    if remaining:
        seconds = int(remaining.group(1)) * 3600 + int(remaining.group(2)) * 60
    return percent, charging, seconds, source


def _read_status():
    """Read volume, battery and lock state. Runs at most once per TTL."""
    volume = None
    muted = None
    audio = short_output(
        [
            "/usr/bin/osascript",
            "-e",
            "return {output volume of (get volume settings), "
            "output muted of (get volume settings)}",
        ]
    )
    if audio:
        parts = [part.strip() for part in audio.strip().split(",")]
        if len(parts) >= 2:
            if parts[0].isdigit():
                volume = int(parts[0])
            muted = parts[1].lower() == "true"

    battery, charging, battery_seconds, battery_source = _parse_pmset_battery(
        short_output(["/usr/bin/pmset", "-g", "batt"])
    )

    # IOConsoleLocked on the Root object is an explicit Yes/No (unlike
    # CGSSessionScreenIsLocked, which is simply absent when unlocked), so
    # a failed read stays None instead of being guessed as unlocked.
    locked = None
    console = short_output(["/usr/sbin/ioreg", "-n", "Root", "-d1"])
    if console:
        match = re.search(r'"IOConsoleLocked"\s*=\s*(Yes|No)\b', console)
        if match:
            locked = match.group(1) == "Yes"

    data = {
        "ok": True,
        "reachable": True,
        "volume": volume,
        "muted": muted,
        "battery": battery,
        "charging": charging,
        "battery_seconds": battery_seconds,
        "battery_source": battery_source,
        "locked": locked,
        # For the optional Audio output status chip (and tile subtitle).
        # Empty string when SwitchAudioSource is unavailable.
        "audio_output": audio_output_current_name(),
    }
    return data


def system_status():
    """Cached snapshot for the phone's live badges. No shell, no phone input."""
    data = dict(
        _cached_snapshot(
            _status_cache, _status_lock, _status_gate, _STATUS_TTL, _read_status
        )
    )
    data["transfer"] = get_transfer()
    data["phone_ping"] = phone_ping_state()
    return data


def invalidate_status_cache():
    """Make the next /status call read the Mac again instead of cached data."""
    with _status_lock:
        _status_cache["at"] = 0.0
        _status_cache["data"] = None


# ---------------------------------------------------------------------------
# Display brightness via the private DisplayServices SPI (stdlib ctypes).
# CGMainDisplayID comes from CoreGraphics; DisplayServicesGetBrightness /
# DisplayServicesSetBrightness (rc 0 == success, float 0..1) live in the
# private DisplayServices framework. Verified on the dev Mac: get rc=0
# value=0.50, set to 0.55 read back 0.55, restore 0.50. Any failure (no
# built-in display, framework missing) degrades to None/False so the
# panel can fall back to the brightness key-step actions.
# ---------------------------------------------------------------------------
_brightness_spi = None
_brightness_spi_tried = False


def _load_brightness_spi():
    global _brightness_spi, _brightness_spi_tried
    if _brightness_spi_tried:
        return _brightness_spi
    _brightness_spi_tried = True
    try:
        core_graphics = ctypes.CDLL(
            "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics"
        )
        display_services = ctypes.CDLL(
            "/System/Library/PrivateFrameworks/DisplayServices.framework"
            "/DisplayServices"
        )
        core_graphics.CGMainDisplayID.restype = ctypes.c_uint32
        core_graphics.CGMainDisplayID.argtypes = []
        display_services.DisplayServicesGetBrightness.restype = ctypes.c_int
        display_services.DisplayServicesGetBrightness.argtypes = [
            ctypes.c_uint32,
            ctypes.POINTER(ctypes.c_float),
        ]
        display_services.DisplayServicesSetBrightness.restype = ctypes.c_int
        display_services.DisplayServicesSetBrightness.argtypes = [
            ctypes.c_uint32,
            ctypes.c_float,
        ]
        _brightness_spi = (core_graphics, display_services)
    except Exception:
        _brightness_spi = None
    return _brightness_spi


def _read_display_brightness():
    """Main display brightness as a 0..1 float, or None when unavailable."""
    spi = _load_brightness_spi()
    if spi is None:
        return None
    core_graphics, display_services = spi
    try:
        display_id = core_graphics.CGMainDisplayID()
        if not display_id:
            return None
        value = ctypes.c_float(0.0)
        rc = display_services.DisplayServicesGetBrightness(
            display_id, ctypes.byref(value)
        )
        if rc != 0:
            return None
        return max(0.0, min(1.0, float(value.value)))
    except Exception:
        return None


def _write_display_brightness(value):
    """Set main display brightness (0..1 float). True on success."""
    spi = _load_brightness_spi()
    if spi is None:
        return False
    core_graphics, display_services = spi
    try:
        display_id = core_graphics.CGMainDisplayID()
        if not display_id:
            return False
        value = max(0.0, min(1.0, float(value)))
        rc = display_services.DisplayServicesSetBrightness(
            display_id, ctypes.c_float(value)
        )
        return rc == 0
    except Exception:
        return False


def brightness_percent():
    """Current brightness as an int 0..100, or None when unavailable."""
    value = _read_display_brightness()
    if value is None:
        return None
    return int(round(value * 100))


_NOW_TTL = 5.0
_now_cache = {"at": 0.0, "data": None}
_now_lock = threading.Lock()
_now_gate = threading.Lock()


def _read_now_playing():
    """Best-effort track card. Reads running players; never launches an app."""
    data = {
        "ok": True,
        "playing": False,
        "source": "",
        "state": "",
        "title": "",
        "artist": "",
        "album": "",
        "position": 0,
        "duration": 0,
    }
    sep = "(ASCII character 31)"
    tail = (
        "& " + sep + " & s & " + sep + " & n & " + sep + " & a & "
        + sep + " & al & " + sep + " & p & " + sep + " & d"
    )
    script = ["/usr/bin/osascript", "-e", "try"]
    for app, source in (("Spotify", "spotify"), ("Music", "music")):
        if source == "music":
            script.extend(["-e", 'else if application "Music" is running then'])
        else:
            script.extend(["-e", 'if application "Spotify" is running then'])
        script.extend(
            [
                "-e", 'tell application "%s"' % app,
                "-e", "set s to (player state as text)",
                "-e", "set n to name of current track",
                "-e", "set a to artist of current track",
                "-e", "set al to album of current track",
                "-e", "set p to (player position as integer)",
                "-e", "set d to (duration of current track as integer)",
                "-e", 'return "%s" %s' % (source, tail),
                "-e", "end tell",
            ]
        )
    script.extend(
        [
            "-e", "end if",
            "-e", "on error",
            "-e", 'return "none"',
            "-e", "end try",
        ]
    )

    raw = short_output(script, timeout=3)
    if raw:
        parts = raw.strip("\n").split("\x1f")
        if len(parts) >= 7:
            source, state, title, artist, album, pos, dur = parts[:7]

            def seconds(value):
                try:
                    return int(float(value))
                except (TypeError, ValueError):
                    return 0

            duration = seconds(dur)
            # Spotify reports duration in milliseconds; Music uses seconds.
            if source == "spotify" and duration > 1000:
                duration //= 1000
            data.update(
                {
                    "playing": state.lower() == "playing",
                    "source": source,
                    "state": state,
                    "title": clip(title, 120),
                    "artist": clip(artist, 120),
                    "album": clip(album, 120),
                    "position": seconds(pos),
                    "duration": duration,
                }
            )

    return data


def now_playing():
    """Cached track card; one refresh at a time no matter how many tabs poll."""
    return dict(
        _cached_snapshot(
            _now_cache, _now_lock, _now_gate, _NOW_TTL, _read_now_playing
        )
    )


# ---------------------------------------------------------------------------
# SMC temperature / fan sensors (read-only)
#
# powermetrics needs root, so temps come from the AppleSMC user client
# instead: opened once, sensor keys discovered once, then plain reads.
# Apple Silicon exposes float ("flt ") keys (Tp*/Te* CPU clusters, Tg* GPU);
# Intel Macs expose sp78 keys (TC*). Only read commands are ever sent
# (key-info / read-bytes / key-at-index). Any failure degrades to
# None/[] so the panel shows "--" instead of an invented number.
# ---------------------------------------------------------------------------

_SMC_SELECTOR = 2  # SMC user-client "handle event" selector
_SMC_CMD_READ_BYTES = 5
_SMC_CMD_KEY_AT_INDEX = 8
_SMC_CMD_KEY_INFO = 9
_SMC_MAX_TEMP_C = 120.0

_smc_lock = threading.Lock()
_smc_reader = None
_smc_unavailable = False


class _SmcVers(ctypes.Structure):
    _fields_ = [
        ("major", ctypes.c_uint8),
        ("minor", ctypes.c_uint8),
        ("build", ctypes.c_uint8),
        ("reserved", ctypes.c_uint8),
        ("release", ctypes.c_uint16),
    ]


class _SmcPLimit(ctypes.Structure):
    _fields_ = [
        ("version", ctypes.c_uint16),
        ("length", ctypes.c_uint16),
        ("cpu", ctypes.c_uint32),
        ("gpu", ctypes.c_uint32),
        ("mem", ctypes.c_uint32),
    ]


class _SmcKeyInfo(ctypes.Structure):
    _fields_ = [
        ("data_size", ctypes.c_uint32),
        ("data_type", ctypes.c_uint32),
        ("data_attributes", ctypes.c_uint8),
    ]


class _SmcKeyData(ctypes.Structure):
    _fields_ = [
        ("key", ctypes.c_uint32),
        ("vers", _SmcVers),
        ("p_limit_data", _SmcPLimit),
        ("key_info", _SmcKeyInfo),
        ("result", ctypes.c_uint8),
        ("status", ctypes.c_uint8),
        ("data8", ctypes.c_uint8),
        ("data32", ctypes.c_uint32),
        ("bytes", ctypes.c_uint8 * 32),
    ]


def _smc_fourcc(text):
    return int.from_bytes(text.encode("ascii"), "big")


class _SmcReader:
    """One AppleSMC connection plus the temperature/fan keys found on it."""

    def __init__(self):
        self._io = ctypes.CDLL(
            "/System/Library/Frameworks/IOKit.framework/IOKit"
        )
        io = self._io
        io.IOServiceMatching.restype = ctypes.c_void_p
        io.IOServiceMatching.argtypes = [ctypes.c_char_p]
        io.IOServiceGetMatchingServices.argtypes = [
            ctypes.c_uint32,
            ctypes.c_void_p,
            ctypes.POINTER(ctypes.c_uint32),
        ]
        io.IOIteratorNext.restype = ctypes.c_uint32
        io.IOIteratorNext.argtypes = [ctypes.c_uint32]
        io.IORegistryEntryGetName.argtypes = [
            ctypes.c_uint32,
            ctypes.c_char_p,
        ]
        io.IOServiceOpen.argtypes = [
            ctypes.c_uint32,
            ctypes.c_uint32,
            ctypes.c_uint32,
            ctypes.POINTER(ctypes.c_uint32),
        ]
        io.IOObjectRelease.argtypes = [ctypes.c_uint32]
        io.IOConnectCallStructMethod.argtypes = [
            ctypes.c_uint32,
            ctypes.c_uint32,
            ctypes.c_void_p,
            ctypes.c_size_t,
            ctypes.c_void_p,
            ctypes.POINTER(ctypes.c_size_t),
        ]
        self._conn = self._open()
        self._info_cache = {}
        self._cpu_keys = []
        self._cpu_fallback_keys = []
        self._gpu_keys = []
        self._fan_keys = []
        self._discover()

    def _open(self):
        io = self._io
        iterator = ctypes.c_uint32(0)
        matching = io.IOServiceMatching(b"AppleSMC")
        if (
            io.IOServiceGetMatchingServices(
                0, matching, ctypes.byref(iterator)
            )
            != 0
        ):
            raise OSError("AppleSMC service not found")
        conn = None
        fallback = None
        try:
            task = ctypes.CDLL(None).mach_task_self()
            while True:
                device = io.IOIteratorNext(iterator.value)
                if not device:
                    break
                name = ctypes.create_string_buffer(128)
                io.IORegistryEntryGetName(device, name)
                if name.value == b"AppleSMCKeysEndpoint":
                    handle = ctypes.c_uint32(0)
                    if (
                        io.IOServiceOpen(
                            device, task, 0, ctypes.byref(handle)
                        )
                        == 0
                    ):
                        conn = handle.value
                    io.IOObjectRelease(device)
                    break
                if fallback is None:
                    fallback = device  # Intel: open AppleSMC itself
                else:
                    io.IOObjectRelease(device)
            if conn is None and fallback is not None:
                handle = ctypes.c_uint32(0)
                if io.IOServiceOpen(fallback, task, 0, ctypes.byref(handle)) == 0:
                    conn = handle.value
                io.IOObjectRelease(fallback)
                fallback = None
        finally:
            if fallback is not None:
                io.IOObjectRelease(fallback)
            io.IOObjectRelease(iterator.value)
        if conn is None:
            raise OSError("AppleSMC endpoint not found")
        return conn

    def _call(self, payload):
        out = _SmcKeyData()
        out_size = ctypes.c_size_t(ctypes.sizeof(_SmcKeyData))
        status = self._io.IOConnectCallStructMethod(
            self._conn,
            _SMC_SELECTOR,
            ctypes.byref(payload),
            ctypes.sizeof(_SmcKeyData),
            ctypes.byref(out),
            ctypes.byref(out_size),
        )
        if status != 0 or out.result != 0:
            raise OSError("SMC call failed (%s/%s)" % (status, out.result))
        return out

    def _key_info(self, key_id):
        cached = self._info_cache.get(key_id)
        if cached is not None:
            return cached
        out = self._call(
            _SmcKeyData(key=key_id, data8=_SMC_CMD_KEY_INFO)
        )
        self._info_cache[key_id] = out.key_info
        return out.key_info

    def _read(self, key):
        """(data_type, bytes) for a key, or None when unreadable."""
        try:
            key_id = _smc_fourcc(key)
            info = self._key_info(key_id)
            out = self._call(
                _SmcKeyData(
                    key=key_id,
                    data8=_SMC_CMD_READ_BYTES,
                    key_info=info,
                )
            )
            data_type = info.data_type.to_bytes(4, "big").decode(
                "ascii", "replace"
            )
            return data_type, bytes(out.bytes[: info.data_size])
        except OSError:
            return None

    def _value(self, key):
        """Sensor value as a float (flt / sp78 encodings), or None."""
        read = self._read(key)
        if read is None:
            return None
        data_type, data = read
        try:
            if data_type == "flt " and len(data) == 4:
                return struct.unpack("<f", data)[0]
            if data_type == "sp78" and len(data) == 2:
                return struct.unpack(">h", data)[0] / 256.0
        except struct.error:
            return None
        return None

    def _discover(self):
        count_read = self._read("#KEY")
        if count_read is None:
            return
        _, data = count_read
        if len(data) != 4:
            return
        count = int.from_bytes(data, "big")
        for index in range(count):
            try:
                out = self._call(
                    _SmcKeyData(
                        data8=_SMC_CMD_KEY_AT_INDEX, data32=index
                    )
                )
            except OSError:
                continue
            name = out.key.to_bytes(4, "big").decode("ascii", "replace")
            if name.startswith("Tg"):
                self._gpu_keys.append(name)
            elif name.startswith(("Tp", "Te")):
                self._cpu_keys.append(name)
            elif name.startswith("TC"):
                self._cpu_fallback_keys.append(name)
            elif (
                len(name) == 4
                and name[0] == "F"
                and name[1].isdigit()
                and name[2:] == "Ac"
            ):
                self._fan_keys.append(name)

    @staticmethod
    def _average(values):
        valid = [v for v in values if v is not None and 0.0 < v <= _SMC_MAX_TEMP_C]
        if not valid:
            return None
        return round(sum(valid) / len(valid), 1)

    def readings(self):
        """(cpu_c, gpu_c, [fan_rpm]) — averages of the discovered sensors."""
        cpu = self._average(self._value(key) for key in self._cpu_keys)
        if cpu is None:
            cpu = self._average(
                self._value(key) for key in self._cpu_fallback_keys
            )
        gpu = self._average(self._value(key) for key in self._gpu_keys)
        fans = []
        for key in self._fan_keys:
            rpm = self._value(key)
            if rpm is not None and 0 < rpm <= 20000:
                fans.append(int(round(rpm)))
        return cpu, gpu, fans


def _smc_temperatures():
    """Best-effort (cpu_c, gpu_c, fan_rpm) from the SMC. Never raises."""
    global _smc_reader, _smc_unavailable
    if _smc_unavailable:
        return None, None, []
    with _smc_lock:
        try:
            if _smc_reader is None:
                _smc_reader = _SmcReader()
            return _smc_reader.readings()
        except Exception:
            # A failed open/discovery will not fix itself; do not retry
            # (and re-enumerate thousands of keys) on every refresh.
            if _smc_reader is None:
                _smc_unavailable = True
            return None, None, []


def _read_swap_usage():
    """(total, used) swap bytes from sysctl; (0, 0) when unavailable."""
    raw = short_output(
        ["/usr/sbin/sysctl", "-n", "vm.swapusage"], timeout=2
    ) or ""
    found = {}
    for label in ("total", "used"):
        match = re.search(label + r"\s*=\s*([\d.]+)([KMG])", raw)
        if match:
            unit = {"K": 1024, "M": 1024**2, "G": 1024**3}[match.group(2)]
            found[label] = int(float(match.group(1)) * unit)
    return found.get("total", 0), found.get("used", 0)


# 5 s: the phone's System page polls while open and vm_stat is one cheap
# spawn per refresh (single-flight, like the other snapshots).
_INFO_TTL = 5.0
_info_cache = {"at": 0.0, "data": None}
_info_lock = threading.Lock()
_info_gate = threading.Lock()

_static_info = None
_static_info_lock = threading.Lock()

_LAN_IP_TTL = 60.0
_lan_ip_cache = {"at": 0.0, "ip": ""}
_lan_ip_lock = threading.Lock()


def _static_system_info():
    """Machine facts that never change while the server runs.

    Computer name, macOS version, boot time and total RAM are read once and
    reused; they used to cost four subprocesses on every dashboard refresh.
    """
    global _static_info
    with _static_info_lock:
        if _static_info is None:
            computer = (
                short_output(["/usr/sbin/scutil", "--get", "ComputerName"], timeout=2)
                or ""
            ).strip() or socket.gethostname()
            macos = (
                short_output(["/usr/bin/sw_vers", "-productVersion"], timeout=2) or ""
            ).strip()
            boot = (
                short_output(["/usr/sbin/sysctl", "-n", "kern.boottime"], timeout=2)
                or ""
            )
            boot_match = re.search(r"sec\s*=\s*(\d+)", boot)
            memory_raw = (
                short_output(["/usr/sbin/sysctl", "-n", "hw.memsize"], timeout=2) or ""
            )
            try:
                memory_total = int(memory_raw.strip())
            except ValueError:
                memory_total = None
            _static_info = {
                "computer": computer,
                "macos": macos,
                "boot_ts": int(boot_match.group(1)) if boot_match else None,
                "memory_total": memory_total,
            }
        return _static_info


def cached_lan_ip():
    """The LAN address changes with DHCP, not with every 10-second refresh."""
    with _lan_ip_lock:
        if _lan_ip_cache["ip"] and (
            time.monotonic() - _lan_ip_cache["at"] < _LAN_IP_TTL
        ):
            return _lan_ip_cache["ip"]
    ip, _ = detect_lan_ip()
    ip = ip or ""
    with _lan_ip_lock:
        _lan_ip_cache["at"] = time.monotonic()
        _lan_ip_cache["ip"] = ip
    return ip


def _read_system_info():
    """Read-only dashboard snapshot. No phone input and no writes."""
    static = _static_system_info()
    status = system_status()
    computer = static["computer"]
    macos = static["macos"]
    uptime = (
        max(0, int(time.time()) - static["boot_ts"])
        if static["boot_ts"]
        else None
    )

    try:
        load = [round(value, 2) for value in os.getloadavg()]
    except (AttributeError, OSError):
        load = [0.0, 0.0, 0.0]
    cores = os.cpu_count() or 1
    cpu_percent = max(0, min(100, int(round(load[0] / cores * 100))))

    vm = short_output(["/usr/bin/vm_stat"], timeout=3) or ""
    page_size = 4096
    size_match = re.search(r"page size of (\d+) bytes", vm)
    if size_match:
        page_size = int(size_match.group(1))
    pages = {}
    for key, name in (
        ("Pages free:", "free"),
        ("Pages active:", "active"),
        ("Pages inactive:", "inactive"),
        ("Pages speculative:", "speculative"),
        ("Pages wired down:", "wired"),
        ("Pages occupied by compressor:", "compressed"),
    ):
        found = re.search(re.escape(key) + r"\s+(\d+)", vm)
        pages[name] = int(found.group(1)) if found else 0
    memory_raw = static["memory_total"]
    if memory_raw is None:
        memory_total = sum(pages.values()) * page_size
    else:
        memory_total = memory_raw
    memory_used = (
        pages["active"] + pages["inactive"] + pages["wired"] + pages["speculative"]
    ) * page_size
    if memory_total <= 0:
        memory_total = memory_used or 1
    memory_percent = max(0, min(100, int(round(memory_used / memory_total * 100))))
    # Breakdown for the panel's detail rows. "Free" here is pages usable
    # right away (free + speculative); inactive pages are cache-like and
    # already counted in memory_used above.
    memory_free = (pages["free"] + pages["speculative"]) * page_size
    memory_wired = pages["wired"] * page_size
    memory_compressed = pages.get("compressed", 0) * page_size
    swap_total, swap_used = _read_swap_usage()
    cpu_temp_c, gpu_temp_c, fans_rpm = _smc_temperatures()

    try:
        disk = shutil.disk_usage(Path.home())
        disk_total, disk_used, disk_free = disk.total, disk.used, disk.free
        disk_percent = (
            max(0, min(100, int(round(disk_used / disk_total * 100))))
            if disk_total
            else 0
        )
    except OSError:
        disk_total = disk_used = disk_free = disk_percent = 0

    lan_ip = cached_lan_ip()
    data = {
        "ok": True,
        "computer": clip(computer, 120),
        "macos": clip(macos, 40),
        "uptime_seconds": uptime,
        "cpu_cores": cores,
        "cpu_load": load,
        "cpu_percent": cpu_percent,
        "memory_used": memory_used,
        "memory_total": memory_total,
        "memory_percent": memory_percent,
        "memory_free": memory_free,
        "memory_wired": memory_wired,
        "memory_compressed": memory_compressed,
        "memory_swap_total": swap_total,
        "memory_swap_used": swap_used,
        "cpu_temp_c": cpu_temp_c,
        "gpu_temp_c": gpu_temp_c,
        "fans_rpm": fans_rpm,
        "disk_total": disk_total,
        "disk_used": disk_used,
        "disk_free": disk_free,
        "disk_percent": disk_percent,
        "lan_ip": lan_ip or "",
        "audio_output": audio_output_current_name(),
        "battery": status.get("battery"),
        "charging": status.get("charging"),
        "volume": status.get("volume"),
        "muted": status.get("muted"),
    }
    return data


def system_info():
    """Cached dashboard snapshot; refreshed by at most one thread at a time."""
    return dict(
        _cached_snapshot(
            _info_cache, _info_lock, _info_gate, _INFO_TTL, _read_system_info
        )
    )


def audio_output_names():
    script = str(APP_DIR / "scripts" / "audio-output.sh")
    raw = short_output(["/bin/zsh", script, "list"], timeout=3)
    if raw is None:
        return []
    result = []
    for line in raw.splitlines():
        name = line.strip()
        if not name or name.isdigit():
            continue
        # SwitchAudioSource can append an index such as "Speakers (2)".
        name = re.sub(r"\s*[\(\[]\d+[\)\]]\s*$", "", name).strip()
        if name and name not in result:
            result.append(name)
    return result


def audio_output_current_name():
    script = str(APP_DIR / "scripts" / "audio-output.sh")
    raw = short_output(["/bin/zsh", script, "current-name"], timeout=3)
    if not raw:
        return ""
    return re.sub(r"\s*[\(\[]\d+[\)\]]\s*$", "", raw.strip()).strip()


def public_action(name, spec):
    input_spec = spec.get("input")
    public_input = None
    if input_spec:
        public_input = {
            "label": input_spec.get("label", "Text"),
            "placeholder": input_spec.get("placeholder", ""),
            "multiline": bool(input_spec.get("multiline", False)),
            "secret": bool(input_spec.get("secret", False)),
            "kind": input_spec.get("kind", "text"),
            "range": input_spec.get("range") or None,
        }
    return {
        "name": name,
        "label": spec["label"],
        "group": spec["group"],
        "subgroup": spec.get("subgroup", ""),
        "icon": spec.get("icon", "\u2022"),
        "confirm": bool(spec.get("confirm", False)),
        "confirm_text": spec.get("confirm_text") or "",
        "confirm_ok": spec.get("confirm_ok") or "Run",
        "note": spec.get("note") or ACTION_NOTES.get(name, ""),
        "input": public_input,
    }


def public_scene(name, spec, actions, custom=False):
    """Describe a scene for the phone without exposing any command details."""
    step_labels = []
    step_names = []
    for step in spec.get("steps", []):
        action = actions.get(step)
        step_labels.append(action["label"] if action else step)
        step_names.append(step)
    return {
        "name": name,
        "label": spec["label"],
        "group": spec.get("group", "Scenes"),
        "icon": spec.get("icon", "\u2728"),
        "note": spec.get("note") or "",
        "steps": step_labels,
        "step_names": step_names,
        "custom": bool(custom),
        "confirm": bool(spec.get("confirm", False)),
        "confirm_text": spec.get("confirm_text") or "",
        "confirm_ok": spec.get("confirm_ok") or "Run",
    }


def public_scenes(actions):
    """All scenes for the phone, marking which ones the phone can edit."""
    return [
        public_scene(name, spec, actions, name not in SCENES)
        for name, spec in all_scenes().items()
    ]


class MacSideServer(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True

    def __init__(
        self,
        address,
        token,
        base_actions,
        custom_apps,
        devices=None,
        allowed_ips=None,
        layout=None,
        allow_terminal=False,
    ):
        self.token = token
        self.allow_terminal = bool(allow_terminal)
        self.tls_enabled = False
        ensure_script_approvals()
        base_actions = dict(base_actions)
        base_actions.update(load_custom_scripts())
        self.base_actions = base_actions
        self.custom_apps = dict(custom_apps)
        known_names = set(merge_custom_actions(self.base_actions, self.custom_apps))
        self.layout = normalize_layout(
            load_layout() if layout is None else layout, known_names
        )
        self.actions, self.groups = self.build_actions(self.custom_apps)
        self.devices = devices or {"pending": {}, "approved": {}}
        self.allowed_ips = set(allowed_ips or ())
        self._fail_lock = threading.Lock()
        self._custom_lock = threading.Lock()
        self._layout_lock = threading.Lock()
        self._devices_lock = threading.Lock()
        self._pair_lock = threading.Lock()
        self._auth_lock = threading.Lock()
        self._script_lock = threading.Lock()
        self._activity_lock = threading.Lock()
        self._clip_lock = threading.Lock()
        self._scene_lock = threading.Lock()
        self._backup_lock = threading.Lock()
        self._snapshot_timer = None
        self._snapshot_at = 0.0
        self._pair_status_lock = threading.Lock()
        self._pair_status_seen = {}
        self._script_sig = script_signature()
        self._failures = {}
        self._pair_requests = {}
        self._auth_nonces = {}
        ThreadingHTTPServer.__init__(self, address, MacSideHandler)
        if not BACKUP_FILE.exists():
            try:
                write_auto_backup()
            except (OSError, ValueError, TypeError):
                pass

    def auth_nonce_ok(self, token, when, nonce):
        """Accept a token/nonce pair only once and only within the time window."""
        now = int(time.time())
        if abs(now - when) > AUTH_SKEW_SECONDS:
            return False
        key = hashlib.sha256(
            ("%s:%s" % (token, nonce)).encode("utf-8")
        ).hexdigest()
        with self._auth_lock:
            for old, seen_at in list(self._auth_nonces.items()):
                if now - seen_at > AUTH_NONCE_TTL:
                    self._auth_nonces.pop(old, None)
            if key in self._auth_nonces:
                return False
            self._auth_nonces[key] = now
            if len(self._auth_nonces) > 1000:
                for old, seen_at in sorted(
                    self._auth_nonces.items(), key=lambda item: item[1]
                )[:500]:
                    self._auth_nonces.pop(old, None)
            return True

    def reload_scripts(self):
        """Rebuild the whitelist after scripts are added, edited, or removed."""
        with self._script_lock:
            scripts = load_custom_scripts()
            base = dict(self.base_actions)
            # Drop old script actions first so deleted files stop being callable.
            base = {
                name: spec for name, spec in base.items()
                if not name.startswith("script_")
            }
            base.update(scripts)
            self.base_actions = base
            self._script_sig = script_signature()
            self.actions, self.groups = self.build_actions(self.custom_apps)

    def maybe_reload_scripts(self):
        if script_signature() != self._script_sig:
            self.reload_scripts()

    def _match_device_unlocked(self, secret):
        """Find a device secret with a constant-time comparison."""
        if not isinstance(secret, str) or not DEVICE_SECRET_RE.fullmatch(secret):
            return "", ""
        for bucket in ("approved", "pending"):
            for known in self.devices[bucket]:
                if hmac.compare_digest(known, secret):
                    return bucket, known
        return "", ""

    def _device_status_unlocked(self, secret):
        bucket, _ = self._match_device_unlocked(secret)
        return bucket or "unknown"

    def device_status(self, secret):
        with self._devices_lock:
            bucket, known = self._match_device_unlocked(secret)
            if bucket and device_expired(self.devices[bucket].get(known)):
                self.devices[bucket].pop(known, None)
                save_devices(self.devices)
                return "unknown"
            if bucket == "approved" and known:
                entry = self.devices["approved"][known]
                now = int(time.time())
                entry["last_seen"] = now
                # Do not rewrite devices.json on every request; an hourly
                # refresh is enough to keep the optional expiry accurate.
                if now - int(entry.get("saved_seen") or 0) > 3600:
                    entry["saved_seen"] = now
                    save_devices(self.devices)
                return normalized_device_status(entry)
            if bucket == "pending" and known:
                # /pair/status polls this exact string; pending devices have
                # no trusted/spectate/admin rights whatever is stored.
                return "pending"
            return "unknown"

    def device_name(self, secret):
        with self._devices_lock:
            bucket, known = self._match_device_unlocked(secret)
            entry = None
            if bucket == "approved":
                entry = self.devices["approved"].get(known)
            return entry.get("name", "This device") if entry else "This device"

    def record_activity(self, device, name, ok, duration_ms, kind="action"):
        entry = {
            "at": int(time.time()),
            "device": clip(str(device or "Unknown"), 60),
            "name": clip(str(name or "Action"), 80),
            "kind": "scene" if kind == "scene" else "action",
            "ok": bool(ok),
            "duration_ms": int(duration_ms or 0),
        }
        with self._activity_lock:
            entries = load_activity()
            entries.append(entry)
            save_activity(entries)

    def clear_activity(self):
        with self._activity_lock:
            save_activity([])

    def add_clip(self, text):
        cleaned = clip(str(text or ""), MAX_CLIP_CHARS).strip()
        if not cleaned:
            return None
        with self._clip_lock:
            entries = load_clips()
            if entries and entries[0]["text"] == cleaned:
                return entries
            entries.insert(
                0,
                {
                    "id": secrets.token_hex(6),
                    "text": cleaned,
                    "at": int(time.time()),
                },
            )
            entries = entries[:MAX_CLIPS]
            save_clips(entries)
            return entries

    def delete_clip(self, clip_id):
        with self._clip_lock:
            entries = [item for item in load_clips() if item["id"] != clip_id]
            save_clips(entries)
            return entries

    def clear_clips(self):
        with self._clip_lock:
            save_clips([])

    def save_custom_scene(self, entry):
        with self._scene_lock:
            scenes = [x for x in load_custom_scenes() if x["name"] != entry["name"]]
            scenes.insert(0, entry)
            scenes = scenes[:MAX_CUSTOM_SCENES]
            save_custom_scenes(scenes)
            return len(scenes)

    def delete_custom_scene(self, name):
        with self._scene_lock:
            save_custom_scenes(
                [x for x in load_custom_scenes() if x["name"] != name]
            )

    def snapshot_backup(self):
        """Mark user content dirty and write one snapshot once things settle.

        A single phone action can touch several state files (layout, scenes,
        scripts, clips), and each hit used to rebuild the entire backup on the
        spot: read every state file, read every script in full, parse them,
        dump the JSON, copy the old backup into history and prune it. Bursts
        are now coalesced into one write 1.5 s later on a daemon thread, so a
        tap returns immediately and a save of three files costs one snapshot.
        """
        with self._backup_lock:
            now = time.monotonic()
            if self._snapshot_timer is not None:
                if now < self._snapshot_at:
                    return None  # a write is already scheduled
                self._snapshot_timer.cancel()
            self._snapshot_at = now + _SNAPSHOT_DEBOUNCE
            timer = threading.Timer(_SNAPSHOT_DEBOUNCE, self._write_snapshot)
            timer.daemon = True
            self._snapshot_timer = timer
            timer.start()
        return None

    def _write_snapshot(self):
        try:
            with self._backup_lock:
                self._snapshot_timer = None
                return write_auto_backup()
        except (OSError, ValueError, TypeError):
            return None

    def flush_snapshot_backup(self):
        """Write any pending snapshot now, so a change is never lost on exit."""
        with self._backup_lock:
            timer = self._snapshot_timer
            self._snapshot_timer = None
            if timer is None:
                return None
            timer.cancel()
        return self._write_snapshot()

    def restore_backup(self, clean):
        """Replace user-created content with a validated backup."""
        with self._backup_lock:
            keep = {item["filename"] for item in clean["scripts"]}
            try:
                for path in SCRIPT_DIR.iterdir():
                    if path.name not in keep and valid_script_filename(path.name):
                        path.unlink()
            except OSError:
                pass
            config = {}
            approvals = {}
            for item in clean["scripts"]:
                save_script_file(item["filename"], item["content"])
                approvals[item["filename"]] = script_hash(item["content"])
                config[item["filename"]] = clean_script_meta(item["meta"])
            save_script_config(config)
            save_script_approvals(approvals)

            save_custom_apps(clean["custom_apps"])
            self.custom_apps = dict(clean["custom_apps"])
            with self._script_lock:
                base = {
                    name: spec
                    for name, spec in self.base_actions.items()
                    if not name.startswith("script_")
                }
                base.update(load_custom_scripts())
                self.base_actions = base
                self._script_sig = script_signature()
                self.actions, self.groups = self.build_actions(self.custom_apps)

            scenes = []
            for entry in clean["custom_scenes"]:
                scene, _ = sanitize_custom_scene(entry, self.actions)
                if scene:
                    scenes.append(scene)
            save_custom_scenes(scenes)
            save_clips(clean["clips"])

            known = set(merge_custom_actions(self.base_actions, self.custom_apps))
            layout = normalize_layout(clean["layout"], known)
            with self._layout_lock:
                self.layout = layout
                new_actions, new_groups = self.build_actions(self.custom_apps)
                save_layout(layout)
                self.actions, self.groups = new_actions, new_groups

            # Snapshot the restored state; the old state stays as "previous".
            try:
                write_auto_backup()
            except (OSError, ValueError, TypeError):
                pass
            return {
                "scripts": len(clean["scripts"]),
                "apps": len(clean["custom_apps"]),
                "scenes": len(scenes),
                "clips": len(clean["clips"]),
            }

    def reset_defaults(self):
        """Restore factory content and layout, keeping a restore point first."""
        with self._backup_lock:
            # Keep the current state in the backup history before clearing it.
            try:
                write_auto_backup()
            except (OSError, ValueError, TypeError):
                pass

            try:
                for path in SCRIPT_DIR.iterdir():
                    if path.is_file() or path.is_symlink():
                        path.unlink()
            except OSError:
                pass
            save_script_config({})
            save_script_approvals({})
            save_custom_apps({})
            self.custom_apps = {}
            with self._script_lock:
                self.base_actions = {
                    name: spec
                    for name, spec in self.base_actions.items()
                    if not name.startswith("script_")
                }
                self._script_sig = script_signature()
                self.actions, self.groups = self.build_actions(self.custom_apps)

            save_custom_scenes([])
            save_clips([])

            known = set(merge_custom_actions(self.base_actions, self.custom_apps))
            layout = normalize_layout(default_layout(), known)
            with self._layout_lock:
                self.layout = layout
                save_layout(layout)
                self.actions, self.groups = self.build_actions(self.custom_apps)

            try:
                write_auto_backup()
            except (OSError, ValueError, TypeError):
                pass
            return {
                "ok": True,
                "message": "Everything is back to the defaults.",
                "pinned": len(layout["pinned"]),
            }

    def pair_request(self, secret, name, auto_approve=False):
        """Add a device request. QR-launched phones can be approved directly."""
        with self._devices_lock:
            status = self._device_status_unlocked(secret)
            if status != "unknown":
                return status, False
            entry = {
                "name": name,
                "at": int(time.time()),
                "last_seen": int(time.time()),
                "status": "trusted",
                "role": "device",
            }
            bucket = "approved" if auto_approve else "pending"
            self.devices[bucket][secret] = entry
            save_devices(self.devices)
        return bucket, True

    def pair_decide(self, secret, action, name=None):
        """Approve, deny, or revoke a device. Returns (ok, message)."""
        with self._devices_lock:
            if action == "approve":
                entry = self.devices["pending"].pop(secret, None)
                if not entry:
                    if secret in self.devices["approved"]:
                        return True, "already approved"
                    return False, "Request not found."
                if name:
                    entry = dict(entry)
                    entry["name"] = name
                # Approval always lands at the lowest rights level, whatever
                # a pending entry claimed in devices.json.
                entry = dict(entry)
                entry["status"] = "trusted"
                entry["role"] = "device"
                self.devices["approved"][secret] = entry
                save_devices(self.devices)
                return True, "approved"
            if action == "deny":
                if self.devices["pending"].pop(secret, None) is None:
                    return False, "Request not found."
                save_devices(self.devices)
                return True, "denied"
            if action == "revoke":
                if self.devices["approved"].pop(secret, None) is None:
                    return False, "Device not found."
                save_devices(self.devices)
                return True, "revoked"
        return False, "Unknown action."

    def list_devices(self):
        with self._devices_lock:
            def pack(bucket, bucket_name):
                def status_of(entry):
                    if bucket_name == "pending":
                        return "pending"
                    return normalized_device_status(entry)

                return [
                    {
                        "secret": secret,
                        "masked": mask_secret(secret),
                        "name": entry.get("name", ""),
                        "status": status_of(entry),
                        "role": (
                            "admin"
                            if status_of(entry) == "admin"
                            else "device"
                        ),
                        "at": entry.get("at", 0),
                        "last_seen": entry.get("last_seen", entry.get("at", 0)),
                        "expires_at": (
                            int(entry.get("last_seen") or entry.get("at") or 0)
                            + DEVICE_TTL_SECONDS
                            if DEVICE_TTL_SECONDS > 0
                            else 0
                        ),
                    }
                    for secret, entry in bucket.items()
                ]
            pending = pack(self.devices["pending"], "pending")
            approved = pack(self.devices["approved"], "approved")
        pending.sort(key=lambda item: item["at"])
        approved.sort(key=lambda item: item["at"])
        return pending, approved

    def revoke_all_devices(self):
        """Remove every pending and approved device. Returns the count."""
        with self._devices_lock:
            count = len(self.devices["pending"]) + len(self.devices["approved"])
            self.devices["pending"].clear()
            self.devices["approved"].clear()
            save_devices(self.devices)
        return count

    def device_role(self, secret):
        """Return 'admin' for a promoted approved device, else 'device'."""
        with self._devices_lock:
            bucket, known = self._match_device_unlocked(secret)
            if bucket != "approved" or not known:
                return "device"
            entry = self.devices["approved"].get(known) or {}
            return (
                "admin"
                if normalized_device_status(entry) == "admin"
                else "device"
            )

    def set_device_role(self, secret, role):
        """Grant or remove master-equivalent rights. Returns (ok, role)."""
        if role not in ("admin", "device"):
            return False, "Unknown permission."
        with self._devices_lock:
            bucket, known = self._match_device_unlocked(secret)
            if bucket != "approved" or not known:
                return False, "Device not found."
            entry = self.devices["approved"].get(known)
            if not isinstance(entry, dict):
                return False, "Device not found."
            # Keep the legacy role key in sync with the status source of
            # truth (admin <-> admin, device <-> trusted) so older builds
            # or hand edits cannot resurrect dropped privileges on reload.
            if role == "admin":
                entry["status"] = "admin"
                entry["role"] = "admin"
            else:
                entry["status"] = "trusted"
                entry["role"] = "device"
            save_devices(self.devices)
        return True, role

    def set_device_status(self, secret, status):
        """Set device status. Returns (ok, status)."""
        if status not in ("trusted", "spectate", "admin"):
            return False, "Unknown status."
        with self._devices_lock:
            bucket, known = self._match_device_unlocked(secret)
            if bucket != "approved" or not known:
                return False, "Device not found."
            entry = self.devices["approved"].get(known)
            if not isinstance(entry, dict):
                return False, "Device not found."
            entry["status"] = status
            entry["role"] = "admin" if status == "admin" else "device"
            save_devices(self.devices)
        return True, status

    def pair_limited(self, ip):
        now = time.monotonic()
        with self._pair_lock:
            entry = self._pair_requests.get(ip)
            if not entry:
                return False
            if now - entry["first"] > PAIR_WINDOW:
                self._pair_requests.pop(ip, None)
                return False
            return entry["count"] >= PAIR_LIMIT

    def note_pair(self, ip):
        now = time.monotonic()
        with self._pair_lock:
            entry = self._pair_requests.get(ip)
            if not entry or now - entry["first"] > PAIR_WINDOW:
                entry = {"count": 0, "first": now}
                self._pair_requests[ip] = entry
            entry["count"] += 1
            if len(self._pair_requests) > 200:
                stale = [
                    key
                    for key, value in self._pair_requests.items()
                    if now - value["first"] > 600
                ]
                for key in stale:
                    self._pair_requests.pop(key, None)

    def build_actions(self, custom_apps):
        actions = merge_custom_actions(self.base_actions, custom_apps)
        ordered = {}
        for name in self.layout.get("order", []):
            if name in actions:
                ordered[name] = actions[name]
        for name, spec in actions.items():
            if name not in ordered:
                ordered[name] = spec
        return ordered, validate_actions(ordered)

    def apply_layout(self, payload):
        """Validate, persist, and apply a layout sent from the phone."""
        with self._layout_lock, self._custom_lock:
            clean = normalize_layout(payload, set(self.actions))
            # build_actions() reads self.layout, so swap it in before rebuilding.
            self.layout = clean
            new_actions, new_groups = self.build_actions(self.custom_apps)
            save_layout(clean)
            self.actions = new_actions
            self.groups = new_groups
        return clean

    def client_allowed(self, ip):
        return not self.allowed_ips or ip in self.allowed_ips

    def blocked_for(self, ip):
        now = time.monotonic()
        with self._fail_lock:
            entry = self._failures.get(ip)
            if not entry:
                return 0
            until = entry.get("blocked_until", 0)
            if until > now:
                return int(until - now) + 1
            if until:
                self._failures.pop(ip, None)
            return 0

    def note_failure(self, ip):
        now = time.monotonic()
        with self._fail_lock:
            entry = self._failures.get(ip)
            if not entry or now - entry["first"] > FAIL_WINDOW:
                entry = {"count": 0, "first": now, "blocked_until": 0.0}
                self._failures[ip] = entry
            entry["count"] += 1
            if entry["count"] >= FAIL_LIMIT:
                entry["blocked_until"] = now + BLOCK_SECONDS
                entry["count"] = 0
                entry["first"] = now
            if len(self._failures) > 200:
                stale = [
                    key
                    for key, value in self._failures.items()
                    if now - value["first"] > 600
                    and value.get("blocked_until", 0) <= now
                ]
                for key in stale:
                    self._failures.pop(key, None)

    def clear_failures(self, ip):
        with self._fail_lock:
            self._failures.pop(ip, None)


class MacSideHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = "MacSide"
    sys_version = ""

    def log_message(self, fmt, *args):
        # Suppress the default access log: request lines can carry credentials.
        pass

    def setup(self):
        super().setup()
        # Bound idle waits so a stalled/slow sender cannot pin a handler thread
        # forever. Content-Length is still capped; this adds a socket timeout.
        # (Not a complete slow-loris defense; it bounds idle, not total rate.)
        try:
            self.connection.settimeout(REQUEST_READ_TIMEOUT)
        except (OSError, ValueError):
            pass

    def end_headers(self):
        # Apply the restrictive headers to every response, including 304s and
        # error pages. CSP is set per response because HTML, JSON, and images
        # need different policies.
        self.send_header(
            "Permissions-Policy",
            "camera=(), microphone=(), geolocation=(), usb=(), payment=()",
        )
        self.send_header("X-Frame-Options", "DENY")
        self.send_header("Cross-Origin-Resource-Policy", "same-origin")
        self.send_header("Cross-Origin-Opener-Policy", "same-origin")
        if getattr(self.server, "tls_enabled", False):
            self.send_header(
                "Strict-Transport-Security", "max-age=31536000; includeSubDomains"
            )
        super().end_headers()

    def _log(self, message):
        print("[%s] %s" % (time.strftime("%H:%M:%S"), message), flush=True)

    def _client_ip(self):
        return self.client_address[0]

    def _client_allowed(self):
        return self.server.client_allowed(self._client_ip())

    def _send_json(self, code, payload, extra_headers=None, close=False):
        body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("Content-Security-Policy", "default-src 'none'; frame-ancestors 'none'")
        # _close_after_send is set by do_POST while a request body is still
        # unread (rejected before buffering it): the connection must close
        # so the unread bytes are not parsed as the next keep-alive request.
        if close or getattr(self, "_close_after_send", False):
            self.send_header("Connection", "close")
            self.close_connection = True
        for key, value in (extra_headers or {}).items():
            self.send_header(key, value)
        self.end_headers()
        try:
            self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def _send_png(self, body):
        self.send_response(200)
        self.send_header("Content-Type", "image/png")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("Content-Security-Policy", "default-src 'none'; frame-ancestors 'none'")
        self.end_headers()
        try:
            self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def _wants_gzip(self):
        return "gzip" in (self.headers.get("Accept-Encoding") or "").lower()

    def _send_asset(self, entry, content_type, body=None, gzippable=True):
        """Send a static file with an ETag, gzip, and a 304 path.

        `body` overrides the cached bytes when the response depends on server
        state (the panel HTML carries the Mac-side default theme).
        """
        gzip_ok = gzippable and self._wants_gzip()
        if body is None:
            out = entry["gzip"] if gzip_ok else entry["raw"]
            etag = entry["etag_gz"] if gzip_ok else entry["etag"]
        else:
            # A custom body cannot use the precomputed digest.
            out = gzip.compress(body, 6) if gzip_ok else body
            digest = hashlib.sha256(body).hexdigest()[:32]
            etag = '"%s-gz"' % digest if gzip_ok else '"%s"' % digest

        if self.headers.get("If-None-Match") == etag:
            self.send_response(304)
            self.send_header("ETag", etag)
            self.send_header("Cache-Control", ASSET_CACHE_CONTROL)
            self.send_header("Vary", "Accept-Encoding")
            self.end_headers()
            return

        self.send_response(200)
        self.send_header("Content-Type", content_type)
        if gzip_ok:
            self.send_header("Content-Encoding", "gzip")
        self.send_header("Content-Length", str(len(out)))
        self.send_header("Cache-Control", ASSET_CACHE_CONTROL)
        self.send_header("ETag", etag)
        self.send_header("Vary", "Accept-Encoding")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Referrer-Policy", "no-referrer")
        self.end_headers()
        try:
            self.wfile.write(out)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def _serve_panel(self):
        entry = load_asset(PANEL_FILE)
        if entry is None:
            self._send_json(
                500,
                {"ok": False, "message": "panel.html is missing from the phone folder."},
            )
            return
        # The Mac app writes ui.json; serve its phone color as the starting
        # theme. Phones with a saved color keep their own choice (panel.js).
        theme = load_ui_prefs()["phone_theme"]
        # The themed HTML only changes when the file or the theme changes, so
        # it is cached instead of rebuilt and re-hashed on every request.
        key = (entry["mtime"], theme)
        with _asset_lock:
            if _panel_cache["key"] != key:
                body = entry["raw"].replace(
                    PANEL_THEME_MARKER,
                    b'<meta name="macside-default-theme" content="'
                    + theme.encode("ascii")
                    + b'" />',
                    1,
                )
                gzip_body = gzip.compress(body, 6)
                digest = hashlib.sha256(body).hexdigest()[:32]
                _panel_cache["key"] = key
                _panel_cache["entry"] = {
                    "body": body,
                    "gzip": gzip_body,
                    "etag": '"%s"' % digest,
                    "etag_gz": '"%s-gz"' % digest,
                }
            cached = _panel_cache["entry"]

        gzip_ok = self._wants_gzip()
        out = cached["gzip"] if gzip_ok else cached["body"]
        etag = cached["etag_gz"] if gzip_ok else cached["etag"]
        if self.headers.get("If-None-Match") == etag:
            self.send_response(304)
            self.send_header("ETag", etag)
            self.send_header("Cache-Control", ASSET_CACHE_CONTROL)
            self.send_header("Vary", "Accept-Encoding")
            self.end_headers()
            return

        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        if gzip_ok:
            self.send_header("Content-Encoding", "gzip")
        self.send_header("Content-Length", str(len(out)))
        self.send_header("Cache-Control", ASSET_CACHE_CONTROL)
        self.send_header("ETag", etag)
        self.send_header("Vary", "Accept-Encoding")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Referrer-Policy", "no-referrer")
        # Firefox reports empty style="" attributes as CSP violations. Allow
        # only the hash of the empty string; no real inline styles are allowed.
        self.send_header(
            "Content-Security-Policy",
            "default-src 'self'; script-src 'self'; "
            "style-src 'self' 'unsafe-hashes' "
            "'sha256-47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU='; "
            "img-src 'self' data:; connect-src 'self'; base-uri 'none'; "
            "form-action 'none'; frame-ancestors 'none'",
        )
        self.end_headers()
        try:
            self.wfile.write(out)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def _serve_asset(self, asset, content_type, missing_name):
        entry = load_asset(asset)
        if entry is None:
            self._send_json(
                500,
                {"ok": False, "message": missing_name + " is missing from the phone folder."},
            )
            return
        self._send_asset(entry, content_type)

    def _origin_ok(self):
        """Reject cross-site state changes (CSRF) from browsers.

        Browsers always send Origin on cross-origin POSTs and, on modern
        engines, Sec-Fetch-Site. A same-origin panel request matches its Host;
        a reverse proxy that terminates TLS is fine because only the host is
        compared, not the scheme. Requests without either header are CLI tools
        (curl), which cannot be driven by a hostile page.
        """
        origin = self.headers.get("Origin")
        host = (self.headers.get("Host") or "").strip().lower()
        if origin:
            parsed = urlparse(origin)
            if parsed.scheme not in ("http", "https"):
                return False
            if not host or parsed.netloc.lower() != host:
                return False
        site = (self.headers.get("Sec-Fetch-Site") or "").strip().lower()
        if site and site not in ("same-origin", "none"):
            return False
        return True

    def _loopback_client(self):
        ip = self._client_ip()
        if ip in ("127.0.0.1", "::1", "::ffff:127.0.0.1"):
            return True
        try:
            return ipaddress.ip_address(ip).is_loopback
        except ValueError:
            return False

    def _local_client(self):
        """True for loopback and for this Mac connecting to its own LAN IP."""
        if self._loopback_client():
            return True
        try:
            client = ipaddress.ip_address(self._client_ip())
        except ValueError:
            return False
        for candidate in (self.server.server_address[0], cached_lan_ip()):
            if not candidate or candidate in ("0.0.0.0", "::"):
                continue
            try:
                if client == ipaddress.ip_address(candidate):
                    return True
            except ValueError:
                continue
        return False

    def _reset_request_state(self):
        """Clear per-request auth state exactly once per HTTP request.

        The handler object lives for the whole TCP connection (HTTP/1.1
        keep-alive), so auth results must be cached *within* a request (the
        encrypted token carries a one-time nonce: decrypting it twice in
        one request fails as a replay) but must not leak into the next
        request on the same connection (promote/demote/revoke must take
        effect immediately on an already-open phone connection).
        """
        self._auth_level_cached = None
        self._actor = None
        self._device_status = None
        self._supplied_token_ready = False
        self._supplied_token_value = ""
        self._close_after_send = False

    def handle_one_request(self):
        self._reset_request_state()
        return super().handle_one_request()

    def _supplied_token(self):
        # Cache within the request: several handlers (and /pair/status)
        # consult the token more than once, and the encrypted form can
        # only be decrypted/verified once per nonce.
        if getattr(self, "_supplied_token_ready", False):
            return self._supplied_token_value
        value = self._supplied_token_uncached()
        self._supplied_token_value = value
        self._supplied_token_ready = True
        return value

    def _supplied_token_uncached(self):
        scheme = self.headers.get("X-MacSide-Enc")
        encrypted = self.headers.get(AUTH_HEADER, "")
        if encrypted:
            if scheme != SECRET_SCHEME:
                self._log("rejected a missing or unsupported encryption scheme")
                return ""
            parsed = decrypt_auth_header(encrypted)
            if not parsed:
                return ""
            token, when, nonce = parsed
            if not self.server.auth_nonce_ok(token, when, nonce):
                self._log("rejected a stale or replayed request")
                return ""
            return token
        # Plain Bearer is an explicit CLI/local opt-in, never a browser
        # fallback. It is refused unless the caller sends X-MacSide-CLI and is
        # this same Mac, so the token never travels in cleartext over the LAN.
        header = self.headers.get("Authorization", "")
        if header[:7].lower() != "bearer ":
            return ""
        cli = self.headers.get("X-MacSide-CLI", "").strip() == "1"
        if not cli or not self._local_client():
            return ""
        return header[7:].strip()

    def _auth_level(self):
        """Return 'admin', 'device', 'spectate', or None (error sent).

        Cached per request (see _reset_request_state): the encrypted auth
        header has a one-time nonce, so a request may only decrypt it once,
        while the next keep-alive request on this connection must
        re-evaluate revoke/demote/promote immediately. A failed evaluation
        caches False so a second check in the same request neither
        re-decrypts nor sends a second response.
        """
        cached = getattr(self, "_auth_level_cached", None)
        if cached is False:
            return None
        if cached is not None:
            return cached
        ip = self._client_ip()
        wait = self.server.blocked_for(ip)
        if wait > 0:
            self._log("%s is rate-limited (%ss left)" % (ip, wait))
            self._send_json(
                429,
                {
                    "ok": False,
                    "message": "Too many wrong tokens. Try again in %d seconds." % wait,
                },
                {"Retry-After": str(wait)},
            )
            self._auth_level_cached = False
            return None

        self._actor = "Phone"
        supplied = self._supplied_token()
        if not supplied:
            self.server.note_failure(ip)
            self._send_json(
                401,
                {
                    "ok": False,
                    "message": "Invalid or missing token.",
                    "crypto": public_crypto(),
                },
                {"WWW-Authenticate": AUTH_CHALLENGE},
            )
            self._auth_level_cached = False
            return None

        try:
            is_admin = hmac.compare_digest(
                supplied.encode("utf-8"), self.server.token.encode("utf-8")
            )
        except (UnicodeError, TypeError):
            is_admin = False

        if is_admin:
            self.server.clear_failures(ip)
            self._actor = "Mac admin"
            self._device_status = "admin"
            self._auth_level_cached = "admin"
            return "admin"

        status = self.server.device_status(supplied)
        if status in DEVICE_STATUSES:
            self.server.clear_failures(ip)
            self._actor = self.server.device_name(supplied)
            self._device_status = status
            if status == "admin":
                self._auth_level_cached = "admin"
                return "admin"
            if status == "spectate":
                self._auth_level_cached = "spectate"
                return "spectate"
            self._auth_level_cached = "device"
            return "device"
        if status == "pending":
            self._send_json(
                403,
                {
                    "ok": False,
                    "status": "pending",
                    "message": "Waiting for approval on the Mac.",
                },
            )
            self._auth_level_cached = False
            return None

        self.server.note_failure(ip)
        self._log("%s auth failed" % ip)
        self._send_json(
            401,
            {
                "ok": False,
                "message": "Invalid or missing token.",
                "crypto": public_crypto(),
            },
            {"WWW-Authenticate": AUTH_CHALLENGE},
        )
        self._auth_level_cached = False
        return None

    def _require_auth(self):
        return self._auth_level() is not None

    def _require_admin(self):
        level = self._auth_level()
        if level is None:
            return False
        if level != "admin":
            self._send_json(
                403,
                {"ok": False, "message": "The master token is required for this."},
            )
            return False
        return True

    def _require_non_spectate(self):
        """Authenticated and allowed to mutate: admin or trusted device.

        Spectate devices keep every read endpoint (status/actions/panel)
        but the server — not just the phone UI — rejects actions, scenes,
        scripts, terminal, file/transfer/clipboard writes and layout
        changes from them.
        """
        level = self._auth_level()
        if level is None:
            return False
        if level == "spectate":
            self._send_json(
                403,
                {
                    "ok": False,
                    "status": "spectate",
                    "message": (
                        "This device is in Spectate mode: it can view MacSide "
                        "but cannot run or change anything."
                    ),
                },
            )
            return False
        return True

    def do_GET(self):
        self._reset_request_state()
        if not self._client_allowed():
            self._log("%s blocked by client allowlist" % self._client_ip())
            self._send_json(
                403,
                {"ok": False, "message": "This device is not allowed."},
                close=True,
            )
            return

        if not self._origin_ok():
            self._send_json(403, {"ok": False, "message": "Cross-origin request refused."})
            return

        path = urlparse(self.path).path

        if path in ("/", "/index.html", "/panel.html"):
            self._serve_panel()
            return

        if path == "/panel.css":
            self._serve_asset(
                PANEL_CSS, "text/css; charset=utf-8", "panel.css"
            )
            return

        if path == "/panel.js":
            self._serve_asset(
                PANEL_JS, "text/javascript; charset=utf-8", "panel.js"
            )
            return

        if path in ("/logo.png", "/Logo.png"):
            self._serve_asset(PANEL_LOGO, "image/png", "Logo.png")
            return

        if path == "/manifest.webmanifest":
            self._serve_asset(
                PANEL_MANIFEST,
                "application/manifest+json",
                "manifest.webmanifest",
            )
            return

        if path == "/sw.js":
            self._serve_asset(
                PANEL_SW, "text/javascript; charset=utf-8", "sw.js"
            )
            return

        if path == "/favicon.ico":
            self.send_response(204)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return

        if path == "/health":
            self._send_json(200, {"ok": True, "app": "MacSide"})
            return

        if path == "/crypto":
            # Unauthenticated on purpose: the phone needs the public key before
            # it can send an encrypted token. The private key stays in memory.
            self._send_json(200, {"ok": True, "crypto": public_crypto()})
            return

        if path == "/screenshot/image":
            if not self._require_admin():
                return
            shot = screenshot_path()
            if shot is None:
                self._send_json(
                    404, {"ok": False, "message": "Capture a screenshot first."}
                )
                return
            try:
                body = shot.read_bytes()
            except OSError:
                self._send_json(
                    500, {"ok": False, "message": "Could not read the screenshot."}
                )
                return
            self._send_png(body)
            return

        if path == "/status":
            level = self._auth_level()
            if not level:
                return
            # The phone polls this every 3 s; reporting the caller's
            # current permission here lets it notice a promote/demote/
            # revoke made on the Mac and re-apply its role immediately,
            # instead of keeping stale UI until the page is refreshed.
            data = system_status()
            data["role"] = level
            data["device_status"] = getattr(self, "_device_status", None) or (
                "admin"
                if level == "admin"
                else "spectate"
                if level == "spectate"
                else "trusted"
            )
            data["terminal"] = bool(self.server.allow_terminal)
            self._send_json(200, data)
            return

        if path == "/now-playing":
            if not self._require_auth():
                return
            self._send_json(200, now_playing())
            return

        if path == "/brightness":
            if not self._require_auth():
                return
            percent = brightness_percent()
            if percent is None:
                self._send_json(
                    200,
                    {
                        "ok": False,
                        "brightness": None,
                        "message": (
                            "Brightness readback is not available on this Mac."
                        ),
                    },
                )
            else:
                self._send_json(
                    200, {"ok": True, "brightness": percent}
                )
            return

        if path == "/audio-outputs":
            if not self._require_auth():
                return
            self._send_json(
                200,
                {
                    "ok": True,
                    "current": audio_output_current_name(),
                    "outputs": audio_output_names(),
                },
            )
            return

        if path == "/activity":
            if not self._require_auth():
                return
            self._send_json(200, {"ok": True, "activity": load_activity()})
            return

        if path == "/system-info":
            if not self._require_auth():
                return
            self._send_json(200, system_info())
            return

        if path == "/clipboard":
            if not self._require_auth():
                return
            self._send_json(200, {"ok": True, "clips": load_clips()})
            return

        if path == "/transfer":
            if not self._require_auth():
                return
            self._send_json(200, {"ok": True, "transfer": get_transfer()})
            return

        if path.startswith("/transfer/download/"):
            if not self._require_auth():
                return
            token = path.rsplit("/", 1)[-1]
            self._handle_transfer_download(token)
            return

        if path == "/backup":
            # A backup bundles script contents; view-only spectate devices
            # do not get it (trusted devices keep the previous behaviour).
            if not self._require_non_spectate():
                return
            try:
                auto_at = int(BACKUP_FILE.stat().st_mtime)
            except OSError:
                auto_at = 0
            self._send_json(
                200,
                {
                    "ok": True,
                    "backup": backup_payload(),
                    "auto_at": auto_at,
                    "snapshots": list_auto_backups(),
                    "role": self._auth_level(),
                },
            )
            return

        if path == "/pair/status":
            # Pairing must work before a device has any token, so this path
            # cannot require auth -- but it still needs the per-IP lockout and
            # a minimum gap between polls. Every other endpoint gets both
            # through _auth_level(); this one used to decrypt (one openssl
            # process) with neither, so an unauthenticated peer could burn CPU
            # at network speed while the panel polls it every 3 seconds.
            ip = self._client_ip()
            wait = self.server.blocked_for(ip)
            if wait > 0:
                self._log("%s is rate-limited (%ss left)" % (ip, wait))
                self._send_json(
                    429,
                    {
                        "ok": False,
                        "message": "Too many requests. Try again in %d seconds." % wait,
                    },
                    {"Retry-After": str(wait)},
                )
                return
            encrypted = self.headers.get(AUTH_HEADER, "")
            token = self._supplied_token()
            if encrypted and not token:
                # A token was sent but did not decrypt or verify: count it
                # exactly like a failed login so it can reach the lockout.
                self.server.note_failure(ip)
                self._log("%s sent an invalid token to /pair/status" % ip)
            if not token or not (
                DEVICE_SECRET_RE.fullmatch(token)
                or hmac.compare_digest(token, self.server.token)
            ):
                # Pairing still needs a credential: the phone's own device
                # secret (pending or approved) or the master token. Without
                # this, an unauthenticated peer could burn CPU on every poll.
                if not encrypted:
                    self.server.note_failure(ip)
                self._send_json(
                    401,
                    {
                        "ok": False,
                        "message": "A device secret is required for pairing status.",
                        "crypto": public_crypto(),
                    },
                    {"WWW-Authenticate": AUTH_CHALLENGE},
                )
                return
            now = time.monotonic()
            too_fast = False
            seen = self.server._pair_status_seen
            with self.server._pair_status_lock:
                last = seen.get(ip, 0.0)
                if now - last < _PAIR_STATUS_MIN_GAP:
                    too_fast = True
                else:
                    seen[ip] = now
                    if len(seen) > 512:
                        for key, value in list(seen.items()):
                            if now - value > 60:
                                seen.pop(key, None)
            if too_fast:
                self._send_json(
                    429,
                    {"ok": False, "message": "Slow down."},
                    {"Retry-After": "1"},
                )
                return
            status = self.server.device_status(token)
            self._send_json(200, {"ok": True, "status": status})
            return

        if path == "/devices":
            if not self._require_admin():
                return
            pending, approved = self.server.list_devices()
            self._send_json(
                200, {"ok": True, "pending": pending, "approved": approved}
            )
            return

        if path == "/actions":
            level = self._auth_level()
            if not level:
                return
            self.server.maybe_reload_scripts()
            self._send_json(
                200,
                {
                    "ok": True,
                    "role": level,
                    # trusted/spectate/admin for devices, admin for the
                    # master token; the phone renders spectate as view-only
                    # (the server enforces it regardless).
                    "device_status": getattr(self, "_device_status", None)
                    or (
                        "admin"
                        if level == "admin"
                        else "spectate"
                        if level == "spectate"
                        else "trusted"
                    ),
                    "crypto": public_crypto(),
                    "terminal": bool(self.server.allow_terminal),
                    "groups": self.server.groups,
                    "actions": [
                        public_action(name, spec)
                        for name, spec in self.server.actions.items()
                    ],
                    "scenes": public_scenes(self.server.actions),
                    "layout": {
                        "hidden": list(self.server.layout["hidden"]),
                        "pinned": list(self.server.layout["pinned"]),
                        "order": list(self.server.layout["order"]),
                    },
                },
            )
            return

        if path == "/scripts":
            if not self._require_auth():
                return
            self._send_json(200, {"ok": True, "scripts": list_scripts()})
            return

        if path == "/installed-apps":
            if not self._require_auth():
                return
            self._send_json(200, {"ok": True, "apps": installed_app_names()})
            return

        if path == "/custom-apps":
            if not self._require_auth():
                return
            with self.server._custom_lock:
                items = [
                    dict(app_id=app_id, **entry)
                    for app_id, entry in self.server.custom_apps.items()
                ]
            items.sort(key=lambda item: item["label"].lower())
            self._send_json(200, {"ok": True, "apps": items})
            return

        self._send_json(404, {"ok": False, "message": "Not found."})

    def do_POST(self):
        self._reset_request_state()
        if not self._client_allowed():
            self._log("%s blocked by client allowlist" % self._client_ip())
            self._send_json(
                403,
                {"ok": False, "message": "This device is not allowed."},
                close=True,
            )
            return

        path = urlparse(self.path).path
        is_action = path.startswith("/action/")
        is_scene = path.startswith("/scene/")
        is_custom = path in ("/custom-apps", "/custom-apps/delete")
        is_scripts = path in ("/scripts", "/scripts/delete", "/scripts/approve")
        is_terminal = path == "/terminal"
        is_terminal_set = path == "/terminal/enable"
        is_terminal_save = path == "/terminal/save"
        is_layout = path == "/layout"
        is_brightness = path == "/brightness"
        is_reset = path == "/reset"
        is_activity = path == "/activity/clear"
        is_clip = path in ("/clipboard", "/clipboard/delete")
        is_clip_clear = path == "/clipboard/clear"
        is_backup = path == "/backup/restore"
        is_shot = path in (
            "/screenshot/copy",
            "/screenshot/save",
            "/screenshot/delete",
        )
        is_file = path == "/file"
        is_transfer = path in ("/transfer", "/transfer/clear")
        is_ping = path == "/ping-phone"
        is_pair_admin = path in ("/pair/approve", "/pair/deny", "/pair/revoke")
        is_revoke_all = path == "/devices/revoke-all"
        is_device_role = path == "/devices/role"
        is_device_status = path == "/devices/status"
        if (
            not is_action
            and not is_scene
            and not is_custom
            and not is_scripts
            and not is_terminal
            and not is_terminal_set
            and not is_terminal_save
            and not is_layout
            and not is_brightness
            and not is_reset
            and not is_activity
            and not is_clip
            and not is_clip_clear
            and not is_backup
            and not is_shot
            and not is_file
            and not is_transfer
            and not is_ping
            and path != "/pair/request"
            and not is_pair_admin
            and not is_revoke_all
            and not is_device_role
            and not is_device_status
        ):
            self._send_json(
                404, {"ok": False, "message": "Not found."}, close=True
            )
            return

        if not self._origin_ok():
            self._send_json(
                403,
                {"ok": False, "message": "Cross-origin request refused."},
                close=True,
            )
            return

        if self.headers.get("Transfer-Encoding"):
            self._send_json(
                411,
                {"ok": False, "message": "Chunked bodies are not supported."},
                close=True,
            )
            return

        try:
            length = int(self.headers.get("Content-Length", "0") or "0")
        except ValueError:
            self._send_json(
                400, {"ok": False, "message": "Bad Content-Length."}, close=True
            )
            return

        if is_backup:
            body_limit = MAX_BACKUP_BODY_BYTES
        elif is_file:
            body_limit = MAX_FILE_BODY_BYTES
        elif is_transfer:
            body_limit = MAX_TRANSFER_BODY_BYTES
        else:
            body_limit = MAX_BODY_BYTES
        if length < 0 or length > body_limit:
            self._send_json(
                413, {"ok": False, "message": "Request body too large."}, close=True
            )
            return

        # Authenticate from headers BEFORE buffering the body (except the
        # deliberately open, throttled /pair/request): large-body endpoints
        # (/file 14 MB, /transfer, /backup/restore) used to make every
        # unauthenticated LAN peer read-then-discard megabytes per request.
        # A rejection here leaves the body unread, so _close_after_send
        # closes the connection instead of letting those bytes be parsed
        # as the next keep-alive request. Successful checks are cached
        # per-request, so the downstream handler checks do not re-decrypt
        # the one-time nonce.
        if path != "/pair/request":
            is_admin_endpoint = (
                is_pair_admin
                or is_revoke_all
                or is_device_role
                or is_device_status
                or is_ping
                or is_reset
                or is_activity
                or is_clip_clear
                or is_backup
                or is_scripts
                or is_shot
                or is_terminal
                or is_terminal_set
                or is_terminal_save
            )
            is_mutating_endpoint = (
                is_action
                or is_scene
                or is_custom
                or is_layout
                or is_brightness
                or is_file
                or is_transfer
                or is_clip
            )
            self._close_after_send = length > 0
            if is_admin_endpoint:
                if not self._require_admin():
                    return
            elif is_mutating_endpoint:
                if not self._require_non_spectate():
                    return
            elif not self._require_auth():
                return
            self._close_after_send = False

        try:
            raw = self.rfile.read(length) if length else b""
        except OSError:
            # Socket read timeout / reset while reading the body.
            self._send_json(
                400, {"ok": False, "message": "Could not read request body."}, close=True
            )
            return

        if path == "/pair/request":
            self._pair_request(raw)
            return

        if is_pair_admin:
            if not self._require_admin():
                return
            self._pair_admin(path, raw)
            return

        if is_revoke_all:
            if not self._require_admin():
                return
            count = self.server.revoke_all_devices()
            self._log(
                "%s revoked all %d paired device(s)" % (self._client_ip(), count)
            )
            self._send_json(
                200,
                {
                    "ok": True,
                    "count": count,
                    "message": "Revoked %d device(s)." % count,
                },
            )
            return

        if is_device_role:
            if not self._require_admin():
                return
            self._device_role(raw)
            return

        if is_device_status:
            if not self._require_admin():
                return
            self._device_status_post(raw)
            return

        if is_ping:
            if not self._require_admin():
                return
            payload = {}
            if raw:
                payload, error = self._parse_json_object(raw)
                if error:
                    self._send_json(400, {"ok": False, "message": error})
                    return
            message = payload.get("message")
            if not isinstance(message, str):
                message = ""
            state = send_phone_ping(message)
            self._log(
                "%s pinged the phone (%s)"
                % (self._actor or self._client_ip(),
                   "with a note" if state["message"] else "no note")
            )
            self._send_json(
                200,
                {
                    "ok": True,
                    "ping": phone_ping_state(),
                    "message": "Ping sent. The phone rings while MacSide is open.",
                },
            )
            return

        if is_reset:
            if not self._require_admin():
                return
            self._send_json(200, self.server.reset_defaults())
            return

        if is_activity:
            if not self._require_admin():
                return
            self.server.clear_activity()
            self._send_json(200, {"ok": True, "message": "Activity history cleared."})
            return

        if is_clip_clear:
            if not self._require_admin():
                return
            self.server.clear_clips()
            self._snapshot_backup()
            self._send_json(200, {"ok": True, "message": "Clip list cleared."})
            return

        if is_backup:
            if not self._require_admin():
                return
            self._handle_backup_post(raw)
            return

        if is_file:
            if not self._require_auth():
                return
            self._handle_file_post(raw)
            return

        if is_transfer:
            if not self._require_auth():
                return
            if path == "/transfer/clear":
                clear_transfer()
                self._send_json(
                    200,
                    {"ok": True, "message": "Transfer cleared.", "transfer": None},
                )
                return
            self._handle_transfer_post(raw)
            return

        if is_scripts:
            # Scripts can contain arbitrary commands; editing them is admin-only.
            if not self._require_admin():
                return

        if not self._require_auth():
            return

        if is_clip:
            self._handle_clipboard_post(path, raw)
            return

        if is_scene:
            self._handle_scene_post(path, raw)
            return

        if is_custom:
            self._handle_custom_post(path, raw)
            return

        if is_scripts:
            self._handle_scripts_post(path, raw)
            return

        if is_terminal_set:
            self._handle_terminal_setting_post(raw)
            return

        if is_terminal_save:
            self._handle_terminal_save_post(raw)
            return

        if is_terminal:
            self._handle_terminal_post(raw)
            return

        if is_layout:
            self._handle_layout_post(raw)
            return

        if is_brightness:
            self._handle_brightness_post(raw)
            return

        if is_shot:
            # Screenshot output can expose private screen content.
            if not self._require_admin():
                return
            if path == "/screenshot/copy":
                result = screenshot_copy_clipboard()
            elif path == "/screenshot/save":
                result = screenshot_save_downloads()
            else:
                result = screenshot_delete()
            self._send_json(200 if result["ok"] else 400, result)
            return

        self.server.maybe_reload_scripts()
        name = unquote(path[len("/action/"):])
        spec = self.server.actions.get(name)
        if not spec:
            self._send_json(404, {"ok": False, "message": "Unknown action."})
            return
        if name in ADMIN_ACTIONS:
            if not self._require_admin():
                return

        text = None
        if raw:
            try:
                payload = json.loads(raw.decode("utf-8"))
            except (UnicodeDecodeError, ValueError):
                self._send_json(
                    400, {"ok": False, "message": "Body must be JSON."}
                )
                return
            if not isinstance(payload, dict):
                self._send_json(
                    400, {"ok": False, "message": "Body must be a JSON object."}
                )
                return
            text = payload.get("text")
            if text is not None and not isinstance(text, str):
                self._send_json(
                    400, {"ok": False, "message": '"text" must be a string.'}
                )
                return
            if (spec.get("input") or {}).get("secret") and text is not None:
                if payload.get("enc") != SECRET_SCHEME:
                    self._send_json(
                        400,
                        {
                            "ok": False,
                            "message": "This button needs an encrypted value. Reload the panel and try again.",
                        },
                    )
                    return
                text = decrypt_secret(text)
                if text is None:
                    self._send_json(
                        400,
                        {
                            "ok": False,
                            "message": "Could not decrypt that value. Reload the panel and try again.",
                        },
                    )
                    return

        result = execute_action(spec, text)
        if result["ok"]:
            invalidate_status_cache()
        self._log(
            "%s POST %s -> %s (%d ms)"
            % (
                self._client_ip(),
                name,
                "ok" if result["ok"] else "fail",
                result["duration_ms"],
            )
        )
        response = {
            "ok": result["ok"],
            "action": name,
            "message": result["message"],
        }
        if result.get("output") is not None:
            response["output"] = result["output"]
        self.server.record_activity(
            self._actor, name, result["ok"], result["duration_ms"], "action"
        )
        self._send_json(200, response)

    def _handle_scene_post(self, path, raw):
        if path in ("/scene/save", "/scene/delete"):
            payload, error = self._parse_json_object(raw)
            if error:
                self._send_json(400, {"ok": False, "message": error})
                return
            if path == "/scene/save":
                entry, problem = sanitize_custom_scene(payload, self.server.actions)
                if problem:
                    self._send_json(400, {"ok": False, "message": problem})
                    return
                count = self.server.save_custom_scene(entry)
                self._snapshot_backup()
                self._send_json(
                    200,
                    {
                        "ok": True,
                        "scene": entry["name"],
                        "message": "Scene saved.",
                        "count": count,
                    },
                )
                return
            name = clip(str(payload.get("name") or ""), 40)
            if name in SCENES:
                self._send_json(
                    400,
                    {"ok": False, "message": "Built-in scenes cannot be deleted."},
                )
                return
            self.server.delete_custom_scene(name)
            self._snapshot_backup()
            self._send_json(200, {"ok": True, "message": "Scene deleted."})
            return

        name = unquote(path[len("/scene/"):])
        scene = all_scenes().get(name)
        if not scene:
            self._send_json(404, {"ok": False, "message": "Unknown scene."})
            return
        # A scene must never chain an admin-only button for a device client,
        # even if a stale saved scene still contains one.
        if any(step in ADMIN_ACTIONS for step in scene.get("steps", [])):
            if not self._require_admin():
                return
        if raw:
            payload, error = self._parse_json_object(raw)
            if error:
                self._send_json(400, {"ok": False, "message": error})
                return

        results = []
        started = time.monotonic()
        ok = True
        for step in scene.get("steps", []):
            spec = self.server.actions.get(step)
            if not spec or spec.get("input"):
                results.append(
                    {
                        "name": step,
                        "label": step,
                        "ok": False,
                        "message": "This scene step is unavailable.",
                    }
                )
                ok = False
                break
            result = execute_action(spec, None)
            results.append(
                {
                    "name": step,
                    "label": spec["label"],
                    "ok": result["ok"],
                    "message": result["message"],
                }
            )
            if not result["ok"]:
                ok = False
                break
        elapsed = int((time.monotonic() - started) * 1000)
        label = "Scene: " + scene["label"]
        self._log(
            "%s POST scene/%s -> %s (%d ms)"
            % (self._client_ip(), name, "ok" if ok else "fail", elapsed)
        )
        self.server.record_activity(
            self._actor, label, ok, elapsed, "scene"
        )
        self._send_json(
            200,
            {
                "ok": ok,
                "scene": name,
                "label": label,
                "message": (scene.get("done") or "Scene finished.") if ok else "Scene stopped.",
                "results": results,
            },
        )

    def _pair_request(self, raw):
        ip = self._client_ip()
        # Count every attempt, including malformed or rate-limited ones.
        self.server.note_pair(ip)
        payload, error = self._parse_json_object(raw)
        if error:
            self._send_json(400, {"ok": False, "message": error})
            return
        if self.server.pair_limited(ip):
            self._send_json(
                429,
                {
                    "ok": False,
                    "message": "Too many requests. Try again in a minute.",
                },
                {"Retry-After": str(PAIR_WINDOW)},
            )
            return

        secret = payload.get("secret")
        if not isinstance(secret, str) or not DEVICE_SECRET_RE.fullmatch(secret):
            self._send_json(400, {"ok": False, "message": "Invalid device secret."})
            return
        name = clean_custom_text(
            payload.get("name"), "Unnamed device", MAX_DEVICE_NAME_CHARS
        )
        if name is None:
            self._send_json(400, {"ok": False, "message": "Invalid device name."})
            return

        supplied = self._supplied_token()
        # Always require Mac approval first (Pending), even when the request
        # came from the QR/setup link. The QR carries a short-lived pairing
        # code, not the master token, so a stale screenshot cannot be reused.
        via_qr = False
        if supplied:
            if is_pair_code(supplied):
                if not pair_code_ok(supplied):
                    self._send_json(
                        403,
                        {
                            "ok": False,
                            "message": "This QR code expired. Refresh the QR on the Mac and scan again.",
                        },
                    )
                    return
                via_qr = True
            elif hmac.compare_digest(supplied, self.server.token):
                via_qr = True
        status, created = self.server.pair_request(secret, name, auto_approve=False)
        if created:
            self._log(
                "*** Pairing request from %s (%s) at %s%s"
                % (name, mask_secret(secret), ip, " (from QR/setup link)" if via_qr else "")
            )
            self._log("    Approve it in MacSide → Devices tab (or from the phone if admin).")
            notify_pair_request(name, secret)
        self._send_json(
            200,
            {"ok": True, "status": status, "message": "Pairing status: %s." % status},
        )

    def _pair_admin(self, path, raw):
        payload, error = self._parse_json_object(raw)
        if error:
            self._send_json(400, {"ok": False, "message": error})
            return
        secret = payload.get("secret")
        if not isinstance(secret, str) or not DEVICE_SECRET_RE.fullmatch(secret):
            self._send_json(400, {"ok": False, "message": "Invalid device secret."})
            return
        action = path.rsplit("/", 1)[-1]
        new_name = None
        if action == "approve" and payload.get("name") is not None:
            new_name = clean_custom_text(
                payload.get("name"), None, MAX_DEVICE_NAME_CHARS
            )
            if new_name is None:
                self._send_json(400, {"ok": False, "message": "Invalid device name."})
                return
        ok, message = self.server.pair_decide(secret, action, new_name)
        if not ok:
            self._send_json(404, {"ok": False, "message": message})
            return
        self._log(
            "%s %s device %s"
            % (self._client_ip(), action, mask_secret(secret))
        )
        self._send_json(200, {"ok": True, "status": message})

    def _parse_json_object(self, raw):
        if not raw:
            return None, "Body must be JSON."
        try:
            payload = json.loads(raw.decode("utf-8"))
        except (UnicodeDecodeError, ValueError):
            return None, "Body must be JSON."
        if not isinstance(payload, dict):
            return None, "Body must be a JSON object."
        return payload, None

    def _device_role(self, raw):
        payload, error = self._parse_json_object(raw)
        if error:
            self._send_json(400, {"ok": False, "message": error})
            return
        secret = payload.get("secret")
        if not isinstance(secret, str) or not DEVICE_SECRET_RE.fullmatch(secret):
            self._send_json(400, {"ok": False, "message": "Invalid device secret."})
            return
        role = payload.get("role")
        ok, result = self.server.set_device_role(secret, role)
        if not ok:
            self._send_json(404, {"ok": False, "message": result})
            return
        self._log(
            "%s set device %s permission to %s"
            % (self._client_ip(), mask_secret(secret), result)
        )
        self._send_json(
            200,
            {
                "ok": True,
                "role": result,
                "status": "admin" if result == "admin" else "trusted",
                "message": "Device permission updated.",
            },
        )

    def _device_status_post(self, raw):
        payload, error = self._parse_json_object(raw)
        if error:
            self._send_json(400, {"ok": False, "message": error})
            return
        secret = payload.get("secret")
        if not isinstance(secret, str) or not DEVICE_SECRET_RE.fullmatch(secret):
            self._send_json(400, {"ok": False, "message": "Invalid device secret."})
            return
        status = payload.get("status")
        ok, result = self.server.set_device_status(secret, status)
        if not ok:
            code = 400 if result == "Unknown status." else 404
            self._send_json(code, {"ok": False, "message": result})
            return
        self._log(
            "%s set device %s status to %s"
            % (self._client_ip(), mask_secret(secret), result)
        )
        self._send_json(
            200,
            {
                "ok": True,
                "status": result,
                "role": "admin" if result == "admin" else "device",
                "message": "Device status updated.",
            },
        )

    def _snapshot_backup(self):
        """Auto-save after a change; a backup failure never fails the action."""
        try:
            self.server.snapshot_backup()
        except (OSError, ValueError, TypeError):
            pass

    def _handle_backup_post(self, raw):
        payload, error = self._parse_json_object(raw)
        if error:
            self._send_json(400, {"ok": False, "message": error})
            return
        source = payload.get("source")
        if source in ("auto", "history", "previous"):
            name = payload.get("name") if source == "history" else None
            if source == "previous":
                snapshots = list_auto_backups()
                name = snapshots[0]["name"] if snapshots else None
            data = read_auto_backup(name)
            if data is None:
                self._send_json(
                    404, {"ok": False, "message": "No automatic backup found."}
                )
                return
        else:
            data, problem = normalize_backup_payload(payload.get("backup"))
            if problem:
                self._send_json(400, {"ok": False, "message": problem})
                return
        try:
            restored = self.server.restore_backup(data)
        except (OSError, ValueError, TypeError) as exc:
            self._log("backup restore failed: %s" % exc)
            self._send_json(
                500,
                {"ok": False, "message": "Could not restore the backup on the Mac."},
            )
            return
        self._log("%s restored a backup" % self._client_ip())
        self._send_json(
            200,
            {
                "ok": True,
                "message": "Backup restored.",
                "restored": restored,
            },
        )

    def _handle_clipboard_post(self, path, raw):
        payload, error = self._parse_json_object(raw)
        if error:
            self._send_json(400, {"ok": False, "message": error})
            return
        if path == "/clipboard/delete":
            clip_id = clip(str(payload.get("id") or ""), 40)
            clips = self.server.delete_clip(clip_id)
            self._snapshot_backup()
            self._send_json(
                200, {"ok": True, "clips": clips, "message": "Clip deleted."}
            )
            return
        clips = self.server.add_clip(payload.get("text"))
        if clips is None:
            self._send_json(400, {"ok": False, "message": "Nothing to save."})
            return
        self._snapshot_backup()
        self._send_json(
            200, {"ok": True, "clips": clips, "message": "Saved to the clip list."}
        )

    def _handle_file_post(self, raw):
        payload, error = self._parse_json_object(raw)
        if error:
            self._send_json(400, {"ok": False, "message": error})
            return
        name = str(payload.get("name") or "").strip()
        data_b64 = payload.get("data")
        if not name:
            self._send_json(400, {"ok": False, "message": "Missing file name."})
            return
        if not isinstance(data_b64, str):
            self._send_json(400, {"ok": False, "message": "Missing file data."})
            return
        # Safe filename: no path separators, no traversal, no hidden names.
        if "/" in name or "\\" in name or ".." in name:
            self._send_json(400, {"ok": False, "message": "Invalid file name."})
            return
        name = os.path.basename(name)
        # Sanitize weird/unicode characters to safe ASCII-ish characters.
        stem, suffix = os.path.splitext(name)
        stem = re.sub(r"[^A-Za-z0-9 _().-]", "_", stem)
        suffix = re.sub(r"[^A-Za-z0-9.]", "", suffix)
        stem = re.sub(r"[ _.-]+", lambda m: m.group(0)[0], stem).strip(" ._-")
        suffix = suffix.strip(".")
        if not stem:
            stem = "file"
        if suffix:
            suffix = "." + suffix[:16]
        max_stem = 64 - len(suffix)
        if max_stem < 1:
            suffix = ""
            max_stem = 64
        stem = stem[:max_stem].rstrip(" ._-") or "file"
        name = stem + suffix
        if name.startswith(".") or len(name) > 64:
            self._send_json(400, {"ok": False, "message": "Invalid file name."})
            return

        try:
            file_bytes = base64.b64decode(data_b64, validate=True)
        except Exception:
            self._send_json(400, {"ok": False, "message": "Invalid base64 data."})
            return

        if len(file_bytes) > 10 * 1024 * 1024:
            self._send_json(
                413, {"ok": False, "message": "File too large (max 10 MB)."}
            )
            return

        dest_dir = Path.home() / "Downloads" / "sent from phone"
        try:
            dest_dir.mkdir(parents=True, exist_ok=True)
        except OSError as exc:
            self._send_json(
                500, {"ok": False, "message": "Could not create destination folder."}
            )
            return

        # Symlink escape guard: the resolved destination directory must
        # stay under the resolved ~/Downloads. A symlinked "sent from
        # phone" (or Downloads component) pointing elsewhere is refused
        # outright instead of being followed.
        try:
            downloads_resolved = (Path.home() / "Downloads").resolve()
            dest_resolved = dest_dir.resolve()
            under_downloads = (
                dest_resolved == downloads_resolved / "sent from phone"
                or downloads_resolved in dest_resolved.parents
            )
        except OSError:
            under_downloads = False
        if not under_downloads:
            self._send_json(
                400,
                {
                    "ok": False,
                    "message": "Destination folder is a symlink. Remove it on the Mac first.",
                },
            )
            return

        # Avoid overwriting and never follow a symlink at the target:
        # O_CREAT|O_EXCL|O_NOFOLLOW fails for an existing file AND for a
        # dangling symlink, so retrying with (1), (2), ... names can
        # neither clobber a file nor write through a planted link.
        dest = None
        stem, suffix = os.path.splitext(name)
        for i in range(0, 1000):
            candidate_name = name if i == 0 else "%s (%d)%s" % (stem, i, suffix)
            candidate = dest_dir / candidate_name
            try:
                fd = os.open(
                    candidate,
                    os.O_CREAT | os.O_EXCL | os.O_WRONLY | getattr(os, "O_NOFOLLOW", 0),
                    0o600,
                )
            except FileExistsError:
                continue
            except OSError as exc:
                self._send_json(
                    500, {"ok": False, "message": "Could not save file: %s" % exc}
                )
                return
            try:
                with os.fdopen(fd, "wb") as handle:
                    handle.write(file_bytes)
            except OSError as exc:
                try:
                    candidate.unlink()
                except OSError:
                    pass
                self._send_json(
                    500, {"ok": False, "message": "Could not save file: %s" % exc}
                )
                return
            dest = candidate
            break
        if dest is None:
            self._send_json(
                500, {"ok": False, "message": "Too many files with that name."}
            )
            return

        # No snapshot here: received files live outside backup_payload(), so
        # this change has nothing to record and only churned the history.
        size_text = (
            "%.1f MB" % (len(file_bytes) / 1048576.0)
            if len(file_bytes) >= 1048576
            else "%.1f KB" % (len(file_bytes) / 1024.0)
        )
        if not _notifications_disabled():
            try:
                subprocess.Popen(
                    [
                        "/usr/bin/osascript",
                        "-e",
                        'display notification "%s" with title "MacSide" subtitle "File received"'
                        % ("%s (%s)" % (dest.name, size_text)).replace("\\", "").replace('"', ""),
                    ],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                )
            except Exception:
                pass
        self._send_json(
            200,
            {
                "ok": True,
                "message": "Saved %s (%s)." % (dest.name, size_text),
                "path": str(dest),
                "size": len(file_bytes),
            },
        )

    def _handle_transfer_post(self, raw):
        payload, error = self._parse_json_object(raw)
        if error:
            self._send_json(400, {"ok": False, "message": error})
            return
        name = str(payload.get("name") or "").strip()
        data_b64 = payload.get("data")
        kind = str(payload.get("kind") or "file").strip().lower()
        if kind not in ("file", "folder"):
            kind = "file"
        if not name:
            self._send_json(400, {"ok": False, "message": "Missing file name."})
            return
        if not isinstance(data_b64, str):
            self._send_json(400, {"ok": False, "message": "Missing file data."})
            return
        try:
            file_bytes = base64.b64decode(data_b64, validate=True)
        except Exception:
            self._send_json(400, {"ok": False, "message": "Invalid base64 data."})
            return
        try:
            transfer = stage_transfer(name, file_bytes, kind=kind)
        except ValueError as exc:
            msg = str(exc)
            status = 413 if "too large" in msg.lower() else 400
            self._send_json(status, {"ok": False, "message": msg})
            return
        except OSError:
            self._send_json(
                500, {"ok": False, "message": "Could not stage transfer on the Mac."}
            )
            return
        self._send_json(200, {"ok": True, "transfer": transfer, "message": "Transfer ready."})

    def _handle_transfer_download(self, token):
        transfer = get_transfer()
        if not transfer or not token or not hmac.compare_digest(token, str(transfer.get("token") or "")):
            self._send_json(404, {"ok": False, "message": "No transfer available."})
            return
        with _transfer_lock:
            current = dict(_transfer) if _transfer else None
        if not current or not hmac.compare_digest(str(current.get("token") or ""), token):
            self._send_json(404, {"ok": False, "message": "No transfer available."})
            return
        path = Path(current.get("path", ""))
        try:
            body = path.read_bytes()
        except OSError:
            clear_transfer()
            self._send_json(404, {"ok": False, "message": "Transfer file is missing."})
            return
        name = current.get("name") or "download"
        safe_name = name.replace('"', "").replace("\\", "")
        self.send_response(200)
        self.send_header("Content-Type", "application/octet-stream")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Content-Disposition", 'attachment; filename="%s"' % safe_name)
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Referrer-Policy", "no-referrer")
        self.end_headers()
        try:
            self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError):
            return
        clear_transfer()

    def _handle_custom_post(self, path, raw):
        payload, error = self._parse_json_object(raw)
        if error:
            self._send_json(400, {"ok": False, "message": error})
            return
        if path == "/custom-apps":
            self._custom_add(payload)
        else:
            self._custom_delete(payload)

    def _handle_terminal_setting_post(self, raw):
        if not self._require_admin():
            return
        payload, error = self._parse_json_object(raw)
        if error:
            self._send_json(400, {"ok": False, "message": error})
            return
        enabled = payload.get("enabled")
        if not isinstance(enabled, bool):
            self._send_json(
                400, {"ok": False, "message": '"enabled" must be true or false.'}
            )
            return
        if TERMINAL_FLAG.is_symlink():
            self._send_json(
                400,
                {
                    "ok": False,
                    "message": "The setting file is a symlink. Remove it on the Mac first.",
                },
            )
            return
        try:
            if enabled:
                TERMINAL_FLAG.touch(mode=0o600)
            elif TERMINAL_FLAG.exists():
                TERMINAL_FLAG.unlink()
        except OSError as exc:
            self._log("could not save the Terminal setting: %s" % exc)
            self._send_json(
                500, {"ok": False, "message": "Could not save the setting on the Mac."}
            )
            return
        self.server.allow_terminal = enabled
        self._log(
            "%s %s Terminal access"
            % (self._client_ip(), "enabled" if enabled else "disabled")
        )
        self._send_json(
            200,
            {
                "ok": True,
                "enabled": enabled,
                "message": (
                    "Terminal access enabled. Look for the >_ button at the top right."
                    if enabled
                    else "Terminal access disabled."
                ),
            },
        )

    def _handle_terminal_save_post(self, raw):
        """Save the last typed command as a reusable script."""
        if not self.server.allow_terminal:
            self._send_json(
                403,
                {
                    "ok": False,
                    "message": (
                        "Terminal commands are disabled on this Mac. Start "
                        "MacSide with --allow-terminal, set "
                        "MACSIDE_ALLOW_TERMINAL=1, or create .state/allow_terminal."
                    ),
                },
            )
            return
        if not self._require_admin():
            return
        payload, error = self._parse_json_object(raw)
        if error:
            self._send_json(400, {"ok": False, "message": error})
            return
        command, error = read_encrypted_command(payload)
        if error:
            self._send_json(400, {"ok": False, "message": error})
            return
        label = payload.get("label")
        label = " ".join(label.split()) if isinstance(label, str) else ""
        label = label[:MAX_CUSTOM_LABEL_CHARS]
        filename = saved_command_filename(label)
        content = "#!/bin/zsh\n" + command.strip() + "\n"
        meta = clean_script_meta(
            {
                "label": label or "Terminal command",
                "group": "Scripts",
                "icon": ">_",
                "note": "Saved from the Terminal command box.",
                "confirm": True,
            }
        )
        try:
            save_script_file(filename, content)
            approve_script(filename, content)
            config = load_script_config()
            config[filename] = meta
            save_script_config(config)
            self.server.reload_scripts()
        except (OSError, ValueError) as exc:
            self._log("could not save a Terminal command: %s" % exc)
            self._send_json(
                500, {"ok": False, "message": "Could not save the command on the Mac."}
            )
            return

        action_name = script_action_name(filename, set())
        script_path = str(SCRIPT_DIR / filename)
        for name, spec in self.server.actions.items():
            if spec.get("cmd") == ["/bin/zsh", script_path]:
                action_name = name
                break

        self._snapshot_backup()
        # Never log the command itself; it can contain passwords or secrets.
        self._log("%s saved a Terminal command as %s" % (self._client_ip(), filename))
        item = script_meta_for(filename, meta)
        item.update(
            {
                "name": filename,
                "content": content,
                "action": action_name,
                "approved": True,
            }
        )
        self._send_json(
            200,
            {
                "ok": True,
                "filename": filename,
                "message": 'Saved as "%s". It is ready under Saved scripts.'
                % item["label"],
                "script": item,
            },
        )

    def _handle_terminal_post(self, raw):
        # Terminal is a remote shell. Only the master token may open it, even
        # for a saved script; approved devices still get their saved script
        # buttons, which run from the fixed argv whitelist.
        if not self._require_admin():
            return
        if not self.server.allow_terminal:
            self._send_json(
                403,
                {
                    "ok": False,
                    "message": (
                        "Terminal commands are disabled on this Mac. Start "
                        "MacSide with --allow-terminal, set "
                        "MACSIDE_ALLOW_TERMINAL=1, or create .state/allow_terminal."
                    ),
                },
            )
            return
        payload, error = self._parse_json_object(raw)
        if error:
            self._send_json(400, {"ok": False, "message": error})
            return

        mode = payload.get("mode")
        if mode == "blank":
            result = run_in_terminal("", blank=True)
        elif mode == "saved":
            name = payload.get("name")
            # Older panels send the filename instead of the action id; accept
            # both so their Run buttons keep working.
            if isinstance(name, str) and not name.startswith("script_"):
                if not valid_script_filename(name):
                    self._send_json(
                        400, {"ok": False, "message": "Pick a saved script."}
                    )
                    return
                for action_name, candidate in self.server.actions.items():
                    candidate_cmd = candidate.get("cmd") or []
                    if (
                        len(candidate_cmd) == 2
                        and Path(candidate_cmd[1]).name == name
                    ):
                        name = action_name
                        break
            if not isinstance(name, str) or not name.startswith("script_"):
                self._send_json(
                    400, {"ok": False, "message": "Pick a saved script."}
                )
                return
            spec = self.server.actions.get(name)
            if not spec:
                self._send_json(
                    404, {"ok": False, "message": "That script no longer exists."}
                )
                return
            cmd = spec.get("cmd") or []
            if (
                len(cmd) != 2
                or cmd[0] not in ("/bin/zsh", "/usr/bin/python3")
                or not isinstance(cmd[1], str)
            ):
                self._send_json(
                    400, {"ok": False, "message": "That button is not a script."}
                )
                return
            try:
                script_path = Path(cmd[1]).resolve()
                valid = (
                    script_path.parent == SCRIPT_DIR.resolve()
                    and script_path.is_file()
                )
            except OSError:
                valid = False
            if not valid:
                self._send_json(
                    404, {"ok": False, "message": "The script file is missing."}
                )
                return
            result = run_in_terminal(
                " ".join(shlex.quote(str(item)) for item in cmd)
            )
        elif mode == "command":
            if not self._require_admin():
                return
            command, error = read_encrypted_command(payload)
            if error:
                self._send_json(400, {"ok": False, "message": error})
                return
            result = run_in_terminal(command)
        else:
            self._send_json(
                400, {"ok": False, "message": "Unknown Terminal mode."}
            )
            return

        # Never log the command itself; it can contain passwords or secrets.
        self._log("%s ran Terminal mode %s" % (self._client_ip(), mode))
        self._send_json(200 if result["ok"] else 400, result)

    def _handle_scripts_post(self, path, raw):
        payload, error = self._parse_json_object(raw)
        if error:
            self._send_json(400, {"ok": False, "message": error})
            return
        if path == "/scripts/delete":
            self._script_delete(payload)
        elif path == "/scripts/approve":
            self._script_approve(payload)
        else:
            self._script_save(payload)

    def _script_save(self, payload):
        filename = payload.get("filename")
        if not valid_script_filename(filename):
            self._send_json(
                400,
                {
                    "ok": False,
                    "message": (
                        "Use a filename like backup.sh or backup.py with "
                        "letters, numbers, spaces, dots, dashes, or underscores."
                    ),
                },
            )
            return
        content = payload.get("content")
        if not isinstance(content, str):
            self._send_json(
                400, {"ok": False, "message": '"content" must be script text.'}
            )
            return
        try:
            size = len(content.encode("utf-8"))
        except UnicodeError:
            size = MAX_SCRIPT_BYTES + 1
        if size > MAX_SCRIPT_BYTES:
            self._send_json(
                413,
                {
                    "ok": False,
                    "message": "Script is too large (limit 16 KB).",
                },
            )
            return

        content, error = validate_script_content(filename, content)
        if error:
            self._send_json(400, {"ok": False, "message": error})
            return

        meta = clean_script_meta(payload)
        try:
            save_script_file(filename, content)
            approve_script(filename, content)
            config = load_script_config()
            config[filename] = meta
            save_script_config(config)
            self.server.reload_scripts()
        except (OSError, ValueError) as exc:
            self._log("could not save script %s: %s" % (filename, exc))
            self._send_json(
                500,
                {"ok": False, "message": "Could not save the script on the Mac."},
            )
            return

        self._snapshot_backup()
        self._log("%s saved script %s" % (self._client_ip(), filename))
        item = script_meta_for(filename, meta)
        item.update({"name": filename, "content": content, "approved": True})
        self._send_json(
            200,
            {
                "ok": True,
                "message": "Saved %s. The button is ready." % filename,
                "script": item,
            },
        )

    def _script_delete(self, payload):
        filename = payload.get("filename")
        if not valid_script_filename(filename):
            self._send_json(400, {"ok": False, "message": "Invalid script name."})
            return
        path = SCRIPT_DIR / filename
        try:
            if not (path.is_file() or path.is_symlink()):
                self._send_json(
                    404, {"ok": False, "message": "Script not found."}
                )
                return
            path.unlink()
            forget_script(filename)
            config = load_script_config()
            config.pop(filename, None)
            save_script_config(config)
            self.server.reload_scripts()
        except OSError as exc:
            self._log("could not remove script %s: %s" % (filename, exc))
            self._send_json(
                500,
                {"ok": False, "message": "Could not remove the script on the Mac."},
            )
            return

        self._snapshot_backup()
        self._log("%s removed script %s" % (self._client_ip(), filename))
        self._send_json(200, {"ok": True, "message": "Removed %s." % filename})

    def _script_approve(self, payload):
        """Pin the current on-disk content so an externally edited file can run."""
        filename = payload.get("filename")
        if not valid_script_filename(filename):
            self._send_json(400, {"ok": False, "message": "Invalid script name."})
            return
        path = SCRIPT_DIR / filename
        try:
            if path.is_symlink() or not path.is_file():
                self._send_json(404, {"ok": False, "message": "Script not found."})
                return
            content = path.read_text(encoding="utf-8")
        except (OSError, UnicodeDecodeError):
            self._send_json(
                400, {"ok": False, "message": "Could not read the script."}
            )
            return
        content, error = validate_script_content(filename, content)
        if error:
            self._send_json(400, {"ok": False, "message": error})
            return
        try:
            approve_script(filename, content)
            self.server.reload_scripts()
        except (OSError, ValueError) as exc:
            self._log("could not approve script %s: %s" % (filename, exc))
            self._send_json(
                500, {"ok": False, "message": "Could not approve the script."}
            )
            return
        self._snapshot_backup()
        self._log("%s approved script %s" % (self._client_ip(), filename))
        self._send_json(
            200,
            {"ok": True, "message": "Approved %s. Its button is ready." % filename},
        )

    def _custom_add(self, payload):
        name = payload.get("app")
        if isinstance(name, str) and name.strip() and not is_website(name.strip()) and not app_exists(name.strip()):
            matches = fuzzy_app_matches(name.strip())
            if len(matches) == 1:
                payload = dict(payload)
                payload["app"] = matches[0]

        entry = normalize_custom_entry(payload, verify_app=True)
        if not entry:
            name = payload.get("app")
            if isinstance(name, str) and name.strip():
                if is_website(name.strip()):
                    message = "Invalid URL. Use http:// or https:// with a host."
                elif not app_exists(name.strip()):
                    matches = fuzzy_app_matches(name.strip())
                    if matches:
                        suggestion = "; ".join(matches[:5])
                        message = "App not found: %s. Did you mean: %s?" % (name.strip(), suggestion)
                    else:
                        message = "App not found: %s. Pick one from the list." % name.strip()
                else:
                    message = "Invalid app details. Check the name, label, tab, and icon."
            else:
                message = "Invalid app details. Check the name, label, tab, and icon."
            self._send_json(400, {"ok": False, "message": message})
            return

        app_id = custom_action_id(entry["app"])
        if app_id in self.server.base_actions:
            self._send_json(409, {"ok": False, "message": "That button name is reserved."})
            return

        with self.server._custom_lock:
            data = dict(self.server.custom_apps)
            data[app_id] = entry
            try:
                new_actions, new_groups = self.server.build_actions(data)
                save_custom_apps(data)
            except (OSError, ValueError) as exc:
                self._log("could not save custom app %s: %s" % (app_id, exc))
                self._send_json(
                    500,
                    {"ok": False, "message": "Could not save the app on the Mac."},
                )
                return
            self.server.custom_apps = data
            self.server.actions = new_actions
            self.server.groups = new_groups

        self._snapshot_backup()
        self._log("%s added custom app %s" % (self._client_ip(), app_id))
        response = dict(app_id=app_id, **entry)
        response["ok"] = True
        response["message"] = "Saved %s." % entry["label"]
        self._send_json(200, response)

    def _custom_delete(self, payload):
        app_id = payload.get("id")
        if (
            not isinstance(app_id, str)
            or not app_id.startswith(CUSTOM_ID_PREFIX)
            or not re.fullmatch(r"[A-Za-z0-9_-]+", app_id[len(CUSTOM_ID_PREFIX):])
        ):
            self._send_json(400, {"ok": False, "message": "Invalid app ID."})
            return

        with self.server._custom_lock:
            data = dict(self.server.custom_apps)
            if app_id not in data:
                self._send_json(404, {"ok": False, "message": "Custom app not found."})
                return
            del data[app_id]
            try:
                new_actions, new_groups = self.server.build_actions(data)
                save_custom_apps(data)
            except (OSError, ValueError) as exc:
                self._log("could not remove custom app %s: %s" % (app_id, exc))
                self._send_json(
                    500,
                    {"ok": False, "message": "Could not remove the app on the Mac."},
                )
                return
            self.server.custom_apps = data
            self.server.actions = new_actions
            self.server.groups = new_groups

        self._snapshot_backup()
        self._log("%s removed custom app %s" % (self._client_ip(), app_id))
        self._send_json(200, {"ok": True, "message": "Removed the app."})

    def _handle_brightness_post(self, raw):
        payload, error = self._parse_json_object(raw)
        if error:
            self._send_json(400, {"ok": False, "message": error})
            return
        percent = payload.get("percent")
        if isinstance(percent, bool) or not isinstance(percent, int):
            self._send_json(
                400,
                {
                    "ok": False,
                    "message": '"percent" must be an integer from 0 to 100.',
                },
            )
            return
        if percent < 0 or percent > 100:
            self._send_json(
                400,
                {
                    "ok": False,
                    "message": '"percent" must be an integer from 0 to 100.',
                },
            )
            return
        if not _write_display_brightness(percent / 100.0):
            self._send_json(
                200,
                {
                    "ok": False,
                    "brightness": None,
                    "message": (
                        "Could not set brightness directly on this Mac."
                    ),
                },
            )
            return
        after = brightness_percent()
        self._log(
            "%s set brightness to %d%%" % (self._client_ip(), percent)
        )
        self._send_json(
            200,
            {
                "ok": True,
                "brightness": after if after is not None else percent,
                "message": "Brightness set.",
            },
        )

    def _handle_layout_post(self, raw):
        payload, error = self._parse_json_object(raw)
        if error:
            self._send_json(400, {"ok": False, "message": error})
            return
        try:
            layout = self.server.apply_layout(payload)
        except (OSError, ValueError) as exc:
            self._log("could not save the layout: %s" % exc)
            self._send_json(
                500,
                {"ok": False, "message": "Could not save the layout on the Mac."},
            )
            return
        self._snapshot_backup()
        self._log("%s saved the layout" % self._client_ip())
        self._send_json(
            200,
            {
                "ok": True,
                "message": "Layout saved.",
                "layout": layout,
                "groups": self.server.groups,
            },
        )

    def do_OPTIONS(self):
        # Same-origin fetch does not need CORS. Refusing preflight means a
        # random website cannot POST actions to this server.
        if not self._client_allowed():
            self._log("%s blocked by client allowlist" % self._client_ip())
            self._send_json(
                403,
                {"ok": False, "message": "This device is not allowed."},
                close=True,
            )
            return

        self._send_json(
            405,
            {"ok": False, "message": "CORS preflight is not supported."},
            {"Allow": "GET, POST"},
            close=True,
        )


def main():
    parser = argparse.ArgumentParser(
        description="Whitelist-only control panel for your Mac, served to a phone browser.",
        epilog=(
            "Examples:\n"
            "  python3 macos/server.py\n"
            "  python3 macos/server.py --new-token\n"
            "  python3 macos/server.py --print-token\n"
            "  python3 macos/server.py --allow-ip 192.168.0.123\n"
            "  python3 macos/server.py --print-qr      print the setup QR (short-lived pairing code)\n"
            "  python3 macos/server.py --host 127.0.0.1 --port 47830"
        ),
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    parser.add_argument(
        "--host",
        help="IPv4 address to bind (default: auto-detect the Mac's LAN IP)",
    )
    parser.add_argument(
        "--allow-ip",
        action="append",
        metavar="IP",
        help=(
            "only allow requests from this IPv4 address; repeatable. "
            "Loopback and the Mac's own bind address are added automatically."
        ),
    )
    parser.add_argument(
        "--port",
        type=int,
        default=DEFAULT_PORT,
        help="port to listen on (default: %d)" % DEFAULT_PORT,
    )
    parser.add_argument(
        "--token",
        help="override the stored token (visible in shell history; use for testing only)",
    )
    parser.add_argument(
        "--new-token",
        action="store_true",
        help="rotate the saved token before starting",
    )
    parser.add_argument(
        "--print-token",
        action="store_true",
        help="print the token and exit (the only explicit token output)",
    )
    parser.add_argument(
        "--quiet",
        action="store_true",
        help="suppress token-bearing setup output (the native app does this)",
    )
    parser.add_argument(
        "--print-qr",
        action="store_true",
        help="print the terminal QR code; it encodes a short-lived pairing code",
    )
    parser.add_argument(
        "--allow-terminal",
        action="store_true",
        help="enable the phone's Run in Terminal button (master token only)",
    )
    parser.add_argument(
        "--tls-cert",
        help="PEM certificate for HTTPS (also MACSIDE_TLS_CERT); advanced/CLI use",
    )
    parser.add_argument(
        "--tls-key",
        help="PEM private key that matches --tls-cert (also MACSIDE_TLS_KEY)",
    )
    args = parser.parse_args()

    # The native app sets MACSIDE_STATE_DIR and shows all stdout in its log
    # view. Never emit the token, full URL, or ASCII QR in that mode.
    quiet = (
        args.quiet
        or os.environ.get("MACSIDE_QUIET", "").lower() in ("1", "true", "yes")
        or bool(os.environ.get("MACSIDE_STATE_DIR", "").strip())
    )

    if args.token and args.new_token:
        parser.error("--token and --new-token cannot be used together.")
    if not (1 <= args.port <= 65535):
        parser.error("--port must be between 1 and 65535.")

    allow_terminal = (
        args.allow_terminal
        or os.environ.get("MACSIDE_ALLOW_TERMINAL", "").lower()
        in ("1", "true", "yes")
        or TERMINAL_FLAG.exists()
    )

    tls_cert = (args.tls_cert or os.environ.get("MACSIDE_TLS_CERT", "")).strip()
    tls_key = (args.tls_key or os.environ.get("MACSIDE_TLS_KEY", "")).strip()
    if bool(tls_cert) != bool(tls_key):
        parser.error("--tls-cert and --tls-key must be used together.")
    tls_enabled = bool(tls_cert and tls_key)
    scheme = "https" if tls_enabled else "http"

    allowed_ips = set()
    for raw in args.allow_ip or []:
        for part in raw.split(","):
            part = part.strip()
            if not part:
                continue
            try:
                address = ipaddress.ip_address(part)
            except ValueError:
                parser.error("--allow-ip is not a valid IP address: %s" % part)
            if address.version != 4:
                parser.error("--allow-ip must be an IPv4 address: %s" % part)
            allowed_ips.add(str(address))

    try:
        validate_actions(ACTIONS)
    except ValueError as exc:
        print("Config error in ACTIONS: %s" % exc, file=sys.stderr)
        return 2

    custom_apps = load_custom_apps()
    devices = load_devices()
    layout = load_layout()
    token = load_token(force_new=args.new_token, override=args.token)
    if args.print_token:
        print(token)
        return 0

    for panel_file in PANEL_FILES:
        if not panel_file.exists():
            print(
                "ERROR: %s is missing from the phone folder." % panel_file.name,
                file=sys.stderr,
            )
            return 2

    candidates = []
    if args.host:
        host = args.host.strip()
        _, candidates = detect_lan_ip()
    else:
        host, candidates = detect_lan_ip()
        if not host:
            print(
                "Could not detect a private LAN IPv4 address.\n"
                "Find it with: ipconfig getifaddr en0\n"
                "Then run: python3 macos/server.py --host <that-ip>",
                file=sys.stderr,
            )
            return 2

    advertise = host
    if host in ("0.0.0.0", "::"):
        advertise = detect_lan_ip()[0] or "127.0.0.1"
    elif host in ("127.0.0.1", "localhost"):
        advertise = "127.0.0.1"

    if allowed_ips:
        # Keep local testing possible; the phone IP is the only remote one.
        allowed_ips.add("127.0.0.1")
        try:
            if ipaddress.ip_address(advertise).version == 4:
                allowed_ips.add(advertise)
        except ValueError:
            pass

    # Put the short-lived pairing code in the URL fragment: browsers never
    # send it in the request, so it cannot appear in server logs or proxies.
    # The master token never goes into the QR or the printed URL.
    pair_code = current_pair_code()
    url = "%s://%s:%d/#p=%s" % (scheme, advertise, args.port, pair_code)
    display_url = url.split("#p=", 1)[0] + "#p=<redacted>"

    # Key generation is the slow part of startup (~0.5 s of openssl), and only
    # the serving path needs it: --help and --print-token return before this.
    _init_secret_crypto()

    try:
        server = MacSideServer(
            (host, args.port),
            token,
            ACTIONS,
            custom_apps,
            devices=devices,
            allowed_ips=allowed_ips,
            layout=layout,
            allow_terminal=allow_terminal,
        )
    except OSError as exc:
        if exc.errno == errno.EADDRINUSE:
            print(
                "Port %d is already in use. Stop the other server or use --port."
                % args.port,
                file=sys.stderr,
            )
        else:
            print(
                "Could not listen on %s:%d: %s" % (host, args.port, exc),
                file=sys.stderr,
            )
        return 1

    if tls_enabled:
        try:
            context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            context.minimum_version = ssl.TLSVersion.TLSv1_2
            context.load_cert_chain(certfile=tls_cert, keyfile=tls_key)
            server.socket = context.wrap_socket(server.socket, server_side=True)
            server.tls_enabled = True
        except (OSError, ssl.SSLError) as exc:
            print("Could not enable HTTPS: %s" % exc, file=sys.stderr)
            server.server_close()
            return 2

    print()
    print("  MacSide is running")
    print("  --------------------")
    print("  URL:     %s" % display_url)
    if not quiet:
        print("  Token:   hidden (run with --print-token to show it)")
    print("  Bind:    %s:%d" % (host, args.port))
    print("  Actions: %d in %d groups" % (len(server.actions), len(server.groups)))
    print(
        "  Devices: %d approved, %d pending"
        % (len(devices["approved"]), len(devices["pending"]))
    )
    if allowed_ips:
        print("  Allowed: %s" % ", ".join(sorted(allowed_ips)))
    if allow_terminal:
        print("  Terminal: ENABLED for the master token (Run in Terminal button).")
    if tls_enabled:
        print("  TLS:      ENABLED (HTTPS with your certificate).")

    if host == "0.0.0.0":
        print("  WARNING: listening on every interface. Trusted LAN only.")
    if advertise == "127.0.0.1":
        print("  NOTE: this URL works only on the Mac. For the phone, bind to the LAN IP.")
    others = [ip for ip in candidates if ip != advertise]
    if others:
        print("  Other LAN IPs: %s" % ", ".join(others))
    if firewall_is_on():
        print(
            "  Firewall is ON: allow incoming connections for python3/Terminal\n"
            "  if the phone cannot connect."
        )

    if not quiet:
        print()
        print("  Scan this with the phone camera (or open the URL above):")
        print()
        # The ASCII QR encodes the token, so it is opt-in even in a terminal.
        if args.print_qr:
            print_qr(url)
        png = write_qr_png(url)
        if png:
            print("  QR image (if the terminal one will not scan): %s" % png)
            print("  Open it with: open %s" % png)
    print()
    print("  Phone and Mac must be on the same trusted Wi-Fi/LAN.")
    print(
        "  New devices must request access. Approve them from the panel with\n"
        "  the master token."
    )
    print("  Press Ctrl+C to stop.")
    print()

    try:
        server.serve_forever(poll_interval=0.5)
    except KeyboardInterrupt:
        print("\n  Stopped.")
    finally:
        # The auto-backup is debounced; write anything still pending so the
        # last change before quitting is not dropped.
        try:
            server.flush_snapshot_backup()
        except Exception:
            pass
        try:
            PAIR_CODE_FILE.unlink()
        except OSError:
            pass
        server.server_close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
