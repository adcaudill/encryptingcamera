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
#     away on the camera screen;
#   - photos in each device orientation display upright, with the EXIF
#     orientation an iPhone writes (checked here);
#   - with ultra wide, wide, and telephoto lenses, the lens buttons appear, and
#     photos at 0.5, 3, and 1 carry each lens's EXIF (checked here).
#
# Requires: xcodegen, age, static-sim-cam 0.2+ (or STATIC_SIM_CAM=/path). Without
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

# Reads orientation, displayed corners, and metadata from decrypted photos.
PHOTO_INFO="$WORK/photo_info"
swiftc -O Scripts/photo_info.swift -o "$PHOTO_INFO"

# Runs one test with the camera showing source $2 (e.g. qr:TEXT,
# pattern:grid), plus any further `static-sim-cam set` options. $1 is a test
# in KeyScanUITests, or Class/test. Set UI_TESTS to a space-separated list of
# test names to run only those.
scenario() {
  local test="${1##*/}" source="$2" class=KeyScanUITests
  [[ "$1" == */* ]] && class="${1%%/*}"
  shift 2
  if [[ -n "${UI_TESTS:-}" && " $UI_TESTS " != *" $test "* ]]; then
    return 1
  fi
  xcrun simctl terminate "$SIM" "$BUNDLE" 2>/dev/null || true
  xcrun simctl uninstall "$SIM" "$BUNDLE" 2>/dev/null || true
  xcrun simctl keychain "$SIM" reset
  xcrun simctl install "$SIM" "$APP"
  xcrun simctl privacy "$SIM" grant camera "$BUNDLE"
  enroll_face_id
  # Start from defaults, so options like --lenses don't carry over.
  "$SSC" reset --device "$SIM" --json >/dev/null
  "$SSC" set "$source" --width 1440 --height 1920 "$@" --device "$SIM" --json >/dev/null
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

# Decrypts the scenario's photos with the private key, oldest first, to
# $WORK/<prefix>-1.jpg, -2.jpg, ... Prints ok/FAIL; sets PHOTOS to the count
# decrypted. $2 is the number expected.
decrypt_photos() {
  local prefix="$1" expected="$2" c f n=0
  c="$(xcrun simctl get_app_container "$SIM" "$BUNDLE" data)"
  # Oldest first: capture order.
  while IFS= read -r f; do
    n=$((n + 1))
    if age -d -i "$WORK/key.txt" -o "$WORK/$prefix-$n.jpg" "$c/Documents/$f" \
       && [[ "$(head -c 3 "$WORK/$prefix-$n.jpg" | xxd -p)" == "ffd8ff" ]]; then
      echo "ok   photo $n decrypts with the key's private key: $f"
    else
      echo "FAIL photo $n doesn't decrypt with the key's private key: $f"; fail=1
    fi
  done < <(ls -tr "$c/Documents" | grep '\.age$')
  [[ $n -eq $expected ]] || { echo "FAIL expected $expected photos, found $n"; fail=1; }
  PHOTOS=$n
}

# Checks a decrypted photo with photo_info: $3 is a Python expression over
# its JSON, as `d`.
photo_expect() {
  local label="$1" photo="$2" expr="$3" json
  if ! json="$("$PHOTO_INFO" "$photo")"; then
    echo "FAIL $label: can't read ${photo##*/}"; fail=1; return
  fi
  if python3 -I -c 'import json, sys; d = json.loads(sys.argv[1]); sys.exit(0 if eval(sys.argv[2]) else 1)' \
       "$json" "$expr"; then
    echo "ok   $label"
  else
    echo "FAIL $label: $json"; fail=1
  fi
}
UPRIGHT='d["corners"] == {"tl": "red", "tr": "green", "bl": "blue", "br": "yellow"}'

if scenario testScanningAKeyAddsItAndPhotosAreEncryptedToIt "qr:$RECIPIENT"; then
  # The photo the test took must be encrypted to the key it scanned.
  decrypt_photos scanned 1
fi
scenario testFailedAuthenticationAddsNoKey "qr:$RECIPIENT" || true
scenario testScanningASecretKeyIsRefused "qr:$SECRET" || true
scenario testScanningAnotherCodeIsRefused "qr:https://example.com/not-a-key" || true
scenario testScanningAKeyWithAHiddenCharacterIsRefused "qr:$ZWSP$RECIPIENT" || true
scenario testDoesntMatchAddsNoKey "qr:$RECIPIENT" || true
scenario OptionsUITests/testOptions "qr:$RECIPIENT" || true

# Photos in each device orientation (portrait, landscape left, landscape
# right, upside down) must each display upright, with the EXIF orientation an
# iPhone's back camera writes for that orientation (6, 1, 3, 8): the capture
# angle follows the device, and the pixels and tag agree.
if scenario CameraUITests/testPhotosInEachOrientation pattern:grid; then
  decrypt_photos orientation 4
  names=(portrait "landscape left" "landscape right" "upside down")
  tags=(6 1 3 8)
  for i in 1 2 3 4; do
    [[ -f "$WORK/orientation-$i.jpg" ]] || continue
    photo_expect "photo in ${names[$((i - 1))]} displays upright, EXIF orientation ${tags[$((i - 1))]}" \
      "$WORK/orientation-$i.jpg" "d['orientation'] == ${tags[$((i - 1))]} and $UPRIGHT"
  done
fi

# Lens buttons with a triple camera: photos taken at 0.5, 3, and 1 must come
# from the ultra wide, telephoto, and wide lenses (their focal lengths in
# the EXIF lens model, as an iPhone writes them).
if scenario CameraUITests/testLensButtons pattern:grid --lenses ultrawide,wide,tele --photo-metadata iphone; then
  decrypt_photos lens 3
  photo_expect "the 0.5 photo is from the ultra wide lens" "$WORK/lens-1.jpg" '" 2.22mm " in (d["lensModel"] or "")'
  photo_expect "the 3 photo is from the telephoto lens" "$WORK/lens-2.jpg" '" 9mm " in (d["lensModel"] or "")'
  photo_expect "the 1 photo is from the wide lens" "$WORK/lens-3.jpg" '" 6.765mm " in (d["lensModel"] or "")'
fi

exit $fail
