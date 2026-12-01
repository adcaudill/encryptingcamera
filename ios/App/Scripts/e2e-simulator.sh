#!/usr/bin/env bash
# End-to-end plaintext-hygiene check on the iOS Simulator.
#
# Builds a fresh install, configures a throwaway age key, runs simulated
# captures through the real encrypt-and-store path, then verifies:
#   1. every capture decrypts with the stock `age` CLI to a JPEG;
#   2. no JPEG data exists anywhere in the app container outside the .age files;
#   3. app-switcher snapshots are exported for manual review (they should show
#      only the lock cover).
#
# Requires: xcodegen, age (brew install xcodegen age).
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

leaks="$(grep -rl --exclude='*.age' $'\xff\xd8\xff' "$C" 2>/dev/null || true)"
if [[ -n "$leaks" ]]; then
  echo "FAIL JPEG data found outside .age files:"; echo "$leaks"; fail=1
else
  echo "ok   no JPEG data outside .age files"
fi

# Export the app-switcher snapshots iOS has written so far, labelled $1.
export_snapshots() {
  local i=0 snap
  while IFS= read -r -d '' snap; do
    i=$((i + 1))
    sips -s format png "$snap" --out "$WORK/snapshot-$1-$i.png" >/dev/null 2>&1 || true
  done < <(find "$C/Library/SplashBoard" -name '*.ktx' -print0 2>/dev/null)
  echo "review $i app snapshot(s) $WORK/snapshot-$1-*.png (expect only the lock cover or launch screen)"
}
export_snapshots camera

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
export_snapshots sheet
echo "     ($WORK/sheet.png shows the sheet that was open, for comparison)"

exit $fail
