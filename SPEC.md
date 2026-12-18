# Signalbox Control — Specification

Status: native fixture foundation implemented; live observation and service implementation pending.
v1.0.0 builds the Studio control application and its persistent service. The [canonical architecture](https://github.com/Pipe-Nightmare/signalbox-core/blob/master/docs/ARCHITECTURE.md) preserves the complete system
contract; this file defines Control's ownership within the three-repository layout.
The original Buildroom umbrella draft is unpublished planning provenance, not landed code.

## Product boundary

Build a beautiful, quiet SwiftUI macOS application named **Signalbox Control** with AppKit
where native integration needs it. The Studio remains controller and build host. Control
observes existing runners and distributes eligible partitions inside their existing gates.
It never becomes a merge runner, pushes a branch, cancels/reorders queues or resizes pools.
Closing a window or quitting the UI must leave service-owned work running.
No website, cloud scheduler, remote compilation or remote macOS pointer testing is included.

## Native Studio monitoring

v1.1.0 extends Signalbox Control to a native macOS and iPadOS app with shared SwiftUI
presentation, read models and remote client. Mac Studio remains the only controller and
runs the existing ControlService, runners, jobs and queues and records results. The
MacBook and iPad display Studio-published observations. Keep the Mac's local Studio
connection, existing menu-bar meter and window behaviour. A Mac configured for remote
viewing explicitly selects and labels the Studio. An unavailable remote Studio never
causes a switch to the MacBook's own readings. iPadOS uses the remote client and has a
touch-first dashboard with native navigation, an inspector appropriate to window width,
Dynamic Type and VoiceOver. The native targets build separately over shared code, with
platform-only integration kept in the appropriate target.

### Viewer trust and read boundary

A viewer connects over an owner-configured private route. The service publishes a
versioned, bounded, allowlisted monitor projection from its existing readings. The
service verifies a viewer-only credential and the app verifies the configured Studio
identity before displaying live data. Route access alone grants no viewer access.
Enrollment and revocation are owner-authorized and separate from Worker enrollment.
Store client credentials in the platform Keychain. Refuse untrusted or changed host
identity, unapproved or revoked viewers and incompatible protocol versions. The viewer
endpoint stays disabled until explicitly configured. Keep credentials, local paths,
commands and raw logs out of the projection, logs and fixtures. The remote protocol
cannot call the local service's drain or access Worker, execution, queue mutation,
file access or arbitrary command operations. Changing or closing a viewer affects only
the view.

### Viewer readings and reconnect

The shared client labels the Studio and the connection state. It reads a whole snapshot
on connect and reconnect, keeps source identity and age, and rejects old or out-of-order
responses. A connection loss can display the last authorized in-memory reading marked
last known, stale or unavailable. With no reading, show unavailable. A host or
credential change, untrusted identity, definitive authorization refusal, or incompatible
protocol stops automatic retry and hides cached readings until a fresh authorized
connection succeeds. Retry temporary interruptions with backoff, and refresh when the
iPad returns to the foreground. Never present unavailable data as idle or current.

The window on both platforms reads Studio slots and current jobs, keeps merge runners
separate from resource admission waits, and shows Studio-recorded results with their
provenance. Missing queue/result sources remain unknown. The Mac menu-bar meter and
window use the same selected Studio reading and one refresh session. The iPad uses
touch-sized selection controls and native navigation from the dashboard to details even
in a narrow window. A browser, separate viewer product and remote work controls are
outside this milestone.

### Viewer verification

Keep transport/projection tests and fixture captures, app-target builds, and the real
Studio, MacBook and iPad journey as separate evidence. On a signed, authorized setup,
compare the same stable source identities, values and ages on the Studio, the MacBook,
and the physical iPad. Record close/reopen, background/foreground, disconnect and
recovery, and revocation. Observe changes from existing legitimate workload; viewing
does not start work or change admissions or authority. If credentials, the private
route, signing or hardware are unavailable, record which prerequisite is missing.
This milestone plans installable native targets and verification with an authorized
setup. Release, distribution, uploads and changes to live service installation or
network configuration require their own authorization.

## Verification observations for agents

In v1.2.0 one authorized read of the Studio service returns a versioned JSON snapshot.
Use [viewer trust](#viewer-trust-and-read-boundary), [freshness](#freshness) and the
existing collection cadence. Read only already observed facts. Report source, age,
generation, sequence and reason for missing or stale data per section. Use opaque
scoped identifiers. Keep exact candidate commit and tree for the authorized reader.
Never include account or machine names, credentials, paths, command text or raw logs.
Bound records, bytes and retained history at the source. Document limits, schema,
consistent ordering, truncation, error codes and legacy behavior with a synthetic example.

Show availability and suitability separately for each resource. Keep resource waits,
runner state and partition execution distinct. A heartbeat confirms contact. Progress
requires a witnessed phase transition or advancing count on the same attempt.
Explain stalls only with direct evidence. Record stage coverage and the initiating
verifier’s own exit separately from candidate completeness, landing and acceptance.

Use recorded durations only. Separate lease waits, UI waits, simulator preparation
and execution. Mark overlap and gaps. Flag comparable repeated work for inspection
without promising savings or waiving a check. The read path is optional. Losing it
must leave admissions, renewals, dispatch, gate execution and local fallback unchanged.

## Native overview

The first screen answers what is running, where it is running, what is waiting and what
prevents progress, and shows at a glance how fully the Studio's capacity is being used. A
native toolbar carries Signalbox's mark and name, the connection state, freshness, search
and the inspector control. There is one window ([D-07](DECISIONS.md)): pools sit in the
centre as rows of slot tiles, the work waiting for each pool queues behind it, merge queues
sit beside them, and an inspector opens as a sidebar when a slot or job is selected. A narrow
or compact window shows one of those regions at a time ([D-10](DECISIONS.md) settles how they
are reached). Activity stays a bounded journal; where it opens is settled when it is built.
Machines are drawn as tracks; physical devices sit under their owning host. Show all
configured numbered and reserved build/gate/UI/interactive/render pools, simulator claims,
physical-device claims and admission tickets. Discover capacity; do not hardcode today's
configuration. Reserved pools are distinct, not extra capacity added to numbered slots.

Rows show repository, work title, stage, duration and an observed blocker. Testing is
labelled Testing. Batch rows disclose every included slice/bug and title. A job with no
linked identity stays marked unlinked and is titled by what its lease label says, not by the
word unlinked. Determinate progress needs real counts; elapsed time is never percent.
Memory shows observed pressure, compression, swap and physical memory, not a free-byte
health guess. Missing capacity never becomes fake empty tiles. Keep ordering and selection
stable, with virtualized rows, bounded history and paginated details.

Merge queues are drawn as their Lockkeeper runners ([Merge runners](#merge-runners)), preserving each runner's own
state. Resource
queues describe admission waits, holders, position and reason. They are separate sections
with repository and machine filters. Parent gates and child partitions link without double
counting throughput. Activity is a bounded lifecycle journal, not an unbounded terminal.
The inspector exposes candidate, branch, all batch members, attempts, environment, source
provenance and safe evidence links. Untrusted branch/log text is never executed as a command.

## Studio board redesign

For v1.1.1 [D-52](docs/decisions/D-52.md) and the
[Studio board specification](docs/STUDIO-BOARD.md) take precedence over earlier
layout descriptions in Native overview and Interface and acceptance. Apply the
new arrangement to the local Studio and both authorized native viewers. Keep
[honest occupancy](#honest-occupancy), [freshness](#freshness), [viewer trust](#viewer-trust-and-read-boundary)
and existing authority boundaries throughout.

## Work visibility and interface refinement

For v1.1.2 refine the [Studio board](docs/STUDIO-BOARD.md) as follows.
The board stays one native window. Keep its title fixed when content overflows.
Put **Queues** beside numbered occupancy with separate labelled counts of
waiting resource requests and waiting merge changes. A free slot can coexist
with a blocked change. Keep active batches, held work and attention visible
apart from waiting counts. Never add queue lengths together or count a ticket
again for every resource it needs. Show zero only for observed empty coverage.

### Reading a queue

Open one read-only surface from the board, Compact, the short meter menu
or iPad. Preserve [D-10](docs/decisions/D-10.md) by revealing and focusing
the queue region with ⌘2 when wide and showing the queue view when narrow.
Keep the board summaries. Filter the full lists by project, machine or resource
and retain a route back to all work. A count without identities opens an
explanation of coverage. Offer the first request only where order is known.

- Keep each admission lane and each configured Lockkeeper runner distinct.
  Preserve source order. Show recorded position, project, work, wait age,
  stage and blocker where available. A holder does not establish a cause.
  Never substitute a snapshot age or gate duration for time in queue.
  Show missing facts explicitly. Mark stale, unavailable and truncated feeds.
  Never predict a start or order different queues against one another.
- Show the runner's current batch and links to work on either Mac only
  through exact recorded identities. Follow one admitted ticket to its slot
  without duplicating it. Clear uncertain selections. Never match by display
  text, process number alone, row position or timing. Follow
  [D-38](docs/decisions/D-38.md) and [D-39](docs/decisions/D-39.md).
  Croisquessein owns dispatch and the change's journey to master.
  No new queue sources, polling, control actions, gate powers or full history.
- Preserve the [viewer boundary](#viewer-trust-and-read-boundary).
  Publish only bounded safe facts, using opaque links where provable.
  Older peers may lack links. On refusal clear private data everywhere and
  offer Viewer Setup. On temporary loss mark retained authorized observations
  with their age. Use the configured Studio consistently across all surfaces.

### Visual priorities

Keep the S mark, native controls, yellow activity and stable numbered places.
Make cards shallower together when short. Move configuration to source detail.
Use Compact for the next requests or selected project and elapsed time.
Keep exceptions beside their source with independent timestamps. Give the
Studio one machine row. Group inactive devices but keep blockers visible.
Use words and symbols with colour, reserving red for failures needing action.
Keep keyboard focus visible without outlining whole regions on click.
Offer a collapsible chart with a labelled cursor and visible gaps.

Lead with work, machine and progress. Put identifiers in diagnostics.
Lead result pages with the project, verdict and missing evidence above
machine summaries and technical references. Stack long labels and values.
Distinguish time limits from test failures only on direct evidence.
Keep tests, overall checks, landing and acceptance separate.
Keep appearance and alerts in Settings. Name what continues or ends on quit.
An alert opens the matching work or explains its absence. Show one warning
when enabled alerts cannot be delivered.

### Review matrix

Use the [native checks](docs/STUDIO-BOARD.md#review) and default hosted
schemes. Add 1470 × 680, five runners at 1024 × 768 and the final row at
640 × 600. Preserve the 1100 × 760 selected fit. Compare idle, one busy,
full and Compact at 480 × 420. Rehearse a blocked merge beside free capacity,
a waiting build becoming active, another waiting change, one missing reason
and a stale source. Compare the same readings in Studio, remote Mac and iPad.
Use the [overview replay](SLICES.md) and the [loopback command](docs/slices/v1.1.1/S-128.md).
Use a fresh absolute evidence directory in OUT for Pad reference captures.
Run the named Pad suites on the reference simulator with
`TEST_RUNNER_SIGNALBOX_PAD_CAPTURES="$OUT"` and separately use
`--device studio-ipad` for suitable hardware checks.

Inspect split view, accessibility3, long translations, both appearances,
system appearance, keyboard and focus return. Record real resizing, clicks,
scrolling, VoiceOver and physical comparisons separately under the appropriate
leases. Keep [D-08](docs/decisions/D-08.md) unchanged. Check meaning in the
still final frame. Keep unavailable evidence explicit. A hosted render cannot
prove hardware behaviour or visual acceptance.

## Pure observation and identity

Control's service consumes structured, genuinely read-only `claude-config` snapshots for leases, pools and devices,
and reads Lockkeeper's status files for merge queues ([D-38](DECISIONS.md)).
Existing lease `status()` functions can acquire locks or prune claims; never use them as
pure observers. Opening/refreshing must not acquire/prune/create locks, boot simulators,
clean caches, build, test, fetch Git or change capacities. Fixture fingerprints prove this,
including missing roots, partial records, stale owners and reused PIDs. The resource owner
alone cleans its state. Resolve Git common directories and each queue's configured source.
Merge queues come only from Lockkeeper's `queue-observation-v2.json` ([D-38](DECISIONS.md)); a queue still on its
old runner is not shown until it moves, and no v1 publication or claude-config queue report is read.

Reuse core identities: machine installation UUID, boot/session plus process-start identity,
resource tuple, run ID, repo, branch/submitted commit, exact candidate commit/tree, all batch
members, gate/plan/configuration, partition and attempt generation. Keep supplied, inferred
and unknown metadata distinct. Cache tracker titles by repository and source revision.
Never silently extend the existing twelve-column queue log; correlation uses versioned metadata.

## Merge runners

Lockkeeper is the one merge-queue runner every queue moves to; each runner writes `queue-observation-v2.json`
(schema `lockkeeper-observation/v2`) under its repository's git common directory every cycle and every 30 seconds
while a gate runs. Control reads that file and nothing else for merge queues ([D-38](DECISIONS.md)). Which files it
reads is the caller's configuration; Control bundles, defaults and discovers none ([D-40](DECISIONS.md) settles its
form). Opening a file is the whole observation: no lock, no git, no fetch, no call to Lockkeeper.

A publication is current only when its schema is `lockkeeper-observation/v2`, it is a regular file of at most 1 MiB,
its `source.key` is the configured queue's, and it has not passed its own `expires_at`. Anything else shows the queue
unknown with that reason, keeping the last good publication as last known with its age. Lockkeeper's own words, its
twelve member states, the runner's `running`, `stopped` or `shadow`, the batch tier and the gate's stage, are shown
as themselves; an unfamiliar word stays neutral and verbatim.

Control shows the runners, the machine view ([D-39](DECISIONS.md)): each runner's state, its current batch with its
tier and members, the gate's stage and elapsed time, which build-lease slot the gate holds (a gate labels its slots
`lockkeeper <repo-key> <batch-id>`), the members waiting and those held with what each is held behind, the last red
batch with its failing test ids and the member it rejected, and the prose lane's state. An item's journey to master is
Croisquessein's, not drawn here. Control never enqueues, withdraws, retries or reorders.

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

Signalbox Control is meant to be beautiful, minimal and animated, and its subject is
utilisation: how fully the slots and devices are being used ([D-07](DECISIONS.md)). Use
system type, SF Symbols and native controls. No browser shell, no gradients and no ornament:
every figure, meter, strip and mark on screen is drawn from observed data. Keyboard,
VoiceOver, system text size, increased contrast and both appearances are required. The
system's Reduce Motion setting is not honoured ([D-08](DECISIONS.md)). Strings, accessibility
text and plurals use en/es/de/fr/ja catalogs; tracker titles and raw identifiers stay as written.

### Honest occupancy

These hold in every view, size and appearance, and at every point of a motion. Unknown is
never drawn as free, idle, empty or green. A pool whose source cannot be read draws no free
tile; a place last known held stays marked last known. Missing capacity never becomes an
empty tile. A holder whose process cannot be confirmed still occupies its place and is drawn
apart from a confirmed one. Reserved pools are never added to the numbered cap, in a figure,
a meter or a history. Ordinary waiting is neutral. Status has text and a symbol as well as
colour. Elapsed time is never a percentage. Nothing in the interface acquires, prunes,
cancels, reorders or writes to a lease or queue.

### Utilisation as the picture

Each pool is a row of tiles, one per place, drawn in the place's own order and keyed by its
slot, so a tile never moves because another was released. A held tile carries its job's name
and running time. One large figure states how many numbered build slots are occupied out of
the discovered cap; each reserved pool keeps its own smaller meter. Work waiting for a pool
stands behind it as outlined tiles in the owner's published order; a pool whose waits are
not recorded says so and never shows none. Waste is the one coloured exception to neutral
waiting: a free place while work waits for that same pool, or an attached unclaimed device
while recorded simulator work waits ([D-09](DECISIONS.md) settles that signal). A pool with
every place held by a confirmed holder draws as one closed solid track, without celebration.
An allowance with no member takes one line.

### Utilisation history

The service retains, bounded to the last 24 hours, which holder occupied each place, by
monotonic receipt time, and keeps that day in a file in its own storage so that it survives a
restart or a reboot ([D-12](DECISIONS.md)). Each slot shows that day as a strip, and the numbered
pool states hours at full, peak occupancy and idle slot-minutes. Time the service did not
observe, including while it was stopped, is unknown: it is neither idle nor held, it is left
out of every figure, and the figures say how much of the day they cover. A stored day that
cannot be read is unknown, never idle, and never stops the service. History is never gate or
landing evidence.

### Machines and devices as tracks

The Studio, each linked Worker and the devices under their host are drawn as tracks divided
into block sections, in the manner of a signal-box diagram: one track per machine, one block
per pool or device. A device is a glyph: lit when attached and usable, carrying a lock when
locked, dimmed when unavailable or missing. An unknown device is drawn as unknown, never as
dimmed. Its state keeps its word for VoiceOver, and its claim and waiters stay separate from
simulator capacity. A Worker's track shows only what that Worker reported, with its link state.

### Menu-bar meter

A menu-bar item shows the numbered build slots as segments with the window shut. It is fed by
the same service observation as the window, never by a loop a window owns, and it draws
unknown as unknown. It offers the window and controls no lease or queue.

### Palette, type and appearance

Dark is the primary design. Colours are named roles in the asset catalogue, each with a dark
and a light value; views use the roles, never inline system colours. In dark the surface is
near-black `#111315` and a held place is hazard yellow `#FFD400`. A free place is hollow. An
unconfirmed holder has its own colour that cannot be mistaken for held; waste and
needs-attention have theirs. An appearance setting offers Dark, Light or Follow system and
defaults to Dark whatever the system says. Type has four styles: one large numeral, titles,
body text, and monospace for identifiers only; counts and durations use monospaced digits.
Content sits on one surface parted by spacing and hairlines, inside 24 pt outer margins, and
not in a bordered box per row.

### Quiet chrome

The logo, name, connection label and view title live in the toolbar, not above the content.
Standing explanations (that the view is read-only, that it is not gate or landing evidence)
wait behind an info control and appear in line only beside a state that calls for one. A
fixture, replay or exported capture is still labelled as such on its face. A source that
could not be read is a small state on its own section, never the largest text on a screen
whose other sources are current. A fact true of a whole queue is said once for the queue. A
read age is shown only once its source is stale; last-known data always keeps its age.

### Legible work

A lease label is read into project, slice and kind where its shape allows; a label that does
not parse is shown whole and never guessed at. Owner states that need Greg, such as
needs-intervention and conflict, are coloured and marked apart from queued; an unfamiliar
state word stays neutral and verbatim. An identifier that embeds a process number is shown as
what it means, such as the gate and the project whose queue holds it; where that cannot be
established the parsed label or the raw identifier stands. The raw identifier always stays
reachable in hover text, the inspector and every export.

### Motion

Motion shows a change that was observed and never invents one. A place fills when taken and
drains when released, with a spring, its label fading in. A waiting ticket travels from the
queue into the slot it was admitted to, only where the reading shows the new holder is that
ticket. Counts roll to their new value; running times tick between reads while their source
is current and stop when it is not. Held places breathe very slowly; stale data loses its
colour by degrees. Views crossfade ([D-10](DECISIONS.md)). Status symbols move with the state
they stand for. Because Reduce Motion is not honoured, no state is carried by motion alone:
the still final frame says everything the motion said. A capture renders that final frame
unless it names a point of a motion, and any motion can be reviewed headlessly as a strip of
frames at named points.

### Direct interaction

Resting the pointer on a tile gives its whole untruncated label and raw identifiers.
Selecting a slot opens its job in the inspector sidebar. A tile's menu copies its holder's
process ID, and reveals its worktree where a path is published ([D-11](DECISIONS.md)). No
action anywhere writes to, signals or reorders anything. The window resizes with its content
from compact to wide, with no horizontal scrolling for basic content. A compact mode can
float above other windows; it is never on by default and no launcher turns it on. Arrow keys
move the selection across slots; Command-1 to Command-3 reach the views ([D-10](DECISIONS.md)).
In a narrow or compact window the pools, the queue and the inspector are three views shown one
at a time, which the shortcuts pick; in the wide window the same shortcuts move keyboard focus
to the pools, the queue and the inspector sidebar.

### Attention

One notification is posted when a place is found held by a process that is gone, and one when
a branch enters a state that needs Greg. A notification clears nothing and offers no action
on a lease or queue. Permission is asked for only by an explicit action in the app, never at
launch: the Studio is usually unattended, and a prompt nobody answers must not block the app
or return. Without permission the same items show in the window and the menu-bar item.

### Captures and review

A default capture is 1100×760 and shows the intended hierarchy; a capture can also name a
size and an appearance. Capture labelled fixture states: idle, mixed load, long titles, all
pools full, one slot free, disconnected worker, unavailable observer, blocked physical device
and failed partition, in both appearances and at desktop and compact widths. Inspect/refine
and present one consolidated first-look set to Greg. Fixtures, tests and agent review do not
create his visual approval; his own look is the acceptance of each interface feature. Native
captures can be produced headlessly; on-glass presentation timing remains unmeasured.

### Real acceptance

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
