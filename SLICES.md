# Signalbox Control — Slices

These eighteen planned slices build v1.0.0 — Studio verification control. [SPEC.md](SPEC.md) wins.
All paths below are proposed: only planning docs exist. S-01 creates permanent native
fixture/test seams; S-02 makes observation live. Local endpoint construction precedes paired
acceptance, avoiding circular consumer dependencies. Every acceptance remains pending in
[ROADMAP-LINKS.md](ROADMAP-LINKS.md). No cost report/whole-scene benchmark exists and no
ordinary slice asks for timings. No install, release or upload is part of this planning cut.

---

## About this file

`/cut-slices` writes it, one milestone at a time. `/do-slice` builds one row; `/work-slices`
builds the current version's rows in order. It has no frontmatter or direct dashboard
lane. Roadmap reconciliation reads its completion records to derive parent-feature
progress; every slice still carries what the next agent cannot work out alone.

### A slice

A slice is a unit of **construction**, not of product. One roadmap feature usually becomes
several. Each slice:

- **goes through every layer the repo has** and ends in something a person can watch
  happen — never "the model, then later the view";
- **fits one session** — read the brief, write the code and its tests, verify, land. A
  slice that needs two was cut wrong; split the row;
- **leaves the app building and running** when it lands. No screen half-wired, no model
  without its store.

### The table

| Column | Holds | Rule |
|---|---|---|
| `ID` | `S-NN` | Allocated in sequence, **never reused, never renumbered**. A struck ID is done; that is the only completion marker. |
| `Slice` | A short name | `Dynamic lighting, slice 3` is a slice; `Dynamic lighting` is a feature. |
| `Done when` | What a person sees happen, or a value that comes out | **Observable.** "Lighting improved" is not a `Done when`. |
| `Depends on` | Slice IDs, open decisions (`D-NN`), and data that must exist first | A slice whose decision is open, or whose data no earlier slice creates, is not ready. `—` when none. |
| `Landed` | `YYYY-MM-DD` | Empty until struck. |

### The brief

**Every slice has one.** It is keyed by ID so it is greppable, it sits in the order of the
table, and it carries these fields in this order. 15–35 lines: **links and traps, not
copied prose** — the agent can open the spec; it cannot open the decision you made while
cutting.

| Field | Holds |
|---|---|
| **Feature** | The roadmap row this serves, as written there, and its stable `F-NN` ID in `ROADMAP-LINKS.md`. Several parent features may be named. |
| **Owns** | Files created or changed. The collision map is built from this. |
| **Context** | What the builder cannot derive: the spec section (linked), decisions already ruled, landed code to reuse rather than rebuild, the trap that has bitten here before. |
| **Tests** | One line per behaviour the slice introduces, each a test that would **fail without this slice**; the edges the design implies; the suite and test file it belongs in; any seam that does not exist yet. User-facing strings name the five locales. |
| **Demonstrate** | How a person sees the `Done when` in the shipping app — the launcher, the clicks, what appears. |
| **Out of scope** | What the next slice does instead, so this one does not sprawl into it. |

A missing test seam is **its own slice, ordered first** — never "tests to follow". A
behaviour that genuinely cannot be tested here is named under **Tests** with the reason,
not left out.

**When a slice lands** its row is struck and stays in the table, and its brief moves,
heading struck, to `docs/slices/<version>.md` — `~/.claude/scripts/archive-slices.py`,
which `/work-slices` runs at the end of every run. This file holds the table and the open
briefs; `git grep -n 'S-NN' -- SLICES.md docs/slices/` finds a brief in either.

---

## v1.0.0 — Studio verification control

The final Lane column assigns ownership under [LANES.md](LANES.md); existing prerequisites
and acceptance still govern readiness. A free lane does not make its slices eligible.

| ID | Slice | Done when | Depends on | Landed | Lane |
|---|---|---|---|---|---|
| S-01 | A fixture becomes one native Studio card | A labelled native fixture capture shows one Studio job or an explicit idle/unknown state | — | | CONTROL-INTEGRATION |
| S-02 | A live Studio observation stays read only | The native Studio row shows a supplied live job or a dated unknown source without changing lease files | S-01; signalbox-core:S-02; claude-config pure snapshot adapter contract | | CONTROL-OBSERVATION |
| S-03 | Every job retains its batch identity | A job inspector lists every supplied work item and preserves unknown or inferred provenance | S-02; signalbox-core:S-02; claude-config run-envelope adapter contract | | CONTROL-OBSERVATION |
| S-04 | Every configured pool and wait has an owner | Overview exposes numbered and reserved claims while Queues separates merge work from admission waits | S-03; signalbox-core:S-07; claude-config queue and lease snapshot contracts | | CONTROL-OBSERVATION |
| S-05 | Physical devices stay beneath their host | The Studio iPad row shows its actual claim and waiters separately from simulator capacity | S-04; claude-config physical-device pure snapshot contract | | CONTROL-OBSERVATION |
| S-06 | Closing Control leaves its service running | Reopening the UI reconnects to the same service-owned observations and jobs | S-02; signalbox-core:S-03 | | CONTROL-INTEGRATION |
| S-07 | Only paired workers reach the controller | The controller accepts a pinned supported Worker message and explains a revoked or unpaired rejection | S-06; signalbox-core:S-03 | | CONTROL-COORDINATION |
| S-08 | Worker readiness names its blocker | A worker card distinguishes ready, busy, paused, draining, stale and setup-blocked eligibility | S-07; signalbox-core:S-03; signalbox-core:S-07 | | CONTROL-COORDINATION |
| S-09 | A sender names the exact immutable product | An artifact request yields the matching package manifest or a concrete eligibility rejection | S-08; signalbox-core:S-04; claude-config artifact packaging contract | | CONTROL-COORDINATION |
| S-10 | One unit partition has a current attempt | A service job emits one assigned unit partition with its current candidate, generation and collected outcome | S-09; signalbox-core:S-05; signalbox-core:S-06; claude-config partition adapter contract | | CONTROL-COORDINATION |
| S-11 | Only the Studio verifier can finish the gate | A candidate receipt is returned to the verifier only when raw current evidence covers every required partition | S-10; signalbox-core:S-06; claude-config authoritative aggregate adapter contract | | CONTROL-COORDINATION |
| S-12 | A real unit gate uses one built product | Recorded real unit and complete local-plus-remote gate evidence bind the same product and unchanged candidate | S-11; signalbox-worker:S-08; landed claude-config pilot adapters | | CONTROL-INTEGRATION |
| S-13 | Lost authority stays fenced across restart | A late success from an expired generation is rejected while recovery names its new attempt and uncertain claims | S-11; signalbox-core:S-05 | | CONTROL-COORDINATION |
| S-14 | Simulator UI waits behind the Worker gate | A phase-two simulator UI partition stays disabled without accepted unit proof and then keeps its Worker UI ticket | S-12 accepted real unit and full-gate evidence; S-13; signalbox-core:S-04; claude-config UI adapter contract | | CONTROL-COORDINATION |
| S-15 | Each source retains its own live age | Changed healthy sources reach the native model within the freshness contract while failed sources keep last known data | S-04; S-05; S-08; S-13; signalbox-core:S-07 | | CONTROL-OBSERVATION |
| S-16 | One inspector follows queue to proof | Filtering a real-shaped job retains selection across its queue, candidate, attempts and safe evidence links | S-11; S-14; S-15; signalbox-core:S-07 | | CONTROL-PRESENTATION |
| S-17 | The native hierarchy earns a first look | A consolidated labelled capture set exposes every specified state at desktop and compact widths | S-16 | | CONTROL-PRESENTATION |
| S-18 | Two hosts install, drain and fall back safely | A signed two-host acceptance record proves lifecycle, failure recovery and disabled-remote local verification | S-12; S-13; S-14; S-17; signalbox-worker:S-11; all affected adapters landed | | CONTROL-INTEGRATION |

### S-01 — A fixture becomes one native Studio card

**Feature** F-01 — Truthful native local overview, mapped in `ROADMAP-LINKS.md`.

**Owns** `SignalboxControl.xcodeproj`, `Apps/Control/`, `Tests/SignalboxControlTests/FixtureTests.swift`,
`Resources/Localizable.xcstrings`, `scripts/run-control.sh`, executable `test/run.sh`.

**Context** [planned layout](SPEC.md#planned-layout). There is no source or existing test convention.
Establish Swift Testing and injected clock, roots, process, transport and executor seams.
Use presentation-only fixtures; shared wire values are consumed at S-02, never duplicated.

**Tests** planned Swift Testing through S-01’s genuine harness; use its injected seams:
- active, idle and unreadable fixtures render distinct labelled states in `FixtureTests.swift`;
- a forbidden-effects double observes no lease writes, subprocesses, Git fetch or simulator action;
- isolated defaults and fixture capture output are deterministic; the real harness runs these checks;
- catalog tests require en/es/de/fr/ja keys, accessibility text and locale-correct count plurals.

**Demonstrate** Use the launcher established here with active/idle/unreadable fixture input; inspect
rendered native output files without needing a physical monitor. Record the native app gate.

**Out of scope** No production observer or remote dispatch. S-02 binds core and live snapshots.
Permanent fixture injection is a test seam, not a temporary production fallback.

### S-02 — A live Studio observation stays read only

**Feature** F-01 — Truthful native local overview, mapped in `ROADMAP-LINKS.md`.

**Owns** `Services/ControlService/ObservationClient.swift`, `Apps/Control/StudioModel.swift`,
`Tests/SignalboxControlTests/ObservationTests.swift`.

**Context** [pure observation](SPEC.md#pure-observation-and-identity). The adapter prerequisite is
listed in docs/INTEGRATION.md; mutating lease status/prune methods are forbidden.
Reuse core snapshot/provenance values and S-01 effect-trap/roots seams.

**Tests** planned Swift Testing through S-01’s genuine harness; use its injected seams:
- unchanged source fingerprints for populated/missing/stale/partial-record fixtures;
- a partial/unreadable observation retains its age and reports unknown rather than idle;
- Git common-dir/configured queue discovery works for pointer-file worktrees;
- empty authoritative source alone yields idle; unknown cannot create available capacity.

**Demonstrate** Inject snapshots through the launcher, then observe one actual Studio record read-only;
compare before/after source fingerprints and captured native job/error states.

**Out of scope** S-03 adds exact batch correlation; S-06 moves the direct app adapter into its service.
The temporary direct observer launch is removed by S-06.

### S-03 — Every job retains its batch identity

**Feature** F-01 — Truthful native local overview, mapped in `ROADMAP-LINKS.md`.

**Owns** `Apps/Control/JobIdentityView.swift`, `Services/ControlService/IdentityJoin.swift`,
`Tests/SignalboxControlTests/JobIdentityTests.swift`.

**Context** [identity](SPEC.md#pure-observation-and-identity). Join metadata by exact candidate/run
identity; one slice number, PID or branch is not globally unique. Reuse core records.
Legacy lookups may be inferred only when unambiguous and cached by source revision.

**Tests** planned Swift Testing through S-01’s genuine harness; use its injected seams:
- duplicate slice/PID values on different hosts/repos stay distinct in `JobIdentityTests.swift`;
- multi-item batch expands to every member; missing metadata shows Unlinked job;
- submitted commit differs from candidate tree without overwriting either;
- inferred joins retain provenance; catalog coverage includes en/es/de/fr/ja and count plurals.

**Demonstrate** Replay two repos using the same slice ID plus a three-item batch and unknown job;
inspect each native identity/provenance row and exported view model.

**Out of scope** Queue/pool views are S-04; no legacy log-column change or fabricated title.

### S-04 — Every configured pool and wait has an owner

**Feature** F-02 — Every pool, queue and attached device, mapped in `ROADMAP-LINKS.md`.

**Owns** `Apps/Control/ResourceRows.swift`, `Apps/Control/QueuesView.swift`,
`Tests/SignalboxControlTests/QueueProjectionTests.swift`.

**Context** [native overview](SPEC.md#native-overview). Read machine configuration, never hardcode
counts or add reserved capacity to numbered slots. Observe five queue formats explicitly.
Core presentation projections distinguish parent gates, child partitions and wait records.

**Tests** planned Swift Testing through S-01’s genuine harness; use its injected seams:
- all configured build/gate/UI/interactive/render pools appear with owner or unknown;
- LVLA/Exodrive/Moon Cola/Matter/YIELD fixtures preserve their runner states;
- merge and resource waits retain separate positions, reasons and holders without double counting;
- unavailable source has no fake free tiles; five locales/plurals cover row and queue strings.

**Demonstrate** Replay full-pool and mixed-queue fixtures; capture expanded resources and separate
queue sections, then correlate configured pools to read-only Studio observations.

**Out of scope** No queue control, capacity changes or drag reordering. S-05 adds physical devices.

### S-05 — Physical devices stay beneath their host

**Feature** F-02 — Every pool, queue and attached device, mapped in `ROADMAP-LINKS.md`.

**Owns** `Apps/Control/PhysicalDeviceRows.swift`, `Services/ControlService/DeviceInventory.swift`,
`Tests/SignalboxControlTests/PhysicalDeviceTests.swift`.

**Context** [pure observation](SPEC.md#pure-observation-and-identity). Device inventory is cached;
current status can prune, so reuse only the pure observer contract.
Missing/locked/unavailable devices do not become simulator places or automatic destinations.

**Tests** planned Swift Testing through S-01’s genuine harness; use its injected seams:
- attached/locked/missing/claimed fixtures show distinct host-scoped states;
- cached inventory refresh honors its declared schedule without mutating device claims;
- claim holder and pending tickets remain separate from simulator and build occupancy;
- en/es/de/fr/ja include device state/accessibility text and plurals.

**Demonstrate** Replay a blocked iPad fixture and inspect its host/holder/wait row; capture the
actual Studio iPad read-only if present, preserving unknown when unavailable.

**Out of scope** No device boot, unlock, lease acquisition or remote-device execution; S-18 accepts real-host display.

### S-06 — Closing Control leaves its service running

**Feature** F-03 — Persistent service and trusted workers, mapped in `ROADMAP-LINKS.md`.

**Owns** `Services/ControlService/ServiceMain.swift`, `Services/ControlService/XPCBoundary.swift`,
`Apps/Control/ServiceConnection.swift`, `Tests/ControlServiceTests/LifecycleTests.swift`.

**Context** [persistent service](SPEC.md#persistent-service-and-trust). Use signed per-user SMAppService
and identity-checked XPC, not a root daemon. Remove S-02 direct app observer launch.
S-01 injected service/clock seams make lifecycle logic testable without system permission.

**Tests** planned Swift Testing through S-01’s genuine harness; use its injected seams:
- close/reconnect preserves service model and prevents duplicate supervisors;
- wrong XPC peer identity is refused; revoked registration produces concrete setup state;
- app shutdown never cancels owned work; explicit drain stops new admissions only;
- five locale catalogs cover quit/service/permission copy; actual OS registration remains S-18 evidence.

**Demonstrate** Use isolated service fixtures to close/reconnect two UI clients and inspect retained
state. Signed SMAppService permission and logout observations are recorded at S-18.

**Out of scope** S-07 adds remote trust; no pre-login or permission bypass promise.
Own removal of S-02 direct app-to-adapter launcher; retain its pure adapter/test seam.

### S-07 — Only paired workers reach the controller

**Feature** F-03 — Persistent service and trusted workers, mapped in `ROADMAP-LINKS.md`.

**Owns** `Services/ControlService/PairingEndpoint.swift`, `Apps/Control/PairingView.swift`,
`Tests/ControlServiceTests/PairingTests.swift`.

**Context** [trust](SPEC.md#persistent-service-and-trust). Build Control endpoint against core messages
and a permanent fake peer first; Worker S-03 can then consume the landed endpoint.
Short-lived approval, mutual TLS and installation identity are separate from network discovery.

**Tests** planned Swift Testing through S-01’s genuine harness; use its injected seams:
- approved unexpired peer establishes pinned session; revoked/unknown/expired peer fails;
- replay, oversized frame, unsupported schema and arbitrary-command payloads are rejected;
- credential references persist without exposing material to logs or fixture captures;
- en/es/de/fr/ja pairing/setup/errors use typed messages; real signed TLS is S-18 acceptance.

**Demonstrate** Replay accepted and rejected fake peers through the service endpoint; inspect native
approval/error output. Fixtures claim no actual network trust or installation result.

**Out of scope** No Worker dependency for endpoint bootstrap. S-08 uses authenticated capability messages.

### S-08 — Worker readiness names its blocker

**Feature** F-03 — Persistent service and trusted workers, mapped in `ROADMAP-LINKS.md`.

**Owns** `Services/ControlService/WorkerRegistry.swift`, `Apps/Control/WorkerCard.swift`,
`Tests/SignalboxControlTests/WorkerReadinessTests.swift`.

**Context** [dispatch](SPEC.md#artifacts-and-dispatch). The initial MacBook contributes one simulator
globally and defaults to external power. Worker local admission remains authoritative.
Do not infer ready from a connected process or change Studio capacity during pairing.

**Tests** planned Swift Testing through S-01’s genuine harness; use its injected seams:
- power/runtime/Xcode/pressure/disk mismatch produces the supplied concrete blocker;
- paused/draining remain observable but receive no new work; busy retains admission reason;
- worker one-slot capability never increases Studio places or counts as compilation capacity;
- five locales/plurals cover availability/accessibility; injected clock proves stale labels.

**Demonstrate** Replay each readiness fixture into a second native machine card and inspect eligibility
reasons and host resource grouping without contacting a real Worker.

**Out of scope** S-10 dispatches work; S-15 owns full incremental reconciliation, S-18 real capability acceptance.

### S-09 — A sender names the exact immutable product

**Feature** F-04 — Exact products and unit partition dispatch, mapped in `ROADMAP-LINKS.md`.

**Owns** `Services/ControlService/ArtifactSender.swift`, `Apps/Control/TransferDetail.swift`,
`Tests/ControlServiceTests/ArtifactSenderTests.swift`.

**Context** [artifacts](SPEC.md#artifacts-and-dispatch). Studio prepares once through the verifier.
Reuse core manifest/path policies; Control transfers declared immutable products only.
No whole DerivedData, signing key, repository token or provisioned account may enter a package.

**Tests** planned Swift Testing through S-01’s genuine harness; use its injected seams:
- candidate/plan/configuration/Xcode/runtime/architecture mismatch refuses sending;
- complete declared package preserves hashes, symlink/mode/signature declarations;
- traversal/escape/undeclared missing fixture fails before transfer admission;
- bounded transfer progress has no compilation/simulator claim; five locale stage labels resolve.

**Demonstrate** Use a deterministic package fixture with one declared dependency; inspect hash-bound
transfer output, then corrupt a member and inspect refusal before dispatch.

**Out of scope** Worker S-06 consumes this endpoint after it lands. S-10 executes; no remote compile or resolution.

### S-10 — One unit partition has a current attempt

**Feature** F-04 — Exact products and unit partition dispatch, mapped in `ROADMAP-LINKS.md`.

**Owns** `Services/ControlService/PartitionDispatch.swift`, `Apps/Control/PartitionRows.swift`,
`Tests/ControlServiceTests/DispatchTests.swift`.

**Context** [dispatch](SPEC.md#artifacts-and-dispatch). Use the whole-plan manifest and residual
partition; preserve suite isolation and authoritative local admission tickets.
Fake Worker/executor seams construct the endpoint independently of real Worker S-07.

**Tests** planned Swift Testing through S-01’s genuine harness; use its injected seams:
- disabled/unproven repo, ineligible worker and unsupported type refuse assignment;
- each partition has one current generation; residual selection retains newly added tests;
- local execution progresses while remote transfer/admission waits without holding a Studio simulator;
- executed/zero/skipped/failed outcomes retain evidence identity; five locales label stages honestly.

**Demonstrate** Replay a local+fake-remote partition plan, inspect stage/attempt and result links,
then show a genuine test-failure fixture remains failed. Real execution proof is S-12.

**Out of scope** S-11 validates whole coverage, S-13 recovers. No arbitrary shell payload or full-run proof here.

### S-11 — Only the Studio verifier can finish the gate

**Feature** F-05 — Studio-only whole-gate authority, mapped in `ROADMAP-LINKS.md`.

**Owns** `Services/ControlService/ResultCollector.swift`, `Apps/Control/GateDetail.swift`,
`Tests/ControlServiceTests/GateEvidenceTests.swift`.

**Context** [authority](SPEC.md#evidence-authority-and-recovery). Control collects and validates
inputs; existing Studio verifier writes proof, existing runner proves landing.
Do not trust a Worker passed boolean, counts alone or a scoped/full-run equivalence guess.

**Tests** planned Swift Testing through S-01’s genuine harness; use its injected seams:
- complete nonoverlapping current tests/bundles/configurations yield aggregate evidence;
- changed candidate/hash/environment, missing raw results and parse failure are unable to verify;
- duplicate/unexpected/zero/all-skipped coverage follows unchanged local semantics;
- actual failure stays failed; native Tests passed/Gate passed/Landed/Accepted remain distinct in five locales.

**Demonstrate** Replay exact, missing, duplicated and changed-tree result sets; inspect the candidate
receipt or refusal. Assert neither Control nor Worker writes the verifier pass stamp.

**Out of scope** S-12 records actual paired gate evidence. S-13 adds journal recovery; no queue rewrites.

### S-12 — A real unit gate uses one built product

**Feature** F-04 — Exact products and unit partition dispatch, mapped in `ROADMAP-LINKS.md`.

**Owns** `docs/ACCEPTANCE.md`, `Tests/ControlServiceTests/PilotPolicyTests.swift`,
`Services/ControlService/RemoteOptInPolicy.swift`.

**Context** [acceptance](SPEC.md#interface-and-acceptance). This is the unit-only prerequisite for
S-14; later final rollout must not be a cyclic prerequisite. Resolve exact landed peer/adapter
commits and select one proven shared-verifier queue; custom gates remain disabled.

**Tests** planned Swift Testing through S-01’s genuine harness; use its injected seams:
- opt-in refuses absent accepted unit/full-gate evidence or mismatched adapter revision;
- actual unit run records same manifest/Xcode/candidate on both hosts and no remote build;
- competing gates and unmanaged simulator use never exceed the Worker global one-slot policy;
- deliberate test failure remains gate failure; complete raw local+remote results are Studio-only proof.

**Demonstrate** After implementation, use the canonical verifier/selected queue on a real Studio and
MacBook; retain logs, manifests, raw results and the runner’s ordinary remote landing proof.

**Out of scope** No timing or speedup claim. Source readiness of Worker S-08 suffices to start;
its shared real-unit/full-gate acceptance is recorded here, not an additional cyclic dependency.

### S-13 — Lost authority stays fenced across restart

**Feature** F-06 — Fenced recovery and safe draining, mapped in `ROADMAP-LINKS.md`.

**Owns** `Services/ControlService/AttemptJournal.swift`, `Services/ControlService/Recovery.swift`,
`Tests/ControlServiceTests/RecoveryTests.swift`.

**Context** [recovery](SPEC.md#evidence-authority-and-recovery). Journal before dispatch, fence by
controller epoch and generation; renewal expiry is 90 seconds on worker monotonic time.
Normal local lease waiting retains its ticket and has no new global build deadline.

**Tests** planned Swift Testing through S-01’s genuine harness; use its injected seams:
- expired/disconnected attempt rejects late/duplicate success after reassignment;
- controller restart reconciles journal/candidate/worker before admitting new work;
- unknown process cleanup quarantines worker and retains unavailable claim;
- only infrastructure-inconclusive/never-started partitions reschedule; genuine failure and valid unrelated results persist.

**Demonstrate** Injected-clock replay loses a Worker, advances beyond authorization expiry, restarts
Control and submits a late result; inspect visible attempts and preserved error/evidence.

**Out of scope** Five locale failure/drain copy is required. S-18 records real interruption/owned cleanup;
no forced stop of unrelated queues or automatic retry-until-green.

### S-14 — Simulator UI waits behind the Worker gate

**Feature** F-07 — Simulator UI after accepted unit execution, mapped in `ROADMAP-LINKS.md`.

**Owns** `Services/ControlService/UIEligibility.swift`, `Apps/Control/ResourceWaitDetail.swift`,
`Tests/ControlServiceTests/UIEligibilityTests.swift`.

**Context** [phase two](SPEC.md#simulator-ui-phase-two). Worker S-11 consumes this endpoint once
it lands; no construction dependency on Worker S-11 here. Preserve current UI product
signing/preparation, fixture, teardown and result extraction semantics.

**Tests** planned Swift Testing through S-01’s genuine harness; use its injected seams:
- missing accepted unit/full-gate record prevents UI opt-in;
- approved simulator UI selection waits through Worker-local UI then simulator/build admission order;
- physical-device and macOS pointer partitions remain on their owning host;
- admission wait keeps its original ticket; native blocker strings cover en/es/de/fr/ja.

**Demonstrate** Replay disabled/enabled and contended UI fixtures; show the retained ticket and host
refusals. S-18 and Worker S-11 acceptance record the actual declared UI partition.

**Out of scope** No remote pointer automation, physical execution or new ticket deadline; no timing obligation.

### S-15 — Each source retains its own live age

**Feature** F-08 — Fresh live state across machines, mapped in `ROADMAP-LINKS.md`.

**Owns** `Services/ControlService/EventJournal.swift`, `Services/ControlService/Reconciliation.swift`,
`Tests/SignalboxControlTests/FreshnessTests.swift`.

**Context** [freshness](SPEC.md#freshness). Use monotonic receipt age, sequence and source generation,
not synchronized host clocks. Cheap observation 5s, expensive 15s, heartbeat 10s, XPC
reconcile 15s; normal render 15s/healthy bound 60s, stale 30s/unavailable 60s.

**Tests** planned Swift Testing through S-01’s genuine harness; use its injected seams:
- exact injected boundaries mark stale/unavailable without clearing last values;
- lost/out-of-order events force full snapshot and never rewind source state;
- log rotation/truncation/partial records and restart do not duplicate jobs;
- one failed source leaves other sources updating; bounded journal and five locale age/plural labels.

**Demonstrate** Replay clock-skew, dropped-event, stale and reconnect fixtures with injected time;
inspect native age/status output. Actual source-to-render evidence is recorded at S-18.

**Out of scope** No scheduled builds, audits, fetches or benchmark telemetry; S-16 adds navigation.

### S-16 — One inspector follows queue to proof

**Feature** F-09 — Queue-to-proof inspection, mapped in `ROADMAP-LINKS.md`.

**Owns** `Apps/Control/InspectorView.swift`, `Apps/Control/ActivityView.swift`,
`Tests/SignalboxControlTests/NavigationTests.swift`.

**Context** [native overview](SPEC.md#native-overview). Reuse exact identities and bounded event
projections; a branch can have several attempts. Parent/child rows must not inflate counts.
Evidence navigation resolves approved roots, not commands made from arbitrary log text.

**Tests** planned Swift Testing through S-01’s genuine harness; use its injected seams:
- repo/work-item/branch/machine filters preserve selected identity and every batch member;
- attempt graph exposes original failure before raw logs and keeps proof states distinct;
- unsafe paths/commands are refused; evidence missing locally has a concrete unavailable message;
- pagination/virtualization remain bounded; en/es/de/fr/ja and accessibility preserve full truncated titles.

**Demonstrate** From mixed-load fixtures filter a three-item batch, follow queue/candidate/attempt and
open an approved evidence file; inspect stable scroll/selection and refused unsafe link.

**Out of scope** S-17 reviews appearance; no enqueue/reorder/cancel/push controls or unobserved test names.

### S-17 — The native hierarchy earns a first look

**Feature** F-10 — Reviewed native interface, mapped in `ROADMAP-LINKS.md`.

**Owns** `Tests/ControlCaptureTests/`, `Apps/Control/` visual refinements,
`Resources/Localizable.xcstrings`, `docs/VISUAL-REVIEW.md`.

**Context** [interface](SPEC.md#interface-and-acceptance). Native system controls, calm hierarchy,
24pt margins/12pt cards/44–52pt resource rows; Overview at 1100×760 plus compact.
No physical display is required for captures; agent review cannot create Greg approval.

**Tests** planned Swift Testing through S-01’s genuine harness; use its injected seams:
- capture idle/mixed/long-title/full-pool/disconnected/observer-unavailable/blocked-device/failed states;
- light/dark, increased contrast, text size and Reduce Motion preserve meaningful state;
- keyboard/VoiceOver labels and five locale/plural catalogs resolve; large queues stay bounded;
- status has symbol/text independent of color, selection/scroll persist while values update.

**Demonstrate** Run the isolated native capture launcher through its UI/build gates, inspect and refine
outputs, then present one evidence set. Record Greg’s actual first-look response separately.

**Out of scope** No false live-execution claim from fixture captures. S-18 owns signed host rollout;
visual feature stays pending until Greg accepts, regardless of construction completion.

### S-18 — Two hosts install, drain and fall back safely

**Feature** F-11 — Signed real-host rollout and local fallback, mapped in `ROADMAP-LINKS.md`.

**Owns** `docs/ACCEPTANCE.md`, `docs/INSTALLATION.md`, `Tests/ControlServiceTests/RolloutPolicyTests.swift`.

**Context** [acceptance](SPEC.md#interface-and-acceptance). Record exact core/Control/Worker/config
revisions and actual hosts/toolchains. Peer rollout uses shared acceptance, not a dependency
on Worker S-13 completing the same experiment. Greg visual approval remains separately owed.

**Tests** planned Swift Testing through S-01’s genuine harness; use its injected seams:
- signed pairing/close/reopen/duplicate UI/logout/restart/revoked permission has observed outcomes;
- disconnect/sleep/service restart/corrupt package/late result/zero-test and honest failure stay safe;
- real UI partition honors its local gate after S-12 evidence; normal runner proves remote landing;
- drain/disable stops new work without losing evidence or local-only verification; real live freshness and one-slot competition recorded.

**Demonstrate** Use native installers/launchers on Studio and MacBook; retain signed lifecycle, live
source, unit/UI, recovery and fallback evidence. Record each pending or accepted check explicitly.

**Out of scope** No release/notarization upload or speedup promise. The separately authorized rollout
comparison uses quiet spike leases on both hosts with occupancy beside every timing.

---

## Parked

None. Release, submission and upload are outside this construction stream.
