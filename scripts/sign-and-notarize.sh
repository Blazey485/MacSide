#!/bin/zsh
# Created by @Blazey485 — MacSide · https://github.com/Blazey485/MacSide
# SPDX-License-Identifier: MIT
# Developer ID sign + notarize MacSide.app, then rebuild the release ZIP and
# its SHA256SUMS manifest.
#
# Secrets are never put in process arguments:
#   MACOS_CERTIFICATE         base64-encoded Developer ID Application .p12
#   MACOS_CERTIFICATE_PASSWORD  PKCS#12 passphrase (only given to openssl via env)
#   APPLE_ID / APPLE_APP_PASSWORD  used through a temporary notarytool keychain
#                              profile; the password is typed into its secure
#                              prompt over a pty, never as --password
#   APPLE_TEAM_ID             Developer Team ID
#
# Notarization auth, in order of preference:
#   MACSIDE_NOTARY_KEYCHAIN_PROFILE  an existing notarytool profile
#   APPLE_API_KEY (+ APPLE_API_KEY_ID, APPLE_API_ISSUER)  base64 .p8 API key
#   APPLE_ID + APPLE_APP_PASSWORD + APPLE_TEAM_ID  temporary profile
# APPLE_TEAM_ID is used only as a notarytool credential for that temporary
# profile. It is not an update-verification requirement: GitHub releases are
# unsigned and updaters verify SHA256SUMS checksums instead.
set -eu

APP_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP="$APP_DIR/MacSide.app"
HELPER="$APP_DIR/scripts/verify-release.sh"
TEAM_ID="${MACSIDE_TEAM_ID:-${APPLE_TEAM_ID:-}}"

die() {
    echo "sign-and-notarize: $*" >&2
    exit 1
}

# Rebuild before signing. Once the bundle is signed we must not touch it, so
# freshness is guaranteed up front here instead of inside make-dmg/make-release
# (which therefore skip their own rebuild below).
. "$APP_DIR/scripts/lib/app-stale.sh"
if macside_app_is_stale "$APP_DIR"; then
    echo "sign-and-notarize: MacSide.app is out of date with its sources, rebuilding"
    /bin/zsh "$APP_DIR/scripts/build-app.sh" || die "could not rebuild MacSide.app before signing"
fi

: "${MACOS_CERTIFICATE:?MACOS_CERTIFICATE is required}"
: "${MACOS_CERTIFICATE_PASSWORD:?MACOS_CERTIFICATE_PASSWORD is required}"
: "${APPLE_TEAM_ID:?APPLE_TEAM_ID is required}"
[ -n "$TEAM_ID" ] || die "expected Team ID is empty"
[ -f "$HELPER" ] || die "verification helper is missing"

PY=/usr/bin/python3
[ -x "$PY" ] || PY="$(command -v python3 2>/dev/null || true)"
[ -n "$PY" ] || die "python3 is required for secret-safe prompting"

TMP="$(/usr/bin/mktemp -d /tmp/macside-sign.XXXXXX)" || die "could not create temporary directory"
/bin/chmod 700 "$TMP" || die "could not protect temporary directory"
KEYCHAIN="$TMP/macside.keychain-db"
EXISTING=""

cleanup() {
    if [ -n "${EXISTING:-}" ]; then
        RESTORE=("${(@f)EXISTING}")
        if [ "${#RESTORE[@]}" -gt 0 ]; then
            /usr/bin/security list-keychains -d user -s "${RESTORE[@]}" >/dev/null 2>&1 || true
        fi
    fi
    if [ -e "$KEYCHAIN" ]; then
        /usr/bin/security delete-keychain "$KEYCHAIN" >/dev/null 2>&1 || true
    fi
    /bin/rm -rf "$TMP" || true
}
trap cleanup EXIT

# security's create/unlock -p and -P flags expose passwords in argv. Feed the
# interactive prompts over a pty (local echo off) instead; the generated,
# short-lived password exists only in this helper's environment.
KEYCHAIN_PASSWORD="$(/usr/bin/openssl rand -base64 32)" || die "could not generate keychain password"
if ! MACSIDE_KEYCHAIN_PASSWORD="$KEYCHAIN_PASSWORD" "$PY" - "$KEYCHAIN" <<'PY'
import os
import pty
import select
import subprocess
import sys
import termios
import time

keychain = sys.argv[1]
password = os.environ.get("MACSIDE_KEYCHAIN_PASSWORD", "")
if not password:
    raise SystemExit("empty keychain password")


def prompt(argv, needles, replies, timeout=30):
    master, slave = pty.openpty()
    settings = termios.tcgetattr(slave)
    settings[3] &= ~termios.ECHO
    termios.tcsetattr(slave, termios.TCSANOW, settings)
    process = subprocess.Popen(
        argv, stdin=slave, stdout=slave, stderr=slave, close_fds=True
    )
    os.close(slave)
    output = b""
    index = 0
    deadline = time.time() + timeout
    while time.time() < deadline:
        ready, _, _ = select.select([master], [], [], 1)
        if ready:
            try:
                chunk = os.read(master, 4096)
            except OSError:
                break
            if not chunk:
                break
            output += chunk
            while index < len(needles) and needles[index] in output.lower():
                os.write(master, replies[index].encode("utf-8") + b"\n")
                index += 1
        if process.poll() is not None:
            break
    if process.poll() is None:
        try:
            process.wait(timeout=10)
        except Exception:
            process.terminate()
            try:
                process.wait(timeout=5)
            except Exception:
                process.kill()
            raise SystemExit("timed out waiting for security prompt")
    os.close(master)
    if process.returncode != 0:
        safe = output.replace(password.encode("utf-8"), b"<redacted>")
        raise SystemExit("security command failed: %s" % safe.decode("utf-8", "replace")[-300:])
    return output

prompt(
    ["/usr/bin/security", "create-keychain", keychain],
    [b"password for new keychain", b"retype password for new keychain"],
    [password, password],
)
if subprocess.call(
    ["/usr/bin/security", "set-keychain-settings", "-lut", "21600", keychain],
    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
) != 0:
    raise SystemExit("could not configure keychain")
prompt(
    ["/usr/bin/security", "unlock-keychain", keychain],
    [b"password to unlock"],
    [password],
)
PY
    then
    die "could not create/unlock temporary keychain"
fi

# Decode the PKCS#12 and convert it to a passwordless PEM bundle. The PKCS#12
# passphrase is exposed only to this one openssl process via its environment.
if ! printf '%s' "$MACOS_CERTIFICATE" \
    | /usr/bin/base64 --decode > "$TMP/cert.p12" 2>/dev/null; then
    die "could not decode MACOS_CERTIFICATE"
fi
/bin/chmod 600 "$TMP/cert.p12" || die "could not protect certificate file"
if ! MACOS_CERTIFICATE_PASSWORD="$MACOS_CERTIFICATE_PASSWORD" \
    /usr/bin/openssl pkcs12 -in "$TMP/cert.p12" -out "$TMP/cert.pem" \
    -nodes -passin env:MACOS_CERTIFICATE_PASSWORD >/dev/null 2>&1; then
    die "could not convert the signing certificate to PEM"
fi
/bin/chmod 600 "$TMP/cert.pem" || die "could not protect PEM file"
/bin/rm -f "$TMP/cert.p12" || die "could not remove the decoded PKCS#12"
unset MACOS_CERTIFICATE MACOS_CERTIFICATE_PASSWORD

# Import with no -P argument: the PEM private key is unencrypted. codesign is
# the only application trusted to use it.
/usr/bin/security import "$TMP/cert.pem" -k "$KEYCHAIN" -f pemseq \
    -T /usr/bin/codesign >/dev/null 2>&1 || die "could not import signing identity"
if ! printf '%s\n' "$KEYCHAIN_PASSWORD" \
    | /usr/bin/security set-key-partition-list -S apple-tool:,apple:,codesign: \
    -s -k - "$KEYCHAIN" >/dev/null 2>&1; then
    die "could not set key partition list"
fi
unset KEYCHAIN_PASSWORD

# Keep the runner's existing keychains available so Xcode tools still work.
EXISTING="$(/usr/bin/security list-keychains -d user | /usr/bin/tr -d '"')" \
    || die "could not list keychains"
KEYCHAINS=("$KEYCHAIN")
for kc in ${(f)EXISTING}; do
    [ -n "$kc" ] || continue
    KEYCHAINS+=("$kc")
done
/usr/bin/security list-keychains -d user -s "${KEYCHAINS[@]}" >/dev/null 2>&1 \
    || die "could not update the keychain search list"

IDENTITY="$(/usr/bin/security find-identity -v -p codesigning "$KEYCHAIN" 2>/dev/null \
    | /usr/bin/grep 'Developer ID Application' \
    | /usr/bin/head -1 \
    | /usr/bin/sed -E 's/.*"([^"]+)".*/\1/')"
[ -n "$IDENTITY" ] || die "no Developer ID Application identity found"
echo "Signing with: $IDENTITY"

/usr/bin/codesign --force --deep --sign "$IDENTITY" \
    --options runtime --timestamp --keychain "$KEYCHAIN" "$APP" \
    || die "codesign failed"
/usr/bin/codesign --verify --deep --strict --verbose=2 "$APP" >/dev/null 2>&1 \
    || die "code signature verification failed"

NOTARIZE_ZIP="$TMP/MacSide-notarize.zip"
/usr/bin/ditto -c -k --keepParent "$APP" "$NOTARIZE_ZIP" >/dev/null 2>&1 \
    || die "could not create notarization archive"

PROFILE="${MACSIDE_NOTARY_KEYCHAIN_PROFILE:-${NOTARY_KEYCHAIN_PROFILE:-}}"
API_KEY="${APPLE_API_KEY:-}"
API_KEY_ID="${APPLE_API_KEY_ID:-}"
API_ISSUER="${APPLE_API_ISSUER:-}"
TEMP_PROFILE=""

if [ -n "$PROFILE" ]; then
    # Preferred: credentials already stored with `notarytool store-credentials`.
    /usr/bin/xcrun notarytool submit "$NOTARIZE_ZIP" \
        --keychain-profile "$PROFILE" --wait || die "notarization failed"
elif [ -n "$API_KEY" ] && [ -n "$API_KEY_ID" ]; then
    # App Store Connect API key: only a file path and identifiers reach argv.
    if ! printf '%s' "$API_KEY" \
        | /usr/bin/base64 --decode > "$TMP/api-key.p8" 2>/dev/null; then
        die "could not decode APPLE_API_KEY"
    fi
    /bin/chmod 600 "$TMP/api-key.p8" || die "could not protect API key"
    ARGS=(--key "$TMP/api-key.p8" --key-id "$API_KEY_ID")
    if [ -n "$API_ISSUER" ]; then ARGS+=(--issuer "$API_ISSUER"); fi
    /usr/bin/xcrun notarytool submit "$NOTARIZE_ZIP" "${ARGS[@]}" --wait \
        || die "notarization failed"
    unset APPLE_API_KEY
else
    : "${APPLE_ID:?APPLE_ID is required for notarization}"
    : "${APPLE_APP_PASSWORD:?APPLE_APP_PASSWORD is required for notarization}"

    # Store the app-specific password in a temporary notarytool profile. The
    # password is read from the environment by the helper and written only to
    # notarytool's secure prompt (over a pty with local echo disabled).
    TEMP_PROFILE="macside-notary-$$"
    if ! APPLE_APP_PASSWORD="$APPLE_APP_PASSWORD" "$PY" - \
        "$TEMP_PROFILE" "$APPLE_ID" "$APPLE_TEAM_ID" "$KEYCHAIN" <<'PY'
import os
import pty
import select
import subprocess
import sys
import termios
import time

profile, apple_id, team_id, keychain = sys.argv[1:5]
password = os.environ.get("APPLE_APP_PASSWORD", "")
if not password:
    raise SystemExit("APPLE_APP_PASSWORD is empty")

argv = [
    "/usr/bin/xcrun", "notarytool", "store-credentials", profile,
    "--apple-id", apple_id, "--team-id", team_id,
    "--keychain", keychain, "--no-validate",
]
master, slave = pty.openpty()
settings = termios.tcgetattr(slave)
settings[3] &= ~termios.ECHO
termios.tcsetattr(slave, termios.TCSANOW, settings)
process = subprocess.Popen(
    argv, stdin=slave, stdout=slave, stderr=slave, close_fds=True
)
os.close(slave)

output = b""
sent = False
deadline = time.time() + 120
while time.time() < deadline:
    ready, _, _ = select.select([master], [], [], 1)
    if ready:
        try:
            chunk = os.read(master, 4096)
        except OSError:
            break
        if not chunk:
            break
        output += chunk
        if not sent and b"password" in output.lower():
            os.write(master, password.encode("utf-8") + b"\n")
            sent = True
    if process.poll() is not None:
        break

if process.poll() is None:
    try:
        process.wait(timeout=10)
    except Exception:
        process.terminate()
        try:
            process.wait(timeout=5)
        except Exception:
            process.kill()
        raise SystemExit("timed out storing notary credentials")
if process.returncode != 0 or not sent:
    safe = output.replace(password.encode("utf-8"), b"<redacted>")
    raise SystemExit("could not store notary credentials: %s" % safe.decode("utf-8", "replace")[-500:])
PY
    then
        die "could not configure notarization credentials"
    fi
    unset APPLE_APP_PASSWORD APPLE_ID
    /usr/bin/xcrun notarytool submit "$NOTARIZE_ZIP" \
        --keychain-profile "$TEMP_PROFILE" --keychain "$KEYCHAIN" --wait \
        || die "notarization failed"
fi

/usr/bin/xcrun stapler staple "$APP" || die "stapling failed"
/usr/bin/xcrun stapler validate "$APP" || die "stapled ticket validation failed"
/bin/zsh "$HELPER" verify-app "$APP" || die "signed/notarized app failed verification"

# Build a drag-to-Applications DMG from the signed, stapled app. Freshness was
# already guaranteed before signing, so no rebuild is allowed here.
MACSIDE_SKIP_APP_BUILD=1 \
    /bin/zsh "$APP_DIR/scripts/make-dmg.sh" "$APP_DIR/MacSide.dmg" || die "could not build DMG"

# Notarize and staple the DMG too. The same credentials/profile used for the
# app are available above.
DMG="$APP_DIR/MacSide.dmg"
if [ -n "$PROFILE" ]; then
    /usr/bin/xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait || die "DMG notarization failed"
elif [ -n "$API_KEY" ] && [ -n "$API_KEY_ID" ]; then
    ARGS=(--key "$TMP/api-key.p8" --key-id "$API_KEY_ID")
    if [ -n "$API_ISSUER" ]; then ARGS+=(--issuer "$API_ISSUER"); fi
    /usr/bin/xcrun notarytool submit "$DMG" "${ARGS[@]}" --wait || die "DMG notarization failed"
elif [ -n "$TEMP_PROFILE" ]; then
    /usr/bin/xcrun notarytool submit "$DMG" --keychain-profile "$TEMP_PROFILE" --keychain "$KEYCHAIN" --wait || die "DMG notarization failed"
else
    die "no notarization credentials available for DMG"
fi
/usr/bin/xcrun stapler staple "$DMG" || die "DMG stapling failed"
/usr/bin/xcrun stapler validate "$DMG" || die "DMG stapled ticket validation failed"

# Rebuild the download with the signed, stapled app inside. The skip flag
# keeps make-release.sh from rebuilding (which would invalidate the signature).
MACSIDE_SKIP_LAUNCHER_BUILD=1 \
    /bin/zsh "$APP_DIR/scripts/make-release.sh" || die "could not rebuild release ZIP"
echo "Signed and notarized release is ready (ZIP + DMG)."
