#!/usr/bin/env bash
# UI tests with a simulated camera.
#
# Drives key setup through the app's real QR scanner: static-sim-cam
# (https://github.com/adcaudill/static-sim-cam) shows a generated QR code to
# the simulator's camera, and XCUITest (ECamUITests) taps through the app.
# Each scenario sets its own QR code and starts from a fresh install with an
# empty keychain:
#
#   - a valid key: the fingerprint shown matches the key's, confirming and
#     passing Face ID adds it, and a photo taken afterwards decrypts with the
#     matching private key (checked here, with the stock age CLI);
#   - a valid key, but Face ID doesn't match: no key is added;
#   - a secret key, another kind of QR code, and a key with a hidden U+200B
#     character: each is refused with the right message;
#   - "Doesn't match", then Cancel: no key is added;
#   - the options screen: defaults, turning key changes off needs Face ID
#     (fails, then passes), hiding capture times, and the key count going
#     away on the camera screen.
#
# Requires: xcodegen, age, static-sim-cam (or STATIC_SIM_CAM=/path). Without
# static-sim-cam the tests are skipped, unless REQUIRE_SIM_CAMERA=1 (CI).
# Usage: Scripts/ui-tests.sh [simulator-udid]
set -euo pipefail

cd "$(dirname "$0")/.."
BUNDLE=com.encryptingcamera.ecam
# UI_TESTS_WORK picks the work directory, e.g. so CI can keep the logs and
# result bundles (screenshots, recordings) of a failed run.
WORK="${UI_TESTS_WORK:-$(mktemp -d)}"
mkdir -p "$WORK"
trap 'rm -f "$WORK/key.txt"' EXIT

SSC="${STATIC_SIM_CAM:-$(command -v static-sim-cam || true)}"
if [[ -z "$SSC" ]]; then
  if [[ "${REQUIRE_SIM_CAMERA:-}" == "1" ]]; then
    echo "FAIL static-sim-cam is required (REQUIRE_SIM_CAMERA=1) but wasn't found"
    exit 1
  fi
  echo "skip UI tests: they need a simulated camera (brew install adcaudill/tap/static-sim-cam)"
  exit 0
fi

SIM="${1:-$(xcrun simctl list devices available -j | python3 -c '
import json, sys
devs = [d for rt in json.load(sys.stdin)["devices"].values() for d in rt if d["name"].startswith("iPhone")]
print(devs[0]["udid"])')}"
echo "simulator: $SIM"
echo "work dir:  $WORK"
echo "camera:    static-sim-cam $("$SSC" --version)"

xcodegen -q
xcodebuild -project ECam.xcodeproj -scheme ECamUITests -destination "id=$SIM" \
  -derivedDataPath "$WORK/dd" -quiet build-for-testing
APP="$WORK/dd/Build/Products/Debug-iphonesimulator/ECam.app"
# `simctl boot` returns before the simulator has finished booting; wait.
xcrun simctl bootstatus "$SIM" -b >/dev/null

# Adding a key requires owner authentication. Enroll simulated Face ID; the
# tests answer each prompt with a matching or non-matching face. Without
# enrollment iOS asks for the passcode instead, which the tests can't answer.
# Enrolling too early in boot is lost, so this runs again before each
# scenario (it's harmless when already enrolled).
enroll_face_id() {
  xcrun simctl spawn "$SIM" notifyutil -s com.apple.BiometricKit.enrollmentChanged 1
  xcrun simctl spawn "$SIM" notifyutil -p com.apple.BiometricKit.enrollmentChanged
}
enroll_face_id

age-keygen -o "$WORK/key.txt" 2>/dev/null
RECIPIENT="$(age-keygen -y "$WORK/key.txt")"
SECRET="$(grep '^AGE-SECRET-KEY-' "$WORK/key.txt")"
ZWSP="$(printf '\xe2\x80\x8b')"

# The injection variables for the test runner; injectStaticSimCam() in the
# tests forwards them to the app.
eval "$("$SSC" env --xctest --device "$SIM" | sed 's/^/export /')"
export TEST_RUNNER_ECAM_UI_RECIPIENT="$RECIPIENT"

fail=0

# Runs one test with the camera showing a QR code of $2. $1 is a test in
# KeyScanUITests, or Class/test. Set UI_TESTS to a space-separated list of
# test names to run only those.
scenario() {
  local test="${1##*/}" payload="$2" class=KeyScanUITests
  [[ "$1" == */* ]] && class="${1%%/*}"
  if [[ -n "${UI_TESTS:-}" && " $UI_TESTS " != *" $test "* ]]; then
    return 1
  fi
  xcrun simctl terminate "$SIM" "$BUNDLE" 2>/dev/null || true
  xcrun simctl uninstall "$SIM" "$BUNDLE" 2>/dev/null || true
  xcrun simctl keychain "$SIM" reset
  xcrun simctl install "$SIM" "$APP"
  xcrun simctl privacy "$SIM" grant camera "$BUNDLE"
  enroll_face_id
  "$SSC" set "qr:$payload" --width 1440 --height 1920 --device "$SIM" --json >/dev/null
  if xcodebuild test-without-building -project ECam.xcodeproj -scheme ECamUITests \
       -destination "id=$SIM" -derivedDataPath "$WORK/dd" \
       -only-testing:"ECamUITests/$class/$test" >"$WORK/$test.log" 2>&1; then
    echo "ok   $test"
    return 0
  fi
  echo "FAIL $test (log: $WORK/$test.log)"
  grep -E "error:|XCTAssert|failed" "$WORK/$test.log" | head -5 | sed 's/^/     /'
  fail=1
  return 1
}

if scenario testScanningAKeyAddsItAndPhotosAreEncryptedToIt "$RECIPIENT"; then
  # The photo the test took must be encrypted to the key it scanned.
  C="$(xcrun simctl get_app_container "$SIM" "$BUNDLE" data)"
  n=0
  for f in "$C"/Documents/*.age; do
    [[ -e "$f" ]] || continue
    n=$((n + 1))
    if age -d -i "$WORK/key.txt" -o "$WORK/photo-$n.jpg" "$f" \
       && [[ "$(head -c 3 "$WORK/photo-$n.jpg" | xxd -p)" == "ffd8ff" ]]; then
      echo "ok   the photo decrypts with the scanned key's private key: ${f##*/}"
    else
      echo "FAIL the photo doesn't decrypt with the scanned key: ${f##*/}"; fail=1
    fi
  done
  [[ $n -eq 1 ]] || { echo "FAIL expected 1 photo, found $n"; fail=1; }
fi
scenario testFailedAuthenticationAddsNoKey "$RECIPIENT" || true
scenario testScanningASecretKeyIsRefused "$SECRET" || true
scenario testScanningAnotherCodeIsRefused "https://example.com/not-a-key" || true
scenario testScanningAKeyWithAHiddenCharacterIsRefused "$ZWSP$RECIPIENT" || true
scenario testDoesntMatchAddsNoKey "$RECIPIENT" || true
scenario OptionsUITests/testOptions "$RECIPIENT" || true

exit $fail
