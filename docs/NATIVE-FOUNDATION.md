# Native foundation — S-01

The app entry is `Apps/Control/ControlApp.swift`; `StudioCard.swift` owns the native SwiftUI
card and PNG renderer. `FixturePresentation.swift` owns presentation-only fixture state,
argument validation, volatile preview preferences and injection boundaries. No shared wire
model is duplicated; S-02 introduces the landed Core dependency and records its revision.
No Core revision is linked in S-01.

## Test and launch

```sh
test/run.sh --arena "$HOME/DerivedData/adhoc/signalbox-control-s01"
scripts/run-control.sh --fixture active --defaults-suite com.signalbox.control.preview.review --capture "$HOME/BuildDrive/evidence/active.png"
```

Use `--built` first to reuse a verified arena. `SIGNALBOX_ARENA` selects an owned arena.
Create the output directory first. `active`, `idle` and `unreadable` are the only fixtures;
no fixture argument opens the explicit unknown preview. The launcher takes the macOS UI
gate before its lease and never installs a service. A capture streams native rendered
pixels to an inherited output descriptor opened by the shell; the app needs no source or
evidence-directory permission. Render output is fixed at 1100×760. Rendered fixtures are
labelled in the image, including the distinction from gate and landing evidence.

`SignalboxControl.xcodeproj` defines the app, shared scheme with coverage and app-hosted
`SignalboxControlTests` Swift Testing target. The real test entrypoint invokes the canonical
verifier, not a package surrogate. The three fixture-state captures and tests are construction
evidence. Live-source, service/permission, pairing and Greg first-look acceptance stay pending.

## Frozen seams

- `PresentationClock.now() -> Date`; fixture time is fixed, never an elapsed-progress claim.
- `ObservationRoots(leases: URL, queues: URL)`; fixture roots are never opened.
- `ProcessInspecting.processStart(_ pid: Int32) throws -> Date?`.
- `PresentationTransport.request(_ data: Data) async throws -> Data`.
- `PresentationExecutor.execute(_ arguments: [String]) async throws -> Data`.
- `FixtureDependencies(clock:roots:process:transport:executor:)` and
  `FixturePresentation.init(_:dependencies:)` allow effects-refusing fakes in native tests.
- `PreviewOptions.parse(_:)` validates fixture/capture/isolated-suite arguments;
  `NativeCapture.png(_:, language:)` renders the same card that the shipping window uses.

These are local injection boundaries, not protocol authority or production dispatch APIs.
Catalog lookup tests inspect the compiled app resources, never source files through an app
permission boundary. en/es/de/fr/ja include meaningful accessibility and count plurals.

## Foundation verification

On 2026-12-06 six app-hosted Swift Testing tests passed, with `** TEST SUCCEEDED **`
from the canonical scoped verifier. Native launcher captures of active, idle and unreadable
were inspected: Testing/1 job, Idle/0 jobs, and unavailable/Unknown with no invented zero.
Each capture labels fixture provenance and the lack of gate/landing authority.

Scoped native source coverage is 221/228 executable lines (96.93%): presentation 65/66,
app entry 18/20, native card/renderer 138/142. The starting commit contained no executable
source or harness, so before coverage is unavailable and no measured improvement is claimed.
The final full native gate and remote proof belong in the external S-01 run receipt.
Greg's visual acceptance is separately pending at S-17; signed lifecycle acceptance is S-18.

# Live observation — S-02
`Services/ControlService/ObservationClient.swift` runs the configured claude-config adapter
(`scripts/verification-fleet.py`, schema 1, kind `studio_observation`, read-only) through
`ProcessExecutor`, which refuses any argument vector except `-B <adapter> --mode studio` plus
the fixed flags `--now --lease-root --config --queues --machine-id --boot-id`. Output maps to
Core `SnapshotEvent` values and one `SourceSnapshotReducer`; `Apps/Control/StudioModel.swift`
turns the snapshot into the row. Only a complete read with nothing held is Idle. A partial,
unreadable or unsupported read is Unknown with the age of the last good read and never offers
capacity. A missing queue lane directory is tolerated; an unreadable one is not. The source
identity must be supplied (`--machine-id`) or reported by the adapter; none is invented, so
without one the row stays Unknown. The temporary direct launch is removed by S-06.
Launcher flags: `--observe live`, `--observe-snapshot <abs>`, `--lease-root`, `--adapter`,
`--lease-config`, `--queues`, `--machine-id`, `--boot-id`; they never combine with `--fixture`.
Dependencies recorded: signalbox-core `d56f1ca8e8930656581c3bac222c9e1b3608d4fd` (remote
revision pin in the project and `Package.resolved`; S-02 landed there as of 2026-12-06);
claude-config adapter at `f9e6cdd` (`verification-fleet.py` sha256 `772e975b...16f`, not
pinned by Control; it is read from the shared checkout path at run time).
Real Studio/MacBook acceptance and Greg's first look remain pending (S-17, S-18).
