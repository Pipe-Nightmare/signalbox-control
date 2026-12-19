#!/usr/bin/env bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
verify="$HOME/.claude/scripts/verify-app.sh"

# The maintainer's machines run the full gate through a private script that queues
# builds and drives the shared Macs. Anywhere else (contributors, GitHub Actions) this
# runs the scheme's tests directly with ad-hoc signing, which needs no Apple team.
# Extra arguments go to verify-app.sh's macOS stage there and to every xcodebuild here.
#
# Both paths then build the iPad app, which compiles many of the Mac app's files: a change
# to one of them can break only the iPad build (B-16). Its tests run on an iPad simulator
# where one is available; without one, the iPad app is only built.
if [ -x "$verify" ]; then
  "$verify" --repo "$repo" --platform macos "$@" || exit $?
  exec "$verify" --repo "$repo" --scheme SignalboxControlPad --platform ios --skip-package
fi

# Seven tests run the maintainer's real reader, ~/.claude/scripts/verification-fleet.py
# (ObservationConfig.defaultAdapter), against a temporary root. That script is private
# and absent here, so they are skipped here and only here: the maintainer's gate above
# still runs them. A green run on this path is 460 of 467, not all of them.
skip_private=(
  "-skip-testing:SignalboxControlTests/ObservationTests/realAdapterReadsEveryStateWithoutChangingTheSource()"
  "-skip-testing:SignalboxControlTests/ObservationTests/queueDiscoveryFollowsPointerFileWorktrees()"
  "-skip-testing:SignalboxControlTests/JobIdentityTests/realAdapterJoinsOneRegisteredRunAndLeavesTheSourceUntouched()"
  "-skip-testing:SignalboxControlTests/PhysicalDeviceTests/theRealReportReadsAnIsolatedDeviceLeaseWithoutChangingIt()"
  "-skip-testing:SignalboxControlTests/QueueProjectionTests/theRealReportsReadAnIsolatedRootWithoutChangingIt()"
  "-skip-testing:SignalboxControlTests/HoldHistoryTests/readingAnIsolatedLeaseRootForTheHistoryChangesNothingInIt()"
  "-skip-testing:SignalboxControlTests/GateEvidenceTests/theRealVerifierAdapterAcceptsTheRequestAndRefusesToCompleteWithoutRawEvidence()"
)

common=(
  -project "$repo/SignalboxControl.xcodeproj"
  -derivedDataPath "${SIGNALBOX_BUILD_PATH:-$repo/build/dd}"
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=
)
xcodebuild test "${common[@]}" -scheme SignalboxControl -destination 'platform=macOS' \
  "${skip_private[@]}" "$@"
# The newest available iPad simulator, or nothing.
pad_simulator() {
  xcrun simctl list devices available --json 2>/dev/null | python3 -c '
import json, re, sys
best = None
for runtime, devices in json.load(sys.stdin).get("devices", {}).items():
    version = re.search(r"\.iOS-([0-9]+)-([0-9]+)", runtime)
    pads = [d["udid"] for d in devices if d.get("isAvailable") and d.get("name", "").startswith("iPad")]
    if version and pads:
        key = (int(version[1]), int(version[2]))
        if best is None or key > best[0]:
            best = (key, pads[0])
if best:
    print(best[1])
' 2>/dev/null || true
}
simulator="$(pad_simulator)"
if [ -n "$simulator" ]; then
  echo "iPad app: testing on simulator $simulator"
  exec xcodebuild test "${common[@]}" -scheme SignalboxControlPad \
    -destination "platform=iOS Simulator,id=$simulator" "$@"
fi
echo "iPad app: no iPad simulator is available, so its tests are skipped and the app is only built"
exec xcodebuild build "${common[@]}" -scheme SignalboxControlPad \
  -destination 'generic/platform=iOS Simulator' "$@"
