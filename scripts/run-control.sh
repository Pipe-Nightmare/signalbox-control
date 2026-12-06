#!/usr/bin/env bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
arena="${SIGNALBOX_ARENA:-$HOME/DerivedData/adhoc/signalbox-control-s01}"
if [[ "${1:-}" != --built ]]; then
  "$HOME/.claude/scripts/verify-app.sh" --repo "$repo" --platform macos --arena "$arena" --build-only
else
  shift
fi
# The shell opens output; the app streams native pixels through an inherited descriptor.
# This avoids granting a fixture preview access to source/evidence directories.
args=()
output=""
while [[ $# -gt 0 ]]; do
  if [[ "$1" == --capture ]]; then
    [[ $# -ge 2 && "$2" == /* ]] || { echo 'Capture needs an absolute output path' >&2; exit 2; }
    output="$2"; args+=(--capture /dev/fd/3); shift 2
  else
    args+=("$1"); shift
  fi
done
# Captures use the test-instrumented product; gate coverage has its own Xcode profile.
export LLVM_PROFILE_FILE=/dev/null
source "$HOME/.claude/scripts/ui-test-gate.sh"
ui_gate_acquire --platform macos --label 'Signalbox fixture capture'
trap ui_gate_release EXIT
if [[ -n "$output" ]]; then
  "$HOME/.claude/scripts/build-lease.sh" --reason verify --label 'Signalbox fixture capture' -- \
    "$arena/Build/Products/Debug/Signalbox Control.app/Contents/MacOS/Signalbox Control" "${args[@]}" 3> "$output"
else
  "$HOME/.claude/scripts/build-lease.sh" --reason verify --label 'Signalbox preview' -- \
    "$arena/Build/Products/Debug/Signalbox Control.app/Contents/MacOS/Signalbox Control" "${args[@]}"
fi
