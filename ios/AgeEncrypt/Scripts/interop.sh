#!/usr/bin/env bash
# Verifies AgeEncrypt output against the reference Go age implementation.
#
#   Scripts/interop.sh            # check (random payloads, fingerprints, fixtures)
#   Scripts/interop.sh fixtures   # regenerate known-answer fixtures
set -euo pipefail

cd "$(dirname "$0")/.."
swift build --product ageenc
bin="$(swift build --show-bin-path)/ageenc"
fixtures="$(pwd)/Tests/AgeEncryptTests/Fixtures"

cd Interop
go run . -ageenc "$bin" -fixtures "$fixtures" "${1:-check}"
