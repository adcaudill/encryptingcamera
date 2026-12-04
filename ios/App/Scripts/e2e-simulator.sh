#!/usr/bin/env bash
# End-to-end plaintext-hygiene check on the iOS Simulator.
#
# Builds a fresh install and configures a throwaway age key. With
# static-sim-cam installed, the app gets a simulated camera and takes photos
# through the real capture path; without it, simulated captures go through
# encrypt-and-store only. Then verifies:
#   1. every capture decrypts with the stock `age` CLI to a JPEG (and, with
#      the simulated camera, is the camera's frame, stored as an iPhone
#      stores a portrait photo: landscape pixels plus an orientation tag);
#   1b. with the simulated camera: a photo of an orientation grid, with
#      iPhone-style metadata (GPS, capture time, camera, lens, MakerNote),
#      displays upright, and `ecam decrypt` names it by capture time while
#      `ecam decrypt --strip-metadata` removes that metadata and keeps it
#      upright (needs Go to build ecam);
#   2. app-switcher snapshots, taken from the camera screen and with a sheet
#      open, show only the privacy cover or the blank launch screen
#      (snapshot_check.py);
#   3. no unencrypted image data exists anywhere in the app container: no
#      JPEG, PNG, HEIC, TIFF, or other image signature, and no raw pixels of
#      the simulated captures' canary color (leak_scan.py).
# Both checkers self-test first: the snapshot check must reject screenshots
# of the camera screen and the sheet, and the leak scan must find planted
# copies of a real capture in each format.
#
# Requires: xcodegen, age (brew install xcodegen age), python3.
# Recommended: static-sim-cam 0.2+ (brew install adcaudill/tap/static-sim-cam),
# or STATIC_SIM_CAM=/path/to/static-sim-cam, and Go (for the ecam checks).
# REQUIRE_SIM_CAMERA=1 makes both mandatory (CI).
# Usage: Scripts/e2e-simulator.sh [simulator-udid]
set -euo pipefail

cd "$(dirname "$0")/.."
BUNDLE=com.encryptingcamera.ecam
WORK="$(mktemp -d)"
trap 'rm -f "$WORK/key.txt"' EXIT

SIM="${1:-$(xcrun simctl list devices available -j | python3 -c '
import json, sys
devs = [d for rt in json.load(sys.stdin)["devices"].values() for d in rt if d["name"].startswith("iPhone")]
print(devs[0]["udid"])')}"
echo "simulator: $SIM"
echo "work dir:  $WORK"

xcodegen -q
xcodebuild -project ECam.xcodeproj -scheme ECam -destination "id=$SIM" \
  -derivedDataPath "$WORK/dd" -quiet build

fail=0

# Info.plist must expose captures in the Files app and must never request
# Photos or Location access. (Xcode silently ignores some INFOPLIST_KEY_*
# build settings, so check the built product rather than the project.)
PLIST="$WORK/dd/Build/Products/Debug-iphonesimulator/ECam.app/Info.plist"
for key in UIFileSharingEnabled LSSupportsOpeningDocumentsInPlace; do
  if [[ "$(plutil -extract "$key" raw -o - "$PLIST" 2>/dev/null)" == "true" ]]; then
    echo "ok   Info.plist $key = true"
  else
    echo "FAIL Info.plist $key missing or not true"; fail=1
  fi
done
forbidden="$(plutil -p "$PLIST" | grep -oE 'NS(PhotoLibrary|PhotoLibraryAdd|Location[A-Za-z]*)UsageDescription' || true)"
if [[ -n "$forbidden" ]]; then
  echo "FAIL Info.plist requests forbidden permissions: $forbidden"; fail=1
else
  echo "ok   Info.plist requests no Photos or Location access"
fi

# `simctl boot` returns before the simulator has finished booting; wait.
xcrun simctl bootstatus "$SIM" -b >/dev/null
xcrun simctl uninstall "$SIM" "$BUNDLE" 2>/dev/null || true
xcrun simctl keychain "$SIM" reset
xcrun simctl install "$SIM" "$WORK/dd/Build/Products/Debug-iphonesimulator/ECam.app"
xcrun simctl privacy "$SIM" grant camera "$BUNDLE"

age-keygen -o "$WORK/key.txt" 2>/dev/null
RECIPIENT="$(age-keygen -y "$WORK/key.txt")"

# The canary color fills every capture; the leak scan looks for its raw pixels.
CANARY="$(sed -nE 's/.*simulatedCaptureCanary = \(red: 0x(..), green: 0x(..), blue: 0x(..)\).*/\1\2\3/p' ECam/App/AppModel.swift)"
if [[ ! "$CANARY" =~ ^[0-9A-Fa-f]{6}$ ]]; then
  echo "FAIL could not read simulatedCaptureCanary from AppModel.swift"
  exit 1
fi

# Camera. With static-sim-cam (https://github.com/adcaudill/static-sim-cam),
# the app gets a simulated camera showing the canary color: photos go through
# the real capture path (CameraController, the photo delegate,
# fileDataRepresentation), and the camera screen and QR scanner show a live
# preview while snapshots are taken. Without it, the app's simulated captures
# exercise only encrypt-and-store. Set STATIC_SIM_CAM to its path if it isn't
# on PATH; CI sets REQUIRE_SIM_CAMERA=1 so a missing tool fails the run.
SSC="${STATIC_SIM_CAM:-$(command -v static-sim-cam || true)}"
if [[ -n "$SSC" ]]; then
  # Clear settings left from other runs (lenses, metadata profile), then show
  # the canary color in a portrait frame.
  "$SSC" reset --device "$SIM" --json >/dev/null
  "$SSC" set "solid:#$CANARY" --width 1440 --height 1920 --device "$SIM" --json >/dev/null
  CAPTURE_ARGS=(-debugCameraCaptures 3)
  echo "ok   simulated camera: $("$SSC" --version) (canary #$CANARY)"
  # Reads orientation, displayed corners, and metadata from decrypted photos.
  PHOTO_INFO="$WORK/photo_info"
  swiftc -O Scripts/photo_info.swift -o "$PHOTO_INFO"
elif [[ "${REQUIRE_SIM_CAMERA:-}" == "1" ]]; then
  echo "FAIL static-sim-cam is required (REQUIRE_SIM_CAMERA=1) but wasn't found"
  exit 1
else
  CAPTURE_ARGS=(-debugSimulateCaptures 3)
  echo "skip simulated camera (static-sim-cam not found): captures bypass the camera"
fi

# Launches the app (terminating a running instance) with the simulated
# camera, if there is one, passing "$@" as launch arguments.
launch_app() {
  if [[ -n "$SSC" ]]; then
    "$SSC" launch "$BUNDLE" --grant-camera --device "$SIM" --json -- "$@" >/dev/null
  else
    xcrun simctl terminate "$SIM" "$BUNDLE" 2>/dev/null || true
    xcrun simctl launch "$SIM" "$BUNDLE" "$@" >/dev/null
  fi
}

# Checks a decrypted photo with photo_info: $3 is a Python expression over
# its JSON, as `d`. Prints ok/FAIL with label $1.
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

launch_app -debugRecipient "$RECIPIENT" "${CAPTURE_ARGS[@]}"
C="$(xcrun simctl get_app_container "$SIM" "$BUNDLE" data)"
for _ in $(seq 20); do
  [[ "$(find "$C/Documents" -name '*.age' 2>/dev/null | wc -l)" -ge 3 ]] && break
  sleep 1
done
sleep 1
xcrun simctl io "$SIM" screenshot "$WORK/camera.png" >/dev/null 2>&1
# Background the app so iOS writes app-switcher snapshots.
xcrun simctl launch "$SIM" com.apple.Preferences >/dev/null
sleep 4

n=0
for f in "$C"/Documents/*.age; do
  [[ -e "$f" ]] || continue
  n=$((n + 1))
  if age -d -i "$WORK/key.txt" -o "$WORK/capture-$n.jpg" "$f" \
     && [[ "$(head -c 3 "$WORK/capture-$n.jpg" | xxd -p)" == "ffd8ff" ]]; then
    echo "ok   decrypts to JPEG: ${f##*/}"
  else
    echo "FAIL does not decrypt to JPEG: ${f##*/}"; fail=1
    continue
  fi
  # A camera capture is the simulated camera's 1440x1920 frame (simulated
  # captures are 1200x1600), so this confirms the real capture path ran. In
  # portrait it's stored as an iPhone stores it: 1920x1440 sensor pixels and
  # EXIF orientation 6, displaying as 1440x1920.
  if [[ -n "$SSC" ]]; then
    photo_expect "came from the camera, stored as a portrait iPhone photo: ${f##*/}" "$WORK/capture-$n.jpg" \
      'd["displayed"] == [1440, 1920] and d["pixels"] == [1920, 1440] and d["orientation"] == 6'
  fi
done
[[ $n -eq 3 ]] || { echo "FAIL expected 3 captures, found $n"; fail=1; }

# Check the app-switcher snapshots iOS has written so far (labelled $1): each
# must be the privacy cover or a blank launch screen. PNG copies are kept in
# $WORK for anyone who wants to look.
check_snapshots() {
  local i=0 snap pngs=()
  while IFS= read -r -d '' snap; do
    i=$((i + 1))
    if ! sips -s format png "$snap" --out "$WORK/snapshot-$1-$i.png" >/dev/null 2>&1; then
      echo "FAIL could not read snapshot ${snap##*/} ($1)"; fail=1
      continue
    fi
    pngs+=("$WORK/snapshot-$1-$i.png")
  done < <(find "$C/Library/SplashBoard" -name '*.ktx' -print0 2>/dev/null)
  if [[ $i -eq 0 ]]; then
    echo "FAIL no app-switcher snapshots were written ($1)"; fail=1
    return
  fi
  python3 -I Scripts/snapshot_check.py "${pngs[@]}" || fail=1
}
check_snapshots camera

# Again with a sheet open: the QR scanner, which shows a live camera preview
# (with the simulated camera, the canary color). The privacy cover must sit
# above sheets, not just the camera screen.
xcrun simctl terminate "$SIM" "$BUNDLE" 2>/dev/null || true
find "$C/Library/SplashBoard" -name '*.ktx' -delete 2>/dev/null || true
launch_app -debugPresentSheet addKey
sleep 4
xcrun simctl io "$SIM" screenshot "$WORK/sheet.png" >/dev/null 2>&1
xcrun simctl launch "$SIM" com.apple.Preferences >/dev/null
sleep 4
check_snapshots sheet

# The snapshot check must reject what the app actually showed: the camera
# screen and the open sheet (screenshots taken while active).
python3 -I Scripts/snapshot_check.py --expect-fail "$WORK/camera.png" "$WORK/sheet.png" || fail=1

# Orientation and metadata, through to ecam. The simulated camera shows an
# orientation grid and writes iPhone-style metadata (GPS, capture time,
# camera, lens, MakerNote). The photo must display upright; `ecam decrypt`
# must name it by capture time; and `--strip-metadata` must remove the
# identifying metadata while keeping it upright.
if [[ -n "$SSC" ]]; then
  if ! command -v go >/dev/null; then
    if [[ "${REQUIRE_SIM_CAMERA:-}" == "1" ]]; then
      echo "FAIL Go is required to build ecam (REQUIRE_SIM_CAMERA=1) but wasn't found"; fail=1
    else
      echo "skip ecam metadata checks (Go not found)"
    fi
  else
    ECAM="$WORK/ecam"
    go -C ../../cli build -o "$ECAM" ./cmd/ecam
    PASS="correct horse battery staple"
    printf '%s\n%s\n' "$PASS" "$PASS" | "$ECAM" init --identity "$WORK/ecam-id.age" >/dev/null
    ECAM_RECIPIENT="$(printf '%s\n' "$PASS" | "$ECAM" key --identity "$WORK/ecam-id.age" 2>/dev/null \
      | sed -n 's/^Public key: *//p')"

    "$SSC" set pattern:grid --width 1440 --height 1920 --photo-metadata iphone-location \
      --device "$SIM" --json >/dev/null
    before="$(ls "$C/Documents")"
    # Adds ecam's key as a second recipient, then takes one photo.
    launch_app -debugRecipient "$ECAM_RECIPIENT" -debugCameraCaptures 1
    new=""
    for _ in $(seq 20); do
      new="$(comm -13 <(echo "$before") <(ls "$C/Documents") | grep '\.age$' | head -1 || true)"
      [[ -n "$new" ]] && break
      sleep 1
    done
    if [[ -z "$new" ]]; then
      echo "FAIL the metadata photo wasn't taken"; fail=1
    else
      mkdir -p "$WORK/meta-in"
      cp "$C/Documents/$new" "$WORK/meta-in/"
      age -d -i "$WORK/key.txt" -o "$WORK/meta.jpg" "$WORK/meta-in/$new"
      photo_expect "the photo displays upright (orientation 6 applied)" "$WORK/meta.jpg" \
        "d['orientation'] == 6 and $UPRIGHT"
      photo_expect "the photo carries iPhone-style metadata (GPS, capture time, camera, lens, MakerNote)" "$WORK/meta.jpg" \
        'd["gps"] and d["makerNote"] and d["dateTimeOriginal"] and d["make"] == "Apple" and d["lensModel"]'

      # Two keys are set up now (the age key and ecam's), so --recipients 2.
      printf '%s\n' "$PASS" | "$ECAM" decrypt --identity "$WORK/ecam-id.age" --recipients 2 \
        --out "$WORK/meta-out" "$WORK/meta-in" >/dev/null
      taken="$(python3 -I -c 'import json, sys; print(json.loads(sys.argv[1])["dateTimeOriginal"])' "$("$PHOTO_INFO" "$WORK/meta.jpg")")"
      want="$(echo "$taken" | sed -E 's/^([0-9]{4}):([0-9]{2}):([0-9]{2}) ([0-9]{2}):([0-9]{2}):([0-9]{2})$/\1\2\3-\4\5\6/')_${new%.age}.jpg"
      [[ -f "$WORK/meta-out/$want" ]] && echo "ok   ecam decrypt names the photo by its capture time: $want" \
        || { echo "FAIL ecam decrypt didn't write $want: $(ls "$WORK/meta-out" 2>/dev/null)"; fail=1; }

      printf '%s\n' "$PASS" | "$ECAM" decrypt --identity "$WORK/ecam-id.age" --recipients 2 --strip-metadata \
        --out "$WORK/meta-clean" "$WORK/meta-in" >/dev/null
      clean="$(ls "$WORK"/meta-clean/*.jpg 2>/dev/null | head -1)"
      if [[ -z "$clean" ]]; then
        echo "FAIL ecam decrypt --strip-metadata wrote nothing"; fail=1
      else
        photo_expect "ecam --strip-metadata removes GPS, capture time, camera, lens, and MakerNote" "$clean" \
          'not d["gps"] and not d["makerNote"] and d["dateTimeOriginal"] is None and d["make"] is None and d["model"] is None and d["lensModel"] is None'
        photo_expect "the stripped photo still displays upright" "$clean" "d['orientation'] == 6 and $UPRIGHT"
      fi
    fi
  fi
fi

# Leak scan of the whole container, after both runs. First, a self-test: the
# scanner must find leaked copies of a real capture in every format it
# checks, including raw pixels decoded from it (which also confirms the
# canary color matches the captures).
python3 -I Scripts/leak_scan.py --canary "$CANARY" --self-test "$WORK/capture-1.jpg" || fail=1
python3 -I Scripts/leak_scan.py --canary "$CANARY" "$C" || fail=1

exit $fail
