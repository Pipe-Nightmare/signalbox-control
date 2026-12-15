# Signalbox Control — Slices

The version directories below hold the live queue. Links under **Moved briefs** preserve existing references.

These eighteen planned slices build v1.0.0 — Studio verification control. [SPEC.md](SPEC.md) wins.
S-01 implements the native app and permanent fixture/test seams; later paths remain proposed. S-01 provides native
fixture/test seams; S-02 makes observation live. Local endpoint construction precedes paired
acceptance, avoiding circular consumer dependencies. Product acceptance remains pending in
[ROADMAP-LINKS.md](ROADMAP-LINKS.md). No cost report/whole-scene benchmark exists and no
ordinary slice asks for timings. No install, release or upload is part of this planning cut.

Five first-link slices, S-19 to S-23, were added on 2026-12-08. They build the listener, pairing approval and
readiness transport that S-12 and S-18 assumed and no slice named. Greg's ruling the same day, in the run's
tracking session, brought the MacBook link forward: they are taken ahead of the other open slices, in ID order.

Fifty interface slices, S-24 to S-73, were added on 2026-12-08. They build the ten interface features F-12 to F-21,
which record the list of 38 interface improvements Greg accepted that day ([D-07](DECISIONS.md),
[D-08](DECISIONS.md)); a brief cites the list as "item N". They sit under v1.0.0 because that milestone is still in
progress and these features were added to it: the gap case `/cut-slices` allows, as S-19 to S-23 used it. No earlier
row is reworded. S-34, S-61, S-67 and S-71 each wait on an open decision (D-09, D-10, D-11). Their order, lanes and
the pairs that can run side by side are in [LANES.md](LANES.md#interface-stream). No brief asks for a timing, and none
handles the Reduce Motion setting.

On 2026-12-09 Greg ruled D-09 to D-12 ([DECISIONS.md](DECISIONS.md)): S-61 and S-71 are cleared to be built as
written; S-34 and S-67 no longer wait on a decision but on two shared-tooling changes named in
[docs/INTEGRATION.md](docs/INTEGRATION.md#claimed-external-contracts-not-existing-implementation); and S-74 was added
under F-13 so the slot history survives a restart, making fifty-one interface slices.

Eight Lockkeeper slices, S-75 to S-82, were added on 2026-12-11. Lockkeeper is the one merge-queue runner every queue
is moving to, and Greg ruled that day that Control reads only its status file, with no backwards compatibility
([D-38](DECISIONS.md)), and shows the runners while Croisquessein shows each item's journey ([D-39](DECISIONS.md)).
They build F-22 and F-23 under v1.0.0, as the gap case above. Lockkeeper S-12 has landed and its
[schema and example fixtures](Tests/Fixtures/lockkeeper/SOURCE.md) are available here. S-75 is ready.
S-76, the live reading, follows S-75 (D-40 ruled 2026-12-11).

**The overview replay** is
`scripts/run-control.sh --observe-snapshot <abs>/Tests/Fixtures/studio-full.json --pools-snapshot <abs pools fixture> --runner-snapshot <abs>/Tests/Fixtures/lockkeeper/mixed.json --devices-snapshot <abs>/Tests/Fixtures/devices-mixed.json --destination overview --capture <abs out>`,
headless, with the pools fixture the brief names (`pools-full.json` when it names none) and any option it adds.
`--built` as the first argument reuses a build that verification already made. **Dark** adds `--appearance dark`
(S-24). **The overview export** is the same command with `--capture-format inspector-json`, which writes the pools
content as JSON. A **plain capture** names no motion option.

For historical briefs before S-77, use `--runner-snapshot <abs>/Tests/Fixtures/lockkeeper/mixed.json`
where the brief names the old queue fixture.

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

[Slice records](docs/slices/v1.0.0/). Each slice carries its status, lane and dependencies.

The final Lane column assigns ownership under [LANES.md](LANES.md); existing prerequisites
and acceptance still govern readiness. A free lane does not make its slices eligible.

| ID | Slice | Done when | Depends on | Landed | Lane |
|---|---|---|---|---|---|
<!-- tracker-records: docs/slices/v1.0.0/S-*.md rows -->

<!-- tracker-records: docs/slices/v1.0.0/S-*.md bodies -->

## v1.1.0 — Native Studio monitoring

[Slice records](docs/slices/v1.1.0/). Each slice carries its status, lane and dependencies.

The authenticated Mac reading comes first. The iPad uses the same remote client after
its trust and recovery path has landed. [Lane ownership and readiness](LANES.md#native-studio-monitoring-stream)
cover this stream while v1.0.0 remains current.

| ID | Slice | Done when | Depends on | Landed | Lane |
|---|---|---|---|---|---|
<!-- tracker-records: docs/slices/v1.1.0/S-*.md rows -->

<!-- tracker-records: docs/slices/v1.1.0/S-*.md bodies -->

## Parked

Release, submission and upload are outside this construction stream.

[Parked records](docs/slices/parked/). Parked 2026-12-15 by Greg's MVP ruling ([D-48](DECISIONS.md)): S-14 (simulator UI), S-16 (queue-to-proof inspector), S-17 (first-look review), S-18 (two-host rollout) and S-99 to S-107, the whole of v1.2.0 (verification observations for agents). Each keeps its ID, brief and dependencies; move its record back into a version folder to schedule it again. S-12 and v1.1.0 stay scheduled.

| ID | Slice | Done when | Depends on | Landed | Lane |
|---|---|---|---|---|---|
<!-- tracker-records: docs/slices/parked/S-*.md rows -->

<!-- tracker-records: docs/slices/parked/S-*.md bodies -->

## Moved briefs

<a name="s-02--a-live-studio-observation-stays-read-only"></a>
- [S-02 — A live Studio observation stays read only](docs/slices/v1.0.0/S-02.md)

<a name="s-03--every-job-retains-its-batch-identity"></a>
- [S-03 — Every job retains its batch identity](docs/slices/v1.0.0/S-03.md)

<a name="s-04--every-configured-pool-and-wait-has-an-owner"></a>
- [S-04 — Every configured pool and wait has an owner](docs/slices/v1.0.0/S-04.md)

<a name="s-05--physical-devices-stay-beneath-their-host"></a>
- [S-05 — Physical devices stay beneath their host](docs/slices/v1.0.0/S-05.md)

<a name="s-06--closing-control-leaves-its-service-running"></a>
- [S-06 — Closing Control leaves its service running](docs/slices/v1.0.0/S-06.md)

<a name="s-07--only-paired-workers-reach-the-controller"></a>
- [S-07 — Only paired workers reach the controller](docs/slices/v1.0.0/S-07.md)

<a name="s-08--worker-readiness-names-its-blocker"></a>
- [S-08 — Worker readiness names its blocker](docs/slices/v1.0.0/S-08.md)

<a name="s-09--a-sender-names-the-exact-immutable-product"></a>
- [S-09 — A sender names the exact immutable product](docs/slices/v1.0.0/S-09.md)

<a name="s-10--one-unit-partition-has-a-current-attempt"></a>
- [S-10 — One unit partition has a current attempt](docs/slices/v1.0.0/S-10.md)

<a name="s-11--only-the-studio-verifier-can-finish-the-gate"></a>
- [S-11 — Only the Studio verifier can finish the gate](docs/slices/v1.0.0/S-11.md)

<a name="s-12--a-real-unit-gate-uses-one-built-product"></a>
- [S-12 — A real unit gate uses one built product](docs/slices/v1.0.0/S-12.md)

<a name="s-13--lost-authority-stays-fenced-across-restart"></a>
- [S-13 — Lost authority stays fenced across restart](docs/slices/v1.0.0/S-13.md)

<a name="s-14--simulator-ui-waits-behind-the-worker-gate"></a>
- [S-14 — Simulator UI waits behind the Worker gate](docs/slices/parked/S-14.md)

<a name="s-15--each-source-retains-its-own-live-age"></a>
- [S-15 — Each source retains its own live age](docs/slices/v1.0.0/S-15.md)

<a name="s-16--one-inspector-follows-queue-to-proof"></a>
- [S-16 — One inspector follows queue to proof](docs/slices/parked/S-16.md)

<a name="s-17--the-native-hierarchy-earns-a-first-look"></a>
- [S-17 — The native hierarchy earns a first look](docs/slices/parked/S-17.md)

<a name="s-18--two-hosts-install-drain-and-fall-back-safely"></a>
- [S-18 — Two hosts install, drain and fall back safely](docs/slices/parked/S-18.md)

<a name="s-19--the-studio-holds-its-own-link-identity"></a>
- [S-19 — The Studio holds its own link identity](docs/slices/v1.0.0/S-19.md)

<a name="s-20--a-pairing-request-shows-the-workers-code"></a>
- [S-20 — A pairing request shows the Worker's code](docs/slices/v1.0.0/S-20.md)

<a name="s-21--only-the-workers-code-approves-it"></a>
- [S-21 — Only the Worker's code approves it](docs/slices/v1.0.0/S-21.md)

<a name="s-22--a-paired-workers-own-report-backs-its-card"></a>
- [S-22 — A paired Worker's own report backs its card](docs/slices/v1.0.0/S-22.md)

<a name="s-23--the-live-overview-shows-a-linked-worker"></a>
- [S-23 — The live overview shows a linked Worker](docs/slices/v1.0.0/S-23.md)

<a name="s-24--a-capture-renders-in-the-appearance-it-is-asked-for"></a>
- [S-24 — A capture renders in the appearance it is asked for](docs/slices/v1.0.0/S-24.md)

<a name="s-25--every-tile-sits-in-its-slots-own-position"></a>
- [S-25 — Every tile sits in its slot's own position](docs/slices/v1.0.0/S-25.md)

<a name="s-26--the-overview-wears-the-named-palette"></a>
- [S-26 — The overview wears the named palette](docs/slices/v1.0.0/S-26.md)

<a name="s-27--each-pool-is-a-row-of-large-tiles-naming-its-job"></a>
- [S-27 — Each pool is a row of large tiles naming its job](docs/slices/v1.0.0/S-27.md)

<a name="s-28--one-large-figure-says-how-full-the-build-slots-are"></a>
- [S-28 — One large figure says how full the build slots are](docs/slices/v1.0.0/S-28.md)

<a name="s-29--a-capture-can-show-any-point-of-a-change-between-two-readings"></a>
- [S-29 — A capture can show any point of a change between two readings](docs/slices/v1.0.0/S-29.md)

<a name="s-30--a-slot-fills-when-taken-and-drains-when-released"></a>
- [S-30 — A slot fills when taken and drains when released](docs/slices/v1.0.0/S-30.md)

<a name="s-31--the-windows-layout-stops-sharing-the-captures-fixed-frame"></a>
- [S-31 — The window's layout stops sharing the capture's fixed frame](docs/slices/v1.0.0/S-31.md)

<a name="s-32--waiting-work-stands-behind-its-pool-as-ghost-tiles"></a>
- [S-32 — Waiting work stands behind its pool as ghost tiles](docs/slices/v1.0.0/S-32.md)

<a name="s-33--a-free-slot-is-marked-while-work-waits-for-it"></a>
- [S-33 — A free slot is marked while work waits for it](docs/slices/v1.0.0/S-33.md)

<a name="s-34--an-idle-attached-device-is-marked-while-simulator-work-waits"></a>
- [S-34 — An idle attached device is marked while simulator work waits](docs/slices/v1.0.0/S-34.md)

<a name="s-35--a-full-pool-closes-into-one-solid-track"></a>
- [S-35 — A full pool closes into one solid track](docs/slices/v1.0.0/S-35.md)

<a name="s-36--the-overviews-text-follows-four-named-styles"></a>
- [S-36 — The overview's text follows four named styles](docs/slices/v1.0.0/S-36.md)

<a name="s-37--the-overview-is-one-surface-parted-by-hairlines"></a>
- [S-37 — The overview is one surface parted by hairlines](docs/slices/v1.0.0/S-37.md)

<a name="s-38--queues-and-inspector-match-the-overview"></a>
- [S-38 — Queues and Inspector match the overview](docs/slices/v1.0.0/S-38.md)

<a name="s-39--link-and-replay-panels-match-the-overview"></a>
- [S-39 — Link and replay panels match the overview](docs/slices/v1.0.0/S-39.md)

<a name="s-40--the-app-opens-dark-unless-told-otherwise"></a>
- [S-40 — The app opens dark unless told otherwise](docs/slices/v1.0.0/S-40.md)

<a name="s-41--the-header-moves-into-the-toolbar"></a>
- [S-41 — The header moves into the toolbar](docs/slices/v1.0.0/S-41.md)

<a name="s-42--standing-disclaimers-wait-behind-an-info-control"></a>
- [S-42 — Standing disclaimers wait behind an info control](docs/slices/v1.0.0/S-42.md)

<a name="s-43--a-read-age-appears-only-once-a-source-is-stale"></a>
- [S-43 — A read age appears only once a source is stale](docs/slices/v1.0.0/S-43.md)

<a name="s-44--one-sources-failure-stays-a-small-state-on-its-own-section"></a>
- [S-44 — One source's failure stays a small state on its own section](docs/slices/v1.0.0/S-44.md)

<a name="s-45--a-queue-says-what-is-not-published-once"></a>
- [S-45 — A queue says what is not published once](docs/slices/v1.0.0/S-45.md)

<a name="s-46--a-branch-that-needs-him-no-longer-looks-queued"></a>
- [S-46 — A branch that needs him no longer looks queued](docs/slices/v1.0.0/S-46.md)

<a name="s-47--a-lease-label-reads-as-project-slice-and-kind"></a>
- [S-47 — A lease label reads as project, slice and kind](docs/slices/v1.0.0/S-47.md)

<a name="s-48--a-device-is-a-glyph-lit-locked-or-dimmed"></a>
- [S-48 — A device is a glyph: lit, locked or dimmed](docs/slices/v1.0.0/S-48.md)

<a name="s-49--the-studio-and-its-devices-are-one-track-with-block-sections"></a>
- [S-49 — The Studio and its devices are one track with block sections](docs/slices/v1.0.0/S-49.md)

<a name="s-50--each-linked-worker-is-a-track-beside-the-studios"></a>
- [S-50 — Each linked Worker is a track beside the Studio's](docs/slices/v1.0.0/S-50.md)

<a name="s-51--the-service-remembers-who-held-each-slot-for-a-day"></a>
- [S-51 — The service remembers who held each slot for a day](docs/slices/v1.0.0/S-51.md)

<a name="s-52--each-slot-shows-its-last-24-hours-as-a-strip"></a>
- [S-52 — Each slot shows its last 24 hours as a strip](docs/slices/v1.0.0/S-52.md)

<a name="s-53--the-days-use-reads-as-three-figures"></a>
- [S-53 — The day's use reads as three figures](docs/slices/v1.0.0/S-53.md)

<a name="s-54--the-menu-bar-shows-the-build-slots-with-the-window-shut"></a>
- [S-54 — The menu bar shows the build slots with the window shut](docs/slices/v1.0.0/S-54.md)

<a name="s-55--the-motion-export-names-the-ticket-admitted-to-a-slot"></a>
- [S-55 — The motion export names the ticket admitted to a slot](docs/slices/v1.0.0/S-55.md)

<a name="s-56--an-admitted-ticket-travels-from-the-queue-into-its-slot"></a>
- [S-56 — An admitted ticket travels from the queue into its slot](docs/slices/v1.0.0/S-56.md)

<a name="s-57--running-times-tick-between-reads"></a>
- [S-57 — Running times tick between reads](docs/slices/v1.0.0/S-57.md)

<a name="s-58--a-changed-count-rolls-to-its-new-value"></a>
- [S-58 — A changed count rolls to its new value](docs/slices/v1.0.0/S-58.md)

<a name="s-59--held-slots-breathe"></a>
- [S-59 — Held slots breathe](docs/slices/v1.0.0/S-59.md)

<a name="s-60--stale-data-loses-its-colour-by-degrees"></a>
- [S-60 — Stale data loses its colour by degrees](docs/slices/v1.0.0/S-60.md)

<a name="s-61--views-crossfade"></a>
- [S-61 — Views crossfade](docs/slices/v1.0.0/S-61.md)

<a name="s-62--status-symbols-move-with-the-state-they-stand-for"></a>
- [S-62 — Status symbols move with the state they stand for](docs/slices/v1.0.0/S-62.md)

<a name="s-63--resting-on-a-tile-shows-its-whole-label"></a>
- [S-63 — Resting on a tile shows its whole label](docs/slices/v1.0.0/S-63.md)

<a name="s-64--a-tiles-menu-copies-its-holders-process-id"></a>
- [S-64 — A tile's menu copies its holder's process ID](docs/slices/v1.0.0/S-64.md)

<a name="s-65--the-pools-and-the-queue-share-one-screen"></a>
- [S-65 — The pools and the queue share one screen](docs/slices/v1.0.0/S-65.md)

<a name="s-66--selecting-a-slot-opens-its-job-in-a-sidebar"></a>
- [S-66 — Selecting a slot opens its job in a sidebar](docs/slices/v1.0.0/S-66.md)

<a name="s-67--a-tiles-menu-reveals-its-jobs-worktree"></a>
- [S-67 — A tile's menu reveals its job's worktree](docs/slices/v1.0.0/S-67.md)

<a name="s-68--the-window-resizes-with-its-content"></a>
- [S-68 — The window resizes with its content](docs/slices/v1.0.0/S-68.md)

<a name="s-69--a-compact-window-stays-above-the-others"></a>
- [S-69 — A compact window stays above the others](docs/slices/v1.0.0/S-69.md)

<a name="s-70--arrow-keys-move-the-selection-across-slots"></a>
- [S-70 — Arrow keys move the selection across slots](docs/slices/v1.0.0/S-70.md)

<a name="s-71--command-1-to-command-3-reach-the-views"></a>
- [S-71 — Command-1 to Command-3 reach the views](docs/slices/v1.0.0/S-71.md)

<a name="s-72--slot-names-read-as-what-they-mean"></a>
- [S-72 — Slot names read as what they mean](docs/slices/v1.0.0/S-72.md)

<a name="s-73--debris-and-a-branch-that-needs-him-each-raise-one-notification"></a>
- [S-73 — Debris and a branch that needs him each raise one notification](docs/slices/v1.0.0/S-73.md)

<a name="s-74--the-slot-history-survives-a-restart"></a>
- [S-74 — The slot history survives a restart](docs/slices/v1.0.0/S-74.md)

<a name="s-75--a-lockkeeper-runners-file-replays-as-its-merge-queue"></a>
- [S-75 — A Lockkeeper runner's file replays as its merge queue](docs/slices/v1.0.0/S-75.md)

<a name="s-76--the-service-reads-each-configured-runners-file-live"></a>
- [S-76 — The service reads each configured runner's file live](docs/slices/v1.0.0/S-76.md)

<a name="s-77--the-old-queue-report-is-no-longer-read"></a>
- [S-77 — The old queue report is no longer read](docs/slices/v1.0.0/S-77.md)

<a name="s-78--each-runner-shows-the-batch-it-is-gating"></a>
- [S-78 — Each runner shows the batch it is gating](docs/slices/v1.0.0/S-78.md)

<a name="s-79--waiting-and-held-members-stand-apart"></a>
- [S-79 — Waiting and held members stand apart](docs/slices/v1.0.0/S-79.md)

<a name="s-80--the-last-red-names-its-failing-tests"></a>
- [S-80 — The last red names its failing tests](docs/slices/v1.0.0/S-80.md)

<a name="s-81--the-prose-lane-says-what-it-is-doing"></a>
- [S-81 — The prose lane says what it is doing](docs/slices/v1.0.0/S-81.md)

<a name="s-82--a-runner-names-the-build-slot-its-gate-holds"></a>
- [S-82 — A runner names the build slot its gate holds](docs/slices/v1.0.0/S-82.md)

<a name="s-83--an-authenticated-mac-window-shows-one-studio-slot"></a>
- [S-83 — An authenticated Mac window shows one Studio slot](docs/slices/v1.1.0/S-83.md)

<a name="s-84--a-studio-owner-can-remove-a-viewers-access"></a>
- [S-84 — A Studio owner can remove a viewer's access](docs/slices/v1.1.0/S-84.md)

<a name="s-85--a-mac-viewer-keeps-the-studio-reading-through-a-lost-connection"></a>
- [S-85 — A Mac viewer keeps the Studio reading through a lost connection](docs/slices/v1.1.0/S-85.md)

<a name="s-86--the-mac-menu-bar-follows-the-selected-studio"></a>
- [S-86 — The Mac menu bar follows the selected Studio](docs/slices/v1.1.0/S-86.md)

<a name="s-87--a-remote-job-opens-its-studio-recorded-result"></a>
- [S-87 — A remote job opens its Studio-recorded result](docs/slices/v1.1.0/S-87.md)

<a name="s-88--a-remote-queue-shows-the-studios-runners-and-waits"></a>
- [S-88 — A remote queue shows the Studio's runners and waits](docs/slices/v1.1.0/S-88.md)

<a name="s-89--an-ipad-reads-the-studio-in-a-native-dashboard"></a>
- [S-89 — An iPad reads the Studio in a native dashboard](docs/slices/v1.1.0/S-89.md)

<a name="s-90--a-touch-opens-studio-work-and-its-result"></a>
- [S-90 — A touch opens Studio work and its result](docs/slices/v1.1.0/S-90.md)

<a name="s-91--macbook-and-ipad-read-the-same-live-studio"></a>
- [S-91 — MacBook and iPad read the same live Studio](docs/slices/v1.1.0/S-91.md)
