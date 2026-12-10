#!/usr/bin/env python3
# Created by @Blazey485 — MacSide · https://github.com/Blazey485/MacSide
# SPDX-License-Identifier: MIT
"""Regression test for the encrypted-auth path (server.decrypt_secret).

The browser encrypts the bearer token with RSA-OAEP-SHA256 before every
request; this checks the server still decrypts exactly what openssl (and
therefore panel.js) produces, fails closed on tampering, and records the
measured cost of the chosen implementation.
"""
import base64
import os
import subprocess
import sys
import tempfile
import time

# Same isolation as test-server.py: server.py captures state paths at
# import time, so point them at throwaway directories first.
os.environ.setdefault(
    "MACSIDE_STATE_DIR", tempfile.mkdtemp(prefix="macside-test-state-"))
os.environ["HOME"] = tempfile.mkdtemp(prefix="macside-test-home-")

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "macos"))
import server  # noqa: E402

OPENSSL = server.OPENSSL_BIN

# 1. Same startup path the server uses.
server._init_secret_crypto()
assert server.RSA_PRIVATE_PEM, "no private key"
assert server.RSA_N_HEX and server.RSA_E_HEX, "no public key"
print("key generated: %d-bit modulus, e=%s" % (len(server.RSA_N_HEX) * 4, server.RSA_E_HEX))

with tempfile.TemporaryDirectory() as tmp:
    priv = os.path.join(tmp, "key.pem")
    pub = os.path.join(tmp, "pub.pem")
    with open(priv, "wb") as handle:
        handle.write(server.RSA_PRIVATE_PEM)
    subprocess.run(
        [OPENSSL, "pkey", "-in", priv, "-pubout", "-out", pub],
        check=True, capture_output=True,
    )

    def encrypt(message):
        return subprocess.run(
            [OPENSSL, "pkeyutl", "-encrypt", "-pubin", "-inkey", pub,
             "-pkeyopt", "rsa_padding_mode:oaep",
             "-pkeyopt", "rsa_oaep_md:sha256",
             "-pkeyopt", "rsa_mgf1_md:sha256"],
            input=message, capture_output=True, check=True,
        ).stdout

    # 2. What panel.js actually sends: "token\ntimestamp\nnonce".
    message = b"0123456789abcdef\n1730000000\na1b2c3d4e5f60718"
    blob = base64.b64encode(encrypt(message)).decode("ascii")
    assert server.decrypt_secret(blob) == message.decode("utf-8"), "round trip failed"
    print("decrypt_secret() round trip OK")

    # 3. Fail closed.
    good = encrypt(message)
    tampered = bytearray(good)
    tampered[-1] ^= 0x01
    assert server.decrypt_secret(base64.b64encode(bytes(tampered)).decode()) is None
    assert server.decrypt_secret(base64.b64encode(good[:-1]).decode()) is None
    assert server.decrypt_secret("not base64!!") is None
    assert server.decrypt_secret("") is None
    assert server.decrypt_secret("A" * (server.MAX_TEXT_CHARS + 1)) is None
    print("tampered / truncated / malformed ciphertexts all rejected")

    # 4. The full auth header the panel builds.
    parsed = server.decrypt_auth_header(blob)
    assert parsed is not None, "decrypt_auth_header failed"
    token, when, nonce = parsed
    assert token == "0123456789abcdef" and nonce == "a1b2c3d4e5f60718"
    assert server.decrypt_auth_header(
        base64.b64encode(encrypt(b"only-one-line")).decode()
    ) is None, "malformed plaintext accepted"
    print("decrypt_auth_header() OK (token/timestamp/nonce split)")

    # 5. Cost per request. Recorded so a future change that makes this slower
    #    shows up here instead of on the phone.
    start = time.perf_counter()
    for _ in range(100):
        server.decrypt_secret(blob)
    print("cost: %.2f ms per authenticated request" % (
        (time.perf_counter() - start) * 1000 / 100))

print("\nALL CRYPTO TESTS PASSED")
