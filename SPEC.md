# Signalbox Control — Specification

Status: native fixture foundation implemented; live observation and service implementation pending.
v1.0.0 builds the Studio control application and its persistent service. The [canonical architecture](https://gitlab.com/tools5921030/signalbox/signalbox-core/-/blob/master/docs/ARCHITECTURE.md) preserves the complete system
contract; this file defines Control's ownership within the three-repository layout.
The original Buildroom umbrella draft is unpublished planning provenance, not landed code.

## Product boundary

Build a beautiful, quiet SwiftUI macOS application named **Signalbox Control** with AppKit
where native integration needs it. The Studio remains controller and build host. Control
observes existing runners and distributes eligible partitions inside their existing gates.
It never becomes a merge runner, pushes a branch, cancels/reorders queues or resizes pools.
Closing a window or quitting the UI must leave service-owned work running.
No website, cloud scheduler, remote compilation or remote macOS pointer testing is included.

## Native overview

The first screen answers what is running, where it is running, what is waiting and what
prevents progress. A native toolbar shows Signalbox, freshness, search and inspector.
Overview, Queues and Activity are the three destinations. Overview uses broad machine
cards and a narrow Waiting column; physical devices sit under their owning host. Show all
configured numbered and reserved build/gate/UI/interactive/render pools, simulator claims,
physical-device claims and admission tickets. Discover capacity; do not hardcode today's
configuration. Reserved pools are distinct, not extra capacity added to numbered slots.

Rows show repository, work title, stage, duration and an observed blocker. Testing is
labelled Testing. Batch rows disclose every included slice/bug and title; missing identity
is Unlinked job. Determinate progress needs real counts; elapsed time is never percent.
Memory shows observed pressure, compression, swap and physical memory, not a free-byte
health guess. Missing capacity never becomes fake empty tiles. Keep ordering and selection
stable, with virtualized rows, bounded history and paginated details.

Merge queues describe work waiting to land, preserving each runner's own state. Resource
queues describe admission waits, holders, position and reason. They are separate sections
with repository and machine filters. Parent gates and child partitions link without double
counting throughput. Activity is a bounded lifecycle journal, not an unbounded terminal.
The inspector exposes candidate, branch, all batch members, attempts, environment, source
provenance and safe evidence links. Untrusted branch/log text is never executed as a command.

## Pure observation and identity

Control's service consumes structured, genuinely read-only `claude-config` snapshots.
Existing lease `status()` functions can acquire locks or prune claims; never use them as
pure observers. Opening/refreshing must not acquire/prune/create locks, boot simulators,
clean caches, build, test, fetch Git or change capacities. Fixture fingerprints prove this,
including missing roots, partial records, stale owners and reused PIDs. The resource owner
alone cleans its state. Resolve Git common directories and each queue's configured source.
Observe LVLA, Exodrive, Moon Cola, Matter and YIELD with explicit adapters and capability flags.
Matter's journal is not found by a generic queue-directory glob; YIELD retains its custom gate.

Reuse core identities: machine installation UUID, boot/session plus process-start identity,
resource tuple, run ID, repo, branch/submitted commit, exact candidate commit/tree, all batch
members, gate/plan/configuration, partition and attempt generation. Keep supplied, inferred
and unknown metadata distinct. Cache tracker titles by repository and source revision.
Never silently extend the existing twelve-column queue log; correlation uses versioned metadata.

## Freshness

Cheap collectors observe at most every 5 seconds; expensive device/repository queries run
no more often than every 15 seconds and reuse cached results. Worker heartbeats arrive every
10 seconds. Push changed models over XPC, reconcile a snapshot every 15 seconds, normally
render healthy changes within 15 seconds and always within 60. Mark stale after 30 seconds
without a successful observation and unavailable after 60, using monotonic receipt age.
Snapshots include generation/sequence, observed and received times. Clock skew cannot reorder
state; gaps and dropped/out-of-order events trigger full reconciliation. Tail readers tolerate
rotation, truncation and partial records without duplicate jobs. A source failure leaves its
last known state and age visible and does not freeze healthy sources. Never replace unknown
with zero, idle, empty or green. These are functional freshness limits, not speed claims.

## Persistent service and trust

Bundle a signed per-user ControlService managed by `SMAppService`, communicating through
identity-checked local XPC. No root daemon, open conversation or window is required. UI quit
copy explains the background service; reopening reconnects to it. Stop after current work
drains new remote admissions. Logout/reboot are distinct availability events; there is no
pre-login execution or weakening of login, FileVault or screen-lock policy. Report revoked
background permission, missing Xcode/runtime and access failures as concrete setup states.
Direct internal installation uses hardened runtime and required documented entitlements;
do not promise Mac App Store sandbox isolation or introduce external release uploads.

Control approves a short-lived pairing request and authenticates Worker with mutual TLS
(certificate checks on both peers), using core's versioned bounded allowlisted protocol.
Use pinned installation identity, revocation, replay/frame/version rejection and protected
credential storage. Reject arbitrary shell commands and unpaired peers. Fixtures establish
endpoint construction; real signed pairing is separate acceptance. No source, repository
token, signing private key or provisioned account is sent to a Worker.

## Artifacts and dispatch

One authoritative Studio build prepares immutable simulator products, `.xctestrun`, declared
frameworks/resources/fixtures and a core manifest bound to exact candidate tree, plan,
configuration, Xcode build, SDK/architecture and partition selection. Transfer a complete
relocatable package, never all DerivedData. Validate paths, hashes, symlinks, modes and
signatures; rewrite only declared manifest paths. Transfer/collection stages have visible
resource limits and consume neither numbered compilation slots nor Studio simulator places.

Dispatch starts disabled and is enabled only per proven repository/worker/work type. Unit
partitions come first. Use the verifier's whole-plan manifest, expected identities and
residual partition; new tests must not disappear. Assign one current attempt generation per
partition. Worker admission remains machine-local and counts unmanaged simulator use. The
initial MacBook contributes one simulator globally, defaults to external power, and never
compiles/resolves packages. Local execution proceeds while remote transfer waits. Preserve
existing ticket order; no controller timeout imposes a new deadline on a healthy lease wait.
Use machine-specific observed duration weights and bounded suite groups without breaking
suite setup/isolation. Never export a Studio PID as another host's lease entitlement.

## Evidence authority and recovery

The Studio verifier alone validates raw `.xcresult`, logs, expected/actual test and bundle
identities, skip/failure details, environment, artifact hash and attempt identity. Core result
contracts assist; Control returns evidence to the verifier and never writes a full pass stamp.
Only complete, nonoverlapping required partitions/configurations of the unchanged candidate
can pass. Missing/zero/all-skipped/duplicate/unexpected coverage follows existing semantics;
counts or a Worker boolean cannot replace raw evidence. Verdicts remain 0 passed, 1 actual
failure and 2 unable to verify. Tests passed, Gate passed, Landed and Accepted stay distinct.
Existing runners retain plan selection, rebases, batching, special checks and final landing.

Journal before dispatch. Controller epochs and attempt generations fence delayed messages.
Execution renewal expires after 90 seconds without controller renewal, using worker-local
monotonic deadlines. Invalidate and reassign with a new generation; old results never pass.
Quarantine unreachable workers until reconciliation proves owned attempts stopped. Unknown
cleanup stays unavailable. Stop only owned process groups and claims. Reschedule only
infrastructure-inconclusive or never-started work; a genuine test failure is not retried to
green. Valid unrelated completed results remain valid. Restart reconciles journal, candidate,
owners and workers before dispatch; service loss never stops unrelated queues or creates proof.

## Simulator UI phase two

Enable remote simulator UI only after a real unit partition and complete local+remote gate
have accepted evidence. Reuse Worker-local UI gate ordering and existing product/signing,
fixture/result checks. A waiting worker keeps its real admission ticket. macOS pointer UI
and physical-device partitions remain on their owning Studio host. Custom gates opt in only
after explicit adapter equivalence evidence; observing a queue does not enable dispatch.

## Interface and acceptance

Use system type, SF Symbols and controls; warm near-white light mode, neutral charcoal dark
mode, quiet semantic colors, restrained 12 pt cards and 24 pt outer margins. Resource rows
are 44–52 pt; machine headings 18–20 pt, job text 13–14 pt, secondary labels 11–12 pt. Use
monospaced digits for counts/durations only. Ordinary waiting is neutral. Status has text and
symbol as well as color. No decorative gauges, wallpaper graphs, browser shell or gradients.
At 1100×760 the overview shows the intended hierarchy; narrow windows move Waiting into a
section, preserve useful inspector width and avoid horizontal scrolling for basic content.
Keyboard, VoiceOver, system text size, Reduce Motion, increased contrast and light/dark are
required. Strings/accessibility/plurals use en/es/de/fr/ja catalogs; tracker titles stay original.

Capture labelled fixture states: idle, mixed load, long titles, all pools full, disconnected
worker, unavailable observer, blocked physical device and failed partition, both appearances
and desktop/compact widths. Inspect/refine and present one consolidated first-look set to
Greg. Fixtures, tests and agent review do not create his visual approval. Native captures can
be produced headlessly; on-glass presentation timing remains unmeasured.

Real acceptance records separately: live source correlation and freshness; unchanged observed
state; one global laptop slot with competitors; identical product/environment; real unit;
complete gate with Studio-only proof and existing runner landing proof; failure/fencing;
signed install, pairing, close/reopen, pause/drain, logout/restart/revoked permission; native
visual approval. No evidence exists yet. A separate representative local-versus-assisted
comparison is an acceptance experiment on quiet `spike` leases on each host, with occupancy
beside every timing. It schedules no benchmark and makes no prior speedup or 16 GB claim.

## Planned layout

`SignalboxControl.xcodeproj`, `Apps/Control/`, `Services/ControlService/`,
`Tests/SignalboxControlTests/`, `Tests/ControlServiceTests/`, `Tests/ControlCaptureTests/`,
`Resources/Localizable.xcstrings`, `scripts/run-control.sh`, `test/run.sh` and
`docs/ACCEPTANCE.md` define the layout. S-01 implements the native app, fixture tests,
catalog and launch paths; service and later tests remain planned.
S-01 establishes Swift Testing, isolated fixture rendering, injected clock/roots/transport/
process/executor seams and the genuine test/launch entrypoints. Core is consumed at a
recorded landed revision; shared contracts are never copied into this repo.
