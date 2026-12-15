#!/usr/bin/env bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
arena="${SIGNALBOX_ARENA:-$HOME/DerivedData/adhoc/signalbox-control-s01}"
app="$arena/Build/Products/Debug/Signalbox Control.app/Contents/MacOS/Signalbox Control"

# The remote window over loopback (S-83), inside the gate and lease the outer run below already holds:
# fresh test trust, an isolated service over two replay files with its monitor listener on loopback,
# then one headless capture of the remote window reading it. Nothing live is read or installed.
if [[ "${SIGNALBOX_MONITOR_PHASE:-}" == leased ]]; then
  pools="$1"; shift
  work="$(mktemp -d)"
  service=""
  cleanup() { [[ -n "$service" ]] && kill "$service" 2>/dev/null; rm -rf "$work"; }
  trap cleanup EXIT
  umask 077
  studio_id="$(uuidgen)"
  printf '{"studio":{"id":"%s","name":"Loopback Studio"},"viewer":"%s","credential":"%s%s"}\n' \
    "$studio_id" "$(uuidgen)" "$(uuidgen)" "$(uuidgen)" > "$work/trust.json"
  "$app" --monitor-serve "$work/trust.json" --observe-snapshot "$repo/Tests/Fixtures/studio-full.json" \
    --pools-snapshot "$pools" > "$work/service.out" &
  service=$!
  port=""
  for _ in $(seq 1 100); do
    port="$(sed -n 's/^{"port":\([0-9][0-9]*\)}$/\1/p' "$work/service.out" | head -n 1)"
    [[ -n "$port" ]] && break
    kill -0 "$service" 2>/dev/null || break
    sleep 0.2
  done
  [[ -n "$port" ]] || { echo 'Monitor service did not start' >&2; exit 1; }
  # The identity this run's trust named, to compare with what the window drew. The credential is never printed.
  echo "trust studio: Loopback Studio $(printf '%s' "$studio_id" | tr 'A-Z' 'a-z' | cut -c1-8)"
  "$app" --monitor-remote "$work/trust.json" --monitor-port "$port" --capture /dev/fd/3 "$@"
  exit 0
fi

if [[ "${1:-}" != --built ]]; then
  "$HOME/.claude/scripts/verify-app.sh" --repo "$repo" --platform macos --arena "$arena" --build-only
else
  shift
fi
# The shell opens output; the app streams native pixels through an inherited descriptor.
# This avoids granting a fixture preview access to source/evidence directories.
args=()
output=""
monitor=""
while [[ $# -gt 0 ]]; do
  if [[ "$1" == --capture ]]; then
    [[ $# -ge 2 && "$2" == /* ]] || { echo 'Capture needs an absolute output path' >&2; exit 2; }
    output="$2"; args+=(--capture /dev/fd/3); shift 2
  elif [[ "$1" == --monitor-loopback ]]; then
    # `--monitor-loopback <absolute pools report> --capture <abs> [--appearance light|dark]` (S-83).
    [[ $# -ge 2 && "$2" == /* ]] || { echo 'Monitor loopback needs an absolute pools report' >&2; exit 2; }
    monitor="$2"; shift 2
  else
    args+=("$1"); shift
  fi
done
if [[ -n "$monitor" ]]; then
  [[ -n "$output" ]] || { echo 'Monitor loopback needs --capture' >&2; exit 2; }
  # The capture flag is the window's own; the rest (an appearance) is passed through.
  rest=()
  for arg in "${args[@]}"; do [[ "$arg" == --capture || "$arg" == /dev/fd/3 ]] || rest+=("$arg"); done
fi
# Captures use the test-instrumented product; gate coverage has its own Xcode profile.
export LLVM_PROFILE_FILE=/dev/null
source "$HOME/.claude/scripts/ui-test-gate.sh"
ui_gate_acquire --platform macos --label 'Signalbox fixture capture'
trap ui_gate_release EXIT
if [[ -n "$monitor" ]]; then
  SIGNALBOX_MONITOR_PHASE=leased "$HOME/.claude/scripts/build-lease.sh" --reason verify --label 'Signalbox remote capture' -- \
    "$repo/scripts/run-control.sh" "$monitor" ${rest[@]+"${rest[@]}"} 3> "$output"
elif [[ -n "$output" ]]; then
  "$HOME/.claude/scripts/build-lease.sh" --reason verify --label 'Signalbox fixture capture' -- \
    "$app" "${args[@]}" 3> "$output"
else
  "$HOME/.claude/scripts/build-lease.sh" --reason verify --label 'Signalbox preview' -- \
    "$app" "${args[@]}"
fi
