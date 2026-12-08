# Signalbox Control — Construction lanes

Every one of the eleven v1.0.0 roadmap features has its complete slice set in
[ROADMAP-LINKS.md](ROADMAP-LINKS.md), with `remaining: []` and separate pending acceptance.
Lanes assign ownership, not new scope or permission to skip dependencies. S-01 supplies the
native foundation; the other seventeen slices remain planned. The existing briefs and completion criteria are unchanged.

Five first-link slices, S-19 to S-23, were added on 2026-12-08 under F-03 and are taken ahead of the other open
slices. F-03 is now the one feature with unsliced construction, named in the coverage table below.

## Assignment and readiness

| Lane | Slices | Responsibility and handoff |
|---|---|---|
| CONTROL-INTEGRATION | S-01, S-06, S-12, S-18, S-23 | Native foundation, service wiring, live link composition, real unit/gate pilot and final signed rollout; serial shared-file owner throughout |
| CONTROL-OBSERVATION | S-02, S-03, S-04, S-05, S-15 | Pure local observation, batch identity, pools/queues/devices and live reconciliation |
| CONTROL-COORDINATION | S-07, S-08, S-09, S-10, S-11, S-13, S-14, S-19, S-20, S-21, S-22 | Pairing, readiness, exact products, dispatch, evidence, fencing, phase-two UI eligibility, and the link identity, listener, code approval and readiness transport |
| CONTROL-PRESENTATION | S-16, S-17 | Queue-to-proof navigation, native refinement and consolidated first-look evidence |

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

Empty remaining construction means the plan covers the promise; it means no code or
acceptance has completed. Cross-project handoffs remain in
[docs/INTEGRATION.md](docs/INTEGRATION.md#lane-handoffs). Build/UI/device leases and all
existing verification/landing gates still apply independently of lane ownership.
