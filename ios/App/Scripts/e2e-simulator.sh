#!/usr/bin/env bash
# End-to-end plaintext-hygiene check on the iOS Simulator.
#
# Builds a fresh install, configures a throwaway age key, runs simulated
# captures through the real encrypt-and-store path, then verifies:
#   1. every capture decrypts with the stock `age` CLI to a JPEG;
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

xcrun simctl boot "$SIM" 2>/dev/null || true
xcrun simctl uninstall "$SIM" "$BUNDLE" 2>/dev/null || true
xcrun simctl keychain "$SIM" reset
xcrun simctl install "$SIM" "$WORK/dd/Build/Products/Debug-iphonesimulator/ECam.app"
xcrun simctl privacy "$SIM" grant camera "$BUNDLE"

age-keygen -o "$WORK/key.txt" 2>/dev/null
RECIPIENT="$(age-keygen -y "$WORK/key.txt")"

xcrun simctl launch "$SIM" "$BUNDLE" -debugRecipient "$RECIPIENT" -debugSimulateCaptures 3 >/dev/null
sleep 4
xcrun simctl io "$SIM" screenshot "$WORK/camera.png" >/dev/null 2>&1
# Background the app so iOS writes app-switcher snapshots.
xcrun simctl launch "$SIM" com.apple.Preferences >/dev/null
sleep 4

C="$(xcrun simctl get_app_container "$SIM" "$BUNDLE" data)"

n=0
for f in "$C"/Documents/*.age; do
  n=$((n + 1))
  if age -d -i "$WORK/key.txt" -o "$WORK/capture-$n.jpg" "$f" \
     && [[ "$(head -c 3 "$WORK/capture-$n.jpg" | xxd -p)" == "ffd8ff" ]]; then
    echo "ok   decrypts to JPEG: ${f##*/}"
  else
    echo "FAIL does not decrypt to JPEG: ${f##*/}"; fail=1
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

# Again with a sheet open (the QR scanner, which shows a live camera preview
# on a device). The privacy cover must sit above sheets, not just the
# camera screen.
xcrun simctl terminate "$SIM" "$BUNDLE" 2>/dev/null || true
find "$C/Library/SplashBoard" -name '*.ktx' -delete 2>/dev/null || true
xcrun simctl launch "$SIM" "$BUNDLE" -debugPresentSheet addKey >/dev/null
sleep 4
xcrun simctl io "$SIM" screenshot "$WORK/sheet.png" >/dev/null 2>&1
xcrun simctl launch "$SIM" com.apple.Preferences >/dev/null
sleep 4
check_snapshots sheet

# The snapshot check must reject what the app actually showed: the camera
# screen and the open sheet (screenshots taken while active).
python3 -I Scripts/snapshot_check.py --expect-fail "$WORK/camera.png" "$WORK/sheet.png" || fail=1

# Leak scan of the whole container, after both runs. First, a self-test: the
# scanner must find leaked copies of a real capture in every format it
# checks, including raw pixels decoded from it (which also confirms the
# canary color below matches what the app renders).
CANARY="$(sed -nE 's/.*simulatedCaptureCanary = \(red: 0x(..), green: 0x(..), blue: 0x(..)\).*/\1\2\3/p' ECam/App/AppModel.swift)"
if [[ ! "$CANARY" =~ ^[0-9A-Fa-f]{6}$ ]]; then
  echo "FAIL could not read simulatedCaptureCanary from AppModel.swift"; fail=1
else
  python3 -I Scripts/leak_scan.py --canary "$CANARY" --self-test "$WORK/capture-1.jpg" || fail=1
  python3 -I Scripts/leak_scan.py --canary "$CANARY" "$C" || fail=1
fi

exit $fail
