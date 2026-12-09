# Signalbox Control — Construction lanes

Every one of the eleven v1.0.0 roadmap features has its complete slice set in
[ROADMAP-LINKS.md](ROADMAP-LINKS.md), with `remaining: []` and separate pending acceptance.
Lanes assign ownership, not new scope or permission to skip dependencies. S-01 supplies the
native foundation; the other seventeen slices remain planned. The existing briefs and completion criteria are unchanged.

Five first-link slices, S-19 to S-23, were added on 2026-12-08 under F-03 and are taken ahead of the other open
slices. F-03 is now the one feature with unsliced construction, named in the coverage table below.

Ten interface features, F-12 to F-21, and fifty slices, S-24 to S-73, were added on 2026-12-08 from the list of
interface improvements Greg accepted that day ([D-07](DECISIONS.md), [D-08](DECISIONS.md)). "Eleven" above counts
F-01 to F-11. The new slices use the same four lanes; their order, the files they must take in turn and the pairs
that can run side by side are in [Interface stream](#interface-stream).

On 2026-12-09 Greg ruled D-09 to D-12 ([DECISIONS.md](DECISIONS.md)). S-61 and S-71 no longer wait on a decision;
S-34 and S-67 wait on shared-tooling handoffs named in [docs/INTEGRATION.md](docs/INTEGRATION.md); and S-74, which
keeps the slot history across a restart, was added under F-13 in CONTROL-OBSERVATION.

## Assignment and readiness

| Lane | Slices | Responsibility and handoff |
|---|---|---|
| CONTROL-INTEGRATION | S-01, S-06, S-12, S-18, S-23 | Native foundation, service wiring, live link composition, real unit/gate pilot and final signed rollout; serial shared-file owner throughout |
| CONTROL-OBSERVATION | S-02, S-03, S-04, S-05, S-15 | Pure local observation, batch identity, pools/queues/devices and live reconciliation |
| CONTROL-COORDINATION | S-07, S-08, S-09, S-10, S-11, S-13, S-14, S-19, S-20, S-21, S-22 | Pairing, readiness, exact products, dispatch, evidence, fencing, phase-two UI eligibility, and the link identity, listener, code approval and readiness transport |
| CONTROL-PRESENTATION | S-16, S-17 | Queue-to-proof navigation, native refinement and consolidated first-look evidence |
| CONTROL-INTEGRATION — interface stream | S-24, S-29, S-31, S-40, S-41, S-54, S-65, S-68, S-69, S-71, S-73 | Capture appearance and motion seams, the layout split, the appearance setting, the toolbar, the menu-bar item, one screen, window sizing, view shortcuts and notifications; holder of the five hub files |
| CONTROL-OBSERVATION — interface stream | S-25, S-28, S-33, S-34, S-38, S-43, S-44, S-45, S-46, S-47, S-48, S-51, S-53, S-55, S-72, S-74 | Slot-keyed places, the headline figure, waste, the look and wording of observed queues and jobs, labels and slot names, device glyphs, hold history and its file, and admissions |
| CONTROL-COORDINATION — interface stream | S-39, S-50, S-62 | Link and replay panels, Worker tracks and the link's status symbols |
| CONTROL-PRESENTATION — interface stream | S-26, S-27, S-30, S-32, S-35, S-36, S-37, S-42, S-49, S-52, S-56, S-57, S-58, S-59, S-60, S-61, S-63, S-64, S-66, S-67, S-70 | Palette, tiles, type and surface, tracks, the history strip, the drawing of motion, and pointer and keyboard interaction |

One active worker per lane, each item in its own owned worktree/branch. The lane order does
not override SLICES.md: S-06 becomes eligible after S-02; S-12 requires landed Worker S-08
source and pilot adapters; S-14 requires the accepted real S-12 unit/full-gate evidence;
S-18 waits for every listed source, adapter and acceptance prerequisite. Do not run through
a lane's slice list while one of its dependencies is open. S-01 is the first eligible slice.

## Exclusive paths

All paths below are proposed until implemented. Named files override directory defaults.
Read each selected brief's **Owns** as well: a lane cannot widen that slice's scope.

| Owner | Exclusive paths |
|---|---|
| CONTROL-INTEGRATION — common files | `SignalboxControl.xcodeproj/**`; target membership, signing/entitlements and LaunchAgent configuration; app/service entry and composition files; `Resources/**` including every shared string catalog; `test/run.sh`, `scripts/**`; dependency pins; shared fixture clock/root/process/transport/executor seams, capture registry and common test support |
| CONTROL-INTEGRATION — named scope | `Services/ControlService/ServiceMain.swift`, `XPCBoundary.swift`; `Apps/Control/ServiceConnection.swift`; `Tests/SignalboxControlTests/FixtureTests.swift`, `Tests/ControlServiceTests/LifecycleTests.swift`, `LinkCompositionTests.swift`, `PilotPolicyTests.swift`, `RolloutPolicyTests.swift`; `Services/ControlService/RemoteOptInPolicy.swift`; shared `docs/ACCEPTANCE.md`, `docs/INSTALLATION.md`, `docs/VISUAL-REVIEW.md` |
| CONTROL-OBSERVATION | `Services/ControlService/ObservationClient.swift`, `IdentityJoin.swift`, `DeviceInventory.swift`, `EventJournal.swift`, `Reconciliation.swift`; `Apps/Control/StudioModel.swift`, `JobIdentityView.swift`, `ResourceRows.swift`, `QueuesView.swift`, `PhysicalDeviceRows.swift`; named `Tests/SignalboxControlTests/ObservationTests.swift`, `JobIdentityTests.swift`, `QueueProjectionTests.swift`, `PhysicalDeviceTests.swift`, `FreshnessTests.swift` |
| CONTROL-COORDINATION | `Services/ControlService/PairingEndpoint.swift`, `WorkerRegistry.swift`, `ArtifactSender.swift`, `PartitionDispatch.swift`, `ResultCollector.swift`, `AttemptJournal.swift`, `Recovery.swift`, `UIEligibility.swift`, `LinkIdentity.swift`, `LinkListener.swift`, `LinkSession.swift`, `LinkReplay.swift`; `Apps/Control/PairingView.swift`, `WorkerCard.swift`, `TransferDetail.swift`, `PartitionRows.swift`, `GateDetail.swift`, `ResourceWaitDetail.swift`; named `Tests/ControlServiceTests/PairingTests.swift`, `ArtifactSenderTests.swift`, `DispatchTests.swift`, `GateEvidenceTests.swift`, `RecoveryTests.swift`, `UIEligibilityTests.swift`, `LinkIdentityTests.swift`, `LinkListenerTests.swift`, `PairingApprovalTests.swift`, `LinkSessionTests.swift`; `Tests/SignalboxControlTests/WorkerReadinessTests.swift` |
| CONTROL-PRESENTATION | `Apps/Control/InspectorView.swift`, `ActivityView.swift`; `Tests/SignalboxControlTests/NavigationTests.swift`; `Tests/ControlCaptureTests/**`; native leaf-view refinements transferred after S-16 as described below |
| CONTROL-INTEGRATION — interface stream | The five hub files, named here for the first time: `Apps/Control/ControlApp.swift`, `StudioCard.swift`, `FixturePresentation.swift`, `Resources/Localizable.xcstrings`, `SignalboxControl.xcodeproj/project.pbxproj`. Also `Resources/Assets.xcassets/**`, `docs/NATIVE-FOUNDATION.md`; new `Apps/Control/PoolMotion.swift`, `WindowLayout.swift`, `AppearanceSetting.swift`, `MenuBarMeter.swift`, `AttentionNotices.swift`; new `Tests/SignalboxControlTests/MotionTests.swift`, `WindowLayoutTests.swift`, `AppearanceTests.swift`, `MenuBarMeterTests.swift`, `AttentionTests.swift` |
| CONTROL-OBSERVATION — interface stream | `Services/ControlService/ResourceObservation.swift` (unnamed until now, so it defaulted to CONTROL-INTEGRATION; it is the pool and queue report decoder and moves here); new `Services/ControlService/HoldHistory.swift`, `Apps/Control/WorkLabel.swift`; new `Tests/ControlServiceTests/HoldHistoryTests.swift`, `Tests/SignalboxControlTests/WorkLabelTests.swift`; new `Tests/Fixtures/pools-partial.json`, `pools-admitted.json`, `pools-sim-waiting.json`, `history-day.jsonl`, `history-resume.jsonl` |
| CONTROL-COORDINATION — interface stream | No new file. Its existing views and `Tests/SignalboxControlTests/WorkerReadinessTests.swift` |
| CONTROL-PRESENTATION — interface stream | `Apps/Control/InspectorView.swift` (already allocated above; S-66 creates it and S-16 extends it); new `Apps/Control/Palette.swift`, `SlotTile.swift`, `TypeScale.swift`, `InfoNotes.swift`, `MachineTracks.swift`, `HistoryStrip.swift`, `RollingNumeral.swift`, `SlotSelection.swift`; new `Tests/SignalboxControlTests/PaletteTests.swift`, `SlotTileTests.swift`, `TypeScaleTests.swift`, `InfoNotesTests.swift`, `MachineTrackTests.swift`, `HistoryStripTests.swift`, `RollingNumeralTests.swift`, `SelectionTests.swift` |

Every path not explicitly allocated above defaults to CONTROL-INTEGRATION, including new
source/test files, manifests and planning documents. Before implementation, the integration
owner records actual app/service entry paths and common-support files. Broad `Apps/Control/`
ownership in S-01/S-17 does not let two workers edit the same subtree concurrently. Observation
and coordination own only the named leaves above; shared model/API or composition changes
need an exclusive integration handoff. The S-02 direct observer-launch removal in S-06 is
an explicit temporary transfer of `ObservationClient.swift` to CONTROL-INTEGRATION, returned
to CONTROL-OBSERVATION after S-06 lands.

## Freeze and integration windows

S-01 establishes the genuine harness, native target graph, launch/capture path and injected
seams. Freeze them at its landed commit. Implement S-02, then perform S-06's service-boundary
and direct-launch-removal handoff serially before observation/coordination overlap. Record
that landed revision, common files, public signatures, fixture schema and exact core pins.
These are exclusive handoffs, not additional construction prerequisites or new slice IDs.

After S-06, CONTROL-OBSERVATION's ready S-03 onward and CONTROL-COORDINATION's ready S-07
onward may overlap only when their exact claimed paths are disjoint and their existing
external prerequisites have landed. Neither edits project membership, catalogs, shared test
seams or common entry files. Each requests integration using base commit, exact paths,
required behaviour, symbols/string keys/target additions and scoped checks. CONTROL-INTEGRATION
applies those changes in a serial window while affected workers stop editing the candidate,
then returns the landed revision. Complete the integration within the requesting slice;
never leave a supposedly complete slice with deferred wiring, localization or tests.

S-13 freezes authority/recovery interfaces before S-15 consumes them. S-14 and S-15 may
then overlap on their named leaves only when each is independently eligible. S-12's real
pilot and S-18's rollout are exclusive host/integration windows; do not run competing
pointer-driving capture, device or verifier work merely because its lane is free.

After S-16 lands, freeze observation/coordination native views and transfer their named
view files to CONTROL-PRESENTATION for S-17 refinement. `StudioModel.swift`, service logic,
app entry/composition, project settings and catalogs remain with their existing owners.
Record the exact transferred view paths and immutable base first; no other lane edits them
until review integration finishes. Common string/capture-fixture additions remain serial
CONTROL-INTEGRATION requests. If disjoint paths or stable interfaces cannot be demonstrated,
run serially. A lane name alone is never concurrency evidence.

S-19 to S-23 run serially, in ID order: each one edits the launch-argument parser, the string catalog and the
project file, which are integration-owned, so every one of them carries an integration handoff. S-20 also waits
for the landed `signalbox-worker:S-15` hello. None may overlap another slice that touches `PairingEndpoint.swift`.

## Interface stream

S-24 to S-73 build F-12 to F-21. Nothing in this section overrides a slice's `Depends on`, and a free lane does
not make a slice eligible. Many of these slices change a file another lane owns. A brief's **Owns** is what names
the file; the rule for taking it is under "Hub files" and "Views before S-16" below.

### Order

A pair joined by "with" may run side by side; everything else is one slice at a time, in the order written.

1. S-24 with S-25: a capture in either appearance; tiles keyed by slot.
2. S-26, then S-27: the palette; large tiles.
3. S-28 with S-29: the headline figure; the motion seam.
4. S-30 with S-31: fill and drain; the layout split. The screen Greg described (items 1, 2, 3, 35 and 21) exists
   once S-30 lands.
5. S-32, then S-33: ghost tiles; the free-slot waste mark.
6. S-35 with S-51: the closed pool; hold history in the service.
7. S-36, then S-37: type; one surface.
8. S-38 with S-39: Queues and Inspector; link and replay panels.
9. S-40: the appearance setting and the dark default.
10. S-41 with S-45: the toolbar header; queue-wide facts said once.
11. S-43 with S-59: ages only when stale; breathing.
12. S-44: one source's failure kept small.
13. S-46 with S-63: branches that need him; the whole label on hover.
14. S-42, S-47, S-48, S-49, S-50: info control, parsed labels, device glyphs, the Studio's track, Worker tracks.
15. S-52 with S-74, then S-53, S-54: the history strip beside the history's file; its three figures; the menu-bar
    meter. S-74 was added on 2026-12-09 ([D-12](DECISIONS.md)); it needs only S-51, so it can run any time after S-51
    lands, but paired here it holds up nothing.
16. S-55 with S-57: admissions in the export; ticking times.
17. S-56, S-58, S-60, S-62, S-64: ticket travel, rolling numerals, gradual staleness, status symbols, the copy menu.
18. S-65, S-66, S-68, S-69, S-70, S-72, S-73: one screen, the sidebar, resizing, compact, arrow keys, slot names,
    notifications.
19. Behind a decision, each taken once its decision is answered and its other dependencies have landed: S-34
    (D-09), S-61 and S-71 (D-10), S-67 (D-11). Since the rulings of 2026-12-09, S-61 and S-71 wait only on their
    slices (S-65; S-66) and can be taken after step 18. S-34 and S-67 wait on shared tooling: each is taken only once
    its handoff in [docs/INTEGRATION.md](docs/INTEGRATION.md) has landed in claude-config.

S-42 is numbered before S-46 and depends on it; S-61 likewise depends on S-65. The order above already allows for both.

### Hub files

Five files are wanted by most of the stream, and all five are CONTROL-INTEGRATION's: `Resources/Localizable.xcstrings`
(26 of the 50 slices), `Apps/Control/StudioCard.swift` (24), `SignalboxControl.xcodeproj/project.pbxproj` (15),
`Apps/Control/ControlApp.swift` (12) and `Apps/Control/FixturePresentation.swift` (11). Each is taken by one slice at
a time: a slice whose **Owns** names a hub holds it from dispatch until it lands, and no other slice naming that hub
runs meanwhile. The counts are of S-24 to S-73; S-74, added on 2026-12-09, also names `ControlApp.swift` and
`FixturePresentation.swift`.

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

The project lists every source file explicitly, which is why 15 slices need the project file. Moving it to
folders the project follows by itself would remove that hub; it is not cut here and would be its own
CONTROL-INTEGRATION item.

### What can run side by side

At most two workers, under the test in `~/.claude/skills/_shared/agent-coordination.md` ("Run two workers when they
cannot collide"): the two slices' named files, from Owns, Tests and Demonstrate, share nothing; neither depends on
the other, directly or through another slice; they name no hub in common; and they are in different lanes. Checked
against the briefs as cut, these nine pairs pass (a tenth, S-52 with S-74, was checked on 2026-12-09):

| Pair | Lanes | Why they cannot collide |
|---|---|---|
| S-24 with S-25 | Integration, Observation | Launcher and capture renderer; the pools content and its test file. S-25 names no hub |
| S-28 with S-29 | Observation, Integration | `ResourceRows.swift` and the catalog; the motion seam, which is told not to edit `ResourceRows.swift` |
| S-30 with S-31 | Presentation, Integration | `SlotTile.swift` alone; the layout files. S-30 names no hub |
| S-35 with S-51 | Presentation, Observation | Tile and row drawing with the catalog; the service's history, the parser and the project file |
| S-38 with S-39 | Observation, Coordination | Queues and Inspector views; link and replay views with `LinkPanel` |
| S-41 with S-45 | Integration, Observation | `StudioCard.swift` and `ControlApp.swift`; `QueuesView.swift` and the catalog |
| S-43 with S-59 | Observation, Presentation | `FreshnessStrip` in `StudioCard.swift`; `SlotTile.swift` alone |
| S-46 with S-63 | Observation, Presentation | `QueuesView.swift` and the catalog; `SlotTile.swift` and `ResourceRows.swift` |
| S-55 with S-57 | Observation, Presentation | Report decoding and the motion export; `SlotTile.swift` alone |
| S-52 with S-74 | Presentation, Observation | The strip, `ResourceRows.swift`, the model, the catalog and the project file; the history's store, `ServiceMain.swift`, `ControlApp.swift` and the parser. S-74 changes no type S-52 reads |

Every other step is serial, because the next slice shares the catalog, the project file or `StudioCard.swift` with
its neighbour, or needs it landed. Ten slices name no hub at all (S-25, S-30, S-38, S-55, S-56, S-57, S-59, S-60,
S-63, S-70); most of them still share `SlotTile.swift` with each other, so they pair with a hub-holding slice in
another lane, not with one another. Another pair may run together only when it passes the same test against the
briefs. A lane being free is never the evidence.

### Views before S-16

The rule above, "after S-16 lands, freeze observation/coordination native views and transfer their named view files
to CONTROL-PRESENTATION", was written when S-17 was the only slice that would restyle those views. This stream
restyles them first, and S-16 is far off: it waits on S-14 and so on S-12's real run. The rule now applies like this.

- Until S-16 lands, standing ownership does not move. `ResourceRows.swift`, `QueuesView.swift`,
  `PhysicalDeviceRows.swift` and `JobIdentityView.swift` stay CONTROL-OBSERVATION's, and the pairing, Worker,
  transfer, partition and gate views stay CONTROL-COORDINATION's.
- An interface slice in another lane whose **Owns** names one of those files holds a temporary transfer of that file
  for that slice alone, returned when it lands, as S-06 held `ObservationClient.swift`. While it holds the file, the
  owning lane runs no slice that names it. The same holds for a CONTROL-PRESENTATION or CONTROL-INTEGRATION file named
  by a slice in another lane (`SlotTile.swift` in S-33, `PoolMotion.swift` in S-55, `MachineTracks.swift` in S-50).
- View files this stream creates belong, from creation, to the lane in the exclusive-paths table, mostly
  CONTROL-PRESENTATION, so they need no transfer later.
- When S-16 lands, the standing transfer happens as written, for S-17, of the views as this stream left them.
  Record the exact paths and the base commit then. S-17 reviews that hierarchy; it does not rebuild it.
- If an interface slice is holding one of those files when S-16 lands, it finishes and returns the file first.

## Tracking and evidence exception

A slice worker must update its own completion row/archive and reconcile its affected
ROADMAP.md/ROADMAP-LINKS.md records in the same item commit. This narrow bookkeeping
exception overrides default tracker ownership only for that slice and its existing feature
mappings. Serialize landing/reconciliation with CONTROL-INTEGRATION, preserve other rows
on rebase and rerun the canonical checker. It gives no source or acceptance-file ownership.
Keep concurrent slice evidence in separate BuildDrive evidence folders; the integration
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
