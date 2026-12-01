#!/usr/bin/env bash
# End-to-end checks for the ecam CLI, run against the built binary:
#
#   - init creates a passphrase-protected identity; key shows its public key
#     and fingerprint, and the QR PNG decodes to that key (if zbarimg exists)
#   - decrypt handles files encrypted by stock age and, when Swift is
#     available, by the iOS app's AgeEncrypt library
#   - re-runs skip files already decrypted
#   - --strip-metadata removes GPS and names outputs with random UUIDs (no
#     capture time or source name)
#   - files encrypted to more keys than --recipients are flagged and the run
#     exits non-zero
#   - a wrong passphrase is rejected
#   - stock age can decrypt using ecam's identity file (needs `script` for a pty)
#
# Requires: go, age. Optional: zbarimg (brew install zbar), swift.
set -euo pipefail

cd "$(dirname "$0")/.."
CLI_DIR="$(pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK:?}"' EXIT

PASS="correct horse battery staple"
FIXTURE="$CLI_DIR/Scripts/testdata/photo.jpg"
fail=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=1; }

go build -o "$WORK/ecam" ./cmd/ecam
ECAM="$WORK/ecam"
ID="$WORK/identity.age"

# --- init / key ------------------------------------------------------------
printf '%s\n%s\n' "$PASS" "$PASS" | "$ECAM" init --identity "$ID" >/dev/null 2>&1
[[ -f "$ID" ]] && ok "init created identity" || bad "init did not create identity"

if printf '%s\n%s\n' "$PASS" "$PASS" | "$ECAM" init --identity "$ID" >/dev/null 2>&1; then
  bad "init overwrote an existing identity"
else
  ok "init refuses to overwrite"
fi

key_out="$(printf '%s\n' "$PASS" | "$ECAM" key --identity "$ID" --png "$WORK/qr.png" 2>/dev/null)"
RECIPIENT="$(awk '/^Public key:/{print $3}' <<<"$key_out")"
FPR="$(awk -F': +' '/^Fingerprint:/{print $2}' <<<"$key_out")"
[[ "$RECIPIENT" == age1* ]] && ok "key shows recipient" || bad "key output missing recipient"
[[ "$("$ECAM" fingerprint "$RECIPIENT")" == "$FPR" ]] && ok "fingerprint command matches key output" \
  || bad "fingerprint mismatch"

if command -v zbarimg >/dev/null; then
  [[ "$(zbarimg -q --raw "$WORK/qr.png")" == "$RECIPIENT" ]] && ok "QR PNG decodes to recipient" \
    || bad "QR PNG does not decode to recipient"
else
  echo "skip QR decode (zbarimg not installed)"
fi

if printf 'wrong passphrase\n' | "$ECAM" key --identity "$ID" >/dev/null 2>&1; then
  bad "wrong passphrase accepted"
else
  ok "wrong passphrase rejected"
fi

# --- encrypt captures -------------------------------------------------------
IN="$WORK/captures"
mkdir -p "$IN"
age -r "$RECIPIENT" -o "$IN/from-age.age" "$FIXTURE"
expected=1

AGEENC_DIR="$CLI_DIR/../ios/AgeEncrypt"
# AgeEncrypt uses CryptoKit and Security, so it only builds on Apple platforms
# (Linux runners may have swift installed but can't build it).
if [[ "$(uname)" == "Darwin" ]] && command -v swift >/dev/null && [[ -d "$AGEENC_DIR" ]]; then
  if ! build_log="$(cd "$AGEENC_DIR" && swift build --product ageenc 2>&1)"; then
    echo "$build_log"
    bad "could not build AgeEncrypt's ageenc"
    exit 1
  fi
  "$(cd "$AGEENC_DIR" && swift build --show-bin-path)/ageenc" -r "$RECIPIENT" < "$FIXTURE" > "$IN/from-ios.age"
  expected=2
elif [[ "${REQUIRE_SWIFT_INTEROP:-}" == "1" ]]; then
  bad "Swift AgeEncrypt interop required but unavailable (needs macOS with swift)"
  exit 1
else
  echo "skip Swift AgeEncrypt interop (requires macOS with swift)"
fi

# --- decrypt ----------------------------------------------------------------
OUT="$WORK/out"
printf '%s\n' "$PASS" | "$ECAM" decrypt --identity "$ID" --out "$OUT" "$IN" >/dev/null
n=0
for f in "$OUT"/*.jpg; do
  n=$((n + 1))
  case "$f" in
    */20261129-213412_from-*.jpg) ;;
    *) bad "unexpected output name: ${f##*/}" ;;
  esac
  cmp -s "$f" "$FIXTURE" && ok "decrypted ${f##*/} matches original" || bad "${f##*/} differs from original"
done
[[ $n -eq $expected ]] || bad "expected $expected outputs, got $n"

rerun="$(printf '%s\n' "$PASS" | "$ECAM" decrypt --identity "$ID" --out "$OUT" "$IN")"
grep -q "0 decrypted, $expected already present, 0 failed" <<<"$rerun" && ok "re-run skips existing files" \
  || bad "re-run did not skip: $rerun"

STRIPPED="$WORK/stripped"
printf '%s\n' "$PASS" | "$ECAM" decrypt --identity "$ID" --strip-metadata --out "$STRIPPED" "$IN" >/dev/null
n=0
for f in "$STRIPPED"/*.jpg; do
  n=$((n + 1))
  if grep -q "GPS-SECRET" "$f"; then bad "GPS marker survived stripping in ${f##*/}"; else ok "GPS stripped from ${f##*/}"; fi
  if [[ "${f##*/}" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\.jpg$ ]]; then
    ok "stripped output has a random name: ${f##*/}"
  else
    bad "stripped output name reveals more than a random UUID: ${f##*/}"
  fi
done
[[ $n -eq $expected ]] || bad "expected $expected stripped outputs, got $n"

# --- extra recipients ---------------------------------------------------------
# A file also encrypted to a second key (as if one were added on the phone)
# must be flagged, and the run must exit non-zero; --recipients 2 accepts it.
EXTRA_IN="$WORK/extra"
mkdir -p "$EXTRA_IN"
age-keygen -o "$WORK/other.txt" 2>/dev/null
age -r "$RECIPIENT" -r "$(age-keygen -y "$WORK/other.txt")" -o "$EXTRA_IN/two-keys.age" "$FIXTURE"
if out="$(printf '%s\n' "$PASS" | "$ECAM" decrypt --identity "$ID" --out "$WORK/extra-out" "$EXTRA_IN" 2>&1)"; then
  bad "file with an extra recipient did not cause a non-zero exit"
else
  grep -q "two-keys.age: encrypted to 2 keys, expected 1" <<<"$out" && ok "extra recipient flagged" \
    || bad "extra recipient not reported: $out"
fi
[[ -f "$WORK/extra-out/20261129-213412_two-keys.jpg" ]] && ok "file with extra recipient still decrypted" \
  || bad "file with extra recipient was not decrypted"
if printf '%s\n' "$PASS" | "$ECAM" decrypt --identity "$ID" --recipients 2 --out "$WORK/extra-out2" "$EXTRA_IN" >/dev/null 2>&1; then
  ok "--recipients 2 accepts a two-key file"
else
  bad "--recipients 2 rejected a two-key file"
fi

# --- stock age with ecam's identity file ------------------------------------
# age reads passphrases from the terminal only, so give it a pseudo-terminal.
if command -v script >/dev/null; then
  cmd=(age -d -i "$ID" -o "$WORK/via-age.jpg" "$IN/from-age.age")
  if [[ "$(uname)" == "Darwin" ]]; then
    (sleep 1; printf '%s\n' "$PASS") | script -q /dev/null "${cmd[@]}" >/dev/null 2>&1 || true
  else
    (sleep 1; printf '%s\n' "$PASS") | script -qec "$(printf '%q ' "${cmd[@]}")" /dev/null >/dev/null 2>&1 || true
  fi
  cmp -s "$WORK/via-age.jpg" "$FIXTURE" && ok "stock age decrypts with ecam identity file" \
    || bad "stock age could not use ecam identity file"
else
  echo "skip stock age identity check (script not available)"
fi

exit $fail
