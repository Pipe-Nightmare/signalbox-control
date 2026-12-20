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
evidence-directory permission. Render output is 1100×760 unless `--capture-size` names
another size (S-31). Rendered fixtures are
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
without one the row stays Unknown. The temporary direct launch was removed by S-06 (see below).
Launcher flags: `--observe live`, `--observe-snapshot <abs>`, `--lease-root`, `--adapter`,
`--lease-config`, `--queues`, `--machine-id`, `--boot-id`; they never combine with `--fixture`.
Dependencies recorded: signalbox-core `d56f1ca8e8930656581c3bac222c9e1b3608d4fd` (remote
revision pin in the project and `Package.resolved`; S-02 landed there as of 2026-12-06; moved to `27c1028b3cd6d3ab8d797ab37ae802a4fcc5f731`
on 2026-12-12 for B-01, D-47, where completeness accepts a result kept across a restart; moved to
`4638947c58f66454081ffd53fe159fa9a020ba0d` on 2026-12-13 for S-93, paired product delivery, then to
`21a52e517d7784c2c94d99c7d5a19e3242cf0b11` for S-94, paired unit orders, then to
`c2fa3b2bc36b20e4642f4ca8d80d3a4ad898f10b` for S-95, paired evidence);
claude-config adapter at `f9e6cdd` (`verification-fleet.py` sha256 `772e975b...16f`, not
pinned by Control; it is read from the shared checkout path at run time).
Real Studio/MacBook acceptance and Greg's first look remain pending (S-17, S-18).

# Job identity — S-03
`Services/ControlService/IdentityJoin.swift` turns the adapter's registered runs (`jobs[]`) and the
`inferred` lease associations into `JobIdentity` rows; `Apps/Control/JobIdentityView.swift` is the
job inspector and owns the exported view model (`JobInspectorContent`). The run-envelope contract is
claude-config `scripts/verification_fleet/envelope.py` at `f9e6cdd` (schema 1, `--run-metadata`
descriptors); the launcher flag `--run-metadata <abs>` passes explicit descriptors, and
`--capture-format inspector-json` writes the view model instead of a PNG. The client never creates
registrations, identities or descriptors.
- Rows key on host plus the full run identity (controller instance and epoch, run, repository,
  candidate commit/tree, attempt, partition). A slice number, PID or branch is never a key, so the
  same slice ID in two repositories, or the same PID on two hosts, stays two rows.
- Every batch member and work item is listed. Submitted commit, the writer's candidate commit and the
  candidate tree are separate fields. A missing title stays missing.
- Provenance is one of supplied (validated registration), inferred (the adapter matched exactly one
  registered run to a legacy holder; method and sidecar revision kept), unlinked (held, no usable
  metadata: "Unlinked job", lease label shown only as display text) or unavailable (conflict,
  unreadable or unsupported metadata, with its reason and any last-known evidence).
- A registered run that nothing holds is listed but never counts as a running job or changes the
  Studio status. Unknown slots add no row. After a failed read the last good rows stay, marked last known.
- Envelope expansions are cached by sidecar source revision (bounded); a changed revision recomputes.
- Core snapshot values now carry `inferred(envelope)` for an inferred holder, else the S-02 unknown label.
Real Studio/MacBook acceptance and Greg's first look remain pending (S-17, S-18). No real caller
metadata is supplied on the Studio yet, so a real read shows every holder as an unlinked job.

# Persistent service — S-06
The window no longer builds an observer. `Apps/Control/ServiceConnection.swift` is its only
route to live data: `ServiceConnection` attaches to a service as one client, `fetch()` returns
`connecting`, `connected(ServiceSnapshot)` or a concrete `setup(SetupState)`, and `close()` only
detaches. `Services/ControlService/ServiceMain.swift` holds the service side: `ControlServiceHost`
(one supervisor, started once however many clients attach; a service epoch and revision that every
client reads alike; admitted `OwnedWork`; `drain` closes admission only; `cancel(workID:)` is the
only path that cancels work), `InstanceLock` (a second service on one lock directory is refused)
and `ServiceMain.run` (lock, host, listener). `Services/ControlService/XPCBoundary.swift` holds the
`@objc` wire protocol, a listener delegate that refuses a peer the validator refuses and also sets the
system-enforced code-signing requirement, `PeerRequirement` (plain identifiers only),
`CodeSignaturePeerValidator`, `XPCEndpoint`, and the read-only `SMAppServiceRegistration`.
Setup states: not registered, approval needed, approval revoked (was enabled, now needs approval),
service missing from the app, service unreachable. None of them shows idle or capacity.
Launcher: `--service live` connects to the registered service (the production route; with no
service registered it shows the real registration state). `--observe*` flags now build an isolated
in-process service from the same host and read it through the same connection; they are fixtures,
not the production route. `StudioModel`, `LiveCapture` and the adapter seam remain for tests.
Quit copy says Quitting leaves the background service running and running jobs are not cancelled.
Tests: `Tests/ControlServiceTests/LifecycleTests.swift` (part of the app-hosted
`SignalboxControlTests` target; XPC tests use a real anonymous `NSXPCListener`, so they exercise
real XPC and real code-signing checks without any system permission).
## Not done here, owed to S-18 and the real hosts
- Embedding a service executable and `com.signalbox.control.service.plist` in the app bundle,
  and signing it. Until then the registration state is `notFound`.
- Calling `SMAppService.register()`; no permission is requested by this slice.
- Pinning the signing team in the XPC requirement (`PeerRequirement.string(team:)`); the app uses
  the identifier alone until a team exists.
- Real logout/reboot, Login Items approval and revocation observations on the Studio and MacBook,
  and Greg's first look.
# Worker pairing — S-07
`Services/ControlService/PairingEndpoint.swift` is the controller's endpoint for Worker messages;
`PairingReplay.swift` is the permanent fake peer; `Apps/Control/PairingView.swift` renders the result.
Core (pinned `d56f1ca`) owns the frame (`ControlFrameCodec`: 4-byte length, 65 536-byte limit, schema
and unknown-key checks) and `PublicKeyFingerprint`. Control owns who may speak. Core's
`ControllerApproval` is the Worker's view of a controller, so Control keeps its own `PairingRecord`
(pending, approved, revoked) and reuses no Core approval type.
- Only the native approval owner changes a record (`approve` with the Worker's code, `revoke`); a
  Worker's request never approves itself. An approval has no expiry: it lasts until revoked (S-21, below).
- `establish` pins a session to the approved installation, instance and public-key fingerprint.
  Trust is re-checked on every frame, so revocation or a swapped key ends the session at once.
- Frames are refused for: no session, replayed request ID (one of the 4 096 this Worker's most recent
  accepted frames carried), oversized, truncated, empty,
  length-mismatched, malformed or unknown-key (arbitrary-command) payloads, unsupported major or
  minor, and any controller command (`executePartition`, `cancelAttempt`, `pause`, `drain`,
  `requestSnapshot`). Workers may send capabilities, heartbeat, readiness snapshot and admission response.
- The request-ID memory is per Worker and belongs to no lane: dialling again, or losing and regaining the
  pin, forgets nothing. It holds the most recent 4 096 accepted frames and lets go of the oldest when a
  new one is taken, so a Worker is never refused for having stayed linked (B-03; it used to refuse every
  frame once 4 096 were held, about half a day of reports). A refused frame is not remembered. What it
  no longer holds: a frame older than those 4 096, and, as always, anything from before this process
  started. Such a frame is taken again by the endpoint. Only the Worker can send one: a frame reaches
  the endpoint over a lane that passed mutual TLS 1.3 against that Worker's pinned key, and the key's
  holder can give any frame a new ID, so the memory catches a Worker's own repeat and is not what
  keeps anyone else out. A readiness report repeated that late is refused by Core's order rule
  (`report.eventRejected`) and changes no card.
- Credentials are references only (`keychain:<name>`); material is never accepted, stored, logged or
  captured. The store holds public fingerprints, state, the reference and an open request. An unreadable store
  trusts nobody and cannot approve; a failed save leaves the in-memory record unchanged.
- Every outcome is a typed `PairingRejection` with a catalog key in en/es/de/fr/ja. Events and the
  exported `PairingContent` hold the first 12 fingerprint characters and an 8-character host, never
  a request ID, full key or credential reference.
Launcher: `--pairing-replay <abs scenario.json>` (with `--capture`, and `--capture-format
inspector-json` for the view model) runs a scenario (`Tests/Fixtures/pairing-replay.json`) of fake
peers, seeded as already-decided records, through a real endpoint with a stepped clock and an in-memory store. It never combines with
`--fixture`, `--service` or `--observe`. Frames `heartbeat`, `again`, `pause`, `executePartition`,
`oversized`, `unsupportedMajor`, `arbitraryCommand`, `truncated`.
Not done here: installation validation and the real approval prompt (S-18 and the Worker's S-03
consumer); the listener and mutual TLS are S-20, below. A replay is not network trust and not an
installation result; the card says so. Real Studio/MacBook pairing and Greg's first look remain pending.
# Worker readiness — S-08
`Services/ControlService/WorkerRegistry.swift` keeps one Core `ReadinessReceiver` per paired Worker host and
turns its retained report into a card state; `ReadinessReplay.swift` is the permanent fake Worker source;
`Apps/Control/WorkerCard.swift` renders `WorkerContent`. Input is only what `PairingEndpoint.receive` already
accepted, and a snapshot naming another machine than the authenticated peer is refused before Core sees it.
- States: `ready`, `busy`, `paused`, `draining`, `stale`, `setupBlocked`, `unknown`. Only `ready` accepts new work.
  Precedence: no report (`unknown`), stale source (`stale`, keeping the last-known state and blockers), paused,
  draining, setup, busy, advice. Paused and draining stay visible and take nothing.
- `ready` needs the Worker's own `ready` advice, no blockers, a lease presentation of `available`, a report whose
  requirements equal the Studio's, and observations that do not contradict it: external power (unless battery is
  allowed), normal pressure, awake, an execution user, a complete runtime list, enough disk, and matching Xcode,
  architecture, work kind and simulator runtime. Unknown observations block; nothing is inferred from a connection,
  a heartbeat or a capabilities frame. Without Studio requirements nothing can be `ready`.
- A busy Worker keeps its admission reason (`capacityOccupied`/`leaseUnavailable` and the lease presentation).
  Worker local admission stays authoritative; the registry sends nothing and calls no lease method.
- `CapacityGrouping` reports Worker simulator places beside the Studio's passed-through figure; compilation
  capacity from Workers is always 0. Staleness uses Core's 30 s / 60 s thresholds on an injected monotonic clock.
Launcher: `--readiness-replay <abs scenario.json>` (`Tests/Fixtures/readiness-replay.json`: six fake MacBook
Workers, one per state), with `--capture` and optionally `--capture-format inspector-json`; it never combines with
`--fixture`, `--service`, `--observe` or `--pairing-replay`.
Not done here: real Worker capability and readiness reports, the network transport, sending the Studio's readiness
context to a Worker, and dispatch (S-10). Real Studio/MacBook acceptance and Greg's first look remain pending.

# Exact product sender — S-09
`Services/ControlService/ArtifactSender.swift` names one exact sealed product and streams it, or refuses before the
transport sees anything. The producer is the Studio verifier's prepared-product contract (`verifier-prepared-product-v1`,
claude-config `scripts/PreparedArtifacts`): it publishes `manifest.json`, `seal.json` and `payload/`. Control builds,
exports and resolves nothing.
- Trust: the local service holds the manifest digest and the provenance (seal) digest (`TrustedProduct`); a request for any
  other digest, or a seal whose digest differs, is refused. Peers never supply paths, commands or digests to trust.
- Reading: no symbolic link is followed (`O_NOFOLLOW`, `lstat`), hard-linked, setuid and special members are refused, and
  credential/signing/cache names (the producer's own list) and private-key bytes never travel. Core's
  `ArtifactEligibilityPolicy` then judges the observed inventory against the manifest and the Worker's capabilities, always
  with location `local`: this grants no remote execution eligibility (relocation stays unverified).
- Sending: every member is held, re-hashed against the verified plan and only then offered in 32 KiB chunks (limits:
  256 MiB (268,435,456 bytes), 4096 entries). The 256 MiB product bound is one bound shared by Control's sender and the
  Worker's cache, sized to hold a real app-hosted unit product (Moon Cola's `Testing` product is 107,139,188 bytes) with
  2.5x headroom. The paired package's header (one path, size and SHA-256 per member) has the 4 MiB metadata bound, not the
  control frame's (B-24, with signalbox-worker B-19; Moon Cola's, 695 members, is about 167 KB), refused as `tooLarge at
  header`; its offer carries the whole manifest in one Core `e3fd520` frame (Core B-03). A member that changes after verification is never sent and the sink is told to discard. Only regular
  files cross; directories, links, modes and signature declarations ride in the unchanged manifest and seal. The sender does
  not check code signatures itself; the producer's declarations are bound by the provenance digest.
- Progress counts bytes the transport consumed; it carries no compilation, simulator or receiver claim.
Launcher: `--transfer-fixture sent|progress|corrupt|mismatch --transfer-scratch <abs owned dir>` writes a synthetic package
in the producer's layout and runs the real sender (`TransferReplay.swift`), with `--capture` and optionally
`--capture-format inspector-json`; it never combines with other sources.
Not done here: the network transport and the Worker endpoint (Worker S-06), receiver verification, a package from a real
verifier run, dispatch (S-10). Real Studio/MacBook acceptance and Greg's first look remain pending.

# Unit partition dispatch — S-10
`Services/ControlService/PartitionDispatch.swift` gives one unit partition one current attempt and keeps what came back
from it. The producer contract is the Studio verifier's whole-plan/residual unit selection (claude-config
`scripts/PreparedArtifacts`, `verifier-unit-selection-v1`, with the Worker-side `UnitExecutor`). Control assigns, observes
and records; it builds, compiles, resolves and runs nothing, takes no payload that is a command, and calls no acquire,
cancel or release on any lease: local admission stays the Studio's own, and the dispatcher only reads what it is told.
- Assignment refuses, with a concrete reason and before anything is journaled or delivered: repository disabled, repository
  unproven, any work kind but `simulatorUnit`, a Worker that is not `ready` or whose capabilities are unknown, Core's
  artifact eligibility (always evaluated for the target's location; a remote target needs relocation evidence for that
  exact manifest, supplied by the caller and never inferred), and Core's attempt authority (busy worker, retry not allowed).
- Core's `AttemptAuthority` owns generations, fencing and expiry. A partition has one current generation (the highest);
  a replacement is only possible after an inconclusive or never-started end; a genuine test failure is never retried.
  The assignment is journaled before it is delivered (`PartitionEndpoint`); a failed step ends it as never started.
- Worker observations (`PartitionEvent`) are checked against the attempt's owner and current generation: transfer progress
  (remote only, monotonic), admission (a read of the local or Worker lease, never an action), start (needs a granted place
  and, for remote, a complete transfer), renewal and cleanup. A stage never says more than Core's phase: `running` only after
  Core started the attempt. A remote attempt's transfer and admission wait hold no Studio simulator place.
- A partition row says one of three things about the Studio's simulator place (`PartitionPanel.holdKey`): held
  (`partition.holds`) while a granted Studio-run attempt is active; not known to be free (`partition.holdUnconfirmed`,
  `PartitionRow.holdUnconfirmed`) once such an attempt has ended and its cleanup is unconfirmed, as the recovery account
  calls the same claim unavailable (ISSUES.md B-02); otherwise none (`partition.noHold`). The panel's held count is
  unchanged: it counts places known to be held.
- A receipt is bound to its attempt (owner, manifest digest, candidate, plan, configuration, environment) and classified:
  `executed` (the only success marker), `failed`, `zeroTests`, `allSkipped`, `missing`, `unparseable`. Everything that is not
  a genuine failure or a clean execution is inconclusive to Core. A late result from a replaced generation is refused.
  The retained outcome carries its evidence identity (run, partition, generation, owner, manifest digest, candidate, plan,
  configuration, bundles) and the receipt itself for the aggregate step (S-11).
- `PartitionPlanner` cuts the discovered tests into explicit carved partitions plus a residual that excludes exactly them, so a
  test added later lands in the residual. The real producer supports only the whole residual profile today.
  The pilot's carve uses `select(universe:identifier:suites:names:)`: the Studio verifier's export and the Worker take a
  carved partition only as whole `Bundle/Class` suites (`-only-testing:` selectors), so its `testIdentifiers` are those
  suites, sorted, while its expected tests and the residual's exclusions stay the individual tests. Core (`B-01`,
  `7438268`) accepts a carve that names exactly its tests' whole suites and still judges coverage test by test (B-19).
Launcher: `--partition-fixture plan|collected|failed|refused|retried` runs the real dispatcher over a synthetic plan, Worker and
executor (`PartitionReplay.swift`), with `--capture` and optionally `--capture-format inspector-json`; it never combines with
other sources and writes nothing.
Not done here: the Worker endpoint and network transport (Worker S-06/S-07), the native owner that runs `UnitExecutor`, a real
product and real relocation evidence, whole-plan coverage and the Studio-only gate (S-11), recovery (S-13), real execution
(S-12). The fixture's "remote" evidence is synthetic. Real Studio/MacBook acceptance and Greg's first look remain pending.

# Studio-only gate evidence — S-11
`Services/ControlService/ResultCollector.swift` keeps every result a gate received and asks the Studio verifier whether the whole
gate is covered; `GateReplay.swift` is the permanent replay; `Apps/Control/GateDetail.swift` renders `GateContent`. The consumed
contract is claude-config's read-only completeness report (`scripts/verification-fleet.py --mode aggregate`, request schema 1,
`verifier-gate-aggregate-v1`, receipt `verifier-gate-candidate-receipt-v1`), which reads each raw `.xcresult` and log with the
verifier's unchanged reader. Control collects, validates and forwards; it reads no raw result and decides no pass.
- Two checks must both be clean. Core's `ResultCompletenessPolicy` judges the attempt authority and the receipts (current
  generation, owner, fencing, the recorded outcome). The verifier's report judges the raw evidence. A failure in either is
  `failed`; any other issue from either is `unable to verify`; only then is the gate `complete` (codes 0, 1, 2 unchanged).
- The history is append-only and bounded at the request's 256 results. A result the dispatcher refused is still a result that
  arrived, so a duplicate, a stale generation or another candidate's result is reported, never dropped or replaced by a retry.
- The request names bundles as the raw result does, through the verifier's sealed name-to-path mapping
  (`verifier-unit-selection-v1`, `bundlePathsByName`); a path with no name is refused, never guessed. Test identifiers pass
  through unchanged. A residual's exclusions are sent as the tests the other partitions were assigned; an excluded test nobody
  was assigned is refused. Worker-supplied fields are checked first: a malformed one stays out of the request and still counts.
- A Worker's pass flag, exit code and counts travel only as an echo the verifier ignores. If the raw totals differ from what the
  receipts reported, nothing is returned (`evidence_disagrees`).
- A report is used only if it answers exactly this request: schema, the Studio's own machine, the request's SHA-256, candidate,
  run, a consistent verdict code, and an authority block that claims no proof. The candidate receipt must also name this gate's
  plan, bundles, configurations and each partition's current generation and manifest digest.
- A candidate receipt exists only for a complete gate. It is the verifier adapter's own object with the exact report bytes, and
  it goes back to the Studio verifier through `VerifierReturn`, once per evidence set. Control writes one thing, its request
  (`gate-request-<digest>.json` in its own directory), and never a pass stamp, a lease, a queue file or evidence.
- The detail shows four separate claims: Tests passed, Gate passed, Landed, Accepted. Only the first can be shown here; the other
  three always read as not established.
Launcher: `--gate-fixture exact|missing|duplicated|changed|failed --gate-evidence <abs owned dir>` replays one gate through the
real dispatcher, Core authority, collector and the real adapter, with `--capture` and optionally `--capture-format inspector-json`.
The directory holds `gate-replay.json` (keys `version`, `repositoryKey`, `candidateTree`, `bundles`, `tests`, `carve`, all
required) and `<partition>/test.xcresult` plus `<partition>/test.log`; requests are written under `control-requests/`. It never
combines with other sources.
Not done here: the Studio verifier has no intake for the receipt yet (claude-config F-08), so `HeldReceipts` only holds it; the
service does not yet own a collector for a real run; storing a Worker's raw result on the Studio; the expected test set of a real
plan (the replay takes it from its plan file). A replay's manifests, attempts and receipts are synthetic. A real local-plus-remote
gate (S-12), recovery (S-13), real Studio/MacBook acceptance and Greg's first look remain pending.

# Fenced recovery — S-13
`Services/ControlService/AttemptJournal.swift` is the controller's own record of its attempts and `Services/ControlService/Recovery.swift`
is what a restarted controller does before it assigns anything again; `RecoveryReplay` (same file) is the permanent replay and
`Apps/Control/PartitionRows.swift` renders the account above the partition rows. Core (pinned `d56f1ca`, its S-05) still owns
generations, fencing, expiry and quarantine through `AttemptAuthority`; nothing here re-decides them.
- Journal before it counts. `PartitionDispatcher` now applies every authority event to a copy, appends it to the journal, and only
  then commits it. An assignment is journaled with the product it names before the endpoint is asked to deliver it; a completion is
  journaled with its outcome and receipt. If the journal cannot be written the assignment, result or observation is refused and
  nothing changes (`journalFailed`, shown as `journal` or `unrecorded`). Refused events and idle ticks are not journaled; the moment
  time alone ended an attempt is.
- The journal is one line per record (`JournalRecord`, version 1): a sequence number and the SHA-256 of the line before it. A torn
  last line (no newline) was never acknowledged, is dropped on read and cut off before the next write. Anything else wrong anywhere
  (malformed, unsupported version, out of sequence, broken chain, missing or repeated header, over 16 MiB or 65 536 records,
  unreadable) refuses the whole journal. `FileJournalStore` opens one private regular file it owns without following a link and
  fsyncs every append; `MemoryJournalStore` is the test and replay store. A journal holds one run and is never started over.
- A restart is a new controller epoch (`Recovery.restart`, same machine, higher epoch). The journal is replayed through Core; a
  journal Core does not accept, an assignment with no product or a result with no receipt is refused as inconsistent. Then Core is
  told the controller changed (every active attempt ends inconclusive and its owner is quarantined) and every known machine is
  disconnected, each journaled first. Nothing is delivered. A refused restart builds no dispatcher.
- Before new work: the run's candidate must be supplied (unknown assigns nothing; a different tree assigns nothing more and marks
  the journaled attempts as not carried over), the machine must be heard from under the new epoch, and Core must find none of its
  attempts with unconfirmed cleanup. A lost machine blocks only itself.
- Unknown cleanup stays unavailable. Only the attempt's own owner confirming cleanup releases its claim and its machine; Control
  stops no process, cancels no ticket and frees no claim.
- Only a partition whose last attempt was inconclusive or never started gets a new generation, under the new epoch. A genuine test
  failure and a completed result keep their outcome, receipt and evidence identity across the restart and are never assigned again.
  A late or duplicate result from a replaced generation is refused (`staleAttempt`), and from an ended one too (`alreadyFinished`).
- Pausing or draining (`setAdmission`) closes admission only, is journaled, and still holds after a restart. Running attempts are
  never cancelled by it; a finished drain frees no uncertain claim.
- `ResumedClock` continues from the last journaled instant when the process clock started over, so Core never sees time regress.
  Down time is then not counted; nothing relies on it, because the restart itself ends what was active.
Launcher: `--recovery-fixture restarted|recovered|drained|damaged` runs a synthetic first epoch through the real dispatcher into an
in-memory journal, restarts it through the real recovery with a clock that starts over, and shows the account (`RecoveryContent`,
carried as `PartitionContent.recovery`), with `--capture` and optionally `--capture-format inspector-json`. It never combines with
other sources and writes nothing.
Not done here: no service run owns a dispatcher, a journal file or a restart yet (the journal's location and the epoch counter are the
service's to supply); the Worker's side of fencing and owned cleanup (Worker S-09); the runner's candidate and the owner's cleanup
report are injected, not read from a real runner or process; transfer progress and admission of an ended attempt are not journaled.
Core's completeness policy requires a partition's current attempt to belong to the gate's own run identity, which includes the
controller epoch, so a result kept from before a restart is retained here but is not by itself a complete gate for the new epoch.
Real disconnect, sleep, restart and owned cleanup on real hosts are S-18's; Greg's first look remains pending.

# Link identity — S-19
`Services/ControlService/LinkIdentity.swift` is the Studio's own identity for the Worker link: a P-256 key made in this Mac's login
Keychain, one self-signed certificate over it, and the controller's identifiers. `Apps/Control/PairingView.swift` shows it as the
first row of the pairing panel (`LinkIdentityRow`, carried as `PairingContent.identity`).
- The key is made in place under the label `com.signalbox.control.tls.identity`, permanent and not extractable, and is never read:
  the seam (`LinkKeychain`) can make a key, return a public key or a certificate, and sign, and nothing else. The attributes sit at
  the top level of the request; inside `kSecPrivateKeyAttrs` the file Keychain ignores `kSecAttrIsExtractable`.
- Security.framework makes no certificates, so `LinkCertificate` encodes one fixed shape by hand: X.509 v3, no extensions, serial 1,
  ECDSA with SHA-256, valid 2025-01-01 to 2125-01-01. A Worker checks it as its own anchor under the basic X.509 policy, dates
  included, so the life is fixed and long. Its subject is the label, because the file Keychain files a certificate under its subject
  and ignores a label given on add. A certificate is stored only after its signature verifies against the key it names.
- The fingerprint is the lowercase hex SHA-256 of the certificate public key's external representation, the same computation as the
  Worker's dialer. It is shown and exported whole; it is the value two Macs compare.
- `FileLinkIdentityRecordStore` keeps the installation and instance identifiers and the start counter (Core's controller epoch) in
  `~/Library/Application Support/com.signalbox.control/link-identity.json`. `beginStart` raises the counter and saves it before
  returning it; it never falls and never wraps. The listener calls it once per start (S-20).
- Creating is an explicit request and replaces nothing. Over a complete identity it writes nothing and returns the same values. It
  finishes a missing half (a key with no certificate is completed with that key; a record or a key alone gets its other half). A
  record that is present but unreadable, undecodable or of another version, an unreadable Keychain, two items under the label, or a
  stored certificate that is not a usable P-256 one is refused: `status` reports a concrete setup state (`notCreated`,
  `incomplete`, `recordUnreadable`, `keychainUnavailable`, `certificateUnusable`), never a placeholder fingerprint.
Launcher: `--link-identity create|status` prints the identity as JSON on standard output and exits without opening a window; `create`
exits 1 when no identity is ready afterwards and says why on standard error. With `--capture` it also renders the pairing panel
(`--capture-format inspector-json` for its view model). It never combines with a fixture, a replay, `--observe` or `--service`. It
turns Keychain windows off for the process first, so a locked Keychain or a withheld approval is a failed request, not a prompt.
Not done here: no listener and nothing on the network (S-20); no rotation, replacement or removal of an identity; no certificate
authority; nothing copied to or from another Mac. The manager's tests reach the Keychain through an in-memory double. The real adapter
(`SystemLinkKeychain`) takes an optional `target` Keychain; the app names none and uses the login Keychain. One test
(`LinkIdentityTests`, H-01) names a throwaway Keychain file it makes in a scratch folder and deletes, with Keychain windows turned off
and a label of its own, and runs every call (create, read, sign, add, the listener's `identity(label:)` and the ambiguous case) there;
it checks that the user's search list and default Keychain are unchanged. No test touches the login Keychain or the production label.

# Link listener — S-20
`Services/ControlService/LinkListener.swift` is the Studio's listener for Worker links; `LinkReplay.swift` holds a stand-in Worker and
the replay built on it. The Worker's half is the contract: `signalbox-worker` `docs/INSTALLATION.md`, "Endpoint contract for the future
Control pairing endpoint", at `e6d0da1`. A message is a 4-byte big-endian byte count, then that many bytes of JSON.
- Mutual TLS 1.3 only, with this Mac's S-19 identity. There is no plain listener and no parameter set without TLS. A caller's leaf
  certificate must be valid at the clock's time as its own anchor under the basic X.509 policy (no system authority, no network fetch,
  no host name) and is fingerprinted by S-19's rule. A valid unknown key earns a pairing request and nothing else.
- Nothing opens without S-19's identity and its own key. The key is used in place through one more seam, `LinkCredentialSource`, which
  hands over a `SecIdentity` reference and never key bytes; the stored pair must be the identity `status` reports. Every start calls
  `beginStart` first, so each reply carries a start counter above the previous start's. A missing or withheld key, a pair that is not
  the reported identity, a start that cannot be counted and a port already in use are each a named `StartFailure`.
- The stand-in's dial (`LinkStandIn.send` and `LinkStandIn.Lane.open`) is tried again, `LinkStandIn.dialAttempts` (3) times in all,
  100 ms apart, when the system turns it down before any listener's certificate was seen (`EADDRINUSE`, `EADDRNOTAVAIL` or
  `ECONNREFUSED`, `LinkStandIn.refusedBeforeLeaving`). The last such refusal is thrown as `Failure.refused` with the system's own
  words, so a busy Mac's refusal no longer reads as a bare `notConnected` (ISSUES.md B-07). A refused certificate, a timeout and
  every other failure are thrown at once, as before.
- The Worker speaks first: `{version: 1, lane, nonce, worker: {machine: {installationID}, instanceID}}`, at most 4 096 bytes, refused
  from its header before any of it is read when larger. It is read strictly: version judged first, then lane (`enrollment`, `control`
  or `bulk`), then the Worker's name, then a 32-byte nonce, and finally that it holds exactly what it would re-encode to (no other
  key, type or spelling of an identifier).
- Only `enrollment` is answered, with `{version: 1, controller, workerNonce, controllerNonce}` in Foundation's default JSON coding and
  nothing else: this Mac's controller identity, the nonce echoed, 32 fresh random bytes. `control` and `bulk` are refused for every
  peer, paired or not (S-22 serves them). The connection closes after the reply.
- The code is the first four bytes of SHA-256 over the Worker's nonce, the controller's nonce, then the controller's lowercase hex
  public-key fingerprint as UTF-8, as eight uppercase hex characters (`LinkCode`). The Worker derives the same from its own side.
- Since B-11 (2026-12-11, D-44) a pairing request no longer goes as the three bullets above say. It is four messages:
  the Worker's introduction carries `commitment` (SHA-256 of its nonce) in place of `nonce`, this Mac replies
  `{version: 1, controller, workerCommitment, controllerCommitment}`, the Worker reveals `{workerNonce}`, and this Mac, once the
  endpoint has recorded the request, reveals `{controllerNonce}`. The code covers both nonces and both keys, the Worker's first.
  `signalbox-worker` `docs/INSTALLATION.md` holds the contract, and both repositories pin one test vector (`3313A4FE`).
- `PairingEndpoint.enroll` records the request: a pending record holding a `PairingRequest` with the code and a lapse
  time 120 seconds on, the Worker's own window (kept in the store with the record since S-21). It approves nothing. A repeat request replaces an unapproved record. An approved
  Worker asking again with its pinned key and instance gets a new code and its record is not touched; a changed key, a changed
  instance or a revoked Worker is refused without a reply and logged. A lapsed request reads `lapsed` and shows no code; its record
  stays unapproved until the Worker asks again. At most 8 unapproved requests are kept (`PairingPolicy.pendingRequests`): a lapsed
  one gives way to a new caller, a full set of open ones refuses the next (`requestsFull`). A store that cannot be read or written
  answers nobody (`notRecorded`).
- A caller has 10 seconds to finish its handshake and introduction, and 16 are heard at once (`LinkListener.Limits`). Every refusal
  is a typed `LinkRefusal` (`noCertificate`, `tlsVersion`, `certificate`, `handshake`, `timedOut`, `busy`, `oversized`, `malformed`,
  `version`, `unknownLane`, `unnamedWorker`, `laneNotServed`) logged as a `PairingEvent` with a catalog key in en/es/de/fr/ja and no
  host until a Worker has named itself. Nothing a caller sent is copied into an event, a row or an export.
- The listener binds this Mac's loopback address only, unless it is built with `bind: .network`, which only `--link live` does (S-23).
- `PairingContent` rows gain `code` and `codeLapsesInSeconds`, and the panel a `link` entry naming the listener the rows came through;
  all three are absent from a panel that has none, so earlier exports are unchanged.
Launcher: `--link-replay loopback` starts the real listener on a free loopback port with this Mac's own identity, dials it as a
stand-in Worker using that same identity, prints the stand-in's report as JSON on standard output (the Worker name and the code it
derived itself, the controller key it saw, the start counter and the port) and exits without opening a window. With `--capture` it
also renders the pairing panel holding the pending row (`--capture-format inspector-json` for its view model), labelled a link
replay, with the port shown digit for digit. It takes no other value and never combines with another source. It turns Keychain windows off first, so a withheld key is a
failed request (exit 1 and a typed reason), not a prompt. Each replay is a real start of this controller, so it raises the start
counter by one; its rows live in memory and are gone when it exits, unless `--pairing-store` names a file to keep them in (S-21).
It contacts no other Mac and approves nothing.
Tests run real mutual TLS over loopback on a system-chosen port with three throwaway identities that exist only in the test bundle
(`Tests/Fixtures/link-test-*.p12`, password `fixture-only`), imported into the test process's memory (macOS 15 or later) and never
into a Keychain. Their private keys are public: never pair a real Mac with one. The shipping app contains none of them.
Not done here: approval (S-21, below); the `control` and `bulk` lanes and readiness over the link (S-22); the live listener, its port and
its export (S-23); discovery. The Keychain lookup (`SystemLinkKeychain.identity`) is tested against a throwaway Keychain file (H-01);
against the login Keychain only the launcher on a real Mac runs it. Real Studio/MacBook pairing and Greg's first look remain pending.
# Only the Worker's code approves it — S-21
A pending request becomes approved only when the code typed at this Mac equals the code that request derived. The person reads the
code from the Worker's own screen; it is never copied from this Mac's display, and nothing here prints it back.
- `PairingEndpoint.approve(_:code:)` is the one way a record becomes approved; there is no approval without a code. The typed code
  is compared after dropping white space and raising its case (`normalized(code:)`), so `ab12 cd34` equals `AB12CD34`.
- Every refusal is a typed `ApprovalRefusal` with a catalog key in en/es/de/fr/ja: `unknownWorker`, `ambiguousWorker`, `codeMissing`,
  `codeMismatch` (with the attempts left), `requestEnded`, `requestLapsed`, `alreadyApproved`, `workerRevoked`, `storeUnreadable`,
  `notRecorded`. A refusal changes nothing but the wrong-code count and never names the right code.
- A request takes three wrong codes (`PairingPolicy.codeAttempts`); the third ends it (`ended` in the row) and the Worker must ask
  again for a new code. A lapsed request (120 s) approves nothing either. A code approves once: approval removes it from the record.
- An approval has no expiry. `approvalLifetime`, `expiresAt`, the `expired` state and their three strings are gone; a paired Worker
  stays paired across restarts until `revoke`, and a revoked Worker is never approved again by a code.
- The request lives in the record, in the store file. Every change is one locked step, read, change, save (`PairingStore.update`):
  `FilePairingStore` holds an exclusive `flock` on `<file>.lock` beside the store and replaces the file atomically, so the app and
  a second process never lose each other's change. An endpoint reads the store again before every decision, so a session, a frame
  or a row never acts on a record another process has since changed. A store that cannot be read approves nobody, and a failed
  save leaves the record as it was.
- `PairingContent` rows gain `codeAttemptsLeft` and the states `ended` and `lapsed`; a command's panel gains `command` (the action,
  the Worker's short name, the outcome and its message). An approved row says it stays paired until revoked.
Launcher, the route an agent drives without the pointer:
`--pairing approve <worker name> --code <code> --pairing-store <abs file>` and `--pairing revoke <worker name> --pairing-store <abs file>`.
The Worker name is the row's eight-character name; a name matching two Workers is refused. It prints one JSON object on standard
output (`action`, `worker`, `outcome`, `succeeded`, `message`, and `attemptsLeft` after a wrong code) and exits without opening a
window: 0 when done, 1 when refused, 2 for arguments it cannot read (with the usage text; `--pairing help` prints it and exits 0).
With `--capture` it also renders the panel as the store now stands, with every row's code left out: neither the report nor the
panel of a command hands a code back. It never combines with another source or with a link replay.
`--link-replay loopback --pairing-store <abs file>` leaves the stand-in's request in that file, so the pair of commands is the whole
flow on one Mac. No command reads a code from a file, the environment or the screen: it is the `--code` argument and nothing else.
Not done here: a typed field in the window (the panel says where the code comes from and shows none of its own to type); the
listener in the live app and the store's fixed place (S-23); the `control` and `bulk` lanes (S-22). The launch glue that prints and
exits (`ControlApp`) runs through the launcher and in no test; what it prints and decides (`PairingCommand`) is tested. Real
Studio/MacBook pairing and Greg's first look remain pending.
# A paired Worker's own report backs its card — S-22
`Services/ControlService/LinkSession.swift` holds the working lanes of an approved Worker. A listener given `sessions:` answers
`control` and `bulk`; one without still refuses both (`laneNotServed`), so nothing serves a lane by accident.
- A lane is answered only for a Worker whose record is approved and whose certificate key and named identity are that record's
  (`PairingEndpoint.establish`), and `bulk` only beside that Worker's open `control` (`laneOrder` otherwise). Everyone else is closed
  without a reply and before any frame of theirs is read; the endpoint logs why. Both replies carry one controller identity, start
  counter included, each with its own fresh nonce. A new `control` from the same Worker replaces its old lanes.
- Each frame on `control` is sized from its 4-byte header first, then goes through `PairingEndpoint.receive` and only then to
  `WorkerRegistry.ingest`, so trust is read again for every frame. A frame refused for itself (a replayed request, an operation only
  a controller may send, an unsupported version) is logged and the lane goes on. A Worker that is no longer approved loses both lanes.
- A report naming another machine, one Core refuses in order, or one over the registry's 32 Workers changes no card and is logged
  (`report.sourceMismatch`, `report.eventRejected`, `report.registryFull`, each with a catalog message).
- This Mac sends two things. A Core `heartbeat` leaves every 10 seconds, counted per link from 1. A `requestSnapshot` naming the
  Worker's own source leaves when a Worker this Mac has heard before opens `control` again and when Core refuses a report in order;
  one is outstanding at a time and the reply naming it clears it. Before a first report there is no source to name, so nothing is
  asked. It sends no readiness requirements: Core forbids an invented environment and no real product's exists before S-12.
- Every interval also reads each linked Worker's approval again, so revoking here or from another process closes both lanes within
  10 seconds, and lets go of a Worker nothing was heard from for 30 seconds (`silent`).
- `bulk` is held open and idle. Bytes on it end the link (`bulkNotServed`); either lane closing ends both.
- The card. `WorkerCardRow` gains `capabilities` (architecture, operating system, Xcode), `link` (`linked` or `lost`, absent for a
  Worker that never linked) and `requirementsSent`; a linked card whose Worker has no requirements from this Mac says so in words. A
  card that reads setup blocked now lists every reason the Worker gave, a busy one included, before any this Mac derived. A report
  30 seconds old reads stale and one 60 seconds old reads `unavailable`, a new state; both keep the last report's state and age.
  The link is never read as readiness: a linked Worker with an old report is stale, and a lost link with a fresh one is not.
Launcher: `--link-replay loopback-reports` runs the whole first link on this Mac alone. It starts the real listener on a free
loopback port, and a stand-in Worker using this Mac's own identity asks to pair, is approved with the code it derived itself, opens
both lanes, sends a report on battery, drops the link, dials again, is asked for a full report and answers on external power. It
prints one JSON object (`linked`: approved, lanes, one controller, reports sent, requests answered, the card's state and reasons) and
exits without a window; with `--capture` it also renders the Workers panel holding that card, labelled a link replay. The stand-in's
reports have the shape a real Worker's first ones have: no requirements, so `requirementsUnknown` and `leaseUnavailable`, and the
card reads setup blocked. Its records live in memory only, so it refuses `--pairing-store`; it raises the start counter by one.
Not done here: readiness requirements, admission, work and artifacts (owed with the S-12 pilot); the live app, its fixed port and
listening for another Mac (S-23). `TimerTicker` is exercised with a short real interval; `ControlApp`'s print-and-exit glue runs through the launcher and in
no test. Real Studio/MacBook linking and Greg's first look remain pending.
# The live overview shows a linked Worker — S-23
`--link live` runs the Worker link inside the running app: S-20's listener with this Mac's own identity, S-22's lanes and a pairing
records file on disk, held by the app's in-process service host (`LiveLink` in `Services/ControlService/ServiceMain.swift`).
- The service snapshot gains `link` (`LinkSnapshot`): the listener's state (`starting`, `listening`, `setup`, `stopped`), its port and
  start counter, a start failure's code, the identity row, the pairing rows and events, and the Worker cards. A service that runs no
  link sends none, and a snapshot without it still decodes. The link is read at every snapshot and never remembered, so a request, an
  approval made by another process and a Worker's report each raise the revision for a client that attached earlier.
- A paired Worker is an approved record, and each has a card: the registry's own once it has linked, and until then one that reads
  `notConnected` with the state `unknown`. That is what a stored pairing reads after a restart until the Worker dials again. Requests
  that are not approved are listed under the cards.
- No row carries a pairing code, in the snapshot, the window or the file. The code is read from the Worker's screen and typed into the
  owner's command (S-21); this departs from S-20's panel, which showed it.
- The live bind. `LinkListener.Bind.network` names no local address, so the listener answers on every address this Mac has, IPv4 and
  IPv6, on `--link-port` (1 to 65535; 4433 when not given). Only `--link live` asks for it. Every replay and every test keeps
  `.loopback`, the default; one test builds a `.network` listener and never starts it. The link is still mutual TLS 1.3 and nothing
  else, and a caller without a certificate is refused and logged. No firewall or system setting is read or changed, and nothing is
  advertised: a Worker is told the address and port by its owner.
- Nothing is opened without S-19's identity. A missing identity, a withheld key, a mismatched pair or a start that could not be
  counted is the state `setup` with that failure's own message; a port that cannot be opened is `setup` with `notListening` and a line
  naming the port. The Keychain is asked to show no window, so a withheld key is a card state and never a prompt.
- A listener that was listening and then fails or waits (a network change, most likely) is `restarting` with a line naming
  the port until it listens again (B-51). It is reopened on the same port under the same start count, with the pairing
  records and every open lane left as they were, after 1 s, then 2, 4, 8, 16 and at most 30 s between tries; a stop ends
  the tries. A port that cannot be opened at start is still `setup` and is not retried.
- The records file is `pairing-records.json` beside `link-identity.json`, in this user's Application Support folder for
  `com.signalbox.control` (`LiveLink.records`), unless `--pairing-store <abs file>` names another. It is the file the owner's command
  must be given: an approval or a revocation made there by a second process takes effect in the running listener without a restart.
- `--link-state <abs file>` is the overview as a file, because nobody watches this Mac's screen. `LinkExport` holds `version` 1,
  `writtenAt` (a whole second), `processID`, the service's `epoch` and `revision`, the Studio row (`studio`) and `link`. It is replaced
  whole at every reading, once a second, changed or not, so its age says whether the service is still there.
- The window. With a link, the right-hand column is the link panel (the listener line, the identity row, each paired Worker's card,
  the open requests and the last three events) in place of the job inspector, and the service note says the link runs inside this
  app and ends when Signalbox Control quits. S-18 removes that note with the installed service.
Launcher:
`scripts/run-link.sh [--built] --link-state <abs file> [--link-port <n>] [--pairing-store <abs file>] [--link-standin loopback] [-- <app arguments>]`
builds through the shared verifier, inside the build lease and given back when the build ends, then starts the app on its own, in
its own process group, holding neither the UI gate nor a lease slot. Once the app has written its first reading it prints the
process id, the state file, the log (`<state file>.log`), the records file and how to stop it. `--stop --link-state <abs file>`
ends the one process that file names, after checking it is a link writing that file; a second launch on a state file in use is
refused. The Studio row in the window and the file is S-02's live observation, which invents no identity: without
`-- --machine-id <this Mac's installation id>` it reads Unknown, identity not supplied. `scripts/run-link.sh --pairing approve <worker name> --code <code> [--pairing-store <abs file>]` (or `revoke <worker name>`)
runs S-21's command in the built app with no gate and no lease, because it opens no window and a request lives 120 seconds, and
exits with that command's status (2 also when no app is built); without `--pairing-store` it names the fixed records file.
`scripts/run-control.sh --built --pairing ...` with the same file does the same after its wait for the UI gate.
A render stays with `scripts/run-control.sh`: `--link-state <abs file> --capture <out>` without `--link live` opens no port and no
window, reads the file and renders the link panel beside this process's own one read of the Studio source, with the file's age.
A file 10 seconds old, or dated more than 2 seconds ahead, reads stale: the listener line says so, each card reads unavailable with
its last state, and no request is shown as open. `--capture-format inspector-json` writes the panel's view model instead. A file
that is not one whole reading of version 1 is refused with exit 1.
`--link-standin loopback` adds this Mac's own stand-in Worker to a live link, for a demonstration on one Mac. It needs
`--pairing-store` naming a file other than the fixed one. It asks to pair and prints what a Worker's screen would show, its name and
its code, on standard output (the launcher's log); it tries its lanes every 3 seconds for 3 minutes until the owner's command
approves it, then reports every 5 seconds on external power, answers a request for a full report and dials again after a lost link.
Its reports carry no requirements, so its card reads setup blocked with `leaseUnavailable` and `requirementsUnknown`.
`--link live` combines with `--observe` and `--observe-snapshot` and refuses a fixture, `--service`, every replay, `--link-identity`,
`--capture` and a pairing command. Each launch that opens the port raises this Mac's start counter by one.
Not done here: the installed background service, its signing check and surviving logout (S-18); readiness requirements, so no card
reads ready (owed with the S-12 pilot); discovery; a field in the window to type a code into. ISSUES.md B-05 is open: the launched
window can come to the front on a Mac nobody is using. The launch glue that composes the live link (`ControlApp.liveLink`)
runs through the launcher and in no test; what it composes is tested. The reader's glue (`ControlApp.linkState`) has run in neither
yet: the UI gate was held by another session throughout S-23's demonstration, so no second process rendered a state file there
(ISSUES.md H-02); the rendering it calls is tested. Real Studio/MacBook linking and Greg's first look remain pending.
# Every configured pool and wait has an owner — S-04

This section records the original queue-owner reader. S-77 below documents the active merge-queue path.

The overview lists every pool this Mac's owners configure, with who holds each place, and a Queues destination keeps merge work
and resource waits in two sections that never mix. Both are read-only and come from claude-config's two pure reports, run by the
same fixed-flag executor as the Studio source: `verification-fleet.py --mode pools` (`pool_observation`,
`configured-pool-snapshot-v1`) and `--mode queues --queue-owners <file> --queue-history 0 --queue-items members`
(`queue_owner_observation`, `queue-owner-snapshot-v1`). `ProcessExecutor` now permits three modes, `studio`, `pools` and `queues`,
each with its own flags and no other's; the mode is named once, so a later flag can never change which report runs.
- Pools (`Apps/Control/ResourceRows.swift`). `ResourceRowsContent` holds the report's eight rows in its order: build slots, landing
  gates, the UI test build, the interactive build, the two render allowances, the macOS UI gate and the simulator UI gate. Each has
  its owner, its class, its capacity and where that came from, and one claim per place that is not idle: slot name, the label shown
  verbatim, age, and Core's lease word, `occupied` for a holder its owner's own test calls live and `unknown` for a dead, reused or
  half-written one, which still holds its place. Capacity is read, never assumed. Only the numbered pool is the build cap
  (`buildCap`); a reserved pool is never added to it, and an allowance is Core's `logicalReservation`: members counted in their own
  pools, no claims and no tiles.
- No fake free place. Since S-25 a row draws `ResourceRowsContent.places(_:)`: one place per slot the owner lists, idle ones
  included, in the owner's slot order and keyed by the slot's own name, so a tile keeps its position when a lower slot is released.
  A place is `held`, `unconfirmed` (a holder nothing confirms, which still occupies), `free` or `unread`. A listed idle slot is
  free only where the owner's own count offers a free place. In a pool whose records could not be read, a pool with no known
  capacity, and every pool of a report kept after a failed read, a listed idle slot keeps its position and is drawn unread, never
  free, and the pool says unknown. A landing gate exists only while held, so its owner lists no idle gate: its free places stand
  after its claims, named by pool and position. A pool holding more than its capacity lists idle slots it does not count free;
  those are not places. An allowance draws no place. Each pool carries the owner's slot names (`slots`), and the overview export
  lists each pool's `places` in order; a reading from a service built before S-25 has no `slots` and draws its claims first, then
  its free count. A failed read keeps the last good report as last known with its age; it is never current.
- Queues (`Apps/Control/QueuesView.swift`). `QueuesContent.merge` always has a row for Exodrive, LVLA, Matter, Moon Cola and YIELD.
  A row is `observed` only when the report was just read, says so and carries a current publication; anything else is `unknown`
  with the report's own reason, and keeps the owner's last publication only as last known. A runner's state and each branch's state
  are the owner's own words, shown as themselves, an unfamiliar one included. `QueuesContent.waits` is the build lease's tickets:
  lane, place in that lane, how many the owner serves first, age, and the labels of whoever holds the pool the ticket waits for.
  The two sections share no row and no count: a waiting ticket is Core's `resource` kind, a queued branch its `merge` kind.
- Three things the owners do not record are shown as not recorded and never worked out: why a ticket is still waiting
  (`reasonSource` is `not_recorded`), a branch's place in its merge queue (every owner publishes none; only a positive number from
  the source would be shown), and who waits for the UI gate, the UI test build, the interactive build or the landing-gate render
  allowance (`unrecordedPools`).
- The queue-owner descriptors are the caller's own configuration, with real paths and remotes in them. Control takes the file's
  path as `--queue-owners <abs file>` and bundles, defaults and discovers none. Without it the queue report is never run and all
  five queues read unknown, "no queue source configured": never observed, never empty.
- The service snapshot gains `resources` (`ResourceReading`: the pools and the queues), read beside the Studio source at the same
  pace. A service that observes neither sends none, and a snapshot without it still decodes.
- The window. `Destination` is `overview`, `queues` or `inspector`; a segmented control in the toolbar picks one, and is offered
  only when the source observes pools or queues. A window opens on the overview with the pools beside the Studio card; one that
  runs the Worker link keeps its link panel in front until someone picks. Long claim lists run two to a line.
Launcher: `--observe live` now reads the pools too; add `--queue-owners <abs file>` for the queues and `--ui-gate-root <abs dir>`
for a UI gate that is not at its owner's default. `--destination overview|queues|inspector` picks what the window shows first and
what `--capture` renders; with `--capture-format inspector-json` the capture is that destination's view model
(`ResourceRowsContent` or `QueuesContent`, sorted keys). Without `--destination` a capture is the card as it was before this slice.
A replay (`--observe-snapshot`) never runs the adapter: it reads pools only from `--pools-snapshot <abs file>` and queues only from
`--queues-snapshot <abs file>`. `Tests/Fixtures/pools-full.json`, `pools-unavailable.json` and `studio-full.json` are the real
adapter's output over a synthetic lease root; `pools-partial.json` (S-25) is `pools-full.json` with build slot 5 idle and the
counts adjusted; `pools-admitted.json` (S-55) is `pools-full.json` with its first numbered ticket (`1796760798-0086606`,
process 86606) gone, slot 5 held by that ticket's process, the emptied `q-short` lane's state written as `empty`, and the
other numbered tickets one fewer ahead; `queues-mixed.json` is written to the queue-owner contract with invented repositories.
Not done here: queue control, capacity changes and reordering, which this app does not have; physical devices (S-05); per-source
freshness (S-15). The pool and queue view models are built from the two reports directly and use Core's lease, claim-kind and
queue-kind words, not `PresentationPolicy.project`: Core's records need a machine identity this app is often not given, and
neither report joins a holder, a ticket or a branch to a run. The toolbar control in `ServiceStudioView` has been clicked by no
test and no person (ISSUES.md H-03); what it chooses between is tested and was captured through the launcher.
On this Mac today only Moon Cola's queue reads observed; YIELD's and the others' last publications have expired, which is their
input state and not a defect here. A capture lists up to 14 branches across the queues and eight claims a pool, and says how many
it left out; the window scrolls and lists all of them.
Real paired-host use and Greg's first look remain pending.

# Physical devices stay beneath their host — S-05
The overview lists this Mac's physical devices directly beneath its host card: what each device is, whether it is attached, who
holds it and who waits for it. It is read-only and comes from claude-config's pure device report, run by the same fixed-flag
executor: `verification-fleet.py --mode devices` (`physical_device_observation`, `physical-device-snapshot-v1`). `ProcessExecutor`
now permits four modes. `devices` takes `--now`, `--device-root`, `--config`, `--device-inventory`, `--machine-id`, `--boot-id` and
the one valueless switch `--device-probe`; `--device-lock-probe` and every other flag are refused, and so is a second `--mode`.
- Devices (`Apps/Control/PhysicalDeviceRows.swift`). `PhysicalDeviceContent` holds one row per configured device in the report's
  order: its aliases, the report's own state word (`attached`, `locked`, `unavailable`, `missing`, `unknown`), Core's connection
  and readiness words, what the device list says of it, its claim and its waiting tickets. The row's pool is the report's own
  `physical_device`, scoped to the host the report names; it is no pool of `ResourceRowsContent` and adds to no count there.
- Claim and waiters. A holder is the owner's own record: label verbatim, age, process, and Core's lease word, `occupied` only for a
  held device whose holder the owner calls live, `available` only for an idle device with no holder in a report just read, and
  `unknown` for anything else, a dead or reused holder included, which still holds the device. Tickets keep the owner's order and
  position. A capture shows the first two and says how many it left out; the window scrolls and lists all of them.
- Never ready, never a destination. Attached is not ready: readiness is `locked`, `unpaired` or `developerModeDisabled` when the
  report says so and `unknown` otherwise, never `ready`. A report that claims any authority (admission, readiness, simulator
  capacity or an automatic destination) is treated as unsupported and shown as unknown. Only an attached, idle device of a report
  just read draws a free tile; a missing, locked, unavailable or unknown one draws none.
- The device list is cached and the lock is never asked. `--device-probe` lists the registry and nothing else; Control asks for it
  no more often than every 15 seconds (`DeviceObservationClient.probeIntervalSeconds`) and on the cheaper refreshes in between
  hands the saved list back with `--device-inventory`, so claims and waiters stay current while the list ages. The saved list is
  the adapter's own output, kept in the app's caches directory with owner-only permissions and written only once a second read
  needs it. The owner calls a list stale after 60 seconds: the row then reads unknown and keeps what was seen as last known, with
  its age. The lock probe sends two queries to the device itself and is not run: lock state reads "not asked", never unlocked.
- Failure. A read that fails keeps the last good report as last known with its age and offers nothing; a probe that fails falls
  back to the saved list for that read. With no device source the section says not observed.
- The service snapshot gains `devices` (`PhysicalDeviceContent`), read after the Studio source and the pools so a slow device list
  never holds those back; the first snapshot waits for it. A snapshot without it still decodes.
Launcher: `--observe live` now reads the devices too; `--device-root <abs dir>` names a device lease root that is not at its
owner's default. A replay never runs the adapter and never probes: it reads devices only from `--devices-snapshot <abs file>`.
`--capture-format devices-json` writes the device view model (sorted keys); the overview's `inspector-json` export is unchanged, and
a capture without `--destination` is the card as it was. `Tests/Fixtures/devices-blocked.json`, `devices-mixed.json`,
`devices-stale.json` and `devices-no-lease.json` are the real adapter's output over a synthetic lease root with invented devices.
Not done here: booting, unlocking, pairing, reserving or releasing a device, and remote devices, which this app does not do; a
timed lock probe, which needs a ruling before it is added; per-source freshness (S-15). The view model is built from the report
directly with Core's words, not through `PresentationPolicy.project`, for the reason given under S-04. The devices appear in the
overview destination only; the rows have been rendered by tests and captured through the launcher, and clicked by nobody.
Real paired-host use, a device that is attached and held while Control watches, and Greg's first look remain pending.

# Each source retains its own live age — S-15
The service now says, with every snapshot, how old each observed source's last good read is, and the window shows a source that has
gone unread as last known instead of as current. Four sources have an age of their own: the Studio lease, the pools, the queues
and the devices. Age is counted on the service's monotonic clock from the moment a read came back. No wall clock, and no clock a
source wrote into its own report, is used.
- The limits (`FreshnessContract`, `Services/ControlService/Reconciliation.swift`) are SPEC.md → Freshness, word for word: stale
  after 30 seconds without a successful observation, unavailable after 60, a whole snapshot reconciled every 15 seconds. Core's
  `SourceSnapshotReducer.snapshot` has the same two age limits as its defaults. The contract states them for every observed source,
  so no source here is without a limit and none borrows another's. The adapters' own limits stay the adapters' verdicts and are
  not recomputed: a queue owner's publication is `expired` when its owner says so, and a device list is `stale` when the device
  report says so.
- States (`SourceAge`): `current`, `stale`, `unavailable`, `unknown`. Only `current` is current. A read that failed is `unknown`
  at once, with the read's own reason, and still ages from the last good read; 30 seconds is `stale` and 60 `unavailable`. A source
  never read well has no age. A clock that reads before a receipt cannot say how old the read is: the source is `unknown` with
  reason `clockBeforeReceipt` and no age is shown.
- Last values are kept (`ServiceSnapshot.presented`). The service clears nothing. A stale, unavailable or undatable source is shown
  in its last-known form: the Studio row reads unknown, never idle, offers no capacity and keeps every job it last held; the pools
  keep every claim and offer no free place; the merge queues keep every branch and no owner's row is current; the devices keep
  every device and none is counted as attached, ready or free. A device row keeps the state word its source last gave it, and the
  list's own "read … ago" line from the device report stays, both under a line saying nothing shown there is current. That form is
  the one a failed read of the same report already produced, and a test holds the two equal. Every other source is untouched.
- One source never holds back another (`ControlServiceHost`). The Studio lease, the pools and queues, and the devices are each
  read by their own task. A read that has not come back is not started again beside itself; one more read is owed and made when
  it returns. The first reading is still whole: an attach waits for every source's first read, each bounded by its executor's own
  timeout.
- The journal (`Services/ControlService/EventJournal.swift`). Every read of a source is one event in a bounded in-memory journal,
  512 events by default, counted from 1 within one service life (the generation). An event carries what the source now reads when
  that changed, and nothing but the fact of the read when it did not. `changes(client, after:)` returns every event after a cursor,
  or says a whole snapshot is required when the journal no longer holds them all.
- Reconciliation (`SnapshotReconciler`). The window's connection applies changes in order and once. A gap, a reply out of order, a
  trimmed journal or a new generation means only a whole snapshot is taken from then on; an older snapshot arriving late is
  dropped, and a retired generation is never applied again. So a source never goes backwards and no job is counted twice. A whole
  snapshot is taken every 15 seconds whatever happened. A service that keeps no journal answers `unavailable` and its client takes
  whole snapshots, as before.
- Reading a journal file (`JournalTail`). One line is one record: a whole snapshot as received, one event, or the clock a replay
  renders at. A half-written last line is left for the next read. A file rotated away, cut back, or cut back and rewritten is read
  again from its start, and whoever applies the lines drops what it already applied. A line over 4 MiB is skipped. Nothing in the
  running app writes such a file yet; the reader's one consumer is the replay below.
- The window: a strip beside the headline names each source, its state and how long ago it was last read, in five languages. The
  Studio lease is called by the card's own word for what it holds, jobs, so the strip fits beside the headline in every language;
  VoiceOver hears the longer form, "last read … ago", as one sentence. The host row's own "observed … ago" now shows the same
  receipt age as the strip, so the card never says two ages for one read. A snapshot from a service built before this slice carries
  no ages and shows no strip.
Launcher: `--freshness-replay <abs journal file>` reads a recorded journal through the same reader and reconciler and shows the
card at the clock the file names; it runs nothing and reads no lease. `--destination` picks the part shown, and
`--capture-format inspector-json` writes each source's state and age and what became of every line. It combines with no other
source. `Tests/Fixtures/freshness-stale.jsonl`, `freshness-dropped-event.jsonl`, `freshness-clock-skew.jsonl` and
`freshness-reconnect.jsonl` are written by the test scenarios from the existing invented fixtures, and a test holds the committed
files equal to what the scenarios write.
Not done here: a Worker card's own 30 and 60 second rule and the three card rules S-22 set, which are unchanged; the link, which
is journalled as a change and has no age of its own in the strip; navigation (S-16); any timing figure. The ages are behaviour
under an injected clock, not a measurement. Real source-to-render timing on real hosts is S-18's, and Greg's first look remains
pending.

# Remote unit work stays off until it is proven — S-12
`Services/ControlService/RemoteOptInPolicy.swift` is the one rule that switches remote unit work on for a repository, a Worker
and a work kind. It reads trusted Studio state and recorded results; it runs nothing, contacts nobody and writes nothing. Source
and tests only: no actual run occurred, Moon Cola is selected ([D-06](decisions/D-06.md)), and the pending real checks are in
[ACCEPTANCE.md](ACCEPTANCE.md).
- Always required: the repository is the one selected shared-verifier queue (`PilotQueue`); the active peers and adapters are
  exactly the pinned ones (`PilotRevisions.resolved`: Core and Worker commits, the tree of the tooling's `scripts/` (B-14),
  the unit-execution front's and the lease script's SHA-256, the completeness report contract); the work is simulator unit
  work; the Worker reports exactly one simulator place and allows unit work. A custom gate is refused even when it is
  selected; YIELD is listed as one, as SPEC.md says.
- Then one of two bases. A pilot (`PilotAuthorization`) is one named candidate for one repository and Worker, authorised on the
  Studio so that a first real run can happen; it needs no earlier evidence and covers no other candidate. Accepted evidence is a
  recorded real unit run and a recorded complete local-plus-remote gate, each accepted by a person against that exact record
  (`PilotAcceptance` names the record's digest, so an edited record is no longer accepted), both for this repository and Worker
  and both made with the pinned revisions.
- A unit record (`UnitRunEvidence`) counts only if both hosts name one manifest digest, one candidate tree and one Xcode and
  environment, the Worker neither compiled nor resolved packages, and tests ran without a failure.
- A gate record (`GateRunEvidence`) counts only if the Studio verifier's verdict is complete with its receipt named, it has a
  partition on the Studio and one on another Mac, only the Studio wrote whole-run proof, the queue's own runner landed the same
  candidate, the remote partition is the unit run's product for the same candidate, and the Worker's own lease readings never
  showed more than one simulator while a second gate waited and while a simulator nobody leased was running. A verdict of 1 is
  reported as a failure and nothing recorded or accepted later changes it.
- The decision gives the dispatcher its `RepositoryEnrollment`: `proven` when the queue, revisions, work kind and Worker are in
  order, `enabled` only with a pilot or accepted evidence as well. Every reason is listed, not only the first.

# Service decisions from Studio records — S-98
Each call to `ControlServiceHost.remoteEligibility` reads one local snapshot through `ShippedOptInSource`.
The service takes no authority records from viewers or Workers. S-94 must bind the request to the authenticated
Worker, its current capabilities and the prepared candidate before acting on that decision.

The Studio owner controls `~/Library/Application Support/com.signalbox.control/pilot/authority.json`.
The private directory and single regular file must belong to the service user, with no group or other access,
extended ACLs or links. The owner replaces the whole file atomically. Missing records leave work off.
An unsafe, corrupt, oversized (over 1 MiB) or unknown version returns `recordsUnreadable`.

The version 1 JSON envelope carries `records` (the Worker installation UUID, observed revisions including the
paired Worker service's SHA-256 and the tree of the Studio tooling's `scripts/` from
`git -C ~/.claude rev-parse HEAD:scripts` (B-14), `observedAt` in seconds since 1970, `leaseObserved`, optional pilot, unit and
gate, and the acceptance list) and `digest` (`RemoteOptInPolicy.digest(records)`). A reading older than a day,
without a time or from the future is `observationStale`; one the Worker's lease did not answer is
`leaseUnobserved` (S-111). A file without those keys is unreadable.
The digest detects edits. Ownership establishes trust, so this assumes the Studio user account is trusted.
A pilot names a full lowercase Git tree ID. The selected queue, custom gates and pins remain compiled into Control.
Replacing or removing the file affects the next request. To withdraw all authority, remove both the pilot and
standing acceptance. The service creates no grants, records or proof. No real pairing or run is implied.

# A capture renders in the appearance it is asked for — S-24
`--appearance light|dark` beside `--capture` names the appearance the picture is drawn in. The words are the ones the Worker
launcher takes for the same option. `PreviewOptions.appearance` holds it and `NativeCapture.png(_:language:appearance:)` draws
it; every `NativeCapture.write` variant passes it through one private `picture(_:for:)`, so a fixture, the service card, each
replay and the link state file all follow it. A new variant must make its picture there too.
- The render names two things: the colour scheme in the SwiftUI environment, and the drawing appearance AppKit resolves its own
  colours and catalog images against. Naming one alone is how a surface comes out for one appearance under text for the other.
  On the macOS this was built on, the environment alone was enough for `Color(nsColor:)`; both are named so that the result
  does not depend on that, or on this Mac's own Light or Dark setting.
- With no `--appearance` a capture is `CaptureAppearance.unspecified`, which is light: the capture this app made before the
  option existed, on a Mac set to Dark. Measured in one process, the two were identical in every byte once the renderer had
  drawn the card a few times. A test holds them to within one step in 255 in any channel, because the renderer's own first
  pictures of a card can sit that far from its later ones ([B-08](../ISSUES.md)). S-40 changes the default.
- Any other word, or no word, is exit 2 with `--appearance takes light or dark` on standard error after the usual line. That
  line is the launcher's own diagnostic, not interface wording, and the catalog has no key for it. No string was added.
- It is a capture option. Without `--capture` it is refused with the other unreadable combinations, because nothing would
  draw with it: the window's own appearance is S-40's setting. Beside a JSON export it is accepted and changes nothing.
- Tests sample pixels: every corner of a dark capture is darker than mid-grey and of a light one lighter; the title's pixels
  reach a contrast of 4.5 to 1 against the surface beside them in both; six of the nine `write` variants are captured in both
  appearances (fixture, service, pairing, readiness, freshness, partition). The transfer, gate and link-state variants share
  the same one line and are not captured in dark by a test.
Not done here: the palette (S-26), so a dark capture shows the system's own dark colours; capture size (S-31); the app's
appearance setting and the dark default (S-40). A rendered capture shows what was drawn. It is not Greg's look at it.

# The overview wears the named palette — S-26
`Palette` names every colour the overview draws in. A role is a case of the enum and a colour set in
`Resources/Assets.xcassets` called `Palette` plus the role's name, with a default (light) value and a dark one. A view writes
`Palette.held.color`; the colour follows the scheme it is drawn in, so a dark capture (S-24) and a dark window read the same
set. Dark is designed first: surface `#111315`, held `#FFD400`.

| Role | Dark | Light | Used for |
|---|---|---|---|
| `surface` | `#111315` | `#F6F6F3` | the card |
| `hairline` | `#2B2F34` | `#D8D9D5` | the edge of a row or a card |
| `text` | `#F2F3F5` | `#111315` | words on the surface |
| `secondaryText` | `#9BA1A8` | `#5A6068` | lesser words |
| `held` | `#FFD400` | `#EBBB00` | a held place |
| `heldText` | `#111315` | `#111315` | words on the held colour |
| `freeOutline` | `#6B727A` | `#7C838B` | the edge of a hollow, free place |
| `unconfirmed` | `#B18CFF` | `#6B4FD8` | a holder nothing confirms, and an unread place |
| `waste` | `#FF6B3D` | `#C2410C` | capacity idle while work waits (first drawn by S-33) |
| `attention` | `#FF5C7A` | `#C81E4A` | a source or device that needs a person |
| `stale` | `#7F9BB5` | `#4E6680` | an earlier read that was kept |
| `freeFill` | `#181C1E` | `#ECEDEA` | a free place on the board's row (S-117) |
| `freeEdge` | `#363C3F` | `#80878C` | the edge of a free place on the board's row (S-117) |
| `capacityText` | `#80898E` | `#6A7175` | the headline's "/ 6" (S-117) |

- A role with no colour set has no value: `Palette.value(named:in:)` is nil and a test fails. SwiftUI would draw the missing
  colour as nothing and say so only in a log. The same test holds the catalogue to exactly one colour set a role, each with
  both values, and each role to the value written for the appearance it is asked in.
- `heldText` is an eleventh role beside the ten the slice listed. Text light enough for the near-black surface has a contrast
  of 1.3 to 1 on the yellow, so no single text colour can be written on both. S-27 writes a tile's label in it.
- The held colour fills tiles and is never what words are written in: a held slot's name is `text`
  (`ResourceRows.nameRole`). Yellow words cannot be read on the light surface.
- Two measures are stated and tested. `Palette.minimumContrast` is 4.5: every role that colours words against the surface,
  and `heldText` against `held`, in both appearances. `Palette.minimumDistance` is 40, as `Palette.Value.distance(to:)`
  measures it (CIE L*a*b*, 100 from black to white): unconfirmed from held and from waste, in both appearances, in full
  sight and as simulated for protanopia and deuteranopia. The least of those twelve figures is 97. Unconfirmed keeps its
  word, and is violet because the common deficiencies leave the yellow-to-blue difference intact.
- S-117 adds the board's three roles from the study (Greg, 2026-12-17: preserve the design's colours): dark values are the
  study's. Light values are chosen: the free edge is 3.4 to 1 off the light surface and 3.1 to 1 off the free fill, the least
  for a shape's edge; the fill is a step off the surface (1.09 to 1, as dark's is); "/ 6" is 4.58 to 1, quieter than secondary
  text. In dark the free edge is 1.7 to 1 off the surface, as the study draws it: a free place is told by its hollow mark and
  its word, never by its edge alone.
- Converted: the card's surface and the text on it, the host card, the freshness strip, the pool rows and the device rows.
  `StudioCard` sets the surface and `text` together for whichever panel it shows, so no panel has one palette's surface
  under another's words. Queues and Inspector (S-38) and the link and replay panels, `LinkPanel` included (S-39), still
  name their own colours. The boxes round each row and the host card keep `controlBackgroundColor` until S-37 removes them.
- Where the overview said "unknown" in orange it now says which kind: `unconfirmed` for a holder, `stale` for an earlier
  read that was kept (`ResourceRows.unreadRole`, `FreshnessStrip.role`), `attention` for a source that could not be read,
  a device state in the way, or a waiter list that is unknown. No wording, symbol or order changed and no string was added.
- A test reads the capture's own bytes. `NSBitmapImageRep.colorAt(x:y:)` converted to sRGB is up to 27 steps in 255 away
  from the value in the file, which is tagged sRGB; a comparison against a palette value must not go through it.
Not done here: tile size and labels (S-27), type (S-36), one surface with hairlines (S-37), the other views (S-38, S-39),
the appearance setting (S-40), and the same palette in the Worker's menu app, which is `signalbox-worker`'s own. A rendered
capture shows what was drawn. It is not Greg's look at it.

# Each pool is a row of large tiles naming its job — S-27
`SlotTile` draws one place of a pool: 36 points high, with two lines. A row draws one per place from
`ResourceRowsContent.places`, in the owner's order, so the list of claim lines beside the old 9-point squares is gone and
no count caps how many places a capture shows.

| Place | First line | Second line | Fill, and the role its words are in |
|---|---|---|---|
| held | the holder's label as written, or "No label recorded" | its running time, then "exclusive" where it is | `held`; `heldText` |
| unconfirmed | the label, or the slot's name where there is none | `person.fill.questionmark` and "Not confirmed" | `unconfirmed`; `surface` |
| free | the slot's name, where its owner gives one | `square.dashed` and "Free" | hollow; `secondaryText` |
| unread | the slot's name | `questionmark.circle` and "Not read" | `unconfirmed` at 0.3; `text` |

- `SlotTile.Content` is what a tile says and `SlotTile.contents(_:language:)` makes one per place. The view draws exactly
  that and the tests read it. `spoken` is the tile's accessibility label: the slot's name, the label whole, the time, and
  for a holder nothing confirms the full sentence "holder not confirmed" with its age, which the tile itself has no room for.
- A label too long for its tile is cut in the middle, because a label's start names the tool and its end names the job.
  S-47 reads labels into parts and S-63 shows the whole label on hover.
- A running time is `ResourceText.running`: the age every other line shows under an hour, then the two largest units,
  "1 h 1 min", "1 d 1 h". It is whole units in words. Nothing draws a bar, a fraction or a percentage of a job.
- Tiles in one pool are equal in width and fill their row: one holder is one wide tile, two are two halves. `SlotTileRows`
  puts as many on a line as leaves each at least `SlotTile.minimumWidth` (88 points) and wraps the rest, padding a short
  last line so its tiles match. At the card's width that is six to a line. It chooses with `ViewThatFits` over plain
  stacks, because `ImageRenderer` draws no lazy container.
- A pool's row is one line above its tiles: name, class, and the summary sentence at the right. The sentence wraps to a
  second line before any of it is cut. It stays until S-28.
- An allowance owns no place and has no tile. With members it lists their slot names under its line
  (`ResourceRows.memberLine`); with none it is that one line, which reads "None of 1 in use".
- The text on an unconfirmed tile is the `surface` role: the one colour that reads on violet in both appearances
  (the palette already holds unconfirmed to 4.5 to 1 against it). No role was added.
- Four strings were added in five languages: `pools.tile.free`, `pools.tile.unread`, `pools.tile.unconfirmed` and
  `pools.allowance.empty`.
- `Capture` in `PaletteTests.swift` is shared by the tile tests. `Capture.tiles(_:)` finds filled tiles of one colour
  whatever their width; a label is written across a tile, so read `Patch.inside`, not its middle.
Not done here: the headline figure (S-28), fill and drain (S-30), ghost tiles (S-32), waste (S-33), the closed track (S-35),
parsed labels (S-47), ticking times (S-57), hover (S-63). A capture is still a fixed 1100 by 760 (S-31): with most
summaries wrapped, as in German, French or Spanish with an earlier read kept, the pools column is 16 points taller than its
room and the card sits 8 points high (`ISSUES.md` B-09). A rendered capture shows what was drawn. It is not Greg's look at it.

# A capture can show any point of a change between two readings — S-29
The seam every motion slice is built and tested on. `ImageRenderer` draws one still and runs no animation, so a motion is a
pure function of the reading before, the reading now and a point, which a capture and the window both evaluate. No view reads
the point yet: every frame is drawn as the final frame until S-30.

- `PoolMotion.changes(from:to:)` compares two `ResourceRowsContent` by `Place.id` and returns `PoolMotion.Changes`: the places
  that `filled` and the places that `drained`, each a pool id and a place id, in the pools' order and then the owner's.
  `filled(_:in:)` and `drained(_:in:)` ask about one place.
- It never invents a change. A place is occupied when it is held or when a holder nothing confirms sits in it. A reading kept
  after a failed read, a pool either reading could not read, a pool only one reading has and a place either reading shows as
  unread all yield nothing. An allowance owns no place and never appears.
- A holder replaced in one place is a drain and a fill of that place. Two readings show that only by two different process ids;
  where either reading names no process the holder is taken to be the same one.
- A landing gate's slot is listed only while it is held, so a gate taken is a fill of a place the reading before did not list,
  and its unnamed free place (`gate#2`) is never a change.
- `PoolMotion.changes(from:to:)` over two `ResourceReading`, pools and resource waits both, also fills `Changes.admissions`
  (S-55, D-26): a ticket that waited for a pool in the reading before and waits no more, paired with a place of that pool that
  filled and whose holder now has the ticket's process ID (`identity.pid`) and, where both records give one, the same process
  start. An ID missing on either side, waits either reading did not read now, a ticket of another pool, and a ticket or place
  that would pair twice all leave a plain fill. The pools-only comparison names no admission. `ServiceModel.changes` still
  compares the pools alone.
- `MotionPoint` is `progress` (0 at the start of the change, 1 at its end) and `elapsed` (seconds since the reading now was
  received). `MotionPoint.rest` is progress 1, elapsed 0. A view reads `@Environment(\.motionPoint)` and
  `@Environment(\.poolChanges)`; both default to rest and to no change.
- `ServiceModel.before` is the state the last refresh replaced, and `ServiceModel.changes` compares it with the current one, each
  as the window shows it. The same reading delivered twice is a pair with no change. `ServiceStudioView` puts those changes in
  the card's environment; the point stays at rest there until a view animates it.

| Option | Takes | Does |
|---|---|---|
| `--motion-from` | an absolute path to a pools report | The reading before. It is compared with the pools the capture reads |
| `--motion-at` | 0 to 1 | The progress the picture is drawn at. Without it, 1 |
| `--motion-elapsed` | seconds, 0 or more | The time since the reading. It is also added to every source's age |
| `--motion-strip` | 1 to 12 | That many frames side by side, evenly from progress 0 to the point named |
| `--capture-format motion-json` | needs `--motion-from` | Writes `filled`, `drained`, `admissions` (each a waiting ticket, pool and place its process now holds, S-55), the `point` and each frame's point |

- All five need `--capture` and an observed source or the service. Anything else is exit 2, as for any wrong argument:
  a point outside 0 to 1, a relative path, a strip of 0 or of more than 12, a number written any way but plain digits.
- A file `--motion-from` names that is not a supported pools report fails the capture with exit 1 and writes nothing, whatever
  the format. A capture told what to compare with never quietly compares with nothing.
- A strip is `MotionStrip`: each frame is the whole 1100 by 760 card with a 28-point band added above it holding its label, so
  five frames are 5500 by 788 and a frame's own pixels are the capture's. A label is the frame's progress in whole hundredths,
  in digits only ("0", "25", "50", "75", "100"), so it reads the same in every language and no string was added.
- `--motion-elapsed` ages each source by the freshness contract's own rule (`SourceLedger`): at 30 seconds a source is stale and
  its panel is shown as an earlier read, at 60 unavailable. A source with no age stays as it was. A reading that has gone
  stale this way is compared with nothing, so a strip drawn 30 seconds late shows no fill.
- A capture with no motion option is the capture it was before, and equals one at `--motion-at 1`.
Not done here: the fill and drain (S-30), drawing an admission (S-56), ticking times (S-57), rolling numerals (S-58), gradual staleness
(S-60), crossfades (S-61) and status symbols (S-62), each of which reads this seam. No slice handles the Reduce Motion
setting (D-08). A rendered capture shows what was drawn. It is not Greg's look at it.

# One large figure says how full the build slots are — S-28
`ResourceRowsContent.headline` is the numbered pool's occupied places out of the build cap, and that pool alone: no reserved
pool, allowance or other machine is ever in it. A holder nothing confirms still occupies its place, so it is counted, and
`unconfirmed` says how many of the occupied places have one.

| Headline | When | What is drawn |
|---|---|---|
| `current` | the numbered pool is read now and its capacity is known | the figure, large, at the head of that pool's name line |
| `lastKnown` | an earlier read kept after a failed one | the same figure in the `stale` role, and on its line `clock.arrow.circlepath` with "Last known, read 90 s ago", or "Last known" alone where the read cannot be dated |
| `unknown` | no numbered pool (`noNumberedPool`), a pool its owner did not count (`unread`), or a capacity that is not known (`capacityUnknown`) | no number at all: `questionmark.circle` and the state in small words |

- `ResourceRows.headline(_:language:)` returns `HeadlineWords`: the figure, the unknown words, the last-known mark, the
  unconfirmed line and `spoken`. The view draws exactly that and the tests read it.
- The figure is one format with positional arguments, `pools.headline`: "5 of 6", and "6 中 5" where the cap comes first.
  `pools.headline.spoken` is the sentence spoken for it, "5 of 6 build slots in use". Its plural follows the cap, through a
  catalog substitution on the second argument: "1 of 1 build slot in use".
- Unknown is never a nought. A readable pool with nobody in it is a real "0 of 1" and its place is drawn free. A pool whose
  owner counted nothing has no figure even when its capacity is known, in a current read and in a kept one.
- More holders than the cap is said as the records have it ("6 of 4"). Nothing trims it.
- The figure replaces the numbered pool's count sentence. `ResourceRows.headlineLine` is what stays on that line: who waits
  (until S-32) and where the capacity came from. Holders nothing confirms are counted once, in a small line under the figure,
  with the symbol their tiles carry.
- The figure is the largest system style, `.largeTitle`, until S-36 names one. The row takes back four points above and four
  below it, which numerals leave empty. An unknown headline is small: it is never the largest text on the card.
- With no numbered pool at all there is no row to stand above, and the unknown words are one small line above the rows.
- `ResourceRowsContent.meter(_:)` gives every pool of places but the numbered one its own occupied places and its own
  capacity. It is drawn beside the pool's name as one mark a place, in the places' order and in their tiles' colours, 14
  points wide whatever the count. An allowance has none, and neither has a pool that is not read now or has no known
  capacity: an unread meter would be drawn empty. Nothing is summed across pools.
- The overview export carries `headline`, and each pool's `meter` beside its `places`.
- Six strings were added in five languages: `pools.headline`, `pools.headline.spoken`, `pools.headline.unknown`,
  `pools.headline.lastKnown`, `pools.headline.lastKnown.undated` and `pools.headline.unconfirmed`.
- Room in a capture: the numbered row is 11 points taller, and a meter's width wraps one more summary sentence in French
  and two in Spanish. The fixture as a current read still fits in all five languages, by 5 points in Spanish; with an
  earlier read kept it is 28 points past its room in German, French and Spanish (`ISSUES.md` B-09).
Not done here: ghost tiles in place of the waiting count (S-32), the type scale (S-36), history figures (S-53), the menu-bar
meter (S-54), the rolling numeral (S-58). A rendered capture shows what was drawn. It is not Greg's look at it.

# The window's layout stops sharing the capture's fixed frame — S-31
`StudioCard` no longer ends in a frame of its own. It takes a `CardLayout` (`Apps/Control/WindowLayout.swift`) and fills the
frame it is given; whoever shows it supplies that frame. A capture's is `CaptureSize`: 1100×760, or what
`--capture-size <width>x<height>` names. The window's is `WindowLayout.pinned`, applied at the scene in `ControlApp.swift`.
- `CardLayout` holds the size the card is offered and the `scrolling` flag the leaf views already take, which is still what
  tells a window from a render. Its size class comes from the width alone: under `CardLayout.compactBelow`, 1000 points, the
  card is compact, and from there up it is wide.
- Wide is the two columns there were. The host column is no longer a hard 440: it is `hostColumn`, the share of the width it
  has in the default capture, where it is still 440, and 568 in a capture 1400 wide. The room a render has for device rows
  beneath the host card is `deviceRoom(hostLines:)`: what was measured on the default capture, plus every point of height
  beyond it.
- Compact is one column: the host card, the pools, then the devices under the pools. A render draws every place, so the
  pools take the height they need and the devices what is left: `ViewThatFits` picks, from `CardLayout.deviceRooms`, the form
  with the most rows that fits, down to one row and the line that says how many were left out, and below that the section's
  title and its count alone, so the footer stays in the picture: the replay at 760×900 has room for no row, and shows that
  line. Every other panel goes under
  the host card in place of beside it. A compact window scrolls each list, as a wide one does.
- A card shown with no frame is the default capture's size, so `StudioCard(content:)` still renders 1100×760. What does not
  fit a render now runs off the bottom of the card, where it used to be shared between top and bottom: the header stays in
  the picture ([B-09](../ISSUES.md)).
- `--capture-size` is a capture option, like `--appearance`: `PreviewOptions.captureSize` holds it and the one private
  `picture(_:for:)` passes it on, so every `NativeCapture.write` variant follows it, and each frame of a `--motion-strip` is
  that size. Two whole numbers of points, each from 1 to 8000, with a lowercase `x` between them. Anything else, or nothing,
  is exit 2 with `--capture-size takes <width>x<height> in whole points, each from 1 to 8000` on standard error after the
  usual line; that line is the launcher's own diagnostic and the catalog has no key for it. Without `--capture` it is refused.
  Beside a JSON export it is accepted and changes nothing. No string was added.
- The window is unchanged: the scene pins its content to 1100×760, the frame the card used to carry. That pin is
  scaffolding and S-68 removes it. Nothing reads a size class for the window yet; its card is laid out for the pinned frame.
- `QueuesView` still gives its resource-queue column a hard 430 points. That file is the observation lane's and is not in
  this slice; at 760 wide the merge queues beside it have 258 points. S-65 puts the queues on the pools' screen.
Not done here: one screen (S-65), the resizable window (S-68), compact mode (S-69). A rendered capture shows what was drawn.
It is not Greg's look at it.

# The service remembers who held each slot for a day — S-51
`HoldHistory` (`Services/ControlService/HoldHistory.swift`) keeps, for every place of the numbered pool and of each reserved
pool, the intervals its holders occupied it: holder label, process ID, start, end and whether the holder was confirmed, in
the monotonic time each pools reading came back, the time `SourceLedger` counts. `ControlServiceHost` hands it every pools
reading it publishes, at the receipt time it notes for that read.
- Only a good reading is evidence: a current read whose pool its owner could read, of a place it lists. Between two good
  readings no more than `FreshnessContract.staleAfterNanoseconds` (30 seconds) apart, the same holder at both ends held
  the place throughout and idle at both ends was idle. A different holder at the next reading opens a new interval at
  that reading, and when the change happened between the two is left unknown. A failed read, a last-known read, a pool
  whose owner's records could not be read, an unlisted place, a longer silence (a stopped service, a sleeping Mac) and
  the time after the latest reading are unknown: neither idle nor held. The same holder whose confirmation changes held
  the place throughout. A reading timed before one already counted is not counted.
- A place is keyed by its pool and its position in that pool's row, `ResourceRowsContent.places`, never by its name: a
  landing gate's place is named for the runner that holds it. The export carries the name the latest reading gave it.
  Shared pools and allowances are not recorded.
- Bounded to 24 hours, pruned at each reading, and to `HoldHistory.defaultCap` (400) intervals a place: an unchanged
  holder is one interval however often it is read, so only changes fill it, and past the cap the oldest interval goes and
  that place's window starts where it ended. Without a store a new service life starts an empty day whose earlier part
  is unknown; S-74, below, keeps it across a restart.
- `ServiceSnapshot.history` is `HoldHistory.Export`, made at the snapshot's own clock; `ServiceChanges.history` carries the
  same beside the ages, because every pools read moves it, and `SnapshotReconciler` takes it with them. Both are optional:
  a service that does not observe the pools, or one built before this slice, sends none, and its snapshot still decodes.
  The XPC boundary codes it as JSON with the rest; nothing in `XPCBoundary.swift` changed.
- The export: `version`, `clockNanoseconds`, `windowSeconds` (86400) and, per place in the order first seen, `pool`,
  `poolClass`, `place` (its position, from 1), `slot`, `from` (where its window starts, in seconds before the clock) and
  `spans`, each `state` (`held`, `unconfirmed`, `idle` or `unknown`), `holder`, `processID`, `from` and `to`, in seconds
  before the clock to the millisecond. The spans of a place tile its window exactly.
- `--history-replay <absolute .jsonl>` with `--capture-format history-json --capture <out>`: timed pools readings fed
  through the pool report decoder and `HoldHistory` on the file's own monotonic clock, exported at the file's `clock`. One
  JSON object a line, times in seconds: `{"at": t, "pools": {…}}`, or `{"from": t, "to": t, "every": s, "pools": {…}}` for
  a reading every `s` seconds; the same with `"failed": "<reason>"` for failed reads; `{"restart": true}`; `{"clock": t}`.
  No line for a span is a span nobody read. It reads that one file and nothing else, is refused without a capture, with
  any other format, and beside any other source, destination or motion option. A malformed line, a file without a clock
  or one that cannot be read fails the capture with exit 1. `Tests/Fixtures/history-day.jsonl` is one synthetic day.
- `--capture-format history-json` also exports the day of an observed source or the service (`--observe live`,
  `--service live`); a service that keeps no history fails the capture. Without one of those sources, or without a
  capture, it is exit 2. No user-facing string was added.
Not done here: the strip (S-52), the three figures (S-53). The history is never gate or landing evidence.

# The slot history survives a restart — S-74

[D-12](../DECISIONS.md) rules that the 24-hour slot history survives a restart of the service. With a `HoldHistoryStore`
(`Services/ControlService/HoldHistory.swift`), `ControlServiceHost` writes the history after every pools reading it takes
in and a new life begins from what the store kept.
- The store is one versioned JSON document, `HoldHistoryFile`: `version` (1), `writtenAt` and, per place, `pool`,
  `poolClass`, `ordinal`, `slot`, `horizon` and its intervals (`state`, `holder`, `processID`, `start`, `end`). Every time
  is wall-clock milliseconds since 1970, because the monotonic clock starts again at zero after a reboot. The wall clock is
  the host's injected `PresentationClock` (`wallClock:`), read once with the monotonic clock when the life begins: one
  anchor per service life, `HoldHistoryTimeline`. Inside a life the history counts monotonic time moved on by a day, so a
  day before a monotonic zero still fits. `writtenAt` is the wall time of the last reading the history had taken in.
- Known limit of the one anchor: the monotonic clock does not count time the Mac sleeps, so intervals after a sleep in the
  same life are written that much earlier on the wall clock. The history the running service shows is unaffected.
- At start the host drops intervals that ended more than a day before now, cuts one straddling the window at its start,
  holds each place to the cap and closes every place: from the last written time to the first new reading is unknown, even
  when the same holder shows on both sides. A document that cannot be decoded, is of another version, cannot be read, is
  refused, is dated after now or whose times are out of order gives an unknown earlier day, never an idle one
  (`historyRestore == .unreadable`, one line on standard error); the host starts and reads as usual and its next write
  replaces the document. A refused write keeps the history in memory only (`historyFileWritten == false`, said once) and
  the next reading tries again.
- `FileHoldHistoryStore` reads without following a symbolic link and refuses a link, a directory, a file with a second
  name, another user's file or one over 16 MiB, for reading and for writing, leaving it untouched. A write goes to a
  private temporary file beside it (mode 0600), is flushed, and is renamed over the file. `MemoryHoldHistoryStore` is the
  test double, with reads or writes that fail on request.
- Nothing writes a document unless `--history-file <absolute>` names one or the live link runs. `--history-file` is taken
  with `--history-replay` (and `--capture-format history-json --capture <out>`), with `--observe live`, or with `--link
  live`; anything else is exit 2. `--link live` keeps it at `LiveLink.history`, `hold-history.json` beside the identity
  record in this user's Application Support folder, unless `--history-file` names another. `ServiceMain.run` and
  `ObserveOptions.isolatedService` take the store; without one nothing changes from S-51.
- A replay takes both its clocks from its file: a `{"wall": <seconds since 1970>}` line before any reading or restart names
  the wall clock at the replay's clock zero, and without one it is `FixtureClock`'s. With `--history-file` the replay's
  service starts at its first reading from what the file kept, writes its day back after every line that read, and a
  `restart` line starts again from the file; `ControlApp` runs that replay and writes the export. Without `--history-file`
  the replay is S-51's, byte for byte. `Tests/Fixtures/history-resume.jsonl` is the service back an hour after
  `history-day.jsonl` ends, after a reboot: its monotonic clock starts at zero and its wall clock at that day's end plus an
  hour. No user-facing string was added.
Not done here: the strip (S-52) and the figures (S-53). Nothing older than 24 hours is kept.

# The link and replay panels match the overview — S-39
The pairing, Worker readiness, transfer, partition (and recovery) and gate panels, and `LinkPanel` in `StudioCard.swift`,
are drawn the way S-26, S-36 and S-37 draw the overview. No wording, order or export changed, and no string was added.
- One surface. No row, card or summary is boxed or filled any more. A section and each row in it are parted by a
  `Hairline`; the card's surface shows through.
- Four type styles. Titles are panel, section, partition and verdict names. Body is everything said in words. Identifiers
  are short machine ids, fingerprints, digests, paths, ports and the product lines made of them. Lesser facts take the
  secondary text role, not smaller type. The pairing code is the one exception to size: the identifier style's monospace
  at the third title's size it always had (`WorkerPairingRow.codePointSize`), scaled with the text size like the styles.
- Colour roles, one function a vocabulary (`role(_:)`, with `tint(_:)` kept as its colour where tests or views call it).
  What was green is `text`, blue `secondaryText`, red `attention`. What was orange is `attention` for a refusal or a
  thing in the way, `unconfirmed` where it meant not established or not yet known (gate claims, recovery), and `stale`
  for a stale Worker. The drawn bars (`DrawnBar`) have a `hairline` track and a fill in the stage's role, and count bytes.
- Symbols. Each Worker state has its own symbol beside its word (`WorkerCard.symbol`), and each of the gate's four claims
  its own (`GatePanel.symbol`): Tests passed, Gate passed, Landed and Accepted differ by word and symbol, so a shared
  state role never makes two claims look alike. Refusals keep their octagon.
Not done here: Worker tracks (S-50), the antenna's motion (S-62), the dark default (S-40).

# The app opens dark unless told otherwise — S-40
`Apps/Control/AppearanceSetting.swift` owns `AppearanceChoice` (`dark`, `light`, `system`, defaulting to `.dark`),
`AppearanceStore`, and `AppearanceSettingsView` inside a `Settings` scene in `Apps/Control/ControlApp.swift`.
- `NSApp.appearance` (`NSAppearance(named: .darkAqua)`, `.aqua`, or `nil` for Follow system) is applied on launch via
  `ControlAppDelegate` and on every Settings change so AppKit chrome, toolbars, menus and the Settings window follow
  the choice.
- `SignalboxControlApp.appDefaults(for:environment:)` keeps `XCTest`, `--capture`, and `--defaults-suite` runs on
  `options.isolatedDefaults()` so tests and captures never read or write `UserDefaults.standard`; normal launches
  persist the choice in `UserDefaults.standard`.
- `CaptureAppearance.unspecified` now resolves to `.dark`, so captures without `--appearance` render dark while
  `--appearance light` remains light.
- `Resources/Localizable.xcstrings` adds `settings.title`, `settings.appearance`, `appearance.dark`, `appearance.light`,
  and `appearance.system` in `en`, `es`, `de`, `fr`, and `ja`.
- `Tests/SignalboxControlTests/AppearanceTests.swift` covers the default, all three choices, persistence and unreadable
  fallback, capture default vs `--appearance light`, standard-defaults isolation, and all five locales.
Not done here: Greg's own look at changing the setting in the running app.

# The header moves into the toolbar — S-41
- `CardHeader` (in `StudioCard.swift`) holds what is said above the content: the name, the connection label and its
  symbol, the view title and each source's age. The window's toolbar (`View.headerToolbar`, in `ControlApp.swift`) and a
  render's `SlimLine` are both drawn from it, and `ServiceStudioView.header(_:requested:picked:)` is the toolbar's value.
- A card whose `CardLayout` scrolls is a window's and draws no header of its own; one that does not is a render's, or a
  fixture window's, and draws the slim line at the top margin. No flag was added.
- The connection label is also the fixture or replay label ([D-13](../DECISIONS.md)). It is drawn in the attention
  role while the card's state is "Setup needed". Where the ages do not fit beside the facts, they take a second line.
- No string, launcher option or seam was added. Since the line is 64 points shorter than the header and title row it
  replaced, everything under it in a capture is 64 points higher (the default overview replay's footer now ends at row 703).
Not done here: Greg's look at the window's toolbar; no test opens a window.
# A read age appears only once a source is stale — S-43
- `FreshnessStrip` (in `StudioCard.swift`) names a current source and its state alone, as "Pools: current", and spoken the
  same, with no "0 s ago". A source the service marks stale (30 seconds without a good read) or unavailable (60) shows its age
  as before, and so does last-known data, however young ("Pools: unknown, 3 s ago" after a failed read). The state is the
  service's, from monotonic receipt age; the strip applies no threshold of its own. `FreshnessStrip.shownAge` is the rule.
- The host card's "observed … ago" is the Studio source's read age, so it follows the same rule ([D-14](../DECISIONS.md)):
  hidden while that source is current, shown once it is not. A card that carries no source ages, such as a fixture's, keeps
  its age. Ages that are not read ages are untouched: a claim's running time, a Worker report's age, the link-state file's age.
- No string, launcher option or seam was added. `--freshness-replay Tests/Fixtures/freshness-stale.jsonl` shows an age on the
  pools, queues and devices only.
Not done here: a failed source's small state (S-44), gradual loss of colour (S-60). A rendered capture is not Greg's look at it.
# One source's failure stays a small state on its own section — S-44
- `SourceState` (in `StudioCard.swift`) is one source's failure in short: "Not read", or "Last known, 40 s ago" with the
  age under S-43's rule, a symbol, and the stale role for last-known data or the attention role for none. It is drawn in
  body text by `SourceStateLabel` on its section's title line: the pools, the devices, the merge queues and the resource
  waits, and the Studio's jobs on the host's name line. What VoiceOver hears adds the owner's reason in words; each
  section's export keeps its `reason`, and the pools' headline its own. A pool report that was read but in which no pool
  could be (`pools-unavailable.json`) is "Not read" on the pools section.
- The host card's state row, the title position, is `HostTitle`. It says the Studio's own state while that source is
  current, partly read with its jobs still shown, or carries no source ages. Once the service says the Studio's source is
  not current and the card counts no jobs, it says "Connected to the background service"; when no source is current,
  "Nothing read", in the attention role ([D-15](../DECISIONS.md)). The host's "observed … ago" line gives way to the
  jobs' small state, which carries the same age.
- Each section keeps its last-known content, marked, and its own sentence under its header; no free place is drawn. Worker
  cards are not changed here: they are CONTROL-COORDINATION's and each already says its own state.
- Seven strings were added in five languages (`source.state.lastKnown`, `source.state.unread`, `source.state.aged`,
  `Connected`, `service.connected`, `sources.unread.title`, `sources.unread.detail`). No launcher option or seam was added.
Not done here: gradual loss of colour (S-60), notifications (S-73), Greg's look at the running window.
# Resting on a tile shows its whole label — S-63
- `SlotTile.help(_:in:reason:language:)` is what resting the pointer on a tile shows, on one line: a held or unconfirmed
  holder's whole label in its state's words ("Held by: …", "Holder on record, not confirmed: …"), then the raw slot
  identifier, the pool, the running time and "exclusive" where known. A free place gives its slot and "Free", or the
  waste's count where it is wasted; an unread one gives its slot, "Not read" and the source's reason
  (`ResourceRows.unreadReason`). A ghost (`SlotTile.Ghost.help`) gives its pool, and a ticket's whole name and its place
  in the owner's order.
- `RestingText` applies the one text as both `.help` and the accessibility hint, as verbatim text, so the keyboard and
  VoiceOver reach it with no pointer. Nothing in it is a link or runs.
- Source text is never translated or tidied. `SlotTile.escaped` writes each control character, line or paragraph
  separator and bidirectional override or isolate as its escape (`\n`, `\t`, `\u{1B}`, `\u{202E}`), so the text is one line.
- The overview export (`--capture-format inspector-json`) carries `help` beside each place's `id` and `state`. The text
  is composed from catalog keys that already existed (`SlotTile.helpKeys`); no string, launcher option or seam was added.
Not done here: selecting a tile (S-66), its menu (S-64), humanised slot names (S-72), Greg's look at the hover in the
running window.
# Standing disclaimers wait behind an info control — S-42
- `InfoNotes` (`Apps/Control/InfoNotes.swift`) decides from a card's content which standing notes it draws in line. The
  read-only note ("Read-only observation of the Studio lease source.") is drawn under the host's state while a place or a
  device in the overview has a holder nothing confirms, or, in the queues view, where the footer was while a branch is on
  `QueuesContent.attentionStates` (S-46). The not-evidence note, the card's own footer sentence, is drawn while a gate
  result is shown. Otherwise neither is drawn ([D-17](../DECISIONS.md)).
- The window's toolbar holds one info control (`InfoControl`, `info.circle`) whose popover lists every note, triggered or
  not. A capture has no toolbar and draws the triggered notes only.
- A fixture or replay label is not a disclaimer and stays: a capture's connection label ("Fixture preview", "Freshness
  replay", "Link state file") and its own note, and a panel replay's footer (pairing, readiness, transfer, partition,
  recovery, gate), which is the one thing on its face that says it is a replay. State notes such as "It ends when Signalbox
  Control quits" are left as they are, as are the pools, devices and queues sections' own sentences.
- Two strings were added in five languages: `info.control` and `info.title`. No launcher option or seam was added. The
  default overview replay now ends at its pools (row 658); its footer is drawn only when something calls for it.
Not done here: Greg's look at the running window and the popover; no test opens a window.
# A lease label reads as project, slice and kind — S-47
- `WorkLabel` (`Apps/Control/WorkLabel.swift`) reads a holder's label into parts: `<tool> <project> [<item>] [flags]
  [(qualifier)]` for `verify-app.sh`, `sim-gesture` and `review-simulator`, and `canary:<branch>`. Anything else is one
  whole part. Joining the parts gives the label back character for character; nothing in a label is run or opened.
- A held tile is headed by the project, with the item, the kind and the running time beneath. A holder nothing confirms
  is headed by its project and keeps its word. What is spoken, the resting text and the pools export keep the label as
  written.
- An unlinked inspector row is titled by its parsed label (`JobRowView.title`) and keeps its unlinked mark, symbol and
  word; supplied and inferred rows are titled by their repository as before. The inspector export is unchanged.
- No string, launcher option or seam was added; no kind is translated ([D-18](../DECISIONS.md)).
Not done here: humanised slot names (S-72); reading a live export on the Studio; Greg's look at the tiles and inspector.
# A device is a glyph: lit, locked or dimmed — S-48
- `PhysicalDeviceRows.glyph` draws each device as one glyph before its name: lit when Core's connection is attached,
  with a lock (`lock.fill`) when its state is locked, dimmed (45 %, secondary text) when disconnected, and the unknown
  symbol, never dimmed, for anything else, a kept read, a stale list and an unfamiliar state word included. The symbol is
  `ipad` or `iphone` from the device's model or name, else `ipad.and.iphone`. A device a confirmed run holds is drawn in
  the held colour.
- The state word always stands beside the glyph. The row draws only what is true and positive: blockers, the claim with
  holder and running time (`claimLine`), and the waiters (`waitLine`). "unlocked", a lock fact the state word already
  says, "Nobody holds it" and "nobody waiting" are left off the row and still spoken.
- `PhysicalDeviceContent.tile(_:)` and the devices export are unchanged. The fit cost per row is unchanged and is now the
  most a row takes ([D-19](../DECISIONS.md)). No string, launcher option or seam was added.
Not done here: tracks (S-49), the connect effect (S-62), the waste mark (S-34), Greg's look at the running window.
# The Studio and its devices are one track with block sections — S-49
- `MachineTrack` (`Apps/Control/MachineTracks.swift`) is one machine's track: its pools of places as blocks, each with
  S-25's places and S-27's tiles, the numbered pool the headline counts first, then the pools the app names in the order it
  learnt of them, then any other by its id, whatever order the report lists them in. An allowance is one line on the track
  and never a block. The devices are its branch, each S-48's glyph. `MachineTrack.tracks(_:)` gives the card's tracks, the
  Studio's first; S-50 adds each Worker's beneath it.
- `MachineTrackView` draws the head (the machine's name and a thin rail), the blocks through `ResourceRows`, the
  allowances, and the devices on a short inset branch beneath. The overview puts it beside the host when wide and under it
  when compact, so the devices are below the track at every width and the host's column holds only the host.
- A track whose pools source is unread is broken: a dashed rail in the attention role, the unknown symbol and "Track not
  read", and no free tile. Four strings were added (`tracks.track`, `tracks.block`, `tracks.branch`, `tracks.broken`), and
  no launcher option, export field or seam ([D-20](../DECISIONS.md)).
Not done here: Worker tracks (S-50), history (S-52), the queue beside the pools (S-65), Greg's look at the running window.
# Each slot shows its last 24 hours as a strip — S-52
- `HistoryStrip` (`Apps/Control/HistoryStrip.swift`) is one place's day from `HoldHistory.Export`, matched to its tile by
  pool and position in the pool's row: spans from 24 hours ago to now, each `held`, `unconfirmed`, `idle` or `unknown`,
  with whatever the export does not cover unknown. `HistoryStripView` draws it on a `Canvas` 4 points high, 2 below the
  tile, linear in time on whole pixels: held and unconfirmed filled in their roles, idle hollow (its top and bottom rows
  in the free outline), unknown a stale dot on every third pixel. A span under one pixel still draws one, over its
  neighbours. Every numbered and reserved place has its own; allowances and shared pools have none.
- `CardContent.history` carries `ServiceSnapshot.history`; `MachineTrack.history` hands the Studio's day to
  `ResourceRows(history:)`, which hands each pool's strips to `SlotTileRows(strips:)`. A snapshot with no history draws no
  strip; an empty history draws every strip unknown. Each strip is spoken as its summary, "Last 24 hours: held 3 hours,
  idle 20 hours 30 minutes, unknown 30 minutes", in whole minutes that add up to the day (`HistoryStrip.minutes`).
- `--history-replay <absolute .jsonl> [--appearance dark] --capture <out>` (PNG, the default format) draws
  `CardContent.historyReplay`: the overview of the replay's last pools reading (`HoldHistoryReplay.replay`), labelled
  "History replay", each place with the replay's day beneath it. With `--history-file` the replay is still export only.
- Twelve strings were added (`history.*`); no export field changed ([D-22](../DECISIONS.md)).
Not done here: the three figures (S-53), hover on a span, scrolling back past a day, Greg's look at the strips.
# The menu bar shows the build slots with the window shut — S-54
- `ServiceModel` and its refresh loop now belong to the app. `SignalboxControlApp.init` makes the one model for a live
  source and calls `ServiceModel.start()`, which starts the loop unless one is running (`loopsStarted` stays 1). The window
  and the menu-bar item share that model. `ServiceStudioView.opened` asks for the loop, which changes nothing when it
  runs; `ServiceStudioView.closed` stops nothing and no longer calls `ServiceConnection.close()`, since the item is still
  a UI of the same session. `ServiceModel.stop()` exists for tests only.
- `MenuBarMeter` (`Apps/Control/MenuBarMeter.swift`) makes the item's segments from the numbered pool alone, in slot order:
  held a filled bar, a holder nothing confirms a filled diamond, free a hollow bar. A numbered pool that is missing, not
  read now, kept from an earlier read or holding an unread place is one "?" mark and never a row of empty segments. The
  image is a non-template `NSImage` whose palette roles resolve each time the bar draws it. Its menu (`MenuBarMenu`) is
  the headline in words, Open Signalbox Control (an open window is brought forward, else one is opened) and Quit. It is
  spoken as "5 of 6 build slots held", then any holders nothing confirms.
- The item is a `MenuBarExtra` inserted only when `SignalboxControlApp.showsMeter` is true: a live source (`--service`,
  `--observe*` or `--link live`), no `--capture`, and not the app-hosted test run. A capture exits before any scene is
  built in any case, so no capture installs an item (ISSUES.md B-05).
- `--capture-format menubar-png` (with `--capture`, an observed source or `--service`; never with motion options or
  `--link-state`) draws the meter on a light bar above the same meter on a dark one, each bar the palette's surface in
  that appearance, at 2 pixels per point. It draws into a bitmap only. Every other route refuses the format.
- Three strings were added (`menubar.spoken`, `menubar.open`, `menubar.quit`) ([D-24](../DECISIONS.md)).
Not done here: the Worker's own item, notifications (S-73), the compact window (S-69), Greg's look at the item in the
real menu bar.
# The pools and the queue share one screen — S-65
- `Destination.overview` is now the one screen: the host and the merge queues in the host's column (`MergeQueueColumn` in
  `Apps/Control/QueuesView.swift`), beside the pools where the card is wide, and under the pools where it is compact
  (`StudioCard.arrangement`). The pools keep the width and place S-31 gave them. Resource waits stay behind their pools
  as ghosts (S-32); the column holds merge queues only, so no ticket is drawn twice. A source that reads no queues
  draws no column.
- The queues are a capture region and no longer a place in the app. The window's switch offers two entries,
  `Destination.offered` (`overview`, `inspector`); it is scaffolding that S-66 removes. `--destination` is checked against
  `Destination.captured` (`overview`, `queues`, `inspector`), so `--destination queues` still captures the queues alone,
  and its `inspector-json` export is still `QueuesContent`. A window asked for the queues (`Destination.windowed`) opens
  the one screen.
- A window scrolls the column and lists every branch. A render draws the first of `MergeQueueColumn.candidates` that fits
  the room under the host, measured at the width it is drawn at: the queues region's branch limits, then one branch fewer
  at a time, then the same with each queue that lists no branch folded to one line (`MergeQueueLine`), then the title
  line alone. Each queue that lists fewer branches than it has says how
  many are below (`queues.more`, plural in five languages). Compact, the pools and their devices take their room first:
  at 760 by 900 with every pool full the column is its title line at the bottom of the picture ([D-28](../DECISIONS.md)).
- A branch that needs him now calls for the read-only note in the overview too (`InfoNotes.branchNeedsHim`).
Not done here: the inspector sidebar (S-66), resizing (S-68), filters (S-16), the crossfade (S-61), Greg's look.
# Debris and a branch that needs him each raise one notification — S-73

This section records the original attention export. S-77 below documents the current previous-runner input.

- `AttentionNotices` (`Apps/Control/AttentionNotices.swift`) turns a reading into items: debris, a pool place whose
  claim's liveness word is `absent` (keyed by pool, place and process), and a merge-queue branch in a state on
  `QueuesContent.attentionStates` (keyed by owner, branch and state). A half-written, unreadable or unconfirmed claim is
  not debris. Each pool and each merge queue is a scope: a scope that is kept from an earlier read, unread, or that the
  freshness contract calls stale, unavailable or unknown, says nothing and forgets nothing.
- `AttentionNotices.diff` is pure: an item is new when its scope is read now and it was not true at that scope's last
  current reading, so it is said once, never while it stays true, and again only after clearing and returning. The first
  reading after launch says everything true once. More than `mostSeparate` (three) new items fold into one notice. A
  notice says what and where (`attention.debris.*`, `attention.branch.*`, folded `attention.count` with
  `attention.folded.debris` and `queues.attention.count`); its one action, `open`, brings the window forward as the
  menu-bar item's Open does. Nothing offers to prune, release or retry.
- `AttentionModel` is the app's one, fed by the same `ServiceModel` refresh loop as the window and the menu-bar item. It
  posts only when the Settings toggle (`settings.attention`, stored under `attention.notify`) is on and permission is
  given. Permission is requested only when the toggle is turned on; at launch the app checks, and only if the toggle is
  already on, whether permission was given before. A notification centre (`SystemAttentionCenter`) is made only for
  the runs that install the menu-bar item (`SignalboxControlApp.notifies`): never for a capture, a launcher command or
  the app-hosted test run. Tests inject a recording `AttentionCenter`.
- While notices are not delivered (toggle off, or refused), what is true now marks the menu-bar item (an exclamation mark
  in the attention role after the segments, spoken as "N items need action") and the window's toolbar (`AttentionMark`).
  A refusal also says so under the toggle (`settings.attention.refused`).
- `--capture-format attention-json` (with `--capture` and an observed source or `--service`) writes
  `AttentionNotices.Export`: the notices this reading raises against the reading before, and what is true now. The
  reading before is the pools of `--motion-from` and the merge queues of `--queues-before <absolute queue report>`, which
  only this format accepts; neither named is the first reading after launch. A file that is not a supported report fails
  the capture and writes nothing.
Not done here: a real banner, which needs Greg to grant permission at the Studio himself (F-21's acceptance); sound,
email or anything about a Worker.
# Views crossfade — S-61
- A change of view crossfades in a compact card ([D-10](../DECISIONS.md)): the view it left fades out as the view it went to
  fades in, over S-29's progress, with no slide. A wide card replaces nothing, so nothing fades. `ViewFade.layers` is the
  pure rule: the card alone where nothing fades, else the view left at `1 - progress` and the destination at `progress`,
  both drawn from the reading the card holds at that moment. The slim line names the destination throughout.
- `--motion-from-view overview|queues|inspector` names the view left, beside `--destination`, which it needs. Like the other
  motion options it needs `--capture` and an observed source or the service; any other word is exit 2. The picture is drawn
  at the motion's point: `--motion-at`, or each frame of `--motion-strip`. At progress 1 it is the destination's plain capture.
- The window's switch drives the same fade over `ViewFade.seconds`. The window is pinned wide until S-68, so it does not fade yet.
Not done here: S-66's selection surviving a change of view, which lands with S-66; the shortcuts (S-71). Nobody has looked at
the fade on glass; that is Greg's look.
# Selecting a slot opens its job in a sidebar — S-66
- A place is selected by its key, `pool:slot`, which `JobInspectorContent.Row.heldSlots` already uses (`SlotSelection`). The
  sidebar (`InspectorView`) shows the jobs whose held slots hold that key, as the inspector's own rows. A held place with no
  joined job shows the place's words and says no job is linked; a free place says free and an unread one unread.
- The selected tile is ringed just outside its edge in the text role ([D-32](../DECISIONS.md)). With a selection the sidebar
  trails the pools in a wide card, 300 points wide, and overlays the tiles in a compact one. With none it takes no width,
  and the capture is the one screen as S-65 drew it.
- The selection follows its place: a new reading keeps it, another holder keeps it on the place and adds a line saying the
  holder changed, and a reading without the place clears it. In the window a click on a tile selects, and the sidebar's
  close control or Escape clears. The view switch is gone: `Destination.offered` is empty.
- `--select <pool:slot>` draws the selection in a capture of the one screen (`--destination overview`) from an observed
  source or the service. Any other form, or a place the pools read do not hold, is exit 2 with `SlotSelection.usage`.
Not done here: filters, attempts, evidence links and activity (S-16), arrow keys (S-70), the shortcuts (S-71). Clicking a tile
in the running window is Greg's look.
# Slot names read as what they mean — S-72

This section records the original runner PID source. The active source is the Lockkeeper publication described in S-76 and S-77.

- `QueueOwnerReport.Publication.authority` reads the runner lock holder's `pid` leniently: a report without it, or with it in
  another form, decodes as before. `QueuesContent.MergeQueue.runnerPID` carries it from a publication read now only.
- `SlotName` (`Apps/Control/WorkLabel.swift`) names a place: `slot-gate-<n>` whose claim's `runnerPID` matches exactly one
  merge queue read now reads "Gate · " and that queue's project as the queue column names it (`slots.gate`); otherwise the
  project its holder's label names (S-47), else the pool's name and the raw id (`slots.pooled`). `slot-<n>` in the numbered
  pool reads as the pool's name and n (`slots.numbered`); any other id is itself.
- `CardContent.showing` joins the queues' runners onto each pool keyed by them (`Pool.runners`, never compared, sent or
  exported). A gate tied to its work is headed by its name on its tile, which is spoken after the raw id and written in the
  resting text beside it; the overview export adds each place's `name` beside its raw `id`. Tiles, `--select`, history and
  motion still key places by the raw id ([D-34](../DECISIONS.md)).
# A tile's menu copies its holder's process ID — S-64
- `TileMenu` (`Apps/Control/SlotTile.swift`) is the model of a held or unconfirmed tile's context menu, carried on
  `SlotTile.Content.menu`: Copy Process ID (`tile.menu.copyProcessID`), shown disabled where the claim names no process, and on
  a place whose claim names a runner, Copy Runner Process ID (`tile.menu.copyRunnerProcessID`). Choosing one writes the decimal
  digits and nothing else through `TilePasteboard`; the app's is `GeneralTilePasteboard`, and tests inject a recording one so
  the shared pasteboard is never written. The same entries are the tile's accessibility actions.
- A free, unread or ghost tile has no menu. Every entry's kind is `copy` or `reveal`; nothing in the menu stops, signals,
  releases, prunes or retries anything.
Not done here: Reveal Worktree (S-67); a right-click in the running window, which needs the macOS UI gate; Greg's use of it.
# The window resizes with its content — S-68
- The scene no longer pins the window (`WindowLayout.pinned` is gone). It opens first at `WindowLayout.first`, 1100×760, the
  default capture's size, and the system restores its frame after that. It can be made as small as `WindowLayout.minimum`,
  640×600, and has no maximum (`.windowResizability(.contentMinSize)`). At the minimum it is compact, and the numbered pool's
  headline and its first line of tiles are in the window under the host's lines.
- The window's card is laid out for the window's own size (`WindowLayout.card`, read through a `GeometryReader`), so the
  size class, the host column and the sidebar follow the window as they follow a capture. What does not fit its height
  scrolls, through `scrolling`; nothing scrolls sideways.
- A tile grows with the width up to `SlotTile.maximumWidth`, 588 points at the default text size: the pools column of the
  default capture, which a pool of one place already fills. Past that the rest of the line is bare. The default capture does
  not move.
- Tiles wrap by `ViewThatFits`, a function of the width alone: one width gives one count of lines, so dragging does not make
  them flicker, and within each size class the count of lines only falls as the width grows. At the compact threshold the
  host's column comes beside the pools, and the count can rise once there ([D-33](../DECISIONS.md)).
- Captures are unaffected and still name their size.
Not done here: the compact window floating above others (S-69). Dragging the window's edge is Greg's look.
# Command-1 to Command-3 reach the views — S-71
- `ViewShortcut` (`Apps/Control/WindowLayout.swift`) is the three keys, as D-10 rules them. `target(in:)` is a function of the
  key and the layout alone: in a compact card Command-1, Command-2 and Command-3 bring up the one screen (`overview`), the
  queues and the job inspector, one at a time, crossfading as a pick does (S-61); in a wide card they move keyboard focus to
  the pools, the queue column and the sidebar, bringing up the one screen first if another view is shown.
- Command-3 with nothing selected selects the numbered pool's first place, so the sidebar has something to show
  (`selection(after:in:)`). The other keys leave the selection as it is.
- `ViewShortcutCommands` puts the three in the View menu after the toolbar items, titled `view.shortcut.pools`,
  `view.shortcut.queue` and `view.shortcut.inspector`, and acts on the window in front through the focused value
  `viewShortcut`. With no service window in front they are disabled.
- A wide card's three regions take focus through `.focusRegion(_:)`, which does nothing without the window's focus binding:
  a capture draws exactly what it drew before ([D-35](../DECISIONS.md)).
Not done here: arrow keys (S-70). Pressing the keys in the running window is Greg's look.
# Arrow keys move the selection across slots — S-70
- `SlotSelection.move(_:from:in:)` (`Apps/Control/SlotSelection.swift`) is where a key leaves the selection, by key, over a
  `SlotGrid`: every place and ghost with its pool and frame, in reading order. Left and Right go through a pool's places
  and then its ghosts, in the owner's order; Up and Down go to the nearest line above or below, whichever pool or machine
  it belongs to, and to the cell there nearest the same horizontal middle. At an edge the selection stays. With nothing
  selected, or a place the grid no longer holds, an arrow selects the numbered pool's first place. Escape clears.
- Each tile and ghost reports its frame through the `SlotCells` preference (`SlotTile.swift`). `.slotKeys(headline:)` on
  the card's tracks (`StudioCard.swift`, compact and wide) reads them into the grid and answers the arrows and Escape
  with a key-down monitor for its own window, passing on any key held with Command, Option or Control and every key while
  a text field is being edited. It selects a place by key exactly as a click does, so the sidebar is the click's.
- A ghost reached by the keys is ringed like a selected place (`keyedGhost`) and clears the selection, since it has no job
  to show. Devices are not in the grid ([D-36](../DECISIONS.md)). In a capture the modifier does nothing.
- No string is added: a tile and a ghost are announced by the labels they already had.
Not done here: type-to-search. Pressing the keys in the running window is Greg's look.
# A compact window stays above the others — S-69
- Compact is a command in the View menu, checked while it is on and with no shortcut (`CompactCommands`), and a toolbar button
  (`window.compact`, `window.compact.button`). Each window has its own `CompactMode` (`Apps/Control/WindowLayout.swift`),
  made by `CompactWindow` when the window opens and off then: nothing stores it, so no launch starts compact.
- Turning it on keeps the window's frame, sets the frame that holds `WindowLayout.meter` (480×420) at the same top left corner,
  lowers the window's least size to the meter's and raises the window to the floating level. Turning it off gives back the
  kept frame, the window's own least size (S-68) and the normal level. Closing the window puts the level back.
- The level is set in one place, `WindowSeam.setRaised`; `AppKitWindowSeam` is AppKit's window behind it, and a test gives a
  recording seam, so no test opens a window.
- `CompactMeter` is the meter: the Studio's track as the one screen draws it (`MachineTrack.studio`) without its devices, so the
  headline figure and every pool's tile rows with their honest states, and no host lines, queue column or sidebar. A card
  with no pools read is the compact card itself. The arrow keys work there as on the one screen (S-70).
- `--capture-layout compact` draws the meter for a picture (`png` only, not with `--motion-strip`), at the meter's size unless
  `--capture-size` names another. No launcher or capture option raises a window ([D-37](../DECISIONS.md)).
Not done here: a second window, the menu-bar meter (S-54). Floating above other apps' windows is Greg's look.
# Status symbols move with the state they stand for — S-62
- `SymbolMotion` (`Apps/Control/PoolMotion.swift`) says, as pure values, which symbols move: `active` (`antenna` while the
  live link's state is `listening`, linked or not, and wherever a pairing or readiness replay shows its listener) and
  `fired` (`device:<id>` for each device that went from `disconnected` to `attached` since the reading before). A first
  reading, a device unknown before, and attached to attached fire nothing. `ImageRenderer` cannot draw an effect in
  flight, so the trigger is what is tested.
- `motion-json` carries them as `symbols`, with sorted keys. An observed or service capture compares the devices of
  `--devices-before <absolute devices report>`, a `motion-json` option only. A `--link-state`, `--link-replay`,
  `--pairing-replay` or `--readiness-replay` capture may export `motion-json` alone, with no reading before and no other
  motion option: nothing is filled or drained and only the antenna is said.
- In the window the antenna in `LinkPanel`, `WorkersPanel` and `PairingView` pulses with the system's variable-colour
  effect while it is active, and a device glyph bounces once each time its device connects in view. The glyph and its lock
  are drawn as images in the title style, since a symbol inside a text takes no effect ([D-41](../DECISIONS.md)).
- No string is added: the state word beside each symbol already says listening, linked or attached.
Not done here: hand-drawn animation, a moving menu-bar icon. Movement on glass is Greg's look.
# The app's accent is a palette value — H-05
- Both configurations name `AccentColor` as the app's accent, and `Resources/Assets.xcassets/AccentColor.colorset` now
  holds it, so the build no longer warns that the catalogue lacks it ([D-42](../DECISIONS.md)).
- It carries `freeOutline`'s two values, `#6B727A` dark and `#7C838B` light, so a selected control, a focus ring and a
  default button are a neutral grey, not the system's blue and no state's colour ([D-43](../DECISIONS.md)). It is a copy,
  since a colour set cannot name another; `PaletteTests` fails if the two part.
- It is not a role: views never name it, and the catalogue holds one colour set a role and this one beside them.
Not done here: Greg's look at a selected control or a default button.
# A capture grows to fit its pools — B-09
- A `--capture` that names no `--capture-size` and no compact layout has `PreviewOptions.captureFits` set. Its overview is
  drawn 1100 wide and as tall as `NativeCapture.fitted` finds the card, or 760, whichever is taller, up to 8000
  ([D-45](../DECISIONS.md), [D-46](../DECISIONS.md)).
- `fitted` renders the card once at 1100 wide with no height asked of it. The `captureFitting` environment value takes
  away the card's default height and the space after its last line, and draws each device branch at its smallest, so the
  height found is the pools', the footer's and the margins'. Drawn at that height, the devices take what room is left.
- A named size, the compact meter and every view but the overview are drawn at exactly the size they were. A motion strip's
  frames all take the height found at its point. `NativeCapture.png` called with no size is still 1100×760, which the
  layout tests rely on.
- Tested by `WindowLayoutTests.aCaptureThatNamesNoSizeGrowsToFitAThirteenSlotReport`: `pools-full.json` with a build cap of
  13 and the simulator gate following it, captured at the default, at `1100x760` and at `1100x2000`.
Not done here: Greg's look at a grown capture.

# A Lockkeeper runner's file replays as its merge queue — S-75

A Studio replay accepts one `--runner-snapshot <absolute file>` per Lockkeeper runner alongside
`--observe-snapshot` and an optional `--pools-snapshot`. Use `--destination queues` to render the
queues, or add `--capture-format inspector-json` to export their view model. This replay uses the
named runner keys in argument order and judges each publication at its own `observed_at`.
The runner state, member branch states and positive positions come from the publication. Each
unreadable publication contributes its own unknown row, using the supplied path when its key
cannot be decoded. A publication at or beyond its expiry keeps its rows as last known and
drops the runner PID used for matching gate holders.

The three upstream fixtures share one source key. To replay two of them together, copy one into scratch
and give the copy a distinct key. A repeated key or relative path exits 2. S-77 records the retirement
of the queue-owner inputs below.

# The service reads each configured runner's file live — S-76

Pass `--runner-config <absolute file>` with `--observe live` to name the Lockkeeper runners
for the isolated service. The caller owns the file. It contains a JSON list such as
`[{"key":"example","home":"/absolute/folder"}]`. Each key is unique. An empty list supplies
zero runners. Control supplies no default and discovers no folders. The flag is exclusive
with runner or Studio replay.

On each queues cycle the service opens only `queue-observation-v2.json` through each
configured directory, without following a symlink at either name. It reads at most 1 MiB
plus one byte and accepts only a regular file. The publication must name the configured
key and be current by its own timestamps. Its runner version is shown as published.
A missing file reads `publication_missing`. A refused read shows `publication_unreadable`
with the error name. Each row carries its own result. If a runner stops publishing, its
last good data stays visible as last known, with an age. The age of the complete queues
read is measured independently on the monotonic clock.

To reproduce the fixture capture, copy two runner publications into scratch homes, set
their source keys to the configured keys, and move their publication timestamps to now.
Run `scripts/run-control.sh --observe live --runner-config <abs> --destination queues
--capture <abs> --capture-format inspector-json`. Remove one scratch publication and repeat
to see its unknown row and the other runner still current. The installed service's access
is a separate check. Use the real git common folders when setting up the Studio, because a
LaunchAgent can receive `EPERM` under `~/BuildDrive`. Greg's first look is separate.

# Each runner shows the batch it is gating — S-78

A runner with a batch shows its ID, tier, member count and gate stage on the line
under the runner state. Its members follow in Lockkeeper's order. Captures show at
most three batch members and say how many more are below. The window lists them
all. A member shown in the batch appears once. A folded queue keeps its tier and
stage on the runner's line.

The gate duration is the published elapsed time plus the publication's age at a
current read. A last-known queue keeps the published elapsed time and its stale
mark. A batch with a null gate says the gate is inactive. An idle publication has
no batch line. Tier and stage use Lockkeeper's words in every locale. The JSON
export carries the batch's base and tip along with its other published fields.
Older exports without a batch still read.

Compare the dark queues captures of `lockkeeper/gating.json` and
`lockkeeper/idle.json` through the S-75 replay route. Greg's first look is pending.

# Waiting and held members stand apart — S-79

The Lockkeeper queue draws batch members first, followed by waiting branches in
published order, held branches, and the remaining members. A waiting place is its
one-based index in the publication. Earlier groups take precedence and references
without member rows are skipped without renumbering. A held row names the branch
it is held behind, including when that branch is outside this queue. VoiceOver
reads the group headings and row details.

An empty published waiting list still supplies the runner's order. Earlier
snapshots that omit it keep the existing order line and row behavior. The native
queue layout measures only the groups and rows it draws when fitting the column.
The JSON export carries the optional waiting and held lists, including for
last-known queues.

Replay the copied `lockkeeper/gating.json` in the Queues destination to see the
held row. Its waiting list is empty. A derived scratch replay adds two waiting
members to show their order alongside the original batch and hold. Greg's first
look is pending.


# The old queue report is no longer read — S-77

The merge queue reads Lockkeeper observation v2. The overview draws a row for each named runner
and omits the column when no runner is named. The queue export then lists an empty merge array.
The mixed replay fixture, `Tests/Fixtures/lockkeeper/mixed.json`, derives from Lockkeeper's idle
fixture and includes a member that needs intervention and a conflicting member.

For live reads use `--runner-config <absolute file>`. For replays use one
`--runner-snapshot <absolute file>` per runner. For the previous reading in an
`attention-json` capture use one `--runners-before <absolute file>` per runner.
A missing, unreadable or duplicate previous publication fails the capture.
The launcher rejects each replaced queue-owner option with exit 2 and names its replacement.
Older freshness journals retain their projected merge queue and item fields.

# The last red names its failing tests — S-80

The runner's last failed batch appears beneath its current batch line, when a
current batch is present. The queue shows the failed batch ID, its age, the first
three failing test IDs in publication order and the rejected branch. Longer IDs
truncate on screen and show their full text on hover. A count covers further IDs.
If Lockkeeper named no rejected branch, the queue says so. The rejected branch
uses the secondary text role and adds no attention mark.

Live reads measure the age against the wall clock. Replays use the publication's
observation time. Last-known queues retain the failure and advance its age as the
reading ages. The inspector JSON includes the timestamp and every full test ID.

Replay `Tests/Fixtures/lockkeeper/after-red.json` in the Queues destination to see
batch-1 at 10 seconds, `Tests/first`, `Tests/second` and the rejected `slice/first`.

# The prose lane says what it is doing — S-81

The Queues destination shows a non-idle prose lane next to the current batch.
The label is localized and the state and branch use Lockkeeper's exact words.
An unfamiliar state is neutral. If the publication supplies no branch, the line
shows only the state. An idle or absent lane adds no line.

The batch has first claim on its branches. The prose lane then claims its branch,
leaving the waiting, held and remaining rows to show each other branch once.
Waiting positions still use the indexes Lockkeeper published. The inspector
export and last-known snapshot retain the original lane and membership.

Replay `Tests/Fixtures/lockkeeper/prose-landing.json` in the Queues destination.
The derived fixture shows batch-1 gating while the prose lane lands
`slice/notes`. The gating fixture shows the same batch with an idle prose lane.

# A runner names the build slot its gate holds — S-82

The overview joins a held build-lease place to a gating batch when the holder's
`lockkeeper <key> <batch-id>` label exactly names one current runner and its
current batch. Last-known reads, duplicate keys and a different batch give no
label tie. The landing-gate tile uses the runner's display title when the label
ties, then keeps the existing process-ID fallback. Numbered places keep their
pool and ordinal.

The batch line names its joined places and the queue inspector export lists
their raw IDs in `heldPlaces`. The place's hover, sidebar and resource export
also keep the raw ID. Replay `pools-lockkeeper.json` with
`lockkeeper/gating.json` on the dark overview to see Build slots · 3 and
Gate · example beside batch-1.

# An authenticated Mac window shows one Studio slot — S-83

`--monitor-remote <absolute trust file> --monitor-port <port>` opens the Mac's remote mode. It is
its own launch (`ControlLaunch`): no local option is taken beside it, so it builds no XPC
connection or isolated service, and a Studio it cannot read shows as unreachable, refused, not
the configured Studio, incompatible or unreadable, with its slots unknown. It never falls back to
this Mac's readings. The window names the configured Studio and the start of its identifier, and
draws the published numbered slots with the local `SlotTile`. No published pool reads as unknown,
and a pool that is not current offers no free place.

The service side is `MonitorPublisher` and `MonitorListener`. A viewer sends one framed `read`
naming the protocol version, the Studio, the viewer and its credential. The responder checks
version, request, authorization and then Studio. It reads only `ControlServiceHost.publishedReading()`,
which attaches no client and starts or refreshes nothing. The reply carries the Studio's identity,
generation, revision and the numbered pool's places with state, holder label and age. At most 32
places are sent. A label naming a path is withheld, and nothing else of the pool report crosses.
The listener is disabled unless configured and binds loopback only. Real enrollment is S-84's,
and reconnect and last-known marking are S-85's.

Test trust is a file the caller supplies: `{"studio":{"id","name"},"viewer","credential"}`. The
service keeps only the credential's SHA-256. No fixture holds one. To capture the remote window:

```sh
scripts/run-control.sh --monitor-loopback <abs>/Tests/Fixtures/pools-one-slot.json --capture <abs out.png>
```

The launcher approves one viewer into a fresh private Studio store (S-84) and uses its enrollment
as the trust. It starts this build as `--monitor-serve` over that store, `studio-full.json` and the named pools report, waits for its port, and
captures the viewer through loopback inside the UI gate and one lease. It prints the trust's Studio
name and identifier prefix, then a JSON summary of each drawn tile, for comparison with the pools
report. `--appearance light` draws light; dark is the default.

# A Studio owner can remove a viewer's access — S-84

Viewers are approved on the Studio by its owner, apart from Workers. `--monitor-viewers <abs store> approve <name>
--enrollment <abs> [--studio-name <name>]` mints a credential (`signalbox-viewer-v1.` and 32 random bytes), keeps only
its SHA-256 in the Studio's viewer store (`MonitorViewerRegistry`, owner-only JSON, which also names the Studio's
identity, made at the first approval) and writes the credential once into the owner-only enrollment file.
`… revoke <viewer>` removes the grant and `… list` lists the grants; each prints a JSON summary with no credential or
digest. `--monitor-serve` now takes that store: `MonitorViewerAuthority` reads it for every request, so a revoked
viewer's next read is refused with the service still running. A credential without the viewer role, a store for
another Studio, and a missing or unreadable store admit nobody; an unreadable store is never replaced.

The viewer side is `MonitorSetupModel`. The public half of each configured Studio (identity, the endpoint the viewer
chose, viewer identifier) is `studios.json`; the credential goes only into the Keychain as a generic password under
the Studio's identifier. An offered enrollment shows its Studio and waits for an explicit trust; no endpoint keeps it
in setup. An endpoint that now presents another Studio identity is shown as changed, beside the one trusted before,
and replaces it only when trusted again; reading never re-trusts. A Keychain refusal, a missing credential and an
unreadable store are each a named, actionable state. The remote window offers setup from its header and explains a
refusal. `--monitor-viewer <abs store> [--enrollment <abs> --endpoint <host:port> [--confirm]] [--select <studio>]`
opens the viewer with an isolated store: its Keychain is `viewer.keychain-db` in that folder, never the login
Keychain. With `--capture` it draws the setup, or one reading of the selected Studio.

```sh
scripts/run-control.sh --monitor-revocation <abs>/Tests/Fixtures/pools-one-slot.json --capture-dir <abs folder>
```

Inside the UI gate and one lease, the launcher approves one viewer into a temporary Studio store, serves it, and
leaves a picture and its JSON words in the folder for each step: the enrollment offered in setup, the Studio
trusted, the slot read by a fresh launch, the owner's revocation, and the refused read after it. S-85 owns recovery
from transient failure and S-91 real signed identity storage.

# A Mac viewer keeps the Studio reading through a lost connection — S-85

The remote window's one refresh session recovers through `MonitorRecovery` (`Apps/Control/Monitoring/MonitorClient.swift`),
on an injected monotonic clock. Every read takes a ticket, and a reply is taken only when no later ticket's reply has been,
so a late reply never overwrites a newer one. A whole snapshot replaces what is held. Within one service life a lower
revision is dropped, and a new service life retires the old one, whose replies are never taken again.

A temporary failure (unreachable, or a reply it cannot read) keeps the held snapshot. The window shows it last known with
its numbered pool's own age, counted from the Studio's age at receipt, and nothing in it free. With nothing held it is
unavailable. The next read waits 4 s, then 8, 16 and at most 30, and the 2 s interval returns with the next snapshot. A
refusal, a reply from another Studio identity or an incompatible protocol stops reading altogether and hides what was
held. The window says that retrying has stopped until the Studio is trusted again, which builds a new session. Recovery
has no endpoint of its own: the client's transport is all it reads, so nothing local is ever shown in its place.

`--monitor-remote … --capture-frames <n>` draws `n` frames of one recovering session. It draws one frame per line read
from standard input, each to the next inherited descriptor from 3, and writes each frame's words to standard output.

```sh
scripts/run-control.sh --monitor-recovery <abs>/Tests/Fixtures/pools-sim-waiting.json --capture-dir <abs folder>
```

Inside the UI gate and one lease, the launcher approves one viewer and serves its Studio over loopback. It writes four
frames of the same Studio name and their words (`frames.jsonl`) to the folder. `1-current` reads the Studio. The
launcher then stops the service, and `2-last-known` keeps that reading, last known with its age. It serves the same
Studio again on the same port as a new service life, and `3-reconnected` shows the fresh whole snapshot. The owner then
revokes the viewer, and `4-refused` shows the terminal refusal, with no reading retained and retrying stopped. S-86 owns
the meter and S-89 the iPad's lifecycle.

# A remote job opens its Studio-recorded result — S-87

The viewer projection now carries the Studio's jobs. Each is a row the Studio's own job inspector shows (S-03), sent
with its allowlisted identifiers only: a stable key (a shortened SHA-256 of the qualified identity), the host's identifier
prefix, provenance, repository, run, branch, commits, candidate tree, stage, up to four held slots and four work items.
A label, detail, branch or title naming a path is withheld whole. At most 12 jobs are sent and the rest are counted.

A job joins a result only by its run identifier and candidate tree together, both exact. The results are
`ControlServiceHost`'s record of each gate `returnUnit` gave back in this service life (S-11's verdict, its partitions
and its issue codes, `RecordedResult`), at most 32. A result for the run that names another candidate is
`mismatched`, a run with none is `missing`, and a job with no run identity is `unknown`. A result recorded for another
run is never offered, even for the same candidate tree. Only a `linked` result sends its summary: the Studio verifier's
verdict, then each host's share apart from it (the Studio's residual partitions and the other Mac's), each with its own
partitions covered, counts and state, and up to four issue codes. No path, raw log or issue detail crosses. Before the
Studio has been read, the jobs are unknown.

The Mac window lists the jobs below the slots. Selecting one opens `MonitorJobDetail` beside the list: the job drawn by
the inspector's own row, then the result named as the configured Studio's, its verdict, the gate detail's four claims and
the two shares. Tests passed is shown only for a complete verdict with every share covered, so a partial return stays
incomplete. A gate pass, a landing and an acceptance are never established here. A missing, mismatched or unknown result
shows no claim. A selected job the Studio no longer publishes says so and opens nothing else. A kept reading (S-85) keeps
the jobs, marked last known. The list and detail are SwiftUI only and also compile for the iPad, whose screens are S-90's.

`--monitor-remote … --capture <abs> --select-job <key>` draws one capture with that job open and adds its words to the
summary. `--monitor-serve … --results-snapshot <abs>` publishes a JSON list of `RecordedResult` in place of the isolated
service's own recorded results, which are none.

```sh
scripts/run-control.sh --monitor-jobs <abs>/Tests/Fixtures/monitor-results.json --capture-dir <abs folder>
```

Inside the UI gate and one lease, the launcher approves one viewer and serves `studio-jobs.json` (four registered runs)
with that results file over loopback. It writes the list (`1-jobs`) and each job opened (`2-run-…` to `5-run-…`, named by
the run's last group) as a picture and its words. The fixture has one linked run, complete on both hosts, one mismatched and one
missing run. The missing run's candidate tree also appears in an earlier run's valid result. The last run is linked,
but the other Mac's share never came back whole. A live service has no recorded results until a pilot gate returns
through it, so its jobs read as missing. Real hosts are S-91's.

# The selected Studio fills the Mac viewer — S-128

The remote window is now the Studio's own board (`StudioCard` and, in Compact, `CompactMeter`), drawn from the reading
alone through `CardContent.viewer`. The headline and numbered row, the waiting line, the "Other resources" meters, the
merge queues and runners, the place sheet and the Compact / Expand command are the local board's code, so where the data
is the same the pictures are the same. A `BoardViewer` environment value swaps three things: the header names the Studio
read (Live, Connecting, Offline or setup), the host block is that Studio with the way to its jobs and their recorded
results (S-87, opened in place of the board with a way back) and to setup, and the machines section said it is not sent
to viewers yet, until S-130. History stayed absent until S-129.

The snapshot gains optional fields, so an older peer still reads every base field and a newer one reads an older peer:
each pool's `poolClass`, `held`, `origin` (in the wire's own closed words), `waiting` and `waitersRecorded`; `pools`, every
other pool of places summarised like the numbered one (at most eight, `truncated` beyond that); a ticket's `label`; and a
place's `job`, the opaque key of the one job that holds it, sent only for a join the Studio verified now (pools and jobs
read now, one current job naming the place, the job published). A landing-gate place crosses as the pool's nth gate place
(`slot-gate-<n>`), because its own id carries a process number. A reply that would pass the 256 KiB limit drops the other
pools (`withheld`) and the links and keeps the base. The viewer says the other resources are unknown when no `pools` came
(an older Studio, or withheld) and partial when they were cut; it never shows them as none. No process, path, ticket
name, owner or local action crosses, and the place sheet offers no action.

A lost connection keeps the whole board as last known with its age: every pool last known, no waiting count, no link. A
refusal or another Studio leaves no reading, so the selection, the details and the menu-bar meter clear. One
`MonitorModel` still reads for the app; closing the window leaves it running.

```sh
scripts/run-control.sh --monitor-loopback <abs>/Tests/Fixtures/pools-full.json \
  --runner-snapshot <abs>/Tests/Fixtures/lockkeeper/mixed.json --capture <abs out.png> \
  [--appearance light|dark] [--capture-size <W>x<H>] [--capture-layout compact] [--select <pool:place>]
```

Compare it with the local replay at the same size (`--observe-snapshot studio-full.json --pools-snapshot pools-full.json
--runner-snapshot lockkeeper/mixed.json --destination overview`). `MonitorQueueTests` holds the two equal at 1024 × 768,
at the window's first size and in Compact, row band by row band.

# Studio activity on the Mac viewer — S-129

The snapshot gains an optional `history`: the numbered pool's day as the Studio kept it (`HoldHistory`), projected by
`MonitorPublisher.history` from the export `ControlServiceHost.publishedReading()` takes at the instant of the reading. Each
place, by its position in the row, sends only its observed spans, each a state (`held`, `unconfirmed` or `idle`) and two
whole-millisecond offsets before that instant, which every place shares. No holder, process, path, place name or clock
crosses, and `HoldHistory.Export` is never encoded on the wire. Two touching spans of one state, which differed only by
holder, are one. Unknown spans are not sent: whatever no span covers is unknown, so a gap reaches the viewer as a gap. A
snapshot carries at most `MonitorWire.mostHistorySpans` (1,536) spans, shared equally among at most 32 places; a place over
its share keeps its latest and its older time reads unknown (`truncated`). A reply still over 256 KiB once the S-128
additions are withheld withholds the history too (`withheld`). Reading it records, writes and drops nothing.

`MonitorHistory.export(pool:)` rebuilds the export the local chart reads, so `CardContent.viewer` hands the board the same
`ActivitySection`: the same figures, steps, lanes, gaps and cursor readings in every range and in both modes. No history (an
older Studio, a withheld one, or none kept) draws no chart and no idle line; a history with no covered time says "No history
yet" on both boards. A kept reading moves the spans back by the time since, which is unknown; a new service life replaces
the history whole; a refusal or another Studio leaves none. The viewer stores nothing between readings.

```sh
scripts/run-control.sh --monitor-loopback <abs>/Tests/Fixtures/pools-full.json \
  --history-replay <abs>/Tests/Fixtures/history-day.jsonl --capture <abs out.png> [--appearance light|dark] [--capture-size <W>x<H>]
scripts/run-control.sh --history-replay <abs>/Tests/Fixtures/history-day.jsonl --capture <abs out.png> [--capture-size <W>x<H>]
```

With `--history-replay`, `--monitor-serve` publishes the replay's day and its last pools reading, with no queues, as the
local replay reads none. The two captures differ only in the header's name, the host block and the machines column; the
time axis labels can move by a pixel between two captures taken seconds apart. `HistoryStripTests` holds the two charts
equal pixel for pixel at 1, 6 and 24 hours, Total and By slot, with the clock fixed.

# The Studio's machines on the Mac viewer — S-130

The snapshot gains an optional `machines`: the Studio's devices beneath it and the Workers its link shows, each Worker with
the share its own link carries. `ControlServiceHost.publishedReading()` hands `MonitorPublisher.machines` the devices it last
read, aged as its own board ages them (`ServiceSnapshot.presented`), and the link it last published (`lastLink`), so a read
reads neither again; the first observation publishes the link once so the first viewer read finds its Workers. Each machine
crosses under an opaque key, its kind and a shortened SHA-256 of its identity, so no UDID, installation or fingerprint is
sent, and the same machine keeps its key from reading to reading. A device carries its parent (`studio`), its board name
(`MachineRows.names`, so two devices of one name keep the Studio's own distinction), its state words, its claim's holder
label and age, and how many runs wait; a Worker its report's words and its name, which is its host until the protocol
carries a display name. A share is its Worker's key, phase, project, kind and age, sent only for a Worker that is sent. No
pairing row, request, code, event, endpoint, port, run, partition, generation, process or path crosses. At most 16 devices
and 8 Workers are sent, each list and word bounded (`truncated` beyond that); a reply still over 256 KiB once the S-128 and
S-129 additions are withheld withholds the machines too (`withheld`), last, before the base reading.

The viewer's "Machines & devices" is the local board's `MachinesView`, read only: `MonitorMachines` rebuilds the Studio's
track with its devices on the branch and each Worker's track with its share, so where the data is the same the two
sections are the same picture. A row opens its detail to read, with no Diagnostics and no way to this Mac's link. A share
whose Worker was not sent, a device hung from anything but the Studio, a ready Worker with no share and a Worker whose link
is not `linked` draw no work. A kept reading marks every row last known: the devices' source is old and no device is
attached, ready or free; each Worker is stale with what it last said; every age grows from its own. A refusal or another
Studio draws no row. An older Studio still gets the line that says its machines are not sent; a withheld section says
the reading was too large, and a cut one that some machines are not shown.

```sh
scripts/run-control.sh --monitor-loopback <abs>/Tests/Fixtures/pools-full.json \
  --devices-snapshot <abs>/Tests/Fixtures/devices-blocked.json --link-snapshot <abs>/Tests/Fixtures/link-tracks.json \
  --capture <abs out.png> [--appearance light|dark] [--capture-size <W>x<H>]
scripts/run-control.sh --observe-snapshot <abs>/Tests/Fixtures/studio-full.json --pools-snapshot <abs>/Tests/Fixtures/pools-full.json \
  --devices-snapshot <abs>/Tests/Fixtures/devices-blocked.json --link-snapshot <abs>/Tests/Fixtures/link-tracks.json \
  --destination overview --capture <abs out.png> [--capture-size <W>x<H>]
```

`--link-snapshot` is a recorded `LinkSnapshot` (`RecordedLink`), read on every link read; one that cannot be read is a
stopped link with no Worker. `link-tracks.json` is S-124's two Workers: one busy with a granted share of moon-cola's unit
tests, one ready with none. `MachineTrackTests` holds the two sections equal pixel for pixel in dark and light, and the
viewer's read-only panels to the Studio's facts.

# An iPad reads the Studio in a native dashboard — S-89

`SignalboxControlPad` is the iPad app (scheme `SignalboxControlPad`, iPadOS 17, iPad only, bundle identifier
`com.signalbox.control`, team-signed with the Mac app's team). It shares the Mac's identifier on purpose: local-network
permission and the Keychain item belong to an app identity, and one stable, team-signed identity is what survives a
reinstall. The two products never meet on one device. Its tests are `SignalboxControlPadTests`
(`com.signalbox.control.pad.tests`), hosted in the iPad app.

The iPad compiles only the platform-neutral part of Control: the monitor client, recovery and reading
(`MonitorClient.swift`, `MonitorReading.swift`, `MonitorPublisher.swift`), the S-84 setup model and view
(`MonitorCredentials.swift`, `MonitorSetupView.swift`, `MonitorAuthorization.swift`), and the tiles with their palette,
type scale and pool words. The local service, observation, XPC, ServiceManagement, the Worker link and the Mac window
stay out of its target. Where a shared file holds Mac code, that code sits behind `#if os(macOS)`: the AppKit
pasteboard, Finder reveal and worktree roots in `SlotTile.swift`, the named colours and fonts in `Palette.swift` and
`TypeScale.swift`, the file-based Keychain, the card's queue and pool views, the Mac capture and the key monitor. To keep
the closure small, `MonitorModel` and `MonitorTestTrust` now live beside the client, `FreshnessContract` and
`SystemMonotonicClock` in `FreshnessContract.swift`, and `Hairline` in `Palette.swift`. The client frames its exchange
with its own `MonitorFrame`, which a Mac test holds byte for byte equal to `LinkWire`.

The dashboard (`Apps/Control/iPad/PadDashboard.swift`) names the trusted Studio and the start of its identifier, says
the connection's state, and draws the published numbered slots with the Mac's tiles. VoiceOver reads the header as one
element, and each tile by its slot and holder. At 600 points and wider it is regular: the Studio and its state on one
line, tiles at least two tile widths. Narrower (slide over, a narrow split) it stacks them. Text is the type scale, so
it grows with the iPad's text size and wraps. One `MonitorModel` reads. A return to the foreground resumes it with a
fresh read and is still the only loop. The background stops it, and an inactive moment leaves it running. A refused
viewer stays refused because recovery has stopped and reads nothing. Setup is the shared setup view over the S-84
model. Its configuration is in the app's Application Support, its credential in the iPad's Keychain, and an enrollment
file comes through the document picker.

Launch arguments: `--monitor-fixture current|lastKnown|refused` draws the dashboard over an in-process fixture Studio and
says it is presentation data. `--enrollment <file> [--endpoint <host:port>] [--confirm]` offers an enrollment (a relative
file is in the app's Documents), trusted only with `--confirm`. With neither, setup is restored.

`PadDashboardTests` covers the authenticated Studio at regular and narrow widths with its spoken labels, foreground and
background lifecycle with one loop, a refused viewer through every return, setup's select and trust through the
credential seam and on relaunch, the launch routes, the largest text size, and every drawn key in en, es, de, fr and ja.
With `TEST_RUNNER_SIGNALBOX_PAD_CAPTURES=<abs folder>` it writes the regular and narrow captures there.

**iPad compile and link.** The pinned Core revision `c2fa3b2bc36b20e4642f4ca8d80d3a4ad898f10b` builds unchanged for
the iPad app and its hosted tests. Its manifest declares only `.macOS(.v14)`, and SwiftPM gives an undeclared platform
its default minimum, below iPadOS 17. No Core change or handoff was needed. A Mac build proves nothing here, so the gate
for this slice also builds and tests `SignalboxControlPad` on an iPad simulator. The physical iPad route is S-91.

# The iPad draws the Studio's own board — S-131

The iPad no longer has a dashboard of its own. `PadBoard` (`Apps/Control/iPad/PadDashboard.swift`) draws the very board the
Mac's viewer draws (`MacMonitorView` over `StudioCard`, S-128 to S-130) from the same reading: six places across, the
waiting line apart from them, the Studio's activity, "Other resources", "Machines & devices" with the devices nested under the
Studio and each Worker's share, the merge queues, and the host block with "Jobs and results" and "Viewer setup". To compile
it for iOS the board's files joined the iPad target (`StudioCard`, `WindowLayout`, `InspectorView`, `MachineTracks`,
`StudioModel`, `PhysicalDeviceRows`, `InfoNotes`, `MacMonitorView`, `WorkerCard`), with everything that is the Mac's alone
behind `#if os(macOS)`: AppKit, the compact meter and window, the header's Compact, the link, pairing, Workers, transfer,
partition and gate panels, `CardContent`'s service fields and `StudioModel`, the Mac viewer's window and capture, and Copy a
process number / Reveal a worktree (an iPad offers neither, not even disabled). `SourceAge` moved to
`FreshnessContract.swift`; `WorkerCardRow` and `WorkerAssignment` moved to `Services/ControlService/WorkerValues.swift`, so
the iPad draws a Worker's row with the Studio's types and runs no link (`LinkSnapshot` is `Never` there).

The board is laid out for its space (`PadBoardMode`): a wide board (1024 points and up) at an ordinary text size is the Mac
window's two-column board, at least as tall as the screen; narrower, or at an accessibility size, it is the compact column.
Either way it stands in a scroll view and is as tall as it draws (`boardGrows`), so a busy Studio's merge queues, under the
first 768 points, are a scroll away and never cut. Under `boardGrows` the shared sections fall back, through `ViewThatFits`,
to a stacked form wherever their one line does not fit a 375-point window or accessibility3: the header, the slots headline,
the activity heading (its time labels thin out, and the chart's own labels stop at xxxLarge), the section headings
(`SectionHeading`), the meters, the machine rows, the host block's rows, and a board tile alone on its line. A Mac window
never sets `boardGrows`, so its board is the one line it was. A pushed place page wraps its facts and history the same way.
The board's own header names the Studio, so the stack's bar is hidden over it. A touch, VoiceOver's activate and a hardware keyboard's arrows and Escape (`onKeyPress` in `slotKeys`) set the one
selection. `PadNavigation` holds what is open and `PadNavigator` lays it out by width (`PadWidth`, 600 points): regular draws
a place's details as the board's sheet over the screen (`boardHostsDetails`, so the card draws none of its own) and the
jobs in place of the board, as on the Mac; narrow pushes a place's details (`InspectorPresentation.page`), the jobs list and a
job's result on the native stack, with its own way back. A width change keeps what is open. Closing a place, by Close, the
dimmed board, Escape or back, returns VoiceOver (`placeFocus` on the tile) and the keyboard (`.pools`) to that place. A
machine's row and the chart open their read-only popovers, sheets at compact width. The fixture route's header says
"Fixture preview" where a live Studio says "Live". Two `board.pad.*` strings replace S-90's seven `pad.*` strings.

`PadFixture` is now the approved prototype's busy board: four of six places held, two jobs linked, the other pools, six hours
of activity with a fifteen-minute stretch nobody observed, the Studio's iPad and one Worker, and one runner. `PadCapture`
draws the board at a size (`board`), a pushed page (`page`) or one part (`part`), with the chart's "Now" fixed in UTC.
`PadDashboardTests` covers the landscape board's sections and an older Studio's honest lines, the shared selection and its
return, a chart gap, a device, a Worker and a job, 375 points at accessibility3, the lifecycle, refusal and last known, no Mac
command, and `board.pad.*` with the jobs plural in five languages. With `TEST_RUNNER_SIGNALBOX_PAD_CAPTURES=<abs folder>`
it writes each capture dark and light.

# The Studio owner starts one pilot gate through the running service — S-108

`PilotRunner` (`Services/ControlService/PilotRun.swift`) is the running service's caller for the S-92 to S-98
paths. `--link live` starts it beside the live link and it looks every five seconds for one request:
`request.json` in the same private `pilot/` directory as the S-98 `authority.json`, read under the same rules
(this user's, no group or other access, no ACL, no link, one hard link, at most 4 MiB). S-109 writes it. Its
version is `api: signalbox-pilot-request-v1`; it names the verifier run, repository, candidate commit and tree,
Worker installation, plan and its one configuration, bundle names, the whole expected test list, the carve (its whole suites, B-19), the
Studio share's manifest, the Worker's execution owner, simulator place (an uppercase UUID, as an admission binding takes it) and admission source, the
verifier's log and metadata directories, the evidence root and a Unix-second `deadline`. Neither it nor `candidate.json` names
the Worker's admission generation, which the Worker draws at random when its service starts and publishes nowhere (B-17):
`PinnedAdmission` takes it from the first reply Core accepts as the answer to the attempt's request in flight (same binding,
source, `inReplyTo`, request sequence and action) and holds it for the attempt, so a reply from any other generation is refused. Every path is absolute,
canonical and reached without a link. A viewer, peer or Worker supplies none of it; dispatch and return stay
in-process calls, never XPC commands.

Before anything leaves this Mac the runner refuses unless the S-98 pilot names exactly this repository, Worker and
tree, and the verifier's own files match the request: `run-envelope.json` (this listener's controller and the run,
candidate and plan, either unscoped or scoped to the plan's one configuration and the carve, as claude-config
S-110's exporting intake run is), `intake.json` (its registration digest and owner), `prepared-product-reference.json`
(`verifier-prepared-product-v1`, the carve's manifest and digests, `fullGateProof: false`),
`prepared-remote-evidence.json` and the owner's `intake-plan.json` (same run, evidence root, carved suites, both
manifest digests, both executors and a private authority root). Then it waits for the Worker's report, checks the
exported `prepared-v1/` against it, sets it as the prepared product, waits for readiness, and calls `dispatchUnit`.

It waits for the Worker's raw evidence, then for `intake-residual.json`, read only once it is linked into place
(one hard link). Its nonce, registration, run, residual partition, generation, manifest digest, plan,
configuration, candidate, skipped suites, executor (the verifier's machine and process) and both digests are
checked against the request, the registration and the bytes of `intake-residual.sbxr` and `intake-residual.log`;
a missing file is a partial hand-back. The Studio's share is entered as a local attempt that is already over: the
verifier ran it, nothing runs here, and its stage verdict is applied to the expected tests (claimed counts the
verifier echoes and never uses). `returnUnit` then publishes to the run's intake challenge. The grant, the
verifier process and the deadline are rechecked on every wait and again at publication. A revoked grant drains
the run and publishes `{"current":false}` so the verifier stops waiting; an expiry, a Worker that ends without
evidence or a mismatched hand-back returns nothing. `StudioIntake` now accepts the exporting run's scoped envelope.

The outcome is `result.json` beside the request, replaced atomically and private: `refused`, `returned`, `failed`,
`incomplete` or `recovered`, with the reason, the request's SHA-256, the run, the verdict and hand-off words and
issue codes. A product the sender refuses is `productRefused` with the sender's reason and declared path as its one
issue (`tooLarge at <path>`, B-23); a host that refuses the order is `dispatchRefused` with the host's words. It is
written once per exact request, so the same file is never carried twice. The attempt journal
is `attempts-<run>.jsonl` there too: a restart that finds it takes the request to `recoverUnit` and reports the
held attempts as `recovered`; it never dispatches the request again. Nothing here installs, restarts or pairs a
service, writes S-12's evidence or an acceptance, takes a lease or runs a test.

`PilotRunTests` proves it with isolated directories, the loopback Worker and verifier files in the intake's
shapes: refusals for another tree, no grant, another Worker, a shared or linked request, a mismatched challenge,
registration, product reference or plan, an expired deadline and an invalid request, none of which prepares or
journals anything; the hand-back read only when complete and bound; and one granted request carried to a return,
a Worker failure returned as a failure, a mismatched hand-back, a revoked grant and an expiry that return nothing,
and a restart that recovers without a second dispatch.

# The pilot carries only a product its verifier bound after export — S-113

D-50 changed what the verifier's files say, and `PilotVerifierRun.read` now reads the claude-config S-116 contract
(`55a2393`). The intake plan is fixed before the build, so the carve's `request.required[].manifest_sha256` must be
JSON `null` and the Studio share's must be named; a plan naming the carve's digest is `planMismatch`, as the
verifier itself refuses it. Only the run scoped to the plan's one configuration and the carve exports, so an
unscoped `run-envelope.json` is now `registrationMismatch`.

After the reference, the runner reads `logs/intake-binding.json` (at most 64 KiB, one hard link; absent or still
being linked means the export is not finished, `verifierUnreadable`). It holds exactly `api`
(`verifier-intake-v1`), `kind` (`export-binding`), `nonce` (the challenge's), `registration_sha256` (of
`run-envelope.json`), `run_id` (lowercase), `plan_sha256` (of the plan bytes read), `partition_id` (the carve),
`generation` (the plan's carved item, a whole number), `manifest_sha256` (the reference's, recomputed),
`reference` (`prepared-product-reference.json`) and `reference_sha256` (of the reference bytes read). Any
difference or extra key is `bindingMismatch`, before anything is prepared for or offered to a Worker.
`StudioIntake` then compares the returned request with the plan bound with exactly that digest in place of its
null, which is what the verifier's `finish` requires; the plan's own bytes never change.

`PilotRunTests` adds a plan naming the carve's digest, an unscoped run, an absent and a mismatched binding (none
reaches a Worker), each binding field, a boolean generation, an extra key, a binding mid-link and one over 64 KiB,
and a valid binding whose bound plan differs from the plan only by the exported digest.

# One owner prepares the pilot candidate for both Macs — S-109

`PilotPreparation` is the Studio owner's two-step entry point, `--pilot stage --metadata <dir>` and
`--pilot publish --metadata <dir> --logs <dir>` on the app binary, which exits before any window, service or
link starts. It works only in private, owner-only directories named without a link (Foundation's `/var` aside)
and prints a JSON report with the outcome and counts, never a path, identity, credential or grant.

`stage` reads the owner's `candidate.json` (`signalbox-pilot-candidate-v1`) and refuses a candidate that is not
exactly one plan: duplicate or doubly owned tests, a carved suite or bundle with no test, every test carved, a
bundle carved whole (the verifier's residual must cover every bundle), other than one configuration, an unsafe
selector, a lifetime outside 60 seconds to 24 hours, a grant that does not name the repository, Worker and tree,
or a checkout that is not clean at the named commit and tree. It derives the run, the carve
(`unit-remote`), the Studio's residual, the controller identity from the service's identifier record and the
deadline, then writes each file once: `intake-plan.json` built by `ResultCollector` exactly as the return will
build it, less results and with the carve's digest `null`; `run-metadata.json` locking that plan's SHA-256 and
scoping the run to the configuration and the carve; `export-declaration.json` with `"signatures": {}`; and
`pilot-staging.json`.

`publish` rechecks the staged files, deadline, grant, checkout and controller, then builds the request and reads
the verifier's run with `PilotVerifierRun.read`, the service's own reader. Only then it writes
`worker-permission.json` (Worker S-45, the bound digest, attempt 1) and `request.json`. A waiting request for the
same tree is `live` and stays; one for another tree or past its deadline gets a `revoked` outcome unless the
service has journaled it (`carrying`); every earlier request and outcome is kept under `retained/`.
`PilotRunner.grant(_:policy:)` is the runner's grant check, now callable without a running service.

`PilotPreparationTests` covers the matching files, request and permission, the bounded deadline, each candidate
refusal, each publish refusal (unbound, rebased, edited plan or metadata, published twice, restarted service,
unstaged, restaged, absent logs), live, staged-before-published, rebase, carrying, expired, finished and
unreadable earlier requests, the viewer's routes and unsafe directories, the printed report, a malformed command,
and Git on a scratch checkout. Nothing here runs a live verifier, a Moon Cola candidate or the MacBook.

# The Mac menu bar follows the selected Studio — S-86

`MenuBarFeed` (`Apps/Control/MenuBarMeter.swift`) holds the one source the menu-bar meter reads: the local service's
`ServiceModel` (S-54), the remote mode's `MonitorModel`, or a viewer's `MonitorViewerSession`, whose model changes with the
Studio its setup selects. `SignalboxControlApp.init` selects the launch's source last, and selecting starts that source's
loop unless one runs. The remote session is therefore the app's, as the local one has been since S-54: the remote window
and the meter read one session, the window's own `start()` on appearing changes nothing, and closing the window stops
nothing. Selecting another source ends a remote session the meter leaves, so a local and a remote reading never run
together, and the reading switches at once with nothing of the old source drawn.

A remote reading draws one segment per published slot of a numbered pool the Studio read now, in the Studio's order, with
the local meter's shapes. No reading, a kept (last known) reading, a refusal, a reply about another Studio, a pool not
current or a slot in a word this app does not know is the one "?" mark. It is spoken, and its menu's first line says,
"Meter Studio (remote Studio): 5 of 6 build slots held", then the connection's state whenever it is not connected, such as
"Last known · reconnecting" or "This viewer is not authorized". Local data is spoken as S-54 speaks it, with no Studio's
name. A viewer with no Studio ready is the mark, spoken as unknown with the setup's title. The notices (S-73) stay the
local service's. One string was added (`menubar.remote.spoken`, five languages).

The item is inserted for a remote or viewer run that opens its window (`showsMeter(_: ControlLaunch)`), never for their
captures, the monitor service or the owner's viewer commands, and never in the app-hosted test run.
`--monitor-remote … --capture <abs> --capture-format menubar-png` draws the meter from one read on a light and a dark bar,
as the local capture does, and writes its words (source, Studio, state, segments, spoken) to standard output.

```sh
scripts/run-control.sh --monitor-loopback <abs>/Tests/Fixtures/pools-partial.json --capture <abs out.png> --capture-format menubar-png
```

Not done here: the physical MacBook (S-91), and Greg's look at the item in a real menu bar.

# The window opens on the Studio board — S-115

`Destination.initial` (`Apps/Control/QueuesView.swift`) is the board (`overview`) for every window that names no view, whatever
the reading holds: a running Worker link, its pairing requests and a listener that could not bind no longer put the link panel
in front. Before the first successful read, and while a reconnect has dropped the reading, the board says its places are not
observed rather than showing another panel; a pool read now that holds nothing shows its free places. A launch that names its
view still gets it (`--destination`, replays), and `queues` still opens the board.

The link's setup is one selection away. A card that carries a link draws Machines under the host on the board
(`MachinesEntry`, `Apps/Control/StudioCard.swift`): one row for the Worker link that says, at its trailing edge, how many
pairing requests wait for approval, `Setup needed` for a listener in `setup`, or else the listener's own words. Selecting it
picks the new `machines` destination, which is the existing `LinkPanel` beside the host with a Back button (also Escape) that
picks the board again. The window passes its `pick` to both through the `pickView` environment value; neither touches the
service, the model's one loop or the link. A link update or a reconnect leaves the picked view and the selected place as they
were; `machines` with no link in the reading shows the board until the link is read again.

`--destination machines` joins the capture regions, and a `--link-state <abs file> --capture <out>` render now takes a
destination and is drawn as the window opens: the board by default, the link's setup with `--destination machines`.
Six strings were added (`board.machines`, `.link`, `.setup`, `.requests` with plural forms, `.open`, `.back`; five languages).

```sh
scripts/run-control.sh --link-state <abs state file> --observe-snapshot <abs>/Tests/Fixtures/studio-full.json \
  --pools-snapshot <abs>/Tests/Fixtures/pools-full.json --capture <abs out.png> --capture-size 1024x768 --appearance dark
# the same with --destination machines draws the link's setup
```

Not done here: the board's restyle (S-116 onwards), a selectable track per machine (S-125), and Greg's look at the real window.

# A Worker's current assignment on its row — S-124

`LinkSnapshot.assignments` (`Services/ControlService/ServiceMain.swift`) carries each approved Worker's current share of a
Studio run, read through the existing service publication path: `LiveLink.snapshot()` asks `LinkSessions.assignments()`
(`Services/ControlService/LinkSession.swift`), which reads on the listener's own queue and returns one `WorkerAssignment` for
each link it still holds, heard from within its silence limit, whose unit's attempt is owned by that link's machine. The phase
comes from `PartitionDispatcher.activity(of:)` (`PartitionDispatch.swift`): waiting admission, granted, returning evidence
(`.started` is observed at the evidence offer, so it never dates test execution) and completed once a result was collected.
The age counts from Core's `assignedAtNanoseconds` on this Mac's monotonic clock and is labelled as the assignment's age. The
read takes no tick and writes no journal line; an attempt past its authorization, superseded by a newer generation, ended
without a result, or asked about by another owner gives none. An older service, an old state file (`LinkExport.presented`
blanks them) and a stopped link carry none.

On the board each linked Worker is a row in "Machines & devices" under the Studio's devices, at the Studio's level
(`MachineRows.worker`, `MachinesView.workers`): the laptop symbol, its host, a rail that is one solid segment only for a
verified current assignment (`MachineTrack.current`: the link reads linked and the card is current), the project and phase,
and the assignment's age. Otherwise the rail is the dashed unknown segment beside the Worker's own word (Ready, Busy, Setup
blocked in the attention role, or what it last read). The row opens the Worker's full track. The readiness panel's track draws
its rail the same way. Eleven `board.assignment.*` strings in five languages.

Not done here: the row's detail (S-125), remote viewers (S-130), and a look at a real paired MacBook.
