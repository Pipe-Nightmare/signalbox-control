#!/usr/bin/env bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
arena="${SIGNALBOX_ARENA:-$HOME/DerivedData/adhoc/signalbox-control-s01}"
app="$arena/Build/Products/Debug/Signalbox Control.app/Contents/MacOS/Signalbox Control"

# The remote window over loopback (S-83), inside the gate and lease the outer run below already holds:
# one viewer approved into a fresh isolated Studio viewer store (S-84), an isolated service over two replay
# files with its monitor listener on loopback, then one headless capture of the remote window reading it with
# that viewer's enrollment as its trust. Nothing live is read or installed.
if [[ "${SIGNALBOX_MONITOR_PHASE:-}" == leased ]]; then
  pools="$1"; shift
  # Each `--runner-snapshot <abs>` is one Lockkeeper publication the service replays as its runner (S-88), and a
  # `--history-replay <abs .jsonl>` is the day the service publishes as its slot history, with its last pools reading (S-129);
  # a `--devices-snapshot <abs>` and a `--link-snapshot <abs>` are the devices and the Worker link the service publishes as its
  # machines (S-130); the rest is the window's.
  served=()
  window=()
  while [[ $# -gt 0 ]]; do
    if [[ "$1" == --runner-snapshot && $# -ge 2 ]]; then served+=(--runner-snapshot "$2"); shift 2
    elif [[ "$1" == --history-replay && $# -ge 2 ]]; then served+=(--history-replay "$2"); shift 2
    elif [[ "$1" == --devices-snapshot && $# -ge 2 ]]; then served+=(--devices-snapshot "$2"); shift 2
    elif [[ "$1" == --link-snapshot && $# -ge 2 ]]; then served+=(--link-snapshot "$2"); shift 2
    else window+=("$1"); shift; fi
  done
  work="$(mktemp -d)"
  service=""
  cleanup() { [[ -n "$service" ]] && kill "$service" 2>/dev/null; rm -rf "$work"; }
  trap cleanup EXIT
  umask 077
  "$app" --monitor-viewers "$work/viewers.json" approve "Loopback viewer" --studio-name "Loopback Studio" \
    --enrollment "$work/trust.json" > "$work/approve.json"
  studio_id="$(plutil -extract studio.id raw -o - "$work/approve.json")"
  "$app" --monitor-serve "$work/viewers.json" --observe-snapshot "$repo/Tests/Fixtures/studio-full.json" \
    --pools-snapshot "$pools" ${served[@]+"${served[@]}"} > "$work/service.out" &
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
  "$app" --monitor-remote "$work/trust.json" --monitor-port "$port" --capture /dev/fd/3 ${window[@]+"${window[@]}"}
  exit 0
fi

# A viewer approved, trusted, read and revoked over loopback (S-84), inside the same gate and lease: the owner approves
# one viewer into an isolated Studio viewer store, the isolated service answers from that store, and the viewer, with its
# own isolated store and Keychain file, is offered the enrollment in setup, trusts it, reads the slot, and reads again
# after the owner revokes it. Each step leaves its picture and its words in the capture folder. No credential is printed.
if [[ "${SIGNALBOX_MONITOR_PHASE:-}" == revocation ]]; then
  pools="$1"; out="$2"; shift 2
  work="$(mktemp -d)"
  service=""
  cleanup() { [[ -n "$service" ]] && kill "$service" 2>/dev/null; rm -rf "$work"; }
  trap cleanup EXIT
  umask 077
  registry="$work/studio/viewers.json"
  store="$work/viewer"
  "$app" --monitor-viewers "$registry" approve "Loopback MacBook" --studio-name "Loopback Studio" \
    --enrollment "$work/enrollment.json" > "$out/1-approve.json"
  viewer="$(plutil -extract viewer raw -o - "$out/1-approve.json")"
  "$app" --monitor-serve "$registry" --observe-snapshot "$repo/Tests/Fixtures/studio-full.json" \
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
  offer=(--enrollment "$work/enrollment.json" --endpoint "127.0.0.1:$port")
  "$app" --monitor-viewer "$store" "${offer[@]}" --capture /dev/fd/3 "$@" 3> "$out/2-setup-offered.png" > "$out/2-setup-offered.json"
  "$app" --monitor-viewer "$store" "${offer[@]}" --confirm --capture /dev/fd/3 "$@" 3> "$out/3-setup-trusted.png" > "$out/3-setup-trusted.json"
  "$app" --monitor-viewer "$store" --capture /dev/fd/3 "$@" 3> "$out/4-reading.png" > "$out/4-reading.json"
  "$app" --monitor-viewers "$registry" revoke "$viewer" > "$out/5-revoke.json"
  "$app" --monitor-viewer "$store" --capture /dev/fd/3 "$@" 3> "$out/6-revoked.png" > "$out/6-revoked.json"
  echo "viewer $viewer approved, read and revoked on port $port"
  exit 0
fi

# One viewer session through a lost connection (S-85), inside the same gate and lease: the S-83 remote window over
# loopback drawn as four frames of one recovering session, one per line the launcher sends it. The first frame reads
# the Studio; the launcher stops the service and the second shows the reading kept, last known with its age; it serves
# the same Studio again on the same port, a new service life, and the third shows the fresh whole snapshot; the owner
# revokes the viewer and the fourth shows the terminal refusal with nothing retained. No credential is printed.
if [[ "${SIGNALBOX_MONITOR_PHASE:-}" == recovery ]]; then
  pools="$1"; out="$2"; shift 2
  work="$(mktemp -d)"
  service=""
  viewer_pid=""
  cleanup() {
    [[ -n "$service" ]] && kill "$service" 2>/dev/null
    [[ -n "$viewer_pid" ]] && kill "$viewer_pid" 2>/dev/null
    rm -rf "$work"
  }
  trap cleanup EXIT
  umask 077
  registry="$work/studio/viewers.json"
  "$app" --monitor-viewers "$registry" approve "Loopback viewer" --studio-name "Loopback Studio" \
    --enrollment "$work/trust.json" > "$out/0-approve.json"
  viewer="$(plutil -extract viewer raw -o - "$out/0-approve.json")"
  # Serves the Studio on the given port (0 picks one) and sets `port`. A port just closed can refuse a moment.
  serve() {
    local want="$1" attempt
    for attempt in $(seq 1 20); do
      : > "$work/service.out"
      "$app" --monitor-serve "$registry" --observe-snapshot "$repo/Tests/Fixtures/studio-full.json" \
        --pools-snapshot "$pools" --monitor-port "$want" > "$work/service.out" 2> "$work/service.err" &
      service=$!
      port=""
      for _ in $(seq 1 100); do
        port="$(sed -n 's/^{"port":\([0-9][0-9]*\)}$/\1/p' "$work/service.out" | head -n 1)"
        [[ -n "$port" ]] && return 0
        kill -0 "$service" 2>/dev/null || break
        sleep 0.2
      done
      kill "$service" 2>/dev/null; wait "$service" 2>/dev/null || true; service=""
      sleep 0.5
    done
    echo 'Monitor service did not start' >&2; exit 1
  }
  # Sends the next frame's name and waits for its words.
  frame() {
    echo "$1" >&7
    for _ in $(seq 1 150); do
      [[ "$(wc -l < "$out/frames.jsonl" | tr -d ' ')" -ge "$2" ]] && return 0
      kill -0 "$viewer_pid" 2>/dev/null || break
      sleep 0.2
    done
    echo "Frame $1 was not drawn" >&2; exit 1
  }
  serve 0
  first_port="$port"
  mkfifo "$work/steps"
  "$app" --monitor-remote "$work/trust.json" --monitor-port "$port" --capture-frames 4 "$@" < "$work/steps" > "$out/frames.jsonl" \
    3> "$out/1-current.png" 4> "$out/2-last-known.png" 5> "$out/3-reconnected.png" 6> "$out/4-refused.png" &
  viewer_pid=$!
  exec 7> "$work/steps"
  frame current 1
  kill "$service"; wait "$service" 2>/dev/null || true; service=""
  # The kept reading ages on the viewer's own clock while the Studio is gone.
  sleep 3
  frame lastKnown 2
  serve "$first_port"
  frame reconnected 3
  "$app" --monitor-viewers "$registry" revoke "$viewer" > "$out/5-revoke.json"
  frame refused 4
  exec 7>&-
  wait "$viewer_pid"; viewer_pid=""
  echo "viewer $viewer read through loss, reconnect and revocation on port $first_port"
  exit 0
fi

# A remote job opening its Studio-recorded result (S-87), inside the same gate and lease: one viewer approved, the isolated
# service over the jobs fixture's four registered runs and the named results file as the Studio's recorded results, then
# one capture of the job list and one of each job opened. Each picture and its words go to the capture folder.
if [[ "${SIGNALBOX_MONITOR_PHASE:-}" == jobs ]]; then
  results="$1"; out="$2"; shift 2
  work="$(mktemp -d)"
  service=""
  cleanup() { [[ -n "$service" ]] && kill "$service" 2>/dev/null; rm -rf "$work"; }
  trap cleanup EXIT
  umask 077
  "$app" --monitor-viewers "$work/viewers.json" approve "Loopback viewer" --studio-name "Loopback Studio" \
    --enrollment "$work/trust.json" > "$out/0-approve.json"
  "$app" --monitor-serve "$work/viewers.json" --observe-snapshot "$repo/Tests/Fixtures/studio-jobs.json" \
    --pools-snapshot "$repo/Tests/Fixtures/pools-one-slot.json" --results-snapshot "$results" > "$work/service.out" &
  service=$!
  port=""
  for _ in $(seq 1 100); do
    port="$(sed -n 's/^{"port":\([0-9][0-9]*\)}$/\1/p' "$work/service.out" | head -n 1)"
    [[ -n "$port" ]] && break
    kill -0 "$service" 2>/dev/null || break
    sleep 0.2
  done
  [[ -n "$port" ]] || { echo 'Monitor service did not start' >&2; exit 1; }
  remote=(--monitor-remote "$work/trust.json" --monitor-port "$port")
  "$app" "${remote[@]}" --capture /dev/fd/3 "$@" 3> "$out/1-jobs.png" > "$out/1-jobs.json"
  index=0
  while job="$(plutil -extract "jobs.$index.id" raw -o - "$out/1-jobs.json" 2>/dev/null)"; do
    name="$((index + 2))-run-$(plutil -extract "jobs.$index.run" raw -o - "$out/1-jobs.json" | awk -F- '{print $NF}')"
    "$app" "${remote[@]}" --capture /dev/fd/3 --select-job "$job" "$@" 3> "$out/$name.png" > "$out/$name.json"
    index=$((index + 1))
  done
  echo "opened $index published jobs on port $port"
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
revocation=""
recovery=""
jobs=""
folder=""
while [[ $# -gt 0 ]]; do
  if [[ "$1" == --capture ]]; then
    [[ $# -ge 2 && "$2" == /* ]] || { echo 'Capture needs an absolute output path' >&2; exit 2; }
    output="$2"; args+=(--capture /dev/fd/3); shift 2
  elif [[ "$1" == --monitor-revocation ]]; then
    # `--monitor-revocation <absolute pools report> --capture-dir <abs folder> [--appearance light|dark]` (S-84).
    [[ $# -ge 2 && "$2" == /* ]] || { echo 'Monitor revocation needs an absolute pools report' >&2; exit 2; }
    revocation="$2"; shift 2
  elif [[ "$1" == --monitor-recovery ]]; then
    # `--monitor-recovery <absolute pools report> --capture-dir <abs folder> [--appearance light|dark]` (S-85).
    [[ $# -ge 2 && "$2" == /* ]] || { echo 'Monitor recovery needs an absolute pools report' >&2; exit 2; }
    recovery="$2"; shift 2
  elif [[ "$1" == --monitor-jobs ]]; then
    # `--monitor-jobs <absolute recorded results> --capture-dir <abs folder> [--appearance light|dark]` (S-87).
    [[ $# -ge 2 && "$2" == /* ]] || { echo 'Monitor jobs needs an absolute recorded results file' >&2; exit 2; }
    jobs="$2"; shift 2
  elif [[ "$1" == --capture-dir ]]; then
    [[ $# -ge 2 && "$2" == /* ]] || { echo 'A capture folder needs an absolute path' >&2; exit 2; }
    folder="$2"; shift 2
  elif [[ "$1" == --monitor-loopback ]]; then
    # `--monitor-loopback <absolute pools report> [--runner-snapshot <abs>]... [--history-replay <abs .jsonl>]`
    # `[--devices-snapshot <abs>] [--link-snapshot <abs>] --capture <abs>`
    # `[--appearance light|dark] [--capture-size <W>x<H>] [--capture-layout compact] [--select <pool:place>]`
    # (S-83; runner publications S-88; since S-128 the remote window is the Studio's board, drawn at the local capture's
    # size, in Compact, or with a place selected, so the two captures compare region for region; since S-129 a history
    # replay is the Studio's published day and pools, to compare with the local `--history-replay` capture; since S-130 a
    # devices and a link snapshot are the Studio's machines, to compare with the local capture of the same two files).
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
if [[ -n "$jobs" ]]; then
  [[ -n "$folder" && -z "$output" && -z "$revocation" && -z "$recovery" ]] || { echo 'Monitor jobs needs --capture-dir and no --capture' >&2; exit 2; }
  mkdir -p "$folder"
  SIGNALBOX_MONITOR_PHASE=jobs "$HOME/.claude/scripts/build-lease.sh" --reason verify --label 'Signalbox remote jobs' -- \
    "$repo/scripts/run-control.sh" "$jobs" "$folder" ${args[@]+"${args[@]}"}
elif [[ -n "$recovery" ]]; then
  [[ -n "$folder" && -z "$output" && -z "$revocation" ]] || { echo 'Monitor recovery needs --capture-dir and no --capture' >&2; exit 2; }
  mkdir -p "$folder"
  SIGNALBOX_MONITOR_PHASE=recovery "$HOME/.claude/scripts/build-lease.sh" --reason verify --label 'Signalbox viewer recovery' -- \
    "$repo/scripts/run-control.sh" "$recovery" "$folder" ${args[@]+"${args[@]}"}
elif [[ -n "$revocation" ]]; then
  [[ -n "$folder" && -z "$output" ]] || { echo 'Monitor revocation needs --capture-dir and no --capture' >&2; exit 2; }
  mkdir -p "$folder"
  SIGNALBOX_MONITOR_PHASE=revocation "$HOME/.claude/scripts/build-lease.sh" --reason verify --label 'Signalbox viewer revocation' -- \
    "$repo/scripts/run-control.sh" "$revocation" "$folder" ${args[@]+"${args[@]}"}
elif [[ -n "$monitor" ]]; then
  SIGNALBOX_MONITOR_PHASE=leased "$HOME/.claude/scripts/build-lease.sh" --reason verify --label 'Signalbox remote capture' -- \
    "$repo/scripts/run-control.sh" "$monitor" ${rest[@]+"${rest[@]}"} 3> "$output"
elif [[ -n "$output" ]]; then
  "$HOME/.claude/scripts/build-lease.sh" --reason verify --label 'Signalbox fixture capture' -- \
    "$app" "${args[@]}" 3> "$output"
else
  "$HOME/.claude/scripts/build-lease.sh" --reason verify --label 'Signalbox preview' -- \
    "$app" "${args[@]}"
fi
