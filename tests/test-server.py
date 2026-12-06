#!/usr/bin/env python3
"""Server-level regression tests for the optimization pass.

Covers the three behavioural changes made in core/server.py:
  1. status/info caches refresh once at a time (no thundering herd),
  2. auto-backups are debounced into a single write,
  3. /pair/status is rate-limited and counts bad tokens as failures.
"""
import json
import os
import sys
import threading
import time
import urllib.error
import urllib.request

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "core"))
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
      cold_spawns == 2, "spawned %d commands" % cold_spawns)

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

print()
if failures:
    print("FAILED: %s" % ", ".join(failures))
    sys.exit(1)
print("ALL SERVER TESTS PASSED")
