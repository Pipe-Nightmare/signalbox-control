# Signalbox Control — Integration ownership

The [canonical architecture](https://github.com/Pipe-Nightmare/signalbox-core/blob/master/docs/ARCHITECTURE.md) in Core is the full system contract. Control's local
S-01..S-18 are a new ID space, not replacements or completion records for the unpublished
`claude-config` umbrella draft S-68..S-83. The [live tracker](../SLICES.md) records construction. See [acceptance](ACCEPTANCE.md) for real host proof.

## Acyclic implementation order

1. Control S-01 can establish fixture/native seams without peers. Core S-01/S-02 land before
   live snapshots and identity consumers; core S-03 supplies trust/protocol before endpoints.
2. `claude-config` supplies pure structured observation, identity sidecars and explicit queue
   adapters. Control S-02..S-05 consume them; the native app never duplicates lease policy.
3. Core S-03 plus Control S-06/S-07 and Worker S-02/S-03 construct local service/trust endpoints
   against permanent fakes first. Neither consumer's local skeleton needs real paired approval.
4. Core S-04/S-05/S-06 and landed `claude-config` packaging/partition/aggregate contracts feed
   Control S-09..S-11, then Worker S-06..S-08 runtime consumers. Endpoint source completion is
   distinct from shared real execution acceptance. Core S-07 supplies projection values;
   core S-08 pins compatibility corpus without depending on consumer acceptance.
5. Control S-12 records the actual unit/full-gate pilot with Worker S-07/S-08 source ready.
   Its evidence is the explicit prerequisite for Control S-14 and Worker S-11 UI enablement.
   Control S-13/Worker S-09 fence generations; their local fixture construction is independent.
6. Control S-17/Worker S-12 produce native review material. Control S-18/Worker S-13 jointly
   record real signed lifecycle/rollout; neither requires the other's acceptance slice already
   complete. Human visual approval and actual gate/landing proof remain separate records.

Every external `Depends on` in SLICES.md is a qualified core/Worker slice or a named contract
below. Resolve registered final sibling paths and pin exact landed dependency commits at
implementation. The umbrella mapping is ownership/provenance, never a circular runtime prerequisite.

## Claimed external contracts, not existing implementation

| Dependency name in SLICES.md | Required owner and deliverable |
|---|---|
| claude-config pure snapshot adapter contract | Proposed `scripts/verification-fleet.py` / `scripts/verification_fleet/` read-only JSON surface; injected roots/identity/clock; fingerprint tests prove no acquire/prune/create writes |
| claude-config run-envelope adapter contract | Versioned identity sidecars from verifier/queue boundary preserving existing queue-log columns and unknown/inferred values |
| claude-config queue and lease snapshot contracts | All numbered/reserved pools, authoritative tickets/holders and explicit LVLA/Exodrive/Moon Cola/Matter/YIELD read-only adapters. The queue half is superseded on 2026-12-11 by [D-38](../DECISIONS.md): merge queues come only from Lockkeeper's observation v2 (row below), and S-77 stops running the queue report; the pools half stands |
| claude-config physical-device pure snapshot contract | Cached attached inventory and device claims without mutating status/prune methods |
| claude-config artifact packaging contract | Exact manifest-bound relocatable products from the one Studio build, safe declared paths and immutable complete package |
| claude-config partition adapter contract | Existing whole-plan/residual selection and test-without-building request/result interface with unchanged local admission |
| claude-config authoritative aggregate adapter contract | Raw results/exact candidate completeness validation; Studio-only full-run proof; no scoped proof promotion |
| landed claude-config pilot adapters | All affected shared/queue changes remotely landed, custom-verifier opt-in proven only for the selected pilot |
| claude-config UI adapter contract | Existing Worker-local UI gate ordering/signing/results; source ready before phase-two opt-in |
| all affected adapters landed | Fresh remote ancestry/zero-ahead proof for config and every owning queue repo before rollout/another queue |
| claude-config simulator-gate waiters contract (D-09; S-34) | `ui-test-gate.sh` records each process waiting for a simulator UI slot as a ticket with a holder's owner-record identity (pid, process start); `verification-fleet.py --mode pools` then reports `capabilities.ui_gate_waiters: true`, the `ui-gate-ios` pool's `waits` as `recorded: true` with its `tickets`, and each one in `resource_waits.tickets` with `waits_for: "ui-gate-ios"`, liveness and identity. Read-only; gate admission and order unchanged |
| claude-config holder working-directory contract (D-11; S-67) | `build-lease.sh` and `ui-test-gate.sh` record the claiming process's absolute working directory in the holder record when a slot is taken; `verification-fleet.py --mode pools` publishes it as an optional holder field, absent where not recorded, with a capability flag saying whether the owner records it. Read-only; no process is inspected |
| lockkeeper S-12 (D-38; S-75 to S-82) | The [schema and valid example fixtures](../Tests/Fixtures/lockkeeper/SOURCE.md) from the landed Lockkeeper S-12 are available in Control. Each runner publishes `queue-observation-v2.json` (`lockkeeper-observation/v2`) under its repository's git common directory. Building and testing the reader uses the files in Control. Live use requires Lockkeeper status publication |

These proposed adapter paths and contracts must be rechecked when implemented. Current
lease scripts, verifier, queue runners and their tests remain authoritative in their repos.
No placeholder adapter or command is created by onboarding.

The simulator-gate waiters and holder working-directory rows were added on 2026-12-09, when Greg ruled [D-09 and D-11](../DECISIONS.md). They are handoffs
to `claude-config`, the tooling repository at `~/.claude`, not work for this repository: nothing here builds them,
and S-34 and S-67 each start only once its change has landed there and the pool report a builder reads carries it.
The field names above are the ones the report already uses; a new field's name is the tooling's to choose.
The `lockkeeper S-12` row was added on 2026-12-11 with [D-38](../DECISIONS.md); its field names are Lockkeeper's
to choose, and the schema as landed there wins over any brief here.

## Original umbrella coverage

| Umbrella | Control local slices | Other required owners |
|---|---|---|
| S-68 — Native Studio card | S-01, S-02 | core S-01/S-02; claude-config pure collectors |
| S-69 — Exact work identity | S-03, S-10 | core S-02; queue/verifier identity sidecars; Worker S-07/S-08 |
| S-70 — Every slot and queue | S-04 | core S-07; all five queue/lease adapters; Worker S-04/S-05 |
| S-71 — Physical devices | S-05 | claude-config pure inventory/device claims; Worker S-11 refuses remote devices |
| S-72 — Persistent observation | S-06 | core S-03; Worker S-02 service |
| S-73 — Secure enrolled client | S-07 | core S-03; Worker S-03 |
| S-74 — One worker place | S-08, S-10, S-12 | Worker S-04/S-05/S-10; authoritative machine-local lease adapters |
| S-75 — Exact product | S-09 | core S-04; Worker S-06; claude-config Studio packaging |
| S-76 — Remote unit | S-10, S-12 | core S-04/S-05/S-06; Worker S-07/S-08; verifier executor/extractor |
| S-77 — Studio verdict | S-11, S-12 | core S-06; Worker S-08; Studio verifier/queue final proof |
| S-78 — Fence lost attempts | S-13 | core S-05; Worker S-09; owned process/claim integration |
| S-79 — Simulator UI phase two | S-14, S-18 | accepted S-12 evidence; Worker S-11; local UI adapter |
| S-80 — Live machine cards | S-15, S-18 | core S-07; Worker S-04; pure sources/heartbeat |
| S-81 — Queue to proof | S-16 | core S-02/S-06/S-07; Worker S-08; queue provenance |
| S-82 — Native first look | S-17 | Worker S-12; Greg's separate explicit approval |
| S-83 — Signed installation/retirement | S-18 | Worker S-10/S-13; all adapters landed and every acceptance recorded |

## Native Studio monitor handoffs

The later native client milestone uses the ControlService observation stream and a
Control-owned, viewer-only protocol. Worker pairing, dispatch and the unit/UI pilots
have no new prerequisites or consumers in this milestone. S-88 consumes the landed
Control projections for Lockkeeper runners through S-76 and S-78 to S-82. Their existing
Lockkeeper prerequisites carry through those slices. S-87 displays already published
Studio job identity and result facts from the S-03 and S-11 sources, keeping missing joins
unknown. S-16 owns the fuller queue-to-proof journey and its separate Worker dependencies.

S-89 records an iPad compile/link result for the shared client and the actual pinned Core
revision if it is imported by shared code. Core's manifest currently declares macOS.
Confirm the pinned revision and compile for iPad before assuming it needs a change.
If a required Core API or platform declaration blocks the build, file a focused Core
compatibility handoff with the failing target, diagnostic and minimum needed change.
Keep S-89 pending until the required Core revision has landed and is pinned in Control.
The viewer protocol stays in Control and any shared Core values keep their original
owner. Copying Core definitions into a second contract would break that ownership.

## Unit pilot handoff

CONTROL-INTEGRATION owns the Moon Cola pilot selected by [D-06](decisions/D-06.md).
The following prerequisites complete the existing S-12 dependency on landed pilot adapters.
Do not start the real pilot until all are in place.

1. Pin landed Core S-09 (paired authority), S-10 (product), S-11 (order) and S-12
   (evidence) as each endpoint needs them. Control and Worker can build against Core
   fixtures independently. Record exact revisions at each handoff.
2. Control S-98 reads the policy inputs independently. S-92 uses the environment from
   a prepared product, then S-93 transfers it. The service joins those paths at S-94,
   receives evidence at S-95 and must have both S-96 and S-97 before the real run.
   S-108 (added 2026-12-15) is the running service's caller for those paths: it takes one
   owner-only pilot request and drives it from the verifier's exported product to its intake.
3. Worker S-28 and S-31 through S-39 must land alongside the existing S-07/S-08
   execution prerequisites, through owner controls for draining and stopping work.
4. The shared tooling owner supplies proof that the exact Studio product can move,
   a prepared pinned execution front and **landed Studio verifier receipt intake**.
   That last contract lets the initiating verifier recheck raw results and reject a
   stale or mismatched candidate receipt before issuing its own verdict. S-96 consumes
   it. The Moon Cola owner confirms its shared verifier route and normal queue authority.
   Verify the affected remote revisions and refresh the dependency pins together.
5. Confirm the authorized two-host setup, fresh pairing, matching environment and
   a pilot grant bound to this Worker and candidate. Only S-12 uses that grant for
   the exclusive real unit and whole-gate run. Keep ordinary dispatch off until the
   [evidence](ACCEPTANCE.md) is actually accepted. S-14 and Worker S-11 follow it.

### Pilot inputs and installation

The operator stages one immutable candidate through S-109. The Studio verifier
owns export, local tests and the final verdict (D-49, claude-config S-110,
`0fd79ba`). Control S-108 owns dispatch, recovery and hand-back. Worker S-45
requires independent local authority for that same product. Check both sides
with S-110 before installing. A metadata-only invocation cannot export a build.
Keep the Moon Cola gate changes with its own queue owner. If a rebase changes
the commit or tree, expire the request and reconcile it before running.

S-109 is the owner's entry point, run on the Studio from the signed app as
`"<app>" --pilot stage --metadata <dir>` and, after the verifier's export,
`"<app>" --pilot publish --metadata <dir> --logs <verifier logs>`. Both read and
write only private, owner-only directories. The metadata directory is new per run
and holds the owner's `candidate.json` (`signalbox-pilot-candidate-v1`): the
queue's clean checkout with its commit and tree, the plan, exactly one
configuration, every expected test, the carved `Bundle/Class` suites, the
Worker's identities as recorded at pairing, the export layout and environment,
the evidence and authority roots, the hand-back wait and a lifetime of at most
24 hours. Everything else is derived. The S-98 grant must name the same
repository, Worker and tree.

- `stage`, before the build, writes once each: `intake-plan.json` (the aggregate
  request Control builds, without results, the carved digest `null`),
  `run-metadata.json` (`VERIFY_RUN_METADATA`: the plan's `intake_sha256`, the
  service's current controller identity, the run scoped to the configuration
  and the carve), `export-declaration.json` (`VERIFY_PREPARED_DECLARATION`,
  `"signatures": {}`) and `pilot-staging.json`. Run the leased verifier with
  `VERIFY_SIGNALBOX_INTAKE=1`, those two variables and `--test-configuration`.
- `publish`, once `intake-binding.json` exists, rechecks the staged files, grant,
  checkout and deadline, then reads the run with `PilotVerifierRun.read`. Only
  then it writes `worker-permission.json` beside the staged files (Worker S-45's
  `signalbox-worker-unit-permission-v1` for the bound digest, attempt 1, expiring
  with the request; the owner installs it with the Worker's `--service permit`)
  and `request.json` into the pilot directory.
- A waiting request for the same candidate is live and is never replaced. A
  waiting request for another tree (a rebase) or past its deadline gets a
  `revoked` outcome so the service never carries it, unless the service already
  journaled it; then revoke the S-98 grant instead. Every earlier request and
  outcome is kept under `retained/`. A service restart raises the controller
  epoch, so a run staged before it is refused at publish.
- The Studio share's manifest is a description: the verifier runs it in place
  and nothing inventories it. Its declared xctestrun digest is the SHA-256 of a
  description line, not of a file. The report printed names no path,
  identity, credential or grant.

### The queue's handoff (S-110)

Moon Cola's merge queue starts the pilot's one verifier run. Its opt-in route
landed as Moon Cola H-25 (`ccecf3f`; H-24 was never written) and is described in
that repo's `docs/MERGE_QUEUE.md`. The owner turns it on for one candidate by
adding `signalbox_intake` to the queue's `config.json`: the candidate's full
`commit`, the staged `metadata` and `declaration` paths, and the plan's one
`configuration` (`Default` for `MoonCola.xctestplan`). Remove the key after the
run. For a batch whose HEAD is exactly that commit, the gate makes one call:
`VERIFY_SIGNALBOX_INTAKE=1 VERIFY_RUN_METADATA=<run-metadata.json>
VERIFY_PREPARED_DECLARATION=<export-declaration.json> verify-app.sh --repo
<top> --no-coverage --test-configuration <configuration>`. That one process is
both the intake and the export, so both carry the run named in the metadata. A
pass is followed by the queue's ordinary gate, which decides the landing. A
non-zero exit is the gate's. The intake runs at most once per candidate and
metadata, and any other batch takes the ordinary gate.

- Enqueue the candidate alone, cut from the current `origin/master`, so the
  queue's rebase is a no-op. Stage from the queue's own checkout of that commit:
  a rebased candidate is a new commit and tree and needs a new run.
- Name that checkout in `candidate.json` by its physical path. A path through a
  link, such as `~/BuildDrive`, is refused as `candidateInvalid`.
- Allow `gate_timeout` for the whole suite in one process, plus the
  hand-back wait, plus the ordinary gate.
- `publish` takes the `--logs` directory of that one call. A log directory from
  any other call holds no export bound to the staged run, and `publish` refuses it.

The S-110 rehearsal on 2026-12-15 used a disposable Moon Cola candidate: an
empty commit on `ccecf3f` in a linked worktree with no remote. It ran the built
app's `--pilot stage` and `publish` against an isolated home, the queue
runner's own `Queue.gate` and `Tools/verify-queue.sh`, and claude-config
`ec2cb5f`'s registration, challenge and export-scope code in a stand-in verifier
that built and tested nothing.

- The gate made exactly one intake call carrying both staged files and
  `--test-configuration Default`, then one ordinary call.
- The verifier registered the staged run for the physical checkout (claude-config
  B-103), and the same call selected the carve as its export.
- `publish` accepted that run's registration and challenge and stopped only at
  the product, which was never built. Another staged run was refused as
  `registrationMismatch`.
- A failing intake (exit 1) and one that cannot verify (exit 2) ended the gate,
  with no ordinary call after them.
- A second gate of the same metadata and a batch that is not the candidate took
  the ordinary gate only. A configuration the run is not scoped to exited 2.

`PilotHandoffTests` keeps that call shape and checks what Control publishes.
The live run, with a real build, export and Worker, belongs to S-111 and S-12.

### Paired package wire format

Control S-93 pins Core `4638947c58f66454081ffd53fe159fa9a020ba0d`.
Prepare the package off the listener queue using the trusted Studio inputs and the
manifest-bound relocation evidence. Transfer alone grants no permission to run work.

- Control sends Core 1.3 `presentController` once on the authenticated control connection,
  then a 1.4 `productOffer` with a fresh request ID per package. Bind presentation and
  offer to the controller from the handshake and the selected installation.
- One offer at a time owns that peer's authenticated bulk stream. Read each four-byte
  unsigned big-endian length before its bytes (1 through 65,536). Feed **only the payloads**
  in order to Core at the cumulative offset. Stop at the exact offered byte count.
- Concatenated payloads start with a four-byte unsigned big-endian JSON length (1 through
  65,536), then the UTF-8 `ProductHeader` with `manifestDigest`, `provenanceDigest`,
  `members` (ordered `path`, `size`, `digest`) and `totalBytes` (member bytes only).
  The remaining bytes are the files in order, with no padding, including empty files.
  The offer's package hash and byte count include the inner length and header.
- Worker S-34 must consume the offered stream and validate the contents before replying
  with `received` on control, even when reusing a validated cache entry. A zero-byte
  `cacheHit` exchange is outside this always-streaming endpoint.
  An interrupted transfer closes the link. A new connection needs a new presentation.
  Keep heartbeats independent of the transfer. The paired loopback uses synthetic packages
  only and supplies no real relocation or cache proof.

### Paired unit order

Control S-94 pins Core `21a52e517d7784c2c94d99c7d5a19e3242cf0b11`.
The Studio verifier supplies the whole gate, discovered tests and explicit carve,
the matching sealed package, a fresh journal for this run, and the authenticated
Worker owner, resource and admission source/generation. The owner is local
accounting information. No Studio lease or process identity goes on the wire.

- Set the verified product on the live link and wait for its readiness reply.
  Call the service's `dispatchUnit` with those trusted inputs. It checks the policy
  before transfer and again before assignment. Drain during transfer prevents
  assignment. Keep the returned residual on the Studio.
- After the exact offer reply the Studio journals the full 1.5 order, stable frame
  request ID and binding before sending a 1.2 acquire. The Worker uses its own
  simulator admission. Reply on control with the matching request ID, sequence,
  binding and known source generation. Polling retains the same ticket and order.
- Only an admitted reply allows the 1.5 order to leave, once. A journaled order
  proves intent only. Continue 1.3 renewals for the active generation on that
  connection. On disconnect, fence it. Reconcile before any new assignment.
  No automatic resend.

### Paired evidence

Control S-95 pins Core `c2fa3b2bc36b20e4642f4ca8d80d3a4ad898f10b`.
Worker S-36 sends the 1.6 evidence offer on control for the admitted order.
Keep that exact frame and request ID. Wait for a 1.6 evidence acknowledgement
at offset zero. On bulk send a four-byte big-endian payload length, then that
many bytes (1 to 65,536). Send the serialized result first, then the retained
log. End a chunk at the stream boundary. Wait for the authenticated offset and
prefix digest on control after each chunk. A byte-identical reoffer on this
connection repeats the current acknowledgement without a second delivery.

The Studio chooses a private directory under the supplied existing evidence
root. Match its saved offer and delivery record against the journaled completion
before reuse. An interrupted link fences the assignment. S-97 owns reconciliation,
including reconnect authority. The returned UnitRun collector holds the remote
partition only. S-96 adds the trusted residual and validates the serialized
result format before supplying the native bundle to the verifier.
These synthetic streams establish byte delivery only. No real pilot, acceptance
or aggregate proof follows from a transfer.

### Combined candidate return

S-96 uses Core `c2fa3b2bc36b20e4642f4ca8d80d3a4ad898f10b` and the
`verifier-intake-v1` contract at tooling revision
`9975a357cbc1db0c9be42d2d1e289b3c70087142`. The trusted Studio caller supplies
the initiating verifier's registration digest, nonce, exact owner (installation,
boot, process and start), private log directory, original intake plan bytes and
separate fresh authority directory. No peer or viewer supplies them. Keep the
evidence root canonical and private. Use a new root for every run.

- Bind the candidate commit and tree on the job. Prepare the whole-plan request
  without results, with the explicit Worker carve first and the Studio residual
  second. Keep both immutable manifest digests, discovered identities and exact
  generations. Dispatch and journal the local partition via the returned run's
  dispatcher and collect the local receipt there.
- Worker S-36 sends the canonical SBXR0001 stream and retained log. For the
  Studio remainder, supply the same packed stream format and original log
  (at most 256 KiB) in `StudioResidual`. Preserve both original streams.
- Call `returnUnit` with the service's run. The trusted current-run callback must
  independently confirm active owner, paired installation and unchanged clean
  candidate. On revocation immediately call `StudioIntake.revoke()`, including
  during final verification. The authority directory is single-use.
- Only the initiating verifier runs intake. It compares the returned request
  and report to its own plan and raw reads, checks current authority (90 seconds
  maximum) and rechecks Git. A returned receipt is no pass stamp. All ordinary
  stages still run. Activation, actual pairing and pilot proof remain separate.

### Recovering a pending paired unit (S-97)

On a fresh service start, the trusted verifier calls `recoverUnit` before any
new dispatch. Supply the original run ID and product, a fresh journal object
over the same file, the new live controller start and the authenticated Worker
owner. A corrupt journal blocks new dispatch. The returned summary distinguishes
retained results from unavailable claims. Drain still permits reading results.

For an interrupted order call `resumeUnit` with the runner's current tree and
the exact old assignment only after its owner confirms it stopped. A reconnect
alone cannot release it. Existing pairing approval, current policy, a fresh product receipt and
admission still apply. The returned run keeps the old receipts on its dispatcher.
For a completed order, pass the Studio delivery directory UUID to `recoveredResult`.
It checks the saved offer, receipt and both byte streams. No old order is resent.
This is a trusted service interface. It performs no discovery or process cleanup
and supplies no final verification proof. Real restart evidence remains S-18.

## Agent observation handoff

- Control S-99 through S-104 use isolated inputs. Reuse the pure pool adapter,
  run envelopes, completed lease phase records and verifier evidence when present.
  A completed phase alone gives no current step. A candidate handoff gives no final
  exit. No new producer is assumed. Preserve missing facts and avoid mutable probes.
- Before S-105 verify fetched signalbox-core master contains the implementations of
  S-13 capacity, S-14 progress, S-15 gate evidence and S-16 compatibility. Record
  commit ancestry and replay its ObservationsV1 examples, including old and malformed
  inputs. In one integration window reconcile the project revision, its tracked
  Package.resolved, PilotRevisions.resolved, NATIVE-FOUNDATION.md and ACCEPTANCE.md
  as in [D-47](decisions/D-47.md). Preserve newer compatible pins and historical
  evidence. Review exhaustive switches and invalidate stale permissions on revision
  mismatch. A planning commit is insufficient. No live Worker is needed here.
- S-106 builds on the native read path. Keep the viewer protocol distinct from
  paired operations. S-86 and S-89 through S-91 remain separate native client work.
- S-107 requires the [unit pilot handoff](#unit-pilot-handoff), current opt-in,
  real viewer authorization and the S-105 pin. Verify fetched signalbox-worker
  master contains S-40 occupancy, S-41 ordered advances and S-42 terminal recovery.
  Record exact deployed Worker, Control, Core and verifier revisions and compatible
  fixtures before comparing the same authorized run. Use existing evidence when
  it covers the journey. Do not rerun work to fill telemetry gaps. Keep restricted
  material local. Publish only synthetic examples and sanitized findings.

## Evidence contract

Future `docs/ACCEPTANCE.md` names actual hosts, core/consumer/config/queue revisions,
candidate tree/manifest/environment, attempts and raw results. Mark fixture, unit, whole
gate, queue landing, lifecycle, UI and Greg review separately. Unknowns stay unknown. The
initial planning state passes no runtime acceptance and creates no publication/install action.


## Lane handoffs

[Control lanes](../LANES.md) assign every local slice exactly once. Core's
[system lane index](https://github.com/Pipe-Nightmare/signalbox-core/blob/master/docs/INTEGRATION.md#system-lanes)
coordinates the three repositories, and the
[Worker lanes](https://github.com/Pipe-Nightmare/signalbox-worker/blob/master/LANES.md)
retain their own path and readiness limits. Use [feature records](features/) for live mappings and acceptance.

- CONTROL-INTEGRATION establishes the native target/test seams at S-01, completes S-06's
  service handoff after S-02, and serially owns common files, unit pilot and final rollout.
  Record exact landed core contracts and entry/test-seam signatures before parallel leaves.
- CONTROL-OBSERVATION consumes core S-02/S-07 and landed pure snapshot/identity/queue/device
  adapters; CONTROL-COORDINATION consumes core S-03..S-06 protocol/manifest/authority and
  landed packaging/partition/aggregate adapters. After the S-06 freeze their ready disjoint
  leaves may overlap. Changes to shared model, entry, target or catalog files go through the
  integration owner before the requesting slice can be complete.
- Control S-07 pairs with Worker W1 S-03 only after endpoints are source-ready; fake peer
  construction is not real mutual TLS acceptance. Control S-09..S-11 hand exact artifact,
  dispatch and receipt endpoints to Worker W1 S-06..S-08 at recorded dependency commits.
- CONTROL-INTEGRATION S-12 and Worker W1 S-07/S-08 share one actual unit/full-gate pilot.
  Their source-readiness edges do not require the same acceptance record already complete.
  Accepted pilot evidence gates CONTROL-COORDINATION S-14 and Worker W2 S-11 simulator UI;
  an idle lane cannot waive that requirement. Physical-device/pointer work stays local.
- CONTROL-PRESENTATION takes S-16/S-17 only after their existing dependencies; after S-16,
  transfer exact native view leaves while shared catalogs/project/capture seams stay serial.
  Coordinate host captures with Worker W3; fixture review does not create execution proof
  or Greg approval. CONTROL-INTEGRATION S-18 and Worker W0 S-13 share final signed lifecycle
  observations without cyclic acceptance dependencies or duplicate pilot jobs.
- Open issues with a half elsewhere: B-10's fix is signalbox-worker B-14. Its lane and blocker
  are in [LANES.md](../LANES.md#cross-repository-handoffs).

One integration owner at a time may change shared `claude-config` observer/verifier/lease
files, in that repo's own worktree. Control/Worker lanes request those prerequisite changes;
they do not both edit them. Queue-specific adapters stay with their owning repositories.
Verify each affected remote landing before enablement; preserve ticket and host gate order.
The same-item tracker reconciliation exception in LANES.md applies to each slice's required
completion bookkeeping, not shared source, acceptance edits or another slice's evidence.
