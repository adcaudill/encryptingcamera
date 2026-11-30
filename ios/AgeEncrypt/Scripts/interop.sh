#!/usr/bin/env bash
# Verifies AgeEncrypt against the reference Go age implementation.
#
#   Scripts/interop.sh                      # check: random payloads, fingerprints, fixtures,
#                                           #   plus a 50k-input parser differential fuzz
#   Scripts/interop.sh fixtures             # regenerate known-answer fixtures
#   Scripts/interop.sh fuzz-parse [-n N] [-seed S]
#                                           # longer differential fuzz of the recipient parser
#                                           #   (default 1M inputs; reuse -seed to reproduce)
set -euo pipefail

cd "$(dirname "$0")/.."
swift build --product ageenc
bin="$(swift build --show-bin-path)/ageenc"
fixtures="$(pwd)/Tests/AgeEncryptTests/Fixtures"

command="${1:-check}"
shift $(( $# > 0 ? 1 : 0 ))

cd Interop
go run . -ageenc "$bin" -fixtures "$fixtures" "$@" "$command"
