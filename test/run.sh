#!/usr/bin/env bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
verify="$HOME/.claude/scripts/verify-app.sh"

# The maintainer's machines run the full gate through a private script that queues
# builds and drives the shared Macs. Anywhere else (contributors, GitHub Actions) this
# runs the scheme's tests directly with ad-hoc signing, which needs no Apple team.
# Extra arguments go to verify-app.sh there and to xcodebuild here.
if [ -x "$verify" ]; then
  exec "$verify" --repo "$repo" --platform macos "$@"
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

exec xcodebuild test \
  -project "$repo/SignalboxControl.xcodeproj" \
  -scheme SignalboxControl \
  -destination 'platform=macOS' \
  -derivedDataPath "${SIGNALBOX_BUILD_PATH:-$repo/build/dd}" \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
  "${skip_private[@]}" \
  "$@"
