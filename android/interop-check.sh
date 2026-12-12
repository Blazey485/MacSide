#!/usr/bin/env bash
# Interop check: start the real MacSide server locally, then run the JVM
# InteropLiveTest (which mints headers with the app's own Kotlin AuthCrypto
# code) against it. Confirms GET /status returns 200 with a correct header
# and 401 without one / with a wrong token.
#
# Repeatable:  android/interop-check.sh
# Needs: python3, openssl (used by the server), curl, JDK 17 on PATH
# (or JAVA_HOME set), and the Android SDK configured via android/local.properties.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
PORT="${MACSIDE_INTEROP_PORT:-47931}"
BASE_URL="http://127.0.0.1:${PORT}"
TOKEN="testtoken"

STATE_DIR="$(mktemp -d)"
SERVER_PID=""
SERVER_LOG="$(mktemp)"

cleanup() {
  if [ -n "$SERVER_PID" ]; then
    kill "$SERVER_PID" 2>/dev/null || true
    wait "$SERVER_PID" 2>/dev/null || true
  fi
  rm -rf "$STATE_DIR" "$SERVER_LOG"
}
trap cleanup EXIT

if ! command -v java >/dev/null 2>&1 && [ -z "${JAVA_HOME:-}" ]; then
  echo "FAIL: java not found. Install JDK 17 and put it on PATH (or set JAVA_HOME)."
  exit 1
fi

echo "== Starting real server: MACSIDE_STATE_DIR=$STATE_DIR python3 macos/server.py --host 127.0.0.1 --port $PORT --token $TOKEN"
MACSIDE_STATE_DIR="$STATE_DIR" python3 "$REPO_ROOT/macos/server.py" \
  --host 127.0.0.1 --port "$PORT" --token "$TOKEN" >"$SERVER_LOG" 2>&1 &
SERVER_PID=$!

echo "== Waiting for $BASE_URL/health"
healthy=""
for _ in $(seq 1 60); do
  if curl -fsS "$BASE_URL/health" >/dev/null 2>&1; then
    healthy=1
    break
  fi
  sleep 0.5
done
if [ -z "$healthy" ]; then
  echo "FAIL: server did not become healthy. Server log:"
  cat "$SERVER_LOG"
  exit 1
fi
echo "Server is up."

echo "== Running InteropLiveTest against $BASE_URL (app AuthCrypto code via Gradle)"
export MACSIDE_INTEROP_BASE_URL="$BASE_URL"
export MACSIDE_INTEROP_TOKEN="$TOKEN"
(cd "$SCRIPT_DIR" && ./gradlew :app:testDebugUnitTest \
  --tests "com.macside.android.InteropLiveTest" 2>&1 | tail -n 25)
RESULT=${PIPESTATUS[0]:-$?}
# PIPESTATUS is bash-only and lost after the subshell pipeline in some shells;
# re-derive the result from the JUnit XML instead (authoritative either way).
TEST_XML="$SCRIPT_DIR/app/build/test-results/testDebugUnitTest/TEST-com.macside.android.InteropLiveTest.xml"
if [ -f "$TEST_XML" ]; then
  echo "== InteropLiveTest output:"
  python3 - "$TEST_XML" <<'PY'
import sys, xml.etree.ElementTree as ET
root = ET.parse(sys.argv[1]).getroot()
print(f"tests={root.get('tests')} failures={root.get('failures')} errors={root.get('errors')} skipped={root.get('skipped')}")
out = root.find("system-out")
if out is not None and out.text:
    print(out.text.strip())
PY
  if grep -q 'failures="0" errors="0"' "$TEST_XML" && grep -q 'skipped="0"' "$TEST_XML"; then
    RESULT=0
  else
    RESULT=1
  fi
fi

echo "== Server log (tail)"
tail -n 20 "$SERVER_LOG" || true

if [ "$RESULT" -eq 0 ]; then
  echo "INTEROP CHECK PASSED"
else
  echo "INTEROP CHECK FAILED"
fi
exit "$RESULT"
