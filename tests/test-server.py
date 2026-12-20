#!/usr/bin/env python3
# Created by @Blazey485 — MacSide · https://github.com/Blazey485/MacSide
# SPDX-License-Identifier: MIT
"""Server-level regression tests for macos/server.py.

Covers, among others:
  1. status/info caches refresh once at a time (no thundering herd),
  2. auto-backups are debounced into a single write,
  3. /pair/status is rate-limited and counts bad tokens as failures,
  4. device permission statuses (trusted/spectate/admin) incl. persistence,
     per-request auth caching on keep-alive connections, auth-before-body
     rejection, and /file symlink safety.
"""
import json
import os
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.request

# Isolate state BEFORE importing server: macos/server.py captures STATE_DIR
# (MACSIDE_STATE_DIR or repo .state) and MACSIDE_HOME (~/.macside) at import
# time, and several tests write backups/scripts/devices through them. A
# caller-provided MACSIDE_STATE_DIR is respected; HOME always points at a
# throwaway directory for this process so ~/.macside is never touched.
os.environ.setdefault(
    "MACSIDE_STATE_DIR", tempfile.mkdtemp(prefix="macside-test-state-"))
os.environ["HOME"] = tempfile.mkdtemp(prefix="macside-test-home-")
# Never banner on the host Mac: /file tests post real uploads, and the server
# would otherwise fire a "File received" notification for each one.
os.environ["MACSIDE_DISABLE_NOTIFICATIONS"] = "1"

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "macos"))
import server  # noqa: E402

TOKEN = "integration-test-token"
failures = []


def check(label, condition, detail=""):
    if condition:
        print("  ok   %s" % label)
    else:
        failures.append(label)
        print("  FAIL %s %s" % (label, detail))


# ---------------------------------------------------------------------------
# 1. Single-flight caches
# ---------------------------------------------------------------------------
print("1. cache single-flight")

# Patch the readers so we can count real subprocess work.
spawned = []
spawn_lock = threading.Lock()
original_short_output = server.short_output


def counting_short_output(cmd, timeout=2):
    with spawn_lock:
        spawned.append(cmd[0])
    return original_short_output(cmd, timeout=timeout)


server.short_output = counting_short_output

# Cold cache, N threads at once -> exactly one refresh.
server.invalidate_status_cache()
server._status_cache["data"] = None
threads = [
    threading.Thread(target=server.system_status) for _ in range(8)
]
for thread in threads:
    thread.start()
for thread in threads:
    thread.join()
with spawn_lock:
    cold_spawns = len(spawned)
    spawned.clear()
check("8 concurrent cold /status calls cause one refresh",
      cold_spawns == 4, "spawned %d commands" % cold_spawns)

# Warm cache -> no refresh at all.
for _ in range(5):
    server.system_status()
with spawn_lock:
    warm_spawns = len(spawned)
    spawned.clear()
check("warm /status causes no subprocess", warm_spawns == 0,
      "spawned %d commands" % warm_spawns)

# A refresh in flight serves the previous snapshot instead of duplicating work.
server._status_cache["data"] = {"ok": True, "reachable": True, "volume": 50}
server._status_cache["at"] = time.monotonic() - 100  # expired
started = threading.Event()
release = threading.Event()


def slow_build():
    started.set()
    release.wait(2)
    return {"ok": True, "reachable": True, "volume": 75}


def run_slow():
    server._cached_snapshot(
        server._status_cache, server._status_lock, server._status_gate,
        server._STATUS_TTL, slow_build)


owner = threading.Thread(target=run_slow)
owner.start()
started.wait(2)
other = []
t2 = threading.Thread(target=lambda: other.append(server.system_status()))
t2.start()
t2.join(2)
release.set()
owner.join(2)
check("stale snapshot served while a refresh is in flight",
      other and other[0].get("volume") == 50, "got %r" % (other,))

server.short_output = original_short_output

# ---------------------------------------------------------------------------
# 1b. /system-info snapshot fields (temps are best-effort SMC reads:
# present always, a sane number or None depending on the machine)
# ---------------------------------------------------------------------------
print("1b. system-info fields")
info = server.system_info()
check("system-info carries temp/fan fields",
      "cpu_temp_c" in info and "gpu_temp_c" in info
      and isinstance(info.get("fans_rpm"), list),
      "keys %r" % sorted(info.keys()))
for _field in ("cpu_temp_c", "gpu_temp_c"):
    _value = info.get(_field)
    check("system-info %s is sane or None" % _field,
          _value is None
          or (isinstance(_value, (int, float)) and 0 < _value <= 120),
          "got %r" % (_value,))
check("system-info memory breakdown fields",
      all(isinstance(info.get(k), int) and info.get(k) >= 0
          for k in ("memory_free", "memory_wired",
                    "memory_compressed", "memory_swap_total",
                    "memory_swap_used")),
      "got %r" % {k: info.get(k) for k in
                  ("memory_free", "memory_wired",
                   "memory_compressed", "memory_swap_total",
                   "memory_swap_used")})

# ---------------------------------------------------------------------------
# 1c. pmset battery parser (pure): charging / discharging / full / none
# ---------------------------------------------------------------------------
print("1c. pmset battery parser")
check("pmset charging on AC with time-to-full",
      server._parse_pmset_battery(
          "Now drawing from 'AC Power'\n"
          " -InternalBattery-0 (id=123)\t85%; charging; 1:23 remaining present: true")
      == (85, True, 4980, "ac"))
check("pmset discharging on battery with time-to-empty",
      server._parse_pmset_battery(
          "Now drawing from 'Battery Power'\n"
          " -InternalBattery-0 (id=123)\t42%; discharging; 2:05 remaining present: true")
      == (42, False, 7500, "battery"))
check("pmset charged full on AC",
      server._parse_pmset_battery(
          "Now drawing from 'AC Power'\n"
          " -InternalBattery-0 (id=123)\t100%; charged; 0:00 remaining present: true")
      == (100, True, 0, "ac"))
check("pmset not charging on AC has no seconds estimate",
      server._parse_pmset_battery(
          "Now drawing from 'AC Power'\n"
          " -InternalBattery-0 (id=123)\t100%; not charging present: true")
      == (100, True, None, "ac"))
check("pmset desktop with no battery line",
      server._parse_pmset_battery("Now drawing from 'AC Power'")
      == (None, True, None, "ac"))
check("pmset empty output stays all-None",
      server._parse_pmset_battery("") == (None, None, None, None)
      and server._parse_pmset_battery(None) == (None, None, None, None))

# ---------------------------------------------------------------------------
# 2. Debounced auto-backup
# ---------------------------------------------------------------------------
print("2. debounced auto-backup")
writes = []
original_write_backup = server.write_auto_backup


def counting_backup():
    writes.append(time.monotonic())
    return original_write_backup()


server.write_auto_backup = counting_backup


class FakeServer(object):
    _backup_lock = threading.Lock()
    _snapshot_timer = None
    _snapshot_at = 0.0
    snapshot_backup = server.MacSideServer.snapshot_backup
    _write_snapshot = server.MacSideServer._write_snapshot
    flush_snapshot_backup = server.MacSideServer.flush_snapshot_backup


fake = FakeServer()
for _ in range(6):  # a burst: layout + scenes + scripts + clips
    fake.snapshot_backup()
time.sleep(server._SNAPSHOT_DEBOUNCE + 1.0)
check("6 rapid mutations produce 1 snapshot write", len(writes) == 1,
      "wrote %d times" % len(writes))

fake.snapshot_backup()
fake.flush_snapshot_backup()
check("flush on shutdown writes the pending snapshot", len(writes) == 2,
      "wrote %d times" % len(writes))
server.write_auto_backup = original_write_backup

# ---------------------------------------------------------------------------
# 3. /pair/status over real HTTP
# ---------------------------------------------------------------------------
print("3. /pair/status rate limiting")
srv = server.MacSideServer(
    ("127.0.0.1", 0),
    TOKEN,
    server.ACTIONS,
    {},
    devices={"approved": {}, "pending": {}},
    allowed_ips=set(),
    layout=server.load_layout(),
    allow_terminal=False,
)
port = srv.server_address[1]
thread = threading.Thread(target=srv.serve_forever, kwargs={"poll_interval": 0.1})
thread.daemon = True
thread.start()
base = "http://127.0.0.1:%d" % port


def get(path, headers=None):
    request = urllib.request.Request(base + path, headers=headers or {})
    try:
        with urllib.request.urlopen(request, timeout=5) as response:
            return response.status, json.loads(response.read().decode())
    except urllib.error.HTTPError as exc:
        return exc.code, json.loads(exc.read().decode())


try:
    status, body = get("/pair/status")
    check("unauthenticated poll is rejected", status == 401,
          "%s %r" % (status, body))

    status, body = get(
        "/pair/status",
        headers={"Authorization": "Bearer " + ("a" * 32)},
    )
    check("plain Bearer without the CLI flag is rejected", status == 401,
          "%s %r" % (status, body))

    device_headers = {
        "Authorization": "Bearer " + ("a" * 32),
        "X-MacSide-CLI": "1",
    }
    status, body = get("/pair/status", headers=device_headers)
    check("first poll succeeds", status == 200 and body.get("status") == "unknown",
          "%s %r" % (status, body))

    status, body = get("/pair/status", headers=device_headers)
    check("immediate second poll is throttled", status == 429,
          "%s %r" % (status, body))

    time.sleep(1.0)
    status, body = get("/pair/status", headers=device_headers)
    check("poll after the gap succeeds again", status == 200,
          "%s %r" % (status, body))

    status, body = get("/actions")
    check("unauthenticated /actions is rejected", status == 401,
          "%s %r" % (status, body))

    status, body = get(
        "/actions",
        headers={"Authorization": "Bearer " + TOKEN, "X-MacSide-CLI": "1"},
    )
    check("loopback CLI bearer is accepted", status == 200 and body.get("ok"),
          "%s %r" % (status, body))

    ping_request = urllib.request.Request(
        base + "/ping-phone",
        data=b'{"message":"from test"}',
        headers={
            "Authorization": "Bearer " + TOKEN,
            "X-MacSide-CLI": "1",
            "Content-Type": "application/json",
        },
        method="POST",
    )
    with urllib.request.urlopen(ping_request, timeout=5) as response:
        ping_body = json.loads(response.read().decode())
    check("admin can ping the phone",
          response.status == 200 and ping_body.get("ok")
          and ping_body.get("ping", {}).get("active"),
          "%r" % (ping_body,))

    # Cross-site form/fetch POSTs must be refused even with valid auth.
    def post(path, headers, body=b"{}"):
        request = urllib.request.Request(
            base + path, data=body, headers=headers, method="POST"
        )
        try:
            with urllib.request.urlopen(request, timeout=5) as response:
                return response.status, json.loads(response.read().decode())
        except urllib.error.HTTPError as exc:
            return exc.code, json.loads(exc.read().decode())

    admin = {"Authorization": "Bearer " + TOKEN, "X-MacSide-CLI": "1",
             "Content-Type": "application/json"}
    evil = dict(admin, Origin="http://evil.example")
    status, body = post("/ping-phone", evil)
    check("cross-origin POST is refused", status == 403,
          "%s %r" % (status, body))
    fetch_cross = dict(admin, **{"Sec-Fetch-Site": "cross-site"})
    status, body = post("/ping-phone", fetch_cross)
    check("cross-site fetch metadata is refused", status == 403,
          "%s %r" % (status, body))
    same = dict(admin, Origin="http://127.0.0.1:%d" % port)
    status, body = post("/ping-phone", same)
    check("same-origin POST is allowed", status == 200 and body.get("ok"),
          "%s %r" % (status, body))

    # Static panel responses must carry the hardening headers too.
    with urllib.request.urlopen(base + "/", timeout=5) as response:
        panel_headers = response.headers
        response.read()
    check("panel sends frame protection",
          panel_headers.get("X-Frame-Options") == "DENY",
          "%r" % (panel_headers.get("X-Frame-Options"),))
    check("panel sends no-sniff",
          panel_headers.get("X-Content-Type-Options") == "nosniff")
    check("panel sends a restrictive CSP",
          "frame-ancestors 'none'" in
          (panel_headers.get("Content-Security-Policy") or ""),
          "%r" % (panel_headers.get("Content-Security-Policy"),))
    check("panel sends a permissions policy",
          "camera=()" in (panel_headers.get("Permissions-Policy") or ""))

    # A paired device must not be able to open the remote shell.
    srv.allow_terminal = True
    device_secret = "b" * 32
    srv.devices["approved"][device_secret] = {
        "name": "Test phone", "at": int(time.time()),
        "last_seen": int(time.time()),
    }
    device = dict(admin, Authorization="Bearer " + device_secret)
    status, body = post("/terminal", device, b'{"mode":"blank"}')
    check("paired device cannot open Terminal", status == 403,
          "%s %r" % (status, body))
    srv.devices["approved"].pop(device_secret, None)
    srv.allow_terminal = False

    # A supplied-but-garbage encrypted token must count as a failure and
    # eventually trip the per-IP lockout (FAIL_LIMIT = 5).
    garbage = {"X-MacSide-Enc": "rsa-oaep-sha256",
               "X-MacSide-Auth": "bm90IGEgY2lwaGVydGV4dA=="}
    seen_block = False
    for _ in range(6):
        time.sleep(0.8)
        status, body = get("/pair/status", headers=garbage)
        if status == 429:
            seen_block = True
            break
    check("garbage tokens on /pair/status trip the lockout", seen_block,
          "last status %s %r" % (status, body))

    status, body = get("/pair/status")
    check("locked-out IP is refused even with a clean request",
          status == 429, "%s %r" % (status, body))
finally:
    srv.shutdown()
    srv.server_close()
    thread.join(5)

# ---------------------------------------------------------------------------
# 4. Website/custom-app classification
# ---------------------------------------------------------------------------
print("4. website URLs for custom app buttons")
for value, expected in (
    ("https://example.com", True),
    ("example.com", True),
    ("http://192.168.1.8:8080", True),
    ("192.168.1.8", True),
    ("localhost:47829", True),
    ("http://nas:8080", True),
    ("Safari", False),
    ("not a url", False),
    ("ftp://example.com", False),
):
    check("is_website(%r) is %s" % (value, expected),
          server.is_website(value) is expected)

# ---------------------------------------------------------------------------
# 5. Short-lived QR pairing code
# ---------------------------------------------------------------------------
print("5. pairing code")
code = server.current_pair_code()
check("pairing code has the p_ prefix", code.startswith("p_"), "%r" % code)
check("fresh pairing code is valid", server.pair_code_ok(code))
check("an invented pairing code is rejected", not server.pair_code_ok("p_bogus"))
server._pair_code["expires"] = time.time() - 1
check("expired pairing code is rejected", not server.pair_code_ok(code))

# ---------------------------------------------------------------------------
# 6. Script validation and hash approval
# ---------------------------------------------------------------------------
print("6. script validation and approval")
valid, error = server.validate_script_content(
    "hello.sh", "#!/bin/zsh\necho hello\n")
check("zsh shebang is accepted", valid is not None and error is None,
      "%r" % (error,))
valid, error = server.validate_script_content(
    "hello.sh", "#!/usr/bin/env python3\nprint(1)\n")
check("python shebang in a .sh file is rejected", valid is None,
      "%r" % (valid,))
valid, error = server.validate_script_content("bad.py", "def broken(:\n")
check("invalid Python syntax is rejected", valid is None, "%r" % (valid,))
valid, error = server.validate_script_content("ok.py", "print(1)\n")
check("valid Python is accepted", valid is not None and error is None,
      "%r" % (error,))

import tempfile  # noqa: E402
from pathlib import Path  # noqa: E402

script_tmp = Path(tempfile.mkdtemp(prefix="macside-scripts-"))
original_script_dir = server.SCRIPT_DIR
original_approvals = server.SCRIPT_APPROVALS
server.SCRIPT_DIR = script_tmp
server.SCRIPT_APPROVALS = script_tmp / "approvals.json"
server._private_dir(script_tmp)
try:
    server.save_script_file("pinned.sh", "#!/bin/zsh\necho one\n")
    check("edited-outside script is not runnable before approval",
          "script_pinned" not in server.load_custom_scripts())
    server.approve_script("pinned.sh")
    check("approved script becomes a runnable button",
          "script_pinned" in server.load_custom_scripts())
    server.save_script_file("pinned.sh", "#!/bin/zsh\necho two\n")
    check("content changed on disk is not runnable",
          "script_pinned" not in server.load_custom_scripts())
    listed = server.list_scripts()
    check("unapproved script is still listed for review",
          listed and listed[0]["approved"] is False, "%r" % (listed,))
    server.forget_script("pinned.sh")
    check("forgetting the approval removes it", server.load_script_approvals() == {})
finally:
    server.SCRIPT_DIR = original_script_dir
    server.SCRIPT_APPROVALS = original_approvals

# ---------------------------------------------------------------------------
# 7. Signed backups
# ---------------------------------------------------------------------------
print("7. signed backups")
sample = {
    "format": server.BACKUP_FORMAT,
    "saved_at": int(time.time()),
    "layout": {},
    "custom_apps": {},
    "custom_scenes": [],
    "clips": [],
    "scripts": [],
}
unsigned, error = server.normalize_backup_payload(dict(sample))
check("unsigned uploaded backup is rejected", unsigned is None,
      "%r" % (unsigned,))
signed = server.sign_backup(sample)
check("signed backup verifies", server.backup_signature_ok(signed))
clean, error = server.normalize_backup_payload(signed)
check("signed uploaded backup is accepted", clean is not None and error is None,
      "%r" % (error,))
tampered = dict(signed)
tampered["scripts"] = [{"filename": "evil.sh", "content": "rm -rf ~"}]
check("edited backup fails the signature check",
      not server.backup_signature_ok(tampered))
clean, error = server.normalize_backup_payload(tampered)
check("edited uploaded backup is rejected", clean is None, "%r" % (clean,))

# ---------------------------------------------------------------------------
# 8. Ping phone
# ---------------------------------------------------------------------------
print("8. ping phone")
before = server.phone_ping_state()["id"]
sent = server.send_phone_ping("hello")
state = server.phone_ping_state()
check("ping id advances", state["id"] == before + 1,
      "%r" % (state,))
check("ping is active and carries the note",
      state["active"] and state["message"] == "hello",
      "%r" % (state,))
check("/status exposes the ping",
      server.system_status().get("phone_ping", {}).get("id") == state["id"],
      "%r" % (server.system_status().get("phone_ping"),))

# ---------------------------------------------------------------------------
# 9. Device statuses (trusted/spectate/admin), per-request auth cache,
#    auth-before-body, and /file symlink safety
# ---------------------------------------------------------------------------
print("9. device statuses and auth cache")
import base64 as _b64
import http.client as _http_client
import secrets as _secrets
import socket as _socket
import subprocess as _subprocess

# Isolate devices.json so these tests never touch repo or app state.
_state_tmp = Path(tempfile.mkdtemp(prefix="macside-devices-"))
_orig_devices_file = server.DEVICES_FILE
_orig_state_dir = server.STATE_DIR
server.STATE_DIR = _state_tmp
server.DEVICES_FILE = _state_tmp / "devices.json"
_now = int(time.time())
server.DEVICES_FILE.write_text(json.dumps({
    "approved": {
        "c" * 32: {"name": "TrustedDev", "at": _now, "last_seen": _now,
                   "status": "trusted"},
        "d" * 32: {"name": "SpectateDev", "at": _now, "last_seen": _now,
                   "status": "spectate"},
        "e" * 32: {"name": "LegacyAdmin", "at": _now, "last_seen": _now,
                   "role": "admin"},
        "0" * 32: {"name": "BogusStatus", "at": _now, "last_seen": _now,
                   "status": "superuser"},
    },
    "pending": {
        "f" * 32: {"name": "PendingDev", "at": _now, "last_seen": _now,
                   "status": "admin"},
    },
}), encoding="utf-8")
_loaded = server.load_devices()
check("legacy role=admin survives load as status admin",
      _loaded["approved"].get("e" * 32, {}).get("status") == "admin",
      "%r" % (_loaded["approved"].get("e" * 32),))
check("spectate status survives load",
      _loaded["approved"].get("d" * 32, {}).get("status") == "spectate")
check("bogus stored status normalizes to trusted",
      _loaded["approved"].get("0" * 32, {}).get("status") == "trusted",
      "%r" % (_loaded["approved"].get("0" * 32),))
check("pending entry stored status is sanitized on load",
      _loaded["pending"].get("f" * 32, {}).get("role") == "device",
      "%r" % (_loaded["pending"].get("f" * 32),))

_test_actions = {
    "hello_test": {"label": "Hello", "group": "Test", "icon": "x",
                   "cmd": ["/usr/bin/true"], "done": "ok"},
    "unlock": {"label": "Unlock", "group": "Test", "icon": "x",
               "cmd": ["/usr/bin/true"], "done": "ok"},
}
srv2 = server.MacSideServer(
    ("127.0.0.1", 0), TOKEN, _test_actions, {},
    devices=_loaded, allowed_ips=set(),
    layout=server.load_layout(), allow_terminal=True,
)
check("pending device_status is 'pending' (pair/status contract)",
      srv2.device_status("f" * 32) == "pending",
      srv2.device_status("f" * 32))
check("spectate device_status", srv2.device_status("d" * 32) == "spectate")
check("legacy admin device_status", srv2.device_status("e" * 32) == "admin")
port2 = srv2.server_address[1]
thread2 = threading.Thread(
    target=srv2.serve_forever, kwargs={"poll_interval": 0.1})
thread2.daemon = True
thread2.start()
base2 = "http://127.0.0.1:%d" % port2


def kget(path, headers=None):
    request = urllib.request.Request(base2 + path, headers=headers or {})
    try:
        with urllib.request.urlopen(request, timeout=5) as response:
            return response.status, json.loads(response.read().decode())
    except urllib.error.HTTPError as exc:
        return exc.code, json.loads(exc.read().decode())


def kpost(path, headers, body=b"{}"):
    request = urllib.request.Request(
        base2 + path, data=body, headers=headers, method="POST")
    try:
        with urllib.request.urlopen(request, timeout=5) as response:
            return response.status, json.loads(response.read().decode())
    except urllib.error.HTTPError as exc:
        return exc.code, json.loads(exc.read().decode())


def bearer(secret):
    return {"Authorization": "Bearer " + secret, "X-MacSide-CLI": "1",
            "Content-Type": "application/json"}


try:
    trusted_h = bearer("c" * 32)
    spectate_h = bearer("d" * 32)
    admindev_h = bearer("e" * 32)
    admin_h = bearer(TOKEN)

    status, body = kget("/actions", spectate_h)
    check("spectate can load /actions",
          status == 200 and body.get("role") == "spectate"
          and body.get("device_status") == "spectate", "%s %r" % (status, body))
    status, body = kget("/status", spectate_h)
    check("spectate can load /status", status == 200, "%s %r" % (status, body))
    status, body = kget("/backup", spectate_h)
    check("spectate cannot download /backup", status == 403,
          "%s %r" % (status, body))

    status, body = kpost("/action/hello_test", trusted_h)
    check("trusted can run a normal action", status == 200 and body.get("ok"),
          "%s %r" % (status, body))
    status, body = kpost("/action/unlock", trusted_h)
    check("trusted cannot run an admin action", status == 403,
          "%s %r" % (status, body))
    status, body = kpost("/action/unlock", admindev_h)
    check("admin-status device can run an admin action",
          status == 200 and body.get("ok"), "%s %r" % (status, body))

    for path, payload in (
        ("/action/hello_test", b"{}"),
        ("/scene/whatever", b"{}"),
        ("/scripts", b'{"filename":"x.sh","content":"#!/bin/zsh\\necho x\\n"}'),
        ("/terminal", b'{"mode":"blank"}'),
        ("/clipboard", b'{"text":"nope"}'),
        ("/transfer", b'{"name":"x","data":"eA=="}'),
        ("/layout", b'{"order":[],"hidden":[],"pinned":[]}'),
        ("/brightness", b'{"percent":50}'),
    ):
        status, body = kpost(path, spectate_h, payload)
        check("spectate POST %s is denied" % path, status == 403,
              "%s %r" % (status, body))

    # /brightness: spectate may read, nobody unauthenticated may read, and
    # POST validation rejects bad percents before touching the display.
    # The SPI writer/reader are monkeypatched so no test ever changes the
    # real screen brightness of the machine running the suite.
    status, body = kget("/brightness", spectate_h)
    check("spectate can read /brightness (int 0..100 or null)",
          status == 200 and "brightness" in body
          and (body["brightness"] is None
               or (isinstance(body["brightness"], int)
                   and 0 <= body["brightness"] <= 100)),
          "%s %r" % (status, body))
    status, body = kget("/brightness", {})
    check("unauthenticated GET /brightness is 401", status == 401,
          "%s %r" % (status, body))
    _orig_write = server._write_display_brightness
    _orig_read = server._read_display_brightness
    _written = []

    def _fake_write(value):
        _written.append(value)
        return True

    def _fake_read():
        return _written[-1] if _written else 0.5

    try:
        server._write_display_brightness = _fake_write
        server._read_display_brightness = _fake_read
        status, body = kpost("/brightness", trusted_h, b'{"percent":42}')
        check("trusted POST /brightness sets directly and reads back",
              status == 200 and body.get("ok") is True
              and body.get("brightness") == 42
              and _written and abs(_written[-1] - 0.42) < 1e-9,
              "%s %r written=%r" % (status, body, _written))
        for payload in (b'{"percent":101}', b'{"percent":-1}',
                        b'{"percent":"50"}', b'{"percent":true}', b'{}'):
            status, body = kpost("/brightness", trusted_h, payload)
            check("POST /brightness rejects %s" % payload.decode(),
                  status == 400 and body.get("ok") is False,
                  "%s %r" % (status, body))
        server._write_display_brightness = lambda value: False
        status, body = kpost("/brightness", trusted_h, b'{"percent":10}')
        check("unavailable direct set reports ok=false, brightness=null",
              status == 200 and body.get("ok") is False
              and body.get("brightness") is None,
              "%s %r" % (status, body))
    finally:
        server._write_display_brightness = _orig_write
        server._read_display_brightness = _orig_read

    # /file: spectate denied before the body is even read (small body here;
    # the raw-socket check below covers the not-read-at-all property).
    file_body = json.dumps(
        {"name": "hello.txt",
         "data": _b64.b64encode(b"hello file").decode()}).encode()
    status, body = kpost("/file", spectate_h, file_body)
    check("spectate POST /file is denied", status == 403,
          "%s %r" % (status, body))

    status, body = kpost(
        "/devices/status", admin_h,
        json.dumps({"secret": "f" * 32, "status": "admin"}).encode())
    check("pending device cannot be promoted", status == 404,
          "%s %r" % (status, body))
    status, body = kpost(
        "/devices/status", admin_h,
        json.dumps({"secret": "c" * 32, "status": "bogus"}).encode())
    check("unknown device status is rejected", status == 400,
          "%s %r" % (status, body))
    status, body = kpost(
        "/devices/status", trusted_h,
        json.dumps({"secret": "c" * 32, "status": "spectate"}).encode())
    check("non-admin cannot set device status", status == 403,
          "%s %r" % (status, body))

    # Auth-before-body: headers only, no body bytes sent. The server must
    # answer 401 immediately rather than wait to read a 10 MB body.
    raw_sock = _socket.create_connection(("127.0.0.1", port2), timeout=5)
    raw_sock.sendall(
        b"POST /file HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Type: application/json\r\n"
        b"Content-Length: 10000000\r\nConnection: close\r\n\r\n")
    raw_sock.settimeout(5)
    response = b""
    try:
        while b"\r\n\r\n" not in response:
            chunk = raw_sock.recv(4096)
            if not chunk:
                break
            response += chunk
    except _socket.timeout:
        pass
    raw_sock.close()
    check("unauthenticated large-body POST is rejected before body read",
          b" 401 " in response.split(b"\r\n")[0] or response.startswith(b"HTTP/1.1 401"),
          "%r" % (response[:80],))

    # Encrypted token checked twice within one request (/backup calls
    # _require_auth then reads the role): the one-time nonce must only be
    # consumed once, so this is a single 200, not 200-then-401 garbage.
    server._init_secret_crypto()
    _priv = _state_tmp / "key.pem"
    _pub = _state_tmp / "pub.pem"
    _priv.write_bytes(server.RSA_PRIVATE_PEM)
    _subprocess.run(
        [server.OPENSSL_BIN, "pkey", "-in", str(_priv), "-pubout",
         "-out", str(_pub)], check=True, capture_output=True)

    def encrypted_headers(token_value):
        message = ("%s\n%d\n%s" % (
            token_value, int(time.time()), _secrets.token_hex(16))).encode()
        cipher = _subprocess.run(
            [server.OPENSSL_BIN, "pkeyutl", "-encrypt", "-pubin",
             "-inkey", str(_pub), "-pkeyopt", "rsa_padding_mode:oaep",
             "-pkeyopt", "rsa_oaep_md:sha256", "-pkeyopt", "rsa_mgf1_md:sha256"],
            input=message, capture_output=True, check=True).stdout
        return {"X-MacSide-Auth": _b64.b64encode(cipher).decode(),
                "X-MacSide-Enc": "rsa-oaep-sha256"}

    status, body = kget("/backup", encrypted_headers(TOKEN))
    check("encrypted admin token survives double auth check in one request",
          status == 200 and body.get("role") == "admin",
          "%s %r" % (status, body))

    # /pair/status contract the panel polls while waiting for approval:
    # granular approved statuses (the panel auto-connects on any of them),
    # and "pending" for a not-yet-approved device. Calls are >0.75 s apart
    # for the endpoint's per-IP throttle.
    status, body = kget("/pair/status", trusted_h)
    check("/pair/status reports trusted for an approved device",
          status == 200 and body.get("status") == "trusted",
          "%s %r" % (status, body))
    time.sleep(0.8)
    status, body = kget("/pair/status", bearer("f" * 32))
    check("/pair/status reports pending before approval",
          status == 200 and body.get("status") == "pending",
          "%s %r" % (status, body))
    time.sleep(0.8)
    status, body = kget("/pair/status", spectate_h)
    check("/pair/status reports spectate for a spectate device",
          status == 200 and body.get("status") == "spectate",
          "%s %r" % (status, body))

    # Keep-alive immediacy on ONE connection: admin ok; no-token 401;
    # bogus 401; demoted admin loses /devices (403) but keeps /status
    # (200); revoked device gets 401 — all without reconnecting.
    conn = _http_client.HTTPConnection("127.0.0.1", port2, timeout=5)

    def conn_get(path, secret=None):
        headers = {"X-MacSide-CLI": "1"} if secret else {}
        if secret:
            headers["Authorization"] = "Bearer " + secret
        conn.request("GET", path, headers=headers)
        resp = conn.getresponse()
        return resp.status, json.loads(resp.read().decode())

    def conn_post(path, secret, payload):
        conn.request(
            "POST", path, body=json.dumps(payload),
            headers={"Authorization": "Bearer " + secret,
                     "X-MacSide-CLI": "1", "Content-Type": "application/json"})
        resp = conn.getresponse()
        return resp.status, json.loads(resp.read().decode())

    status, _ = conn_get("/devices", TOKEN)
    check("keep-alive: admin /devices 200", status == 200, "%s" % status)
    status, _ = conn_get("/actions")
    check("keep-alive: no token 401", status == 401, "%s" % status)
    status, _ = conn_get("/actions", "z" * 32)
    check("keep-alive: bogus token 401", status == 401, "%s" % status)
    status, _ = conn_get("/devices", TOKEN)
    check("keep-alive: admin again 200 (failures cleared)", status == 200,
          "%s" % status)
    status, _ = conn_post("/devices/status", TOKEN,
                          {"secret": "e" * 32, "status": "trusted"})
    check("demote admin device to trusted", status == 200, "%s" % status)
    status, _ = conn_get("/devices", "e" * 32)
    check("demoted device immediately loses admin (403)", status == 403,
          "%s" % status)
    status, _ = conn_get("/status", "e" * 32)
    check("demoted device keeps /status (200)", status == 200, "%s" % status)
    status, body = conn_get("/actions", "e" * 32)
    check("demoted device reports trusted status",
          body.get("device_status") == "trusted", "%r" % (body,))
    status, _ = conn_post("/pair/revoke", TOKEN, {"secret": "e" * 32})
    check("revoke demoted device", status == 200, "%s" % status)
    status, _ = conn_get("/status", "e" * 32)
    check("revoked device immediately 401 on same connection",
          status == 401, "%s" % status)
    conn.close()

    # Status set through the endpoint persists across load_devices().
    persisted = server.load_devices()
    check("endpoint-set status persists in devices.json",
          persisted["pending"].get("f" * 32, {}).get("status") == "trusted"
          and "e" * 32 not in persisted["approved"],
          "%r" % (persisted,))
    status, body = kpost(
        "/devices/status", admin_h,
        json.dumps({"secret": "c" * 32, "status": "spectate"}).encode())
    check("promote trusted to spectate via endpoint", status == 200
          and body.get("status") == "spectate", "%s %r" % (status, body))
    status, body = kget("/actions", trusted_h)
    check("newly spectate device is read-only immediately",
          body.get("role") == "spectate", "%s %r" % (status, body))
    status, body = kpost(
        "/devices/status", admin_h,
        json.dumps({"secret": "c" * 32, "status": "trusted"}).encode())
    check("restore spectate device to trusted", status == 200,
          "%s %r" % (status, body))

    # /file against a temp HOME: normal upload works, a symlinked
    # destination directory is refused, and a dangling symlink at the
    # target name is never written through.
    _orig_home = os.environ.get("HOME")
    _fake_home = Path(tempfile.mkdtemp(prefix="macside-home-"))
    os.environ["HOME"] = str(_fake_home)
    try:
        downloads = _fake_home / "Downloads"
        downloads.mkdir(parents=True)
        status, body = kpost("/file", trusted_h, file_body)
        saved = downloads / "sent from phone" / "hello.txt"
        check("trusted /file upload saves under Downloads",
              status == 200 and saved.read_bytes() == b"hello file",
              "%s %r" % (status, body))

        escape_target = _fake_home / "escape.txt"
        (downloads / "sent from phone" / "evil.txt").symlink_to(escape_target)
        evil_body = json.dumps(
            {"name": "evil.txt",
             "data": _b64.b64encode(b"pwned").decode()}).encode()
        status, body = kpost("/file", trusted_h, evil_body)
        check("dangling-symlink /file target is not written through",
              not escape_target.exists()
              and (downloads / "sent from phone" / "evil (1).txt").exists(),
              "%s %r escape=%s" % (status, body, escape_target.exists()))

        elsewhere = _fake_home / "elsewhere"
        elsewhere.mkdir()
        linkdir = downloads / "sent from phone"
        linkdir.rename(_fake_home / "real-sent")
        linkdir.symlink_to(elsewhere, target_is_directory=True)
        status, body = kpost("/file", trusted_h, file_body)
        check("symlinked /file destination directory is refused",
              status == 400 and not (elsewhere / "hello.txt").exists(),
              "%s %r" % (status, body))
    finally:
        if _orig_home is None:
            os.environ.pop("HOME", None)
        else:
            os.environ["HOME"] = _orig_home
finally:
    srv2.shutdown()
    srv2.server_close()
    thread2.join(5)
    server.DEVICES_FILE = _orig_devices_file
    server.STATE_DIR = _orig_state_dir

# ---------------------------------------------------------------------------
# 10. Theme list consistency across server whitelist, panel and Mac app
# ---------------------------------------------------------------------------
print("10. theme lists stay in sync")
_repo_dir = Path(__file__).resolve().parent.parent
_panel_js = (_repo_dir / "phone" / "panel.js").read_text(encoding="utf-8")
_panel_css = (_repo_dir / "phone" / "panel.css").read_text(encoding="utf-8")
_mac_app = (_repo_dir / "macos" / "app" / "tabs" / "themes.m").read_text(encoding="utf-8")
for _theme in server.PHONE_THEMES:
    # "standard" is the unscoped :root palette in panel.css (no
    # [data-theme="standard"] block needed); every other theme overrides it.
    _css_ok = _theme == "standard" or ('[data-theme="%s"]' % _theme) in _panel_css
    check("phone theme %r is in panel.js, panel.css and the Mac app" % _theme,
          ('"%s"' % _theme) in _panel_js
          and _css_ok
          and ('@"%s"' % _theme) in _mac_app)

print()
if failures:
    print("FAILED: %s" % ", ".join(failures))
    sys.exit(1)
print("ALL SERVER TESTS PASSED")
