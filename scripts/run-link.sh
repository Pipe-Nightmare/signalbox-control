#!/usr/bin/env bash
# Starts the live Worker link and leaves it running (S-23).
#
#   scripts/run-link.sh [--built] --link-state <abs file> [--link-port <n>] [--pairing-store <abs file>]
#                       [--link-standin loopback] [-- <more app arguments>]
#   scripts/run-link.sh --stop --link-state <abs file>
#   scripts/run-link.sh --pairing approve <worker name> --code <code> [--pairing-store <abs file>]
#   scripts/run-link.sh --pairing revoke <worker name> [--pairing-store <abs file>]
#
# The build runs inside the build lease, through the shared verifier, and the lease is given back
# before anything is launched. The app is then started on its own, holding neither the UI gate nor
# a build-lease slot, so a link that stays up for hours blocks no other session. Nothing here drives
# the pointer, but the app's window can come to the front when nobody has used this Mac for a while
# (ISSUES.md B-05): look at the shared lease status first and do not launch while a macOS UI run
# holds the gate. `scripts/run-control.sh` is the wrong tool for a link: it holds the gate and a slot
# for as long as the app runs.
#
# It prints the process id, the state file, the log and the pairing records file. The records file
# is the one `scripts/run-control.sh --built --pairing approve <worker> --code <code>
# --pairing-store <that file>` must be given. Without `--pairing-store` it is
# `pairing-records.json` in this user's Application Support folder for Signalbox Control.
#
# `--pairing` runs the owner's command (S-21) in the built app as a second process and exits with
# its status: 0 done, 1 refused with its outcome as JSON, 2 nothing was run or the arguments could
# not be read. That command prints and exits without a window, so it too takes no gate and no
# lease: a request lives 120 seconds, and `scripts/run-control.sh` can wait longer than that for
# the UI gate before the same command starts. A capture is a render and stays with run-control.
#
# `--stop` ends the one process the state file names, after checking that process is this link
# with this state file. It never stops anything by name or pattern.
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
arena="${SIGNALBOX_ARENA:-$HOME/DerivedData/adhoc/signalbox-control-s01}"
# SIGNALBOX_LINK_APP names another executable to run in the app's place (the tests' stand-in).
app="${SIGNALBOX_LINK_APP:-$arena/Build/Products/Debug/Signalbox Control.app/Contents/MacOS/Signalbox Control}"
default_records="$HOME/Library/Application Support/com.signalbox.control/pairing-records.json"

if [[ "${1:-}" == --pairing ]]; then
  named=0
  for argument in "$@"; do
    case "$argument" in
      --capture|--capture-format) echo 'run-link: a capture is a render; use scripts/run-control.sh for it' >&2; exit 2 ;;
      --pairing-store) named=1 ;;
    esac
  done
  [[ -x "$app" ]] || { echo "run-link: no built app at $app. Nothing was run." >&2; exit 2; }
  args=("$@")
  if [[ $named -eq 0 ]]; then args+=(--pairing-store "$default_records"); fi
  export LLVM_PROFILE_FILE=/dev/null
  exec "$app" "${args[@]}"
fi

built=0; stop=0; state=""; port=4433; records=""; standin=""; extra=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --built) built=1; shift ;;
    --stop) stop=1; shift ;;
    --link-state) [[ $# -ge 2 ]] || { echo 'run-link: --link-state needs a path' >&2; exit 2; }; state="$2"; shift 2 ;;
    --link-port) [[ $# -ge 2 ]] || { echo 'run-link: --link-port needs a number' >&2; exit 2; }; port="$2"; shift 2 ;;
    --pairing-store) [[ $# -ge 2 ]] || { echo 'run-link: --pairing-store needs a path' >&2; exit 2; }; records="$2"; shift 2 ;;
    --link-standin) [[ $# -ge 2 ]] || { echo 'run-link: --link-standin needs a value' >&2; exit 2; }; standin="$2"; shift 2 ;;
    --) shift; extra=("$@"); break ;;
    *) echo "run-link: unknown argument $1" >&2; exit 2 ;;
  esac
done
[[ "$state" == /* ]] || { echo 'run-link: --link-state needs an absolute path' >&2; exit 2; }
[[ -z "$records" || "$records" == /* ]] || { echo 'run-link: --pairing-store needs an absolute path' >&2; exit 2; }
[[ "$port" =~ ^[0-9]+$ ]] || { echo 'run-link: --link-port needs a number' >&2; exit 2; }

# The process a state file names, only while that process is a link writing that same file.
link_pid() {
  [[ -f "$state" ]] || return 1
  local pid command
  pid="$(sed -n 's/.*"processID" *: *\([0-9][0-9]*\).*/\1/p' "$state" | head -1)"
  [[ -n "$pid" ]] || return 1
  command="$(ps -p "$pid" -o command= 2>/dev/null)" || return 1
  [[ "$command" == *"--link live"* && "$command" == *"--link-state $state"* ]] || return 1
  echo "$pid"
}

if [[ $stop -eq 1 ]]; then
  pid="$(link_pid)" || { echo "run-link: no running link writes $state"; exit 0; }
  kill -TERM "$pid"
  for _ in $(seq 1 50); do
    kill -0 "$pid" 2>/dev/null || { echo "run-link: stopped process $pid"; exit 0; }
    sleep 0.2
  done
  echo "run-link: process $pid did not stop" >&2
  exit 1
fi

if pid="$(link_pid)"; then
  echo "run-link: a link is already running as process $pid and writing $state" >&2
  exit 1
fi
if [[ $built -eq 0 ]]; then
  # The lease is taken and given back inside this one command.
  "$HOME/.claude/scripts/verify-app.sh" --repo "$repo" --platform macos --arena "$arena" --build-only
fi
[[ -x "$app" ]] || { echo "run-link: no built app at $app" >&2; exit 1; }
[[ -n "$records" ]] || records="$default_records"
mkdir -p "$(dirname "$state")" "$(dirname "$records")"
log="$state.log"

args=(--link live --link-state "$state" --link-port "$port" --pairing-store "$records")
[[ -z "$standin" ]] || args+=(--link-standin "$standin")
[[ ${#extra[@]} -eq 0 ]] || args+=("${extra[@]}")
rm -f "$state"
# The instrumented build would otherwise leave a coverage profile where it was started.
export LLVM_PROFILE_FILE=/dev/null
# A process group of its own, so nothing aimed at this script's group reaches the link.
set -m
nohup "$app" "${args[@]}" >"$log" 2>&1 </dev/null &
started=$!
set +m
disown "$started" 2>/dev/null || true

# Started means the app wrote its first reading of the link, naming itself.
for _ in $(seq 1 150); do
  if pid="$(link_pid)"; then
    echo "run-link: process $pid"
    echo "run-link: state $state"
    echo "run-link: log $log"
    echo "run-link: pairing store $records"
    # The link's own state is the one key of that name at the second level of the file.
    echo "run-link: link $(sed -n 's/^    "state" *: *"\([a-zA-Z]*\)".*/\1/p' "$state" | head -1), port $port"
    echo "run-link: stop it with: scripts/run-link.sh --stop --link-state $state"
    exit 0
  fi
  kill -0 "$started" 2>/dev/null || { echo "run-link: the app exited before it wrote $state; its log follows" >&2; tail -20 "$log" >&2; exit 1; }
  sleep 0.2
done
kill -TERM "$started" 2>/dev/null || true
echo "run-link: the app wrote no link state within 30 seconds and was stopped; its log follows" >&2
tail -20 "$log" >&2
exit 1
