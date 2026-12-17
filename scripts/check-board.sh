#!/usr/bin/env bash
# One focused Mac test build followed by headless fixture captures of that product.
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$repo"
plan=false
if [[ ${1:-} == --plan ]]; then plan=true; shift; fi
suites=(WindowLayoutTests SlotTileTests FreshnessTests MotionTests FixtureTests QueueProjectionTests)
case "${1:-}" in
  layout) suites+=(MachineTrackTests) ;;
  runners) suites+=(RunnerObservationTests MonitorQueueTests) ;;
  history) suites+=(HoldHistoryTests HistoryStripTests) ;;
  devices) suites+=(PhysicalDeviceTests MachineTrackTests) ;;
  selection) suites+=(SelectionTests MenuBarMeterTests) ;;
  *) echo "usage: $0 [--plan] layout|runners|history|devices|selection [ExtraSuiteTests ...]" >&2; exit 2 ;;
esac
profile=$1; shift
suites+=("$@")
only=()
for suite in "${suites[@]}"; do
  [[ $suite =~ ^[A-Za-z0-9_]+Tests$ ]] || { echo "Invalid suite: $suite" >&2; exit 2; }
  only+=(--only "SignalboxControlTests/$suite")
done
export SIGNALBOX_ARENA="${SIGNALBOX_ARENA:-$HOME/DerivedData/adhoc/signalboxcontrol-$(printf %s "$repo" | shasum | cut -c1-6)}"
[[ $SIGNALBOX_ARENA == /* ]] || { echo "Use an absolute arena path" >&2; exit 2; }
if $plan; then
  printf '%s\n' "${suites[@]}"
else
  out=$(mktemp -d "$HOME/BuildDrive/evidence/board-$profile.XXXXXX")
  echo "Board evidence: $out"
  "$HOME/.claude/scripts/build-lease-status.sh"
  shopt -s nullglob
  previous=("$SIGNALBOX_ARENA"/Logs/Test/*.xcresult)
  rc=0
  "$HOME/.claude/scripts/verify-app.sh" --repo "$repo" --platform macos --scheme SignalboxControl \
    --arena "$SIGNALBOX_ARENA" --skip-package "${only[@]}" 2>&1 | tee "$out/verify.log" || rc=$?
  # Never export from an old pass if compilation or admission failed.
  results=()
  for result in "$SIGNALBOX_ARENA"/Logs/Test/*.xcresult; do
    for old in "${previous[@]+"${previous[@]}"}"; do
      [[ $old != "$result" ]] || continue 2
    done
    results+=("$result")
  done
  if ((rc)); then
    for i in "${!results[@]}"; do
      xcrun xcresulttool export attachments --path "${results[$i]}" --only-failures \
        --output-path "$out/failures-$i" || echo "Attachment export failed for ${results[$i]}" >&2
    done
    exit "$rc"
  fi
  [[ ${#results[@]} == 1 ]] || { echo "Expected one fresh test result" >&2; exit 2; }
  xcrun xcresulttool get test-results tests --path "${results[0]}" > "$out/tests.json"
  python3 - "$out/tests.json" "${suites[@]}" <<'PY'
import json, sys

def cases(nodes):
    for node in nodes:
        if node["nodeType"] == "Test Case" and node["result"] == "Passed":
            yield node["nodeIdentifier"].split("/")[0]
        yield from cases(node.get("children", []))

with open(sys.argv[1]) as results:
    missing = set(sys.argv[2:]).difference(cases(json.load(results)["testNodes"]))
if missing:
    print("No passing case in", sorted(missing), file=sys.stderr)
    sys.exit(2)
PY
fi

fixtures="$repo/Tests/Fixtures"
capture() {
  local name=$1 appearance file
  shift
  for appearance in dark light; do
    if $plan; then printf '%s\n' "$name-$appearance.png $*"; continue; fi
    file="$out/$name-$appearance.png"
    scripts/run-control.sh --built "$@" --appearance "$appearance" --capture "$file"
    # A zero exit can leave an empty or truncated image. Force an actual decode.
    sips -z 32 32 "$file" --out "$out/$name-$appearance-thumb.png" >/dev/null
    [[ -s $out/$name-$appearance-thumb.png ]] || return 1
    echo "$file"
  done
}
overview() {
  capture "$1" --observe-snapshot "$fixtures/studio-full.json" --pools-snapshot "$fixtures/pools-$2.json" \
    --runner-snapshot "$fixtures/lockkeeper/mixed.json" --devices-snapshot "$fixtures/devices-$3.json" --destination overview "${@:4}"
}
case "$profile" in
  layout) for state in partial full unavailable; do overview "$state" "$state" mixed; done ;;
  runners) overview runners lockkeeper mixed ;;
  history) capture total --history-replay "$fixtures/history-day.jsonl" ;;
  devices) for state in mixed blocked no-lease; do overview "$state" partial "$state"; done ;;
  selection)
    for size in 1024x768 1100x760 1440x900; do
      overview "selection-$size" full mixed --select numbered:slot-2 --capture-size "$size"
    done
    overview compact partial mixed --capture-layout compact --capture-size 480x420 ;;
esac
