# Signalbox Control — Construction lanes

Lanes assign ownership, not new scope or permission to skip a dependency. Every pending slice in
[SLICES.md](SLICES.md) and every open issue in [ISSUES.md](ISSUES.md) belongs to exactly one of four lanes:
CONTROL-INTEGRATION, CONTROL-OBSERVATION, CONTROL-COORDINATION and CONTROL-PRESENTATION. A slice's lane is its
Lane column; an issue's lane is the "Lane NAME." that opens its evidence cell. This file changes no brief, Done
when, Depends on or issue. The features F-01 to F-21 and their slices are mapped in
[ROADMAP-LINKS.md](ROADMAP-LINKS.md); every acceptance is pending ([coverage](#complete-feature-coverage)).

The readiness below was read from `origin/master` at `b23e2c9` (2026-12-10): 42 of the 74 slices have landed,
32 are pending, and 14 issues are open. When an item lands, its worker removes it from its lane's queue here in
the same commit, under the [tracking exception](#tracking-and-evidence-exception).

## Running the lanes

- One runner per lane, and each item in its own owned worktree and branch.
- At most two workers at once. Two run together only when they are in different lanes and pass the test under
  [What can run side by side](#what-can-run-side-by-side); otherwise one runs.
- A runner takes the first item in its lane's queue whose state is **ready**. An item is ready only when every
  slice and decision in its `Depends on`, or everything in an issue's "Blocked by", has landed or been answered.
  A free lane never makes an item ready, and the order never overrides SLICES.md.
- **Waits** means a pending item in this repository must land first. **Blocked** means something only a person,
  another repository or a real host can supply: an unattended runner skips the item and does not try to produce
  that evidence itself.
- The queues are ordered by how much waits on each item, then by ID. The longest chain is S-65, then S-66, then
  S-68 and S-69, with S-70, S-71 and S-72 also behind S-66, so S-65 and then S-66 go first wherever they are ready.

## Assignment and readiness

Ready now: S-65, S-54, B-08 (CONTROL-INTEGRATION); S-46, S-48, S-55, S-47 (CONTROL-OBSERVATION); B-02, B-07, H-01
(CONTROL-COORDINATION); S-63, S-52, S-57, S-64, S-60 (CONTROL-PRESENTATION).

### CONTROL-INTEGRATION

Service wiring and composition, the five hub files, the launcher and capture seams, the window's layout and
commands, the menu-bar item, notifications, the real unit pilot and the final signed rollout. Landed: S-01, S-06,
S-23, S-24, S-29, S-31, S-40, S-41.

| # | Item | State | Waits on or blocked by |
|---|---|---|---|
| 1 | S-65 — The pools and the queue share one screen | ready | — |
| 2 | S-54 — The menu bar shows the build slots with the window shut | ready | — |
| 3 | B-08 — Two renders of one card are not always identical | ready | — |
| 4 | S-73 — Debris and a branch that needs him each raise one notification | waits | S-46 (CONTROL-OBSERVATION); S-54 |
| 5 | S-68 — The window resizes with its content | waits | S-66 (CONTROL-PRESENTATION) |
| 6 | S-71 — Command-1 to Command-3 reach the views | waits | S-66 (CONTROL-PRESENTATION); D-10 is ruled |
| 7 | S-69 — A compact window stays above the others | waits | S-68 |
| 8 | H-05 — The project names an accent colour the catalogue lacks | blocked | S-65, then Greg's look (decision) |
| 9 | H-03 — The view switch has never been clicked | blocked | the macOS UI gate and Greg's call (human-only); what it checks changes when S-65 lands |
| 10 | H-02 — The live link's picture has never been rendered end to end | blocked | the macOS UI gate (human-only, or a run that holds the gate) |
| 11 | B-05 — The live link can take the front | blocked | the macOS UI gate and a person's desktop (human-only), or S-18 |
| 12 | B-09 — A capture is a fixed size | blocked | Greg's choice (decision) |
| 13 | S-12 — A real unit gate uses one built product | blocked | the real two-host run (human-only): no MacBook Worker is paired, `verify-app.sh` has no candidate-receipt intake and no real run has occurred (its brief's status, 2026-12-09); landed claude-config pilot adapters (cross-repo). An exclusive host window |
| 14 | S-18 — Two hosts install, drain and fall back safely | blocked | S-12, S-14, S-17; `signalbox-worker:S-11` (pending, cross-repo); all affected adapters landed; B-11 fixed first. An exclusive host window |

### CONTROL-OBSERVATION

Local observation and its decoders, the pools, queues, devices and job identity views until S-16, work labels,
hold history and admissions. Landed: S-02 to S-05, S-15, S-25, S-28, S-33, S-38, S-43 to S-45, S-51, S-74.

| # | Item | State | Waits on or blocked by |
|---|---|---|---|
| 1 | S-46 — A branch that needs him no longer looks queued | ready | — |
| 2 | S-48 — A device is a glyph: lit, locked or dimmed | ready | — |
| 3 | S-55 — The motion export names the ticket admitted to a slot | ready | — |
| 4 | S-47 — A lease label reads as project, slice and kind | ready | — |
| 5 | S-53 — The day's use reads as three figures | waits | S-52 (CONTROL-PRESENTATION) |
| 6 | S-72 — Slot names read as what they mean | waits | S-47; S-63 and S-66 (CONTROL-PRESENTATION) |
| 7 | S-34 — An idle attached device is marked while simulator work waits | blocked | the claude-config simulator-gate waiters contract (cross-repo, D-09, [docs/INTEGRATION.md](docs/INTEGRATION.md)), not recorded as landed |
| 8 | B-04 — A build-queue reader test can fail under load | blocked | the maintainer's private observation script (human-only) |
| 9 | B-06 — A device reader test can fail under load | blocked | the maintainer's private observation script (human-only); lands in the same change as B-04 |

### CONTROL-COORDINATION

Pairing, the Worker link, readiness, products, dispatch, evidence, fencing and UI eligibility, and their views
until S-16. Landed: S-07 to S-11, S-13, S-19 to S-22, S-39.

| # | Item | State | Waits on or blocked by |
|---|---|---|---|
| 1 | B-02 — An ended attempt with unconfirmed cleanup claims no hold | ready | — |
| 2 | B-07 — Three Worker link tests can fail under load | ready | — |
| 3 | H-01 — The real Keychain code is run by no test | ready | — |
| 4 | S-62 — Status symbols move with the state they stand for | waits | S-48 (CONTROL-OBSERVATION) |
| 5 | S-50 — Each linked Worker is a track beside the Studio's | waits | S-49 (CONTROL-PRESENTATION) |
| 6 | B-11 — The pairing code can be steered by an impostor | blocked | the endpoint contract change in `signalbox-worker` `docs/INSTALLATION.md` (decision, cross-repo); lands with `signalbox-worker` B-05, before S-18 |
| 7 | B-10 — The first real Worker is dropped every few minutes | blocked | two real Macs (human-only); the fix may land in signalbox-worker |
| 8 | B-01 — A restarted Control cannot finish a part-run gate | blocked | a ruling in signalbox-core (cross-repo) |
| 9 | S-14 — Simulator UI waits behind the Worker gate | blocked | S-12's accepted real unit and full-gate evidence (human-only); claude-config UI adapter contract |

### CONTROL-PRESENTATION

Palette, tiles, type and surface, tracks, the history strip, the drawing of motion, pointer and keyboard
interaction, the inspector, and from S-16 the transferred native views. Landed: S-26, S-27, S-30, S-32, S-35 to
S-37, S-58, S-59.

| # | Item | State | Waits on or blocked by |
|---|---|---|---|
| 1 | S-63 — Resting on a tile shows its whole label | ready | — |
| 2 | S-66 — Selecting a slot opens its job in a sidebar | waits | S-65 (CONTROL-INTEGRATION); take it as soon as S-65 lands |
| 3 | S-49 — The Studio and its devices are one track with block sections | waits | S-48 (CONTROL-OBSERVATION) |
| 4 | S-52 — Each slot shows its last 24 hours as a strip | ready | — |
| 5 | S-42 — Standing disclaimers wait behind an info control | waits | S-46 (CONTROL-OBSERVATION) |
| 6 | S-56 — An admitted ticket travels from the queue into its slot | waits | S-55 (CONTROL-OBSERVATION) |
| 7 | S-57 — Running times tick between reads | ready | — |
| 8 | S-64 — A tile's menu copies its holder's process ID | ready | — |
| 9 | S-60 — Stale data loses its colour by degrees | ready | — |
| 10 | S-70 — Arrow keys move the selection across slots | waits | S-66 |
| 11 | S-61 — Views crossfade | waits | S-65 (CONTROL-INTEGRATION); D-10 is ruled |
| 12 | S-67 — A tile's menu reveals its job's worktree | blocked | the claude-config holder working-directory contract (cross-repo, D-11, [docs/INTEGRATION.md](docs/INTEGRATION.md)), not recorded as landed; then S-64 |
| 13 | S-16 — One inspector follows queue to proof | blocked | S-14, and through it S-12's real run (human-only) |
| 14 | S-17 — The native hierarchy earns a first look | blocked | S-16 |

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
| B-01 | CONTROL-COORDINATION | a restart-mid-gate test in `RecoveryTests.swift` or `GateEvidenceTests.swift`, and whatever dispatch or recovery file the ruling changes | blocked: "a ruling in signalbox-core" | signalbox-core rules on completeness across a controller epoch; the Control test lands with the change that follows |
| B-02 | CONTROL-COORDINATION | `PartitionDispatch.swift`, `PartitionRows.swift`, `DispatchTests.swift`; the catalog (five languages) | ready | — |
| B-04 | CONTROL-OBSERVATION | `JobIdentityTests.swift` | blocked: "the maintainer's private observation script" | needs claude-config's `verification-fleet.py`, present only on the maintainer's Mac |
| B-05 | CONTROL-INTEGRATION | `scripts/run-link.sh` and the live link's launch options | blocked: "the macOS UI gate and a person's desktop" | — |
| B-06 | CONTROL-OBSERVATION | `PhysicalDeviceTests.swift` | blocked: "the maintainer's private observation script" | as B-04, in the same change |
| B-07 | CONTROL-COORDINATION | `LinkReplay.swift` (the stand-in's dial), `LinkCompositionTests.swift` by temporary transfer from CONTROL-INTEGRATION | ready | — |
| B-08 | CONTROL-INTEGRATION | `StudioCard.swift` (`NativeCapture`'s render), `FixtureTests.swift`, `LifecycleTests.swift`, `LinkCompositionTests.swift`; `FreshnessTests.swift` by temporary transfer from CONTROL-OBSERVATION | ready | — |
| B-09 | CONTROL-INTEGRATION | `FixturePresentation.swift`, `StudioCard.swift` (the capture's size) | blocked: "Greg's choice" | — |
| B-10 | CONTROL-COORDINATION | `LinkSession.swift` (the silence rule), if the fix is the Studio's | blocked: "two real Macs" | the fix may land in signalbox-worker (`HeartbeatPublisher.swift`); no signalbox-worker row records it yet |
| B-11 | CONTROL-COORDINATION | `LinkListener.swift`, `LinkReplay.swift`, `LinkListenerTests.swift` | blocked: "the new exchange is a change to the endpoint contract, which `signalbox-worker` `docs/INSTALLATION.md` owns" | Control's half of `signalbox-worker` B-05; both land together, before Control S-18 and Worker S-13 |
| H-01 | CONTROL-COORDINATION | `LinkIdentity.swift`, `LinkListener.swift` (`SystemLinkKeychain`), `LinkIdentityTests.swift`, `LinkListenerTests.swift` | ready | — |
| H-02 | CONTROL-INTEGRATION | none; a capture run, then the row is deleted (`ControlApp.linkState` is what it exercises) | blocked: "the macOS UI gate" | — |
| H-03 | CONTROL-INTEGRATION | `ControlApp.swift` (the view switch), if the mark changes | blocked: "the macOS UI gate and Greg's call" | — |
| H-05 | CONTROL-INTEGRATION | `SignalboxControl.xcodeproj/project.pbxproj` or `Resources/Assets.xcassets/` | blocked: "S-65 and Greg's look" | — |

H-01 and B-11 both change `LinkListener.swift`; they are in the same lane and so run one after the other. If H-01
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

Checked against the briefs and issue rows on `origin/master` at `b23e2c9`, these pairs of items that are ready now
pass:

| Pair | Lanes | Why they cannot collide |
|---|---|---|
| S-65 with S-63 | Integration, Presentation | The hubs, `QueuesView.swift` and `FixtureTests.swift`; `SlotTile.swift`, `ResourceRows.swift` and their tests. S-63 names no hub |
| S-65 with S-57 | Integration, Presentation | As above; `SlotTile.swift` and `SlotTileTests.swift` alone |
| S-54 with S-55 | Integration, Observation | The menu-bar meter, `ServiceConnection.swift` and four hubs; the report decoder, `QueuesView.swift`, `PoolMotion.swift` and `MotionTests.swift`. S-55 names no hub |
| S-54 with S-57 | Integration, Presentation | As above; `SlotTile.swift` alone |
| S-54 with S-60 | Integration, Presentation | As above; the tile and row files and `FreshnessTests.swift`. S-60 names no hub |
| S-54 with S-63 | Integration, Presentation | As above; `SlotTile.swift` and `ResourceRows.swift` |
| S-46 with S-57 | Observation, Presentation | `QueuesView.swift` and the catalog; `SlotTile.swift` alone |
| S-46 with S-63 | Observation, Presentation | `QueuesView.swift` and the catalog; `SlotTile.swift` and `ResourceRows.swift` |
| S-48 with S-57 | Observation, Presentation | `PhysicalDeviceRows.swift` and the catalog; `SlotTile.swift` alone |
| S-48 with S-63 | Observation, Presentation | `PhysicalDeviceRows.swift` and the catalog; `SlotTile.swift` and `ResourceRows.swift` |
| S-55 with S-57 | Observation, Presentation | Report decoding and the motion export; `SlotTile.swift` alone |
| S-55 with S-63 | Observation, Presentation | As above; `SlotTile.swift` and `ResourceRows.swift` |
| S-55 with S-64 | Observation, Presentation | As above; `SlotTile.swift` and the catalog |
| S-52 with S-55 | Presentation, Observation | The strip, `ResourceRows.swift`, the model, `ServiceConnection.swift`, the catalog and the project file; the decoder, `QueuesView.swift` and `PoolMotion.swift` |

Ready issues pair as follows. H-01 names only link files and no hub, and passes with every item outside
CONTROL-COORDINATION. B-07 does the same except with B-08, since both name `LinkCompositionTests.swift`. B-08 pairs
with H-01, B-02, S-46, S-47, S-48, S-52, S-55, S-57, S-63 and S-64. B-02 pairs with B-08, S-55, S-57, S-60 and S-63.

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

## Cross-repository handoffs

These items wait on, or land with, work in another repository. Each is consistent with
[docs/INTEGRATION.md](docs/INTEGRATION.md#lane-handoffs); nothing here builds the other side.

- **S-34, S-67**: the claude-config simulator-gate waiters (D-09) and holder working-directory (D-11) contracts.
  Each slice starts only once its change has landed in claude-config and the pool report carries it.
- **S-12**: shares one real unit/full-gate pilot with Worker S-07/S-08, and needs the landed claude-config pilot
  adapters. Its accepted evidence gates Control S-14 and Worker S-11.
- **S-18**: shares the real signed lifecycle with Worker S-13, after `signalbox-worker:S-11`.
- **B-11 and `signalbox-worker` B-05**: one change to the endpoint contract in `signalbox-worker`
  `docs/INSTALLATION.md`, then Control's listener, reply and stand-in and the Worker's half land together, before
  Control S-18 and Worker S-13. The Worker's row records that it waits on this Control half.
- **B-10**: the fix may be the Worker's (its service ignores the Studio's heartbeats) or the Studio's silence rule.
  The frame log on a real pair decides; a signalbox-worker item is filed if the fix is the Worker's.
- **B-01**: signalbox-core rules whether completeness accepts kept results from an earlier epoch of the same
  machine and run ID.
- **B-04, B-06**: run only where claude-config's private `verification-fleet.py` is installed.

## Tracking and evidence exception

A slice worker must update its own completion row/archive and reconcile its affected
ROADMAP.md/ROADMAP-LINKS.md records in the same item commit, and remove the item from its lane's
queue in this file. An issue worker removes its row from ISSUES.md and from this file the same
way. This narrow bookkeeping exception overrides default tracker ownership only for that item and
its existing feature mappings. Serialize landing/reconciliation with CONTROL-INTEGRATION, preserve
other rows on rebase and rerun the canonical checker. It gives no source or acceptance-file
ownership. Keep concurrent slice evidence in separate BuildDrive evidence folders; the integration
owner merges shared acceptance/review documents from exact observations. Fixture captures,
source completion, gate proof, verified remote landing and Greg's approval remain distinct.

## Complete feature coverage

| Feature | Complete construction set | Unsliced construction | Acceptance |
|---|---|---|---|
| F-01 — Truthful native local overview | S-01, S-02, S-03 | none | pending |
| F-02 — Every pool, queue and attached device | S-04, S-05 | none | pending |
| F-03 — Persistent service and trusted workers | S-06, S-07, S-08, S-19, S-20, S-21, S-22, S-23 | Sending the Studio's readiness requirements to a paired Worker; it needs a real product's environment, first available at the S-12 pilot | pending |
| F-04 — Exact products and unit partition dispatch | S-09, S-10, S-12 | none | pending |
| F-05 — Studio-only whole-gate authority | S-11, S-12 | none | pending |
| F-06 — Fenced recovery and safe draining | S-13 | none | pending |
| F-07 — Simulator UI after accepted unit execution | S-14 | none | pending |
| F-08 — Fresh live state across machines | S-15 | none | pending |
| F-09 — Queue-to-proof inspection | S-16 | none | pending |
| F-10 — Reviewed native interface | S-17 | none | pending |
| F-11 — Signed real-host rollout and local fallback | S-18 | none | pending |
| F-12 — Utilisation as the picture | S-25, S-27, S-28, S-32, S-33, S-34, S-35 | none; S-34 waits on the simulator-gate waiters handoff (D-09) | pending |
| F-13 — Utilisation history | S-51, S-52, S-53, S-74 | none | pending |
| F-14 — Machines and devices as tracks | S-48, S-49, S-50 | none | pending |
| F-15 — Menu-bar meter | S-54 | none | pending |
| F-16 — Dark-first palette, type and appearance | S-24, S-26, S-36, S-37, S-38, S-39, S-40 | none | pending |
| F-17 — Quiet chrome | S-41, S-42, S-43, S-44, S-45 | none | pending |
| F-18 — Legible work | S-46, S-47, S-72 | none | pending |
| F-19 — Motion | S-29, S-30, S-55, S-56, S-57, S-58, S-59, S-60, S-61, S-62 | none | pending |
| F-20 — Direct interaction | S-31, S-63, S-64, S-65, S-66, S-67, S-68, S-69, S-70, S-71 | none; S-67 waits on the holder working-directory handoff (D-11) | pending |
| F-21 — Attention | S-73 | none | pending |

Empty remaining construction means the plan covers the promise; it means no code or
acceptance has completed. Cross-project handoffs remain in
[docs/INTEGRATION.md](docs/INTEGRATION.md#lane-handoffs). Build/UI/device leases and all
existing verification/landing gates still apply independently of lane ownership.
