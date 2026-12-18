# Signalbox Control — Construction lanes

[Lane records](docs/lanes/) define ownership alongside the shared rules below. Readiness lists here record the state at the layout change. For current work, read the live slice and issue records.

Lanes assign ownership, not new scope or permission to skip a dependency. Every pending slice in
[SLICES.md](SLICES.md) and every open issue in [ISSUES.md](ISSUES.md) belongs to exactly one of four lanes:
CONTROL-INTEGRATION, CONTROL-OBSERVATION, CONTROL-COORDINATION and CONTROL-PRESENTATION. A slice's lane is its
Lane column; an issue's lane is the "Lane NAME." that opens its evidence cell. This file changes no brief, Done
when, Depends on or issue. The features F-01 to F-48 and their slices are mapped in
[ROADMAP-LINKS.md](ROADMAP-LINKS.md) ([coverage](#complete-feature-coverage)).

## Running the lanes

Work v1.0.0 and v1.1.0 first for this MVP. Follow with the [Studio board redesign](#studio-board-redesign). The tables below this section are historical
unless confirmed by [live records](SLICES.md). Reserve paths first. Leave S-83
with its current owner while active. Its ServiceMain changes serialize with S-108.

| Outcome | Order | Handoff |
|---|---|---|
| Real Moon Cola gate | S-108 and S-109 → S-110 → S-111 → S-114 → S-12 | Coordination owns S-109, Integration the rest. Agree the private request format first. Serialize project membership edits. Worker S-43…S-46 can proceed independently. |
| First iPad dashboard | S-83 → S-84 → S-85 → S-89 | After the Mac connection, prove revocation and reconnect. Take iPad before menu refinements. |
| Both installed viewers | S-86 and S-87 → S-88, then S-90 → S-91 | Serialize the shared projection. S-91 and S-12 both need the host window and acceptance file. |
| One dispatched change | S-112 after S-12, S-91 and Croisquessein S-129 | Integration owns the single timeline. Reuse matching evidence, never combine different jobs. |

Resolve a blocking defect with its owner ahead of unrelated chores. Reuse Worker
S-46's live link evidence for B-10. Keep versioned observations and rollout parked.

- One runner per lane, and each item in its own owned worktree and branch.
- At most two workers at once. Two run together only when they are in different lanes and pass the test under
  [What can run side by side](#what-can-run-side-by-side); otherwise one runs.
- A runner takes the first item in its lane's queue whose state is **ready**. An item is ready only when every
  slice and decision in its `Depends on`, or everything in an issue's "Blocked by", has landed or been answered.
  A free lane never makes an item ready, and the order never overrides SLICES.md.
- **Waits** means a pending item in this repository must land first. **Blocked** means something only a person,
  another repository or a real host can supply: an unattended runner skips the item and does not try to produce
  that evidence itself.
- Give the pilot first use of shared integration paths after the active branch finishes.
  A later item in the other stream can run when its dependencies and paths are free.

## Work visibility

Work [v1.1.2](docs/slices/v1.1.2/) in order from S-134 through S-157. S-157 adds the idle Worker and a genuine fault to the final comparison. The shared board, catalog and viewer changes pass between lanes in the records. Give S-12, S-91 and S-112 priority. Reserve each issue with its slice and existing lane owner. Do not dispatch a duplicate fix. If already fixed, verify the regression and build only the remaining scope. Close each issue only with its own evidence.

| Issue | Construction owner |
|---|---|
| [B-15](docs/issues/B-15.md) | [S-155](docs/slices/v1.1.2/S-155.md) |
| [B-38](docs/issues/B-38.md) | [S-154](docs/slices/v1.1.2/S-154.md) |
| [B-40](docs/issues/B-40.md) | [S-140](docs/slices/v1.1.2/S-140.md) |
| [B-41](docs/issues/B-41.md) | [S-136](docs/slices/v1.1.2/S-136.md) |
| [B-42](docs/issues/B-42.md) | [S-135](docs/slices/v1.1.2/S-135.md) |
| [B-43](docs/issues/B-43.md) | [S-134](docs/slices/v1.1.2/S-134.md) |
| [B-44](docs/issues/B-44.md) | [S-147](docs/slices/v1.1.2/S-147.md) |
| [B-45](docs/issues/B-45.md) | [S-149](docs/slices/v1.1.2/S-149.md) |
| [B-46](docs/issues/B-46.md) | [S-149](docs/slices/v1.1.2/S-149.md) |

### Ordered visibility pairs

Keep S-134 separate. In a multi-slice pull request run, try only the viewer pair first.
Use the [receipt comparison](docs/SLICE-CHECKS.md#receipt) before expanding. Leave the
other rows as singles unless the trial lowers token use per accepted slice against
comparable singles on the same client without extra rework or missing proof.
Unknown or mixed evidence means singles. Follow [Landing](CLAUDE.md#landing).

| First → second | Reserve together (CONTROL lanes) | Keep distinct |
|---|---|---|
| S-135 → S-136 | Presentation and Integration, B-42 and B-41 | Refusal hides private data before selected Studio and contact checks |
| S-138 → S-139 | Observation and Integration | Resource order and counts separate from runner blockers |
| S-147 → S-148 | Presentation and Integration, B-44 | Pointer and keyboard focus before cursor intervals and gaps |
| S-152 → S-153 | Integration, Coordination (PairingView), Observation (StudioModel), Presentation (SelectionTests) | Settings and Quit effects before alert routing and missing subjects |

Check both records against fetched master and the [ordered list](docs/landing-pairs.json).
Both must be open, unclaimed, in scope and version, with room for two. The first must
be next and ready. Only the first may still block the second. Give one fresh worker
one branch and worktree keyed by the first ID. Reserve all named lanes, issues and
the union of both records’ Owns and Tests paths through merge. Record temporary
transfers at the exact base, respect [hub rules](#hub-files) and exclusive windows,
then return ownership. If any check fails or is uncertain, use normal single dispatch.

1. Complete the first independently, including tests, coverage, demonstration and
   its tracker changes. Save its commit and evidence as the checkpoint.
2. Measure the second from that commit. Keep its own tests, coverage, demonstration,
   issue proof and tracker changes in a separate commit with separate evidence.
   Recheck both affected behaviours on the final tree. Run one full local gate and
   require GitHub `test`. Count both separately only after verifying the shared
   squash commit on fetched master. Keep human and device acceptance separate.
3. If the second blocks or review becomes unwieldy, preserve the branch and evidence.
   Check the first stands alone in a fresh owned checkout at its checkpoint, run its
   standalone gates and land only that item. Recheck claims and readiness after
   merge before resuming the second. Never close an incomplete item.

## Studio board redesign

For v1.1.1 start with S-115. Use the queues in the four lane records below, skipping
blocked items under the [existing limits](#running-the-lanes). The dependencies on
each [slice](docs/slices/v1.1.1/) govern. Keep S-12, S-91 and S-112 first on their
paths. Never run alongside an exclusive pilot or take another item's capture window.

| Lane | Handoff |
|---|---|
| [Integration](docs/lanes/CONTROL-INTEGRATION.md#studio-board-redesign) | S-115 gives Presentation the board. S-127 returns a usable compact window. S-128 establishes remote parity for slots before S-129 and S-130 add history and tracks serially. |
| [Presentation](docs/lanes/CONTROL-PRESENTATION.md#studio-board-redesign) | S-117 gives Observation the whole row. Return selection to Integration for S-127. Adopt both viewer projections in S-131 before S-132 motion and S-133 review. |
| [Observation](docs/lanes/CONTROL-OBSERVATION.md#studio-board-redesign) | S-118 supplies wait identity, S-121 supplies clipped intervals to S-122, S-123 supplies device claims to S-125. |
| [Coordination](docs/lanes/CONTROL-COORDINATION.md#studio-board-redesign) | S-124 exposes current assignments to the local board first. S-125 joins device details and returns the display contract to Integration for S-130. |

Use [hub ownership](#hub-files) for every named hub. Other cross-lane paths named
in Owns or Tests transfer only for that item and return on landing. Service snapshots,
monitor schema, launcher, project membership and signing changes require an
[exclusive integration window](#freeze-and-integration-windows). Keep B-15’s detail
files with its owner. Serialize its changes with S-128 and S-131, then check the
narrow regression in S-133. S-91 owns physical proof. S-17 stays parked.

For example S-116 and S-117 both need StudioCard. Take them one at a time.
S-124 and S-126 also serialize because each needs the catalog.
Recheck actual paths, hubs, dependencies, worktrees and leases before
pairing. At most two workers in different lanes, one when ownership overlaps.

### One chart pull request

[Activity totals](docs/slices/v1.1.1/S-121.md) and
[slot comparison](docs/slices/v1.1.1/S-122.md) share the history chart.
For [this chart pair](docs/landing-pairs.json), make one assignment keyed by S-121
when both are in scope, open and unclaimed, S-121 is next and ready, and only
S-121 blocks S-122 (including a check that S-52 landed). Reserve both Observation
and Presentation for that owner, including the union of their named paths and
hub handoffs. The lane records keep their original owners for separate work.

1. Implement S-121 first. Run its tests and demonstrations, including all three
   ranges. Keep its commit and evidence separately. Only then use those results
   for S-122 in this same worktree.
2. Check S-122 separately, including By slot, gaps and cursor alignment. Recheck
   both on the final tree. Keep separate acceptance, accessibility, localization,
   screenshot and coverage evidence for each. Use [the history check](docs/STUDIO-BOARD.md#first-board-check)
   to run overlapping suites together.
3. Mark both records in one pull request ending in `(S-121, S-122)`. Run one full
   local gate on the final tree and the usual required GitHub check. Follow
   [Landing](CLAUDE.md#landing) and verify the same squash commit for both.
   Count both as pending until then. Record time per item and the shared wait.

Use ordinary single assignments when a prerequisite or reservation fails. If either
item cannot pass independently or the review grows unwieldy, preserve the work,
split at the first commit and land separately in dependency order. Release both
reservations when the assignment ends. Never mark the second item complete with
only the first one's evidence.

## Assignment and readiness

The following snapshot at `2d482dd` records earlier ownership. Use the order above
and the current record dependencies for dispatch.

### CONTROL-INTEGRATION

Service wiring and composition, the five hub files, the launcher and capture seams, the window's layout and
commands, the menu-bar item, notifications, the real unit pilot and the final signed rollout. Landed: S-01, S-06,
S-23, S-24, S-29, S-31, S-40, S-41, S-54, S-65, S-68, S-69, S-71, S-73.

| # | Item | State | Waits on or blocked by |
|---|---|---|---|
| 8 | H-03 — The view switch has never been clicked | blocked | the macOS UI gate; what it checks changes when S-65 lands |
| 9 | H-02 — The live link's picture has never been rendered end to end | blocked | the macOS UI gate (a run that holds the gate) |
| 10 | B-05 — The live link can take the front | blocked | the macOS UI gate and a person's desktop, or S-18 |
| 12 | S-12 — A real unit gate uses one built product | blocked | B-24 (both ends cap the product's package header at one 64 KiB frame; Moon Cola's is about 167 KB); B-23 (Control's sender and the Worker's cache cap a product at 64 MiB; Moon Cola's is 102 MiB); B-22 (claude-config's exporter accepts only `Debug` builds; Moon Cola builds `Testing`); B-18 (`--pilot stage` refuses the verifier's own `test://` test names); B-19 (the carve must name whole `Bundle/Class` suites); B-20 (the queue's shared build folder leaves the exported app's seal stale); Core order/receipt contract, relocation evidence, `verify-app.sh` candidate-receipt intake, landed claude-config pilot adapters, and a real two-host unit run (Studio–MacBook link is live). An exclusive host window |
| 13 | S-18 — Two hosts install, drain and fall back safely | blocked | S-12, S-14, S-17; `signalbox-worker:S-11` (pending, cross-repo); all affected adapters landed. An exclusive host window |
| 14 | S-77 — The old queue report is no longer read | waits | S-76. Runs alone ([Lockkeeper stream](#lockkeeper-stream)) |

### CONTROL-OBSERVATION

Local observation and its decoders, the pools, queues, devices and job identity views until S-16, work labels,
hold history and admissions. Landed: S-02 to S-05, S-15, S-25, S-28, S-33, S-38, S-43 to S-48, S-51, S-53, S-55, S-74, S-72.

| # | Item | State | Waits on or blocked by |
|---|---|---|---|
| 2 | S-34 — An idle attached device is marked while simulator work waits | blocked | the claude-config simulator-gate waiters contract (cross-repo, D-09, [docs/INTEGRATION.md](docs/INTEGRATION.md)), not recorded as landed |
| 3 | B-04 — A build-queue reader test can fail under load | blocked | the maintainer's private observation script (human-only) |
| 4 | B-06 — A device reader test can fail under load | blocked | the maintainer's private observation script (human-only); lands in the same change as B-04 |
| 5 | S-75 — A Lockkeeper runner's file replays as its merge queue | ready | [Lockkeeper S-12 schema and fixtures are available](Tests/Fixtures/lockkeeper/SOURCE.md) |
| 6 | S-78 — Each runner shows the batch it is gating | waits | S-75 |
| 7 | S-76 — The service reads each configured runner's file live | waits | S-75 (D-40 ruled 2026-12-11) |
| 8 | S-79 — Waiting and held members stand apart | waits | S-78 |
| 9 | S-80 — The last red names its failing tests | waits | S-78 |
| 10 | S-81 — The prose lane says what it is doing | waits | S-78, S-79 |
| 11 | S-82 — A runner names the build slot its gate holds | waits | S-78 |

### CONTROL-COORDINATION

Pairing, the Worker link, readiness, products, dispatch, evidence, fencing and UI eligibility, and their views
until S-16. Landed: S-07 to S-11, S-13, S-19 to S-22, S-39, S-50, S-62.

| # | Item | State | Waits on or blocked by |
|---|---|---|---|
| 7 | B-10 — The first real Worker is dropped every few minutes | blocked | signalbox-worker B-14 (the Worker sends nothing while it observes), then a live check on the pair |
| 9 | S-14 — Simulator UI waits behind the Worker gate | blocked | S-12's accepted real unit and full-gate evidence (human-only); claude-config UI adapter contract |

### CONTROL-PRESENTATION

Palette, tiles, type and surface, tracks, the history strip, the drawing of motion, pointer and keyboard
interaction, the inspector, and from S-16 the transferred native views. Landed: S-26, S-27, S-30, S-32, S-35 to
S-37, S-42, S-49, S-52, S-56, S-57, S-58, S-59, S-60, S-61, S-63, S-64, S-66, S-70.

| # | Item | State | Waits on or blocked by |
|---|---|---|---|
| 7 | S-67 — A tile's menu reveals its job's worktree | blocked | the claude-config holder working-directory contract (cross-repo, D-11, [docs/INTEGRATION.md](docs/INTEGRATION.md)), not recorded as landed; then S-64 |
| 8 | S-16 — One inspector follows queue to proof | blocked | S-14, and through it S-12's real run |
| 9 | S-17 — The native hierarchy earns a first look | blocked | S-16 |

### Why the lanes are not split further

CONTROL-PRESENTATION holds the most pending items, but splitting it buys nothing under these rules. Eight of its
pending slices (S-56, S-57, S-60, S-63, S-64, S-66, S-67, S-70) name `SlotTile.swift`, and the rest (S-42, S-49,
S-52, S-61) name the catalog, the project file or `StudioCard.swift`, so most of them could not run side by side
anyway; S-16 and S-17 are blocked behind S-12's real run. The two-worker cap, not the lane, is the limit: CONTROL-PRESENTATION's ready slices already pair with ready
items in every other lane (below), and those lanes together hold more work than it does.

## Issue assignment

An issue's lane is the lane that owns the files its next action changes. An issue holds those files as a slice
holds its **Owns**, and the pairing test below reads them from this table. Catalog wording an issue adds is a
hub edit made the way [Hub files](#hub-files) describes. "Blocked by" is quoted from the issue's row; the full
text and the condition that makes it runnable are there.

| Issue | Lane | Files its fix changes | State and recorded blocker | Handoff |
|---|---|---|---|---|
| B-04 | CONTROL-OBSERVATION | `JobIdentityTests.swift` | blocked: "the maintainer's private observation script" | needs claude-config's `verification-fleet.py`, present only on the maintainer's Mac |
| B-05 | CONTROL-INTEGRATION | `scripts/run-link.sh` and the live link's launch options | blocked: "the macOS UI gate and a person's desktop" | — |
| B-06 | CONTROL-OBSERVATION | `PhysicalDeviceTests.swift` | blocked: "the maintainer's private observation script" | as B-04, in the same change |
| B-10 | CONTROL-COORDINATION | none; the fix is the Worker's, and this row closes on a live check of the pair | blocked: "signalbox-worker B-14" | the fix lands in signalbox-worker B-14 (W1, `HeartbeatPublisher.swift`) |
| B-14 | CONTROL-INTEGRATION | `RemoteOptInPolicy.swift`, `PilotPolicyTests.swift` | ready; must land before S-12 | — |
| B-17 | CONTROL-INTEGRATION | `PartitionDispatch.swift` (`PairedUnitEndpoint`), `PilotRun.swift`, `PilotPreparation.swift` and their tests | ready; must land before S-12 | — |
| B-18 | CONTROL-INTEGRATION | `PilotPreparation.swift`, `PilotPreparationTests.swift` | ready; must land before S-12 | — |
| B-19 | CONTROL-INTEGRATION | `PartitionDispatch.swift` (`PartitionPlanner`, `UnitJob`), `PilotPreparation.swift`, `PilotRun.swift`, `ResultCollector.swift`, the Core pin and their tests | ready; must land before S-12; needs signalbox-core B-01 | — |
| B-20 | CONTROL-INTEGRATION | none here; the fix is claude-config's exporting `verify-app.sh` run or Moon Cola's queue intake gate, and this row closes on S-12's run | blocked: "where the fix lands is the owner's choice" | claude-config `verify-app.sh` / `verification_fleet`, or Moon Cola `Tools/merge_queue.py` |
| B-21 | CONTROL-INTEGRATION | `LinkSessionTests.swift` (`ReadinessRouteTests`) | ready | — |
| B-22 | CONTROL-INTEGRATION | none here; the fix is claude-config B-117 (`PreparedArtifacts/Export.swift`), then the Worker's executor re-pin, and this row closes on S-12's run | blocked: "claude-config B-117 and the Worker re-pin" | claude-config `scripts/PreparedArtifacts`, signalbox-worker `UnitExecutorPin` |
| B-23 | CONTROL-INTEGRATION | `ArtifactSender.swift` (`SenderLimits`), `PilotRun.swift` (the refusal's reason), docs/ARTIFACTS.md and their tests; with signalbox-worker B-18 (`ArtifactCache`) | ready; must land with the Worker's B-18 before S-12 | signalbox-worker `ArtifactCache.swift` |
| B-24 | CONTROL-INTEGRATION | `ArtifactSender.swift` (`PackageSink`, `SenderLimits`) and its tests; with signalbox-worker B-19 (`ArtifactReceiver`) | ready; must land with the Worker's B-19 before S-12 | signalbox-worker `ArtifactReceiver.swift` |
| B-15 | CONTROL-PRESENTATION | `MonitorJobDetail.swift`, `JobIdentityView.swift` | ready | — |
| H-02 | CONTROL-INTEGRATION | none; a capture run, then the row is deleted (`ControlApp.linkState` is what it exercises) | blocked: "the macOS UI gate" | — |
| H-03 | CONTROL-INTEGRATION | `ControlApp.swift` (the view switch), if the mark changes | blocked: "the macOS UI gate and Greg's call" | — |

If H-01
adds a new test file instead of extending the existing ones, it also names the project file and loses its pairs
with every slice that names the project file.

## Exclusive paths

A path not yet created is proposed until its slice creates it. Named files override directory defaults.
Read each selected brief's **Owns** as well: a lane cannot widen that slice's scope.

| Owner | Exclusive paths |
|---|---|
| CONTROL-INTEGRATION — common files | `SignalboxControl.xcodeproj/**`; target membership, signing/entitlements and LaunchAgent configuration; app/service entry and composition files; `Resources/**` including every shared string catalog; `test/run.sh`, `scripts/**`; dependency pins; shared fixture clock/root/process/transport/executor seams, capture registry and common test support |
| CONTROL-INTEGRATION — named scope | `Services/ControlService/ServiceMain.swift`, `XPCBoundary.swift`; `Apps/Control/ServiceConnection.swift`; `Tests/SignalboxControlTests/FixtureTests.swift`, `Tests/ControlServiceTests/LifecycleTests.swift`, `LinkCompositionTests.swift`, `PilotPolicyTests.swift`, `RolloutPolicyTests.swift`; `Services/ControlService/RemoteOptInPolicy.swift`; shared `docs/ACCEPTANCE.md`, `docs/INSTALLATION.md`, `docs/VISUAL-REVIEW.md` |
| CONTROL-OBSERVATION | `Services/ControlService/ObservationClient.swift`, `IdentityJoin.swift`, `DeviceInventory.swift`, `EventJournal.swift`, `Reconciliation.swift`; `Apps/Control/StudioModel.swift`, `JobIdentityView.swift`, `ResourceRows.swift`, `QueuesView.swift`, `PhysicalDeviceRows.swift`; named `Tests/SignalboxControlTests/ObservationTests.swift`, `JobIdentityTests.swift`, `QueueProjectionTests.swift`, `PhysicalDeviceTests.swift`, `FreshnessTests.swift` |
| CONTROL-COORDINATION | `Services/ControlService/PairingEndpoint.swift`, `WorkerRegistry.swift`, `ArtifactSender.swift`, `PartitionDispatch.swift`, `ResultCollector.swift`, `AttemptJournal.swift`, `Recovery.swift`, `UIEligibility.swift`, `LinkIdentity.swift`, `LinkListener.swift`, `LinkSession.swift`, `LinkReplay.swift`; `Apps/Control/PairingView.swift`, `WorkerCard.swift`, `TransferDetail.swift`, `PartitionRows.swift`, `GateDetail.swift`, `ResourceWaitDetail.swift`; named `Tests/ControlServiceTests/PairingTests.swift`, `ArtifactSenderTests.swift`, `DispatchTests.swift`, `GateEvidenceTests.swift`, `RecoveryTests.swift`, `UIEligibilityTests.swift`, `LinkIdentityTests.swift`, `LinkListenerTests.swift`, `PairingApprovalTests.swift`, `LinkSessionTests.swift`; `Tests/SignalboxControlTests/WorkerReadinessTests.swift` |
| CONTROL-PRESENTATION | `Apps/Control/InspectorView.swift`, `ActivityView.swift`; `Tests/SignalboxControlTests/NavigationTests.swift`; `Tests/ControlCaptureTests/**`; native leaf-view refinements transferred after S-16 as described below |
| CONTROL-INTEGRATION — interface stream | The five hub files: `Apps/Control/ControlApp.swift`, `StudioCard.swift`, `FixturePresentation.swift`, `Resources/Localizable.xcstrings`, `SignalboxControl.xcodeproj/project.pbxproj`. Also `Resources/Assets.xcassets/**`, `docs/NATIVE-FOUNDATION.md`; `Apps/Control/PoolMotion.swift`, `WindowLayout.swift`, `AppearanceSetting.swift`, new `MenuBarMeter.swift`, `AttentionNotices.swift`; `Tests/SignalboxControlTests/MotionTests.swift`, `WindowLayoutTests.swift`, `AppearanceTests.swift`, new `MenuBarMeterTests.swift`, `AttentionTests.swift` |
| CONTROL-OBSERVATION — interface stream | `Services/ControlService/ResourceObservation.swift` (the pool and queue report decoder); `Services/ControlService/HoldHistory.swift`, new `Apps/Control/WorkLabel.swift`; `Tests/ControlServiceTests/HoldHistoryTests.swift`, new `Tests/SignalboxControlTests/WorkLabelTests.swift`; `Tests/Fixtures/pools-partial.json`, new `pools-admitted.json`, new `pools-sim-waiting.json`, `history-day.jsonl`, `history-resume.jsonl` |
| CONTROL-OBSERVATION — Lockkeeper stream | New `Services/ControlService/RunnerObservation.swift` (the runner status reader); new `Tests/SignalboxControlTests/RunnerObservationTests.swift`; new `Tests/Fixtures/lockkeeper/**`, `Tests/Fixtures/pools-lockkeeper.json` |
| CONTROL-COORDINATION — interface stream | No new file. Its existing views and `Tests/SignalboxControlTests/WorkerReadinessTests.swift` |
| CONTROL-PRESENTATION — interface stream | `Apps/Control/InspectorView.swift` (already allocated above; S-66 creates it and S-16 extends it); `Apps/Control/Palette.swift`, `SlotTile.swift`, `TypeScale.swift`, `RollingNumeral.swift`, new `InfoNotes.swift`, `MachineTracks.swift`, `HistoryStrip.swift`, `SlotSelection.swift`; `Tests/SignalboxControlTests/PaletteTests.swift`, `SlotTileTests.swift`, `TypeScaleTests.swift`, `RollingNumeralTests.swift`, new `InfoNotesTests.swift`, `MachineTrackTests.swift`, `HistoryStripTests.swift`, `SelectionTests.swift` |

Every path not explicitly allocated above defaults to CONTROL-INTEGRATION, including new
source/test files, manifests and planning documents. Broad `Apps/Control/` ownership in S-17
does not let two workers edit the same subtree concurrently. Observation and coordination own
only the named leaves above; shared model/API or composition changes need an exclusive
integration handoff. A lane that needs another lane's file holds it by temporary transfer for
that one item and returns it when the item lands, as S-06 held `ObservationClient.swift`.

## Freeze and integration windows

S-01's harness, native target graph, launch/capture path and injected seams, S-06's service
boundary and S-13's authority and recovery interfaces are frozen at their landed commits.
Changing a public signature, the fixture schema or a core pin is an exclusive CONTROL-INTEGRATION
handoff, not an additional construction prerequisite or a new slice ID.

CONTROL-OBSERVATION and CONTROL-COORDINATION items may overlap only when their exact claimed
paths are disjoint and their existing external prerequisites have landed. Neither edits project
membership, catalogs, shared test seams or common entry files except through a handoff. Each
requests integration using base commit, exact paths, required behaviour, symbols/string keys/target
additions and scoped checks. CONTROL-INTEGRATION applies those changes in a serial window while
affected workers stop editing the candidate, then returns the landed revision. Complete the
integration within the requesting item; never leave a supposedly complete item with deferred
wiring, localization or tests. For the hub files the handoff under [Hub files](#hub-files) stands
in for that window. S-19 to S-23, landed, ran serially in ID order with such a handoff each.

S-12's real pilot and S-18's rollout are exclusive host/integration windows; do not run competing
pointer-driving capture, device or verifier work merely because its lane is free. Neither pairs
with any other item.

After S-16 lands, freeze observation/coordination native views and transfer their named
view files to CONTROL-PRESENTATION for S-17 refinement. `StudioModel.swift`, service logic,
app entry/composition, project settings and catalogs remain with their existing owners.
Record the exact transferred view paths and immutable base first; no other lane edits them
until review integration finishes. Common string/capture-fixture additions remain serial
CONTROL-INTEGRATION requests. If disjoint paths or stable interfaces cannot be demonstrated,
run serially. A lane name alone is never concurrency evidence.

## Interface stream

S-24 to S-74 build F-12 to F-21. Nothing in this section overrides a slice's `Depends on`, and a free lane does
not make a slice eligible. Many of these slices change a file another lane owns. A brief's **Owns** is what names
the file; the rule for taking it is under "Hub files" and "Views before S-16" below. Their order is the lane
queues above.

### Hub files

Five files are wanted by most of the stream, and all five are CONTROL-INTEGRATION's. Of the 27 pending interface
slices, 18 name `Resources/Localizable.xcstrings`, 11 `Apps/Control/StudioCard.swift`, 9
`Apps/Control/ControlApp.swift`, 7 `SignalboxControl.xcodeproj/project.pbxproj` and 6
`Apps/Control/FixturePresentation.swift`. Each is taken by one item at a time: a slice whose **Owns** names a hub,
or an issue whose files above name one (B-02 the catalog, B-08 and B-09 `StudioCard.swift`), holds it from
dispatch until it lands, and no other item naming that hub runs meanwhile.

A slice outside CONTROL-INTEGRATION gets its hub edits made the way S-19 to S-23 did, by a handoff carried in the
brief. Its **Owns** is the request: the hub files it names, the catalog keys its Tests name, the new files that need
project membership, and the launcher options written beside the parser's name. The slice's own worker makes those
edits in its own worktree, by hand, adding and never reordering or reformatting, as the last commit of the slice
after a fresh rebase on `origin/master`, and lands them with the slice. It never lets Xcode rewrite the catalog or
the project file on a checkout that is behind. `StudioCard.swift` holds several types; where a brief says "only"
beside a type's name, the slice keeps to that type. No slice leaves a string, a membership or a launcher option for
a later slice to add. This stands in for the serial integration window described under "Freeze and integration
windows": with one holder per hub there is no second worker to stop.

`docs/NATIVE-FOUNDATION.md` is named by every slice that adds a launcher option or a seam. It is appended by
section, a conflict in it keeps both sides, and it is not treated as a hub.

The project lists every source file explicitly, which is why so many slices need the project file. Moving it to
folders the project follows by itself would remove that hub; it is not cut here and would be its own
CONTROL-INTEGRATION item.

### What can run side by side

At most two workers, under the test in `~/.claude/skills/_shared/agent-coordination.md` ("Run two workers when they
cannot collide"): the two items' named files, from a slice's Owns, Tests and Demonstrate or an issue's files in
[Issue assignment](#issue-assignment), share nothing; neither depends on the other, directly or through another
slice; they name no hub in common; and they are in different lanes. An existing fixture that both only read, and
neither creates or changes, is not a shared file: S-28 and S-29 both read `pools-partial.json` and `pools-full.json`
and passed. The ten pairs checked for earlier steps, S-24 with S-25 to S-52 with S-74, have all landed.

Checked against the briefs and issue rows on `origin/master` at `2d482dd`, these pairs of items that are ready now
pass:

| Pair | Lanes | Why they cannot collide |
|---|---|---|
| S-65 with S-56 | Integration, Presentation | The hubs, `QueuesView.swift` and `FixtureTests.swift`; `SlotTile.swift`, `ResourceRows.swift` and `SlotTileTests.swift`. S-56 names no hub |
| S-73 with S-56 | Integration, Presentation | `AttentionNotices.swift`, `MenuBarMeter.swift` and the hubs; `SlotTile.swift`, `ResourceRows.swift` and `SlotTileTests.swift`. S-56 names no hub |
| S-73 with S-60 | Integration, Presentation | As above; `SlotTile.swift`, `ResourceRows.swift`, `PhysicalDeviceRows.swift`, `QueuesView.swift` and `FreshnessTests.swift`. S-60 names no hub |
| S-62 with S-56 | Coordination, Presentation | `PoolMotion.swift`, `PhysicalDeviceRows.swift`, `StudioCard.swift` and `WorkerCard.swift`; `SlotTile.swift`, `ResourceRows.swift` and `SlotTileTests.swift` |
| S-62 with S-64 | Coordination, Presentation | As above; `SlotTile.swift`, the catalog and `SlotTileTests.swift`. S-62 names no catalog |

Ready issues pair as follows. H-01 names only link files and no hub, and passes with every item outside
CONTROL-COORDINATION. B-07 does the same except with B-08, since both name `LinkCompositionTests.swift`. B-08 pairs
with H-01, B-02, S-56 and S-64. B-02 pairs with B-08, S-56 and S-60.

Once both items of a pair are ready, these also pass:

| Item | Also pairs with |
|---|---|
| S-34 | S-56, S-57, S-63, S-70 |
| S-42 | S-55 |
| S-46 | S-56, S-61, S-62, S-68, S-70 |
| S-47 | S-61, S-62, S-68 |
| S-48 | S-56, S-61, S-68, S-70 |
| S-49 | S-55 |
| S-50 | S-55, S-56, S-57, S-60, S-63, S-70 |
| S-52 | S-62, S-68 |
| S-53 | S-57, S-61, S-62, S-68, S-70 |
| S-54 | S-56, S-70 |
| S-55 | S-66, S-68, S-69, S-70, S-71, S-73 |
| S-56 | S-62, S-65, S-68, S-69, S-71, S-73 |
| S-57 | S-62, S-68, S-69, S-71, S-73 |
| S-60 | S-68, S-69, S-71, S-73 |
| S-61 | S-72 |
| S-62 | S-63, S-64, S-67, S-69, S-70, S-71, S-72 |
| S-63 | S-68, S-69, S-71, S-73 |
| S-64 | S-68 |
| S-67 | S-68 |
| S-68 | S-70, S-72 |
| S-69 | S-70 |
| S-70 | S-71, S-73 |
| B-02 | S-56, S-61, S-68, S-70 |
| B-08 | S-53, S-56, S-67, S-70, S-72 |
| B-09 | B-11 (checked at `c9e5993`: B-11 names only link files and no hub, and neither depends on the other) |

Every other combination fails the test: the two share a hub, a view or test file, depend on each other, or sit in
the same lane. Most ready CONTROL-PRESENTATION slices share `SlotTile.swift` with each other, so they pair with an
item in another lane, not with one another. S-12 and S-18 pair with nothing. S-14, S-16, S-17 and a blocked issue
are checked by the same test once they are ready. Another pair may run together only when it passes the same test
against the briefs. A lane being free is never the evidence.

### Views before S-16

The rule above, "after S-16 lands, freeze observation/coordination native views and transfer their named view files
to CONTROL-PRESENTATION", was written when S-17 was the only slice that would restyle those views. This stream
restyles them first, and S-16 is far off: it waits on S-14 and so on S-12's real run. The rule now applies like this.

- Until S-16 lands, standing ownership does not move. `ResourceRows.swift`, `QueuesView.swift`,
  `PhysicalDeviceRows.swift` and `JobIdentityView.swift` stay CONTROL-OBSERVATION's, and the pairing, Worker,
  transfer, partition and gate views stay CONTROL-COORDINATION's.
- An item in another lane whose **Owns** or issue files name one of those files holds a temporary transfer of that
  file for that item alone, returned when it lands, as S-06 held `ObservationClient.swift`. While it holds the file,
  the owning lane runs no item that names it. The same holds for a CONTROL-PRESENTATION or CONTROL-INTEGRATION file
  named by an item in another lane (`SlotTile.swift` in S-47 and S-72, `PoolMotion.swift` in S-55 and S-62,
  `MachineTracks.swift` in S-50, `LinkCompositionTests.swift` in B-07).
- View files this stream creates belong, from creation, to the lane in the exclusive-paths table, mostly
  CONTROL-PRESENTATION, so they need no transfer later.
- When S-16 lands, the standing transfer happens as written, for S-17, of the views as this stream left them.
  Record the exact paths and the base commit then. S-17 reviews that hierarchy; it does not rebuild it.
- If an interface slice is holding one of those files when S-16 lands, it finishes and returns the file first.

## Lockkeeper stream

S-75 to S-82 build F-22 and F-23 under Greg's rulings [D-38](DECISIONS.md) and [D-39](DECISIONS.md).
[Lockkeeper S-12's schema and fixtures](Tests/Fixtures/lockkeeper/SOURCE.md) are available here. S-75 is ready,
and S-78 to S-82 wait on S-75 and each other. Every one but
S-77 is CONTROL-OBSERVATION's and names `QueuesView.swift`, so they run one at a time in the queue order above. S-77
is CONTROL-INTEGRATION's: it removes the old queue report from files of all four lanes (the test files it lists) and
two hubs, holds them by temporary transfer for that item alone, and pairs with nothing. Lockkeeper's own roadmap row
"Croisquessein and Signalbox read observation v2" tracks the same work from its side; Lockkeeper's Glass Darkly
cut-over is the date it is wanted by.

## Native Studio monitoring stream

v1.1.0 is a later milestone. Keep the default v1.0.0 queue in its current order.
For a run explicitly scoped to native monitoring, start with `/do-slice S-83` in
Signalbox Control when the integration lane and its named hubs are free. S-06 and S-15
have landed, so S-83 can start while older v1.0.0 work is pending. The table is the queue
for this stream. Recheck both streams' active worktrees and exclusive paths before
dispatch and record path transfers under the existing [hub rule](#hub-files).

| Lane | Queue in order | Initial readiness |
|---|---|---|
| [CONTROL-INTEGRATION](docs/lanes/CONTROL-INTEGRATION.md) | — | — |
| [CONTROL-COORDINATION](docs/lanes/CONTROL-COORDINATION.md) | — | — |
| [CONTROL-OBSERVATION](docs/lanes/CONTROL-OBSERVATION.md) | — | — |
| [CONTROL-PRESENTATION](docs/lanes/CONTROL-PRESENTATION.md) | — | — |

| Owner | Paths for this stream |
|---|---|
| CONTROL-INTEGRATION | Shared `MonitorReading.swift` and `MonitorClient.swift`, `MacMonitorView.swift`, service `MonitorListener.swift` and `MonitorPublisher.swift`, the Mac window and meter composition, shared project and catalog, live evidence |
| CONTROL-COORDINATION | `MonitorAuthorization.swift`, `MonitorCredentials.swift`, `MonitorSetupView.swift` and authorization tests; temporary listener/client/Mac view transfer in S-84 |
| CONTROL-OBSERVATION | `MonitorJobDetail.swift`, `MonitorQueueView.swift` and their projection tests; temporary shared reading/publisher/Mac view transfer in S-87/S-88 |
| CONTROL-PRESENTATION | `Apps/Control/iPad/**`, `Tests/SignalboxControlPadTests/**`; temporary client/credentials transfer for S-89's platform compatibility if needed; S-89 holds shared presentation files named in its brief for any platform isolation |

S-83 creates the shared seam. Keep its wiring, S-84 trust, S-85 reconnect and S-89
iPad adoption in that order. S-87 can become ready alongside S-84, but both need the
project/catalog hubs and touch the monitor path, so dispatch them serially. Keep S-87 and
S-88 serial on the shared projection. S-86 and S-89 can become ready together; they
share catalog ownership, so take that hub one item at a time. Run items alongside an
older stream only when the existing [collision test](#what-can-run-side-by-side) passes.

Only the queue display depends on the Lockkeeper reader work directly. The shared
connection, Mac meter and iPad dashboard have no Worker pilot dependency. The [Core
handoff](docs/INTEGRATION.md#native-studio-monitor-handoffs) applies only if a scoped iPad
compile identifies a required dependency change. S-91 needs an already authorized
signed setup, private connectivity and physical hardware. Fixture results can be
recorded while the live receipt is blocked.

## Agent observations

S-99 and S-102 each start from landed local seams. Use the [external handoff](docs/INTEGRATION.md#agent-observation-handoff)
for the two paired steps. Lane order and blockers are in the
[observation](docs/lanes/CONTROL-OBSERVATION.md#agent-observations),
[coordination](docs/lanes/CONTROL-COORDINATION.md#agent-observations) and
[integration](docs/lanes/CONTROL-INTEGRATION.md#agent-observations) records.
Every new test file needs project membership. Serialize these items until membership
is already present and the normal disjoint-file check permits a pair. The integration
owner transfers the project file to one item at a time and reserves the shared
pin, service entry point, monitor protocol and acceptance records exclusively.
No change to pilot priority or native viewer ownership.

## Cross-repository handoffs

These items wait on, or land with, work in another repository. Each is consistent with
[docs/INTEGRATION.md](docs/INTEGRATION.md#lane-handoffs); nothing here builds the other side.

- **S-34, S-67**: the claude-config simulator-gate waiters (D-09) and holder working-directory (D-11) contracts.
  Each slice starts only once its change has landed in claude-config and the pool report carries it.
- **S-12**: shares one real unit/full-gate pilot with Worker S-07/S-08, and needs the landed claude-config pilot
  adapters. Follow the [unit pilot handoff](docs/INTEGRATION.md#unit-pilot-handoff)
  for the complete prerequisites including S-92 through S-98. Its accepted evidence gates
  Control S-14 and Worker S-11.
- **S-18**: shares the real signed lifecycle with Worker S-13, after `signalbox-worker:S-11`.
- **B-10**: the fix is the Worker's, filed as signalbox-worker B-14 on 2026-12-15 from frame timing on both Macs;
  the Studio's silence rule stands. B-10 closes on a live check of the pair after B-14 lands.
- **B-04, B-06**: run only where claude-config's private `verification-fleet.py` is installed.
- **S-75**: uses the [copied observation v2 fixtures](Tests/Fixtures/lockkeeper/SOURCE.md).
  For S-77 and S-81, the maintainer checks Control's derived fixtures with `bin/lockkeeper validate` from
  the private checkout. Public CI uses the checked-in fixtures.

## Tracking and evidence exception

Update the item record when it lands. Read live lane membership from the item records.
Keep concurrent slice evidence in separate BuildDrive evidence folders; the integration
owner merges shared acceptance/review documents from exact observations. Fixture captures,
source completion, gate proof, verified remote landing and Greg's approval remain distinct.

## Complete feature coverage

| Feature | Complete construction set | Unsliced construction | Acceptance |
|---|---|---|---|
| F-01 — Truthful native local overview | S-01, S-02, S-03 | none | pending |
| F-02 — Every pool, queue and attached device | S-04, S-05 | none | pending |
| F-03 — Persistent service and trusted workers | S-06, S-07, S-08, S-19, S-20, S-21, S-22, S-23, S-92 | none | pending |
| F-04 — Exact products and unit partition dispatch | S-09, S-10, S-12, S-93, S-94, S-98, S-108 | none | pending |
| F-05 — Studio-only whole-gate authority | S-11, S-12, S-95, S-96 | none | pending |
| F-06 — Fenced recovery and safe draining | S-13, S-97 | none | pending |
| F-07 — Simulator UI after accepted unit execution | S-14 | none | pending |
| F-08 — Fresh live state across machines | S-15 | none | pending |
| F-09 — Queue-to-proof inspection | S-16 | none | pending |
| F-10 — Reviewed native interface | S-17 | none | pending |
| F-11 — Signed real-host rollout and local fallback | S-18 | none | pending |
| F-12 — Utilisation as the picture | S-25, S-27, S-28, S-32, S-33, S-34, S-35 | none; S-34 waits on the simulator-gate waiters handoff (D-09) | pending |
| F-13 — Utilisation history | S-51, S-52, S-53, S-74 | none | accepted |
| F-14 — Machines and devices as tracks | S-48, S-49, S-50 | none | accepted |
| F-15 — Menu-bar meter | S-54 | none | accepted |
| F-16 — Dark-first palette, type and appearance | S-24, S-26, S-36, S-37, S-38, S-39, S-40 | none | accepted |
| F-17 — Quiet chrome | S-41, S-42, S-43, S-44, S-45 | none | accepted |
| F-18 — Legible work | S-46, S-47, S-72 | none | pending |
| F-19 — Motion | S-29, S-30, S-55, S-56, S-57, S-58, S-59, S-60, S-61, S-62 | none | pending |
| F-20 — Direct interaction | S-31, S-63, S-64, S-65, S-66, S-67, S-68, S-69, S-70, S-71 | none; S-67 waits on the holder working-directory handoff (D-11) | pending |
| F-21 — Attention | S-73 | none | pending |
| F-22 — Lockkeeper status as the only merge-queue source | S-75, S-76, S-77 | none; Lockkeeper S-12 landed; D-40 ruled | pending |
| F-23 — Runners drawn as they run | S-78, S-79, S-80, S-81, S-82 | none | pending |
| F-24 — Authenticated Studio connection | S-83, S-84, S-85 | none | not-required |
| F-25 — MacBook dashboard and menu-bar meter | S-86, S-87, S-88 | none | not-required |
| F-26 — Native iPad dashboard and inspection | S-89, S-90 | none | not-required |
| F-33 — One owner prepares a real two-host gate | S-109, S-110, S-111, S-114 | Worker S-46 and queue route | not-required |
| F-34 — One dispatched change reaches both Macs and lands | S-112 | Croisquessein S-129 | not-required |
| F-27 — Live Studio monitoring from both devices | S-91 | none; requires real signed setup and hardware | not-required |
| F-28 — Capacity by resource and source | S-99 | none | not-required |
| F-29 — Verification progress and blockers | S-100, S-101 | none | not-required |
| F-30 — Whole-gate evidence | S-102 | none | not-required |
| F-31 — Wait breakdown and repeated work | S-103, S-104 | none | not-required |
| F-32 — Read-only agent observations | S-105, S-106, S-107 | none | not-required |
| F-35 — One board on launch | S-115, S-116, S-127 | none | not-required |
| F-36 — Numbered slots and waiting work | S-117, S-118, S-119, S-120, S-126 | none | not-required |
| F-37 — Studio activity by time and slot | S-121, S-122 | none | not-required |
| F-38 — Current work on each machine and device | S-123, S-124, S-125 | none | not-required |
| F-39 — The board on both viewers | S-128, S-129, S-130, S-131 | none | not-required |
| F-40 — Changes and native review | S-132, S-133 | none | not-required |
| F-41 — Reachable boards | S-134 | none | not-required |
| F-42 — Trustworthy viewer identity | S-135, S-136 | none | not-required |
| F-43 — Waiting work and its blockers | S-137, S-138, S-139, S-140, S-141, S-142 | none | not-required |
| F-44 — Queues on every surface | S-143, S-144, S-145, S-146 | none | not-required |
| F-45 — Board hierarchy and focus | S-147, S-148, S-149, S-150, S-157 | none | not-required |
| F-46 — Work and verdict details | S-151, S-154, S-155 | none | not-required |
| F-47 — Settings and alerts | S-152, S-153 | none | not-required |
| F-48 — Native comparison | S-156 | none | not-required |

An empty unsliced column means the slices cover the feature. Cross-project handoffs remain in
[docs/INTEGRATION.md](docs/INTEGRATION.md#lane-handoffs). Build/UI/device leases and all
existing verification/landing gates still apply independently of lane ownership.
