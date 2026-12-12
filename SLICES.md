# Signalbox Control — Slices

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
They build F-22 and F-23 under v1.0.0, as the gap case above. S-75 waits on Lockkeeper's S-12 (its observation v2
schema and fixtures, in a private repository, written `lockkeeper S-12`) and on nothing else, so it and then S-78 to
S-82 can be taken as soon as that lands; S-76, the live reading, follows S-75 (D-40 ruled 2026-12-11). No earlier row is reworded.

In these briefs **the overview replay** is
`scripts/run-control.sh --observe-snapshot <abs>/Tests/Fixtures/studio-full.json --pools-snapshot <abs pools fixture> --queues-snapshot <abs>/Tests/Fixtures/queues-mixed.json --devices-snapshot <abs>/Tests/Fixtures/devices-mixed.json --destination overview --capture <abs out>`,
headless, with the pools fixture the brief names (`pools-full.json` when it names none) and any option it adds.
`--built` as the first argument reuses a build that verification already made. **Dark** adds `--appearance dark`
(S-24). **The overview export** is the same command with `--capture-format inspector-json`, which writes the pools
content as JSON. A **plain capture** names no motion option.

From S-77 on, the overview replay names `--runner-snapshot <abs>/Tests/Fixtures/lockkeeper/mixed.json` in place of
`--queues-snapshot <abs>/Tests/Fixtures/queues-mixed.json`, which S-77 removes; a brief written before S-77 that names
`queues-mixed.json` means `mixed.json` once S-77 has landed.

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
| ~~S-01~~ | ~~A fixture becomes one native Studio card~~ | A labelled native fixture capture shows one Studio job or an explicit idle/unknown state | — | 2026-12-06 | CONTROL-INTEGRATION |
| ~~S-02~~ | ~~A live Studio observation stays read only~~ | The native Studio row shows a supplied live job or a dated unknown source without changing lease files | S-01; signalbox-core:S-02; claude-config pure snapshot adapter contract | 2026-12-07 | CONTROL-OBSERVATION |
| ~~S-03~~ | ~~Every job retains its batch identity~~ | A job inspector lists every supplied work item and preserves unknown or inferred provenance | S-02; signalbox-core:S-02; claude-config run-envelope adapter contract | 2026-12-07 | CONTROL-OBSERVATION |
| ~~S-04~~ | ~~Every configured pool and wait has an owner~~ | Overview exposes numbered and reserved claims while Queues separates merge work from admission waits | S-03; signalbox-core:S-07; claude-config queue and lease snapshot contracts | 2026-12-08 | CONTROL-OBSERVATION |
| ~~S-05~~ | ~~Physical devices stay beneath their host~~ | The Studio iPad row shows its actual claim and waiters separately from simulator capacity | S-04; claude-config physical-device pure snapshot contract | 2026-12-08 | CONTROL-OBSERVATION |
| ~~S-06~~ | ~~Closing Control leaves its service running~~ | Reopening the UI reconnects to the same service-owned observations and jobs | S-02; signalbox-core:S-03 | 2026-12-07 | CONTROL-INTEGRATION |
| ~~S-07~~ | ~~Only paired workers reach the controller~~ | The controller accepts a pinned supported Worker message and explains a revoked or unpaired rejection | S-06; signalbox-core:S-03 | 2026-12-07 | CONTROL-COORDINATION |
| ~~S-08~~ | ~~Worker readiness names its blocker~~ | A worker card distinguishes ready, busy, paused, draining, stale and setup-blocked eligibility | S-07; signalbox-core:S-03; signalbox-core:S-07 | 2026-12-07 | CONTROL-COORDINATION |
| ~~S-09~~ | ~~A sender names the exact immutable product~~ | An artifact request yields the matching package manifest or a concrete eligibility rejection | S-08; signalbox-core:S-04; claude-config artifact packaging contract | 2026-12-07 | CONTROL-COORDINATION |
| ~~S-10~~ | ~~One unit partition has a current attempt~~ | A service job emits one assigned unit partition with its current candidate, generation and collected outcome | S-09; signalbox-core:S-05; signalbox-core:S-06; claude-config partition adapter contract | 2026-12-07 | CONTROL-COORDINATION |
| ~~S-11~~ | ~~Only the Studio verifier can finish the gate~~ | A candidate receipt is returned to the verifier only when raw current evidence covers every required partition | S-10; signalbox-core:S-06; claude-config authoritative aggregate adapter contract | 2026-12-08 | CONTROL-COORDINATION |
| S-12 | A real unit gate uses one built product | Recorded real unit and complete local-plus-remote gate evidence bind the same product and unchanged candidate | S-11; S-22; signalbox-worker:S-08; landed claude-config pilot adapters | | CONTROL-INTEGRATION |
| ~~S-13~~ | ~~Lost authority stays fenced across restart~~ | A late success from an expired generation is rejected while recovery names its new attempt and uncertain claims | S-11; signalbox-core:S-05 | 2026-12-08 | CONTROL-COORDINATION |
| S-14 | Simulator UI waits behind the Worker gate | A phase-two simulator UI partition stays disabled without accepted unit proof and then keeps its Worker UI ticket | S-12 accepted real unit and full-gate evidence; S-13; signalbox-core:S-04; claude-config UI adapter contract | | CONTROL-COORDINATION |
| ~~S-15~~ | ~~Each source retains its own live age~~ | Changed healthy sources reach the native model within the freshness contract while failed sources keep last known data | S-04; S-05; S-08; S-13; signalbox-core:S-07 | 2026-12-08 | CONTROL-OBSERVATION |
| S-16 | One inspector follows queue to proof | Filtering a real-shaped job retains selection across its queue, candidate, attempts and safe evidence links | S-11; S-14; S-15; signalbox-core:S-07 | | CONTROL-PRESENTATION |
| S-17 | The native hierarchy earns a first look | A consolidated labelled capture set exposes every specified state at desktop and compact widths | S-16 | | CONTROL-PRESENTATION |
| S-18 | Two hosts install, drain and fall back safely | A signed two-host acceptance record proves lifecycle, failure recovery and disabled-remote local verification | S-12; S-13; S-14; S-17; signalbox-worker:S-11; all affected adapters landed | | CONTROL-INTEGRATION |
| ~~S-19~~ | ~~The Studio holds its own link identity~~ | A second create request reports the same public-key fingerprint as the first | S-07 | 2026-12-08 | CONTROL-COORDINATION |
| ~~S-20~~ | ~~A pairing request shows the Worker's code~~ | A Worker's pairing request appears as a pending row carrying the same eight-character code the Worker displays | S-19; signalbox-worker:S-15 | 2026-12-08 | CONTROL-COORDINATION |
| ~~S-21~~ | ~~Only the Worker's code approves it~~ | A pending request becomes approved only when the code typed at the Studio equals its own | S-20 | 2026-12-08 | CONTROL-COORDINATION |
| ~~S-22~~ | ~~A paired Worker's own report backs its card~~ | A readiness report an approved Worker sends over the link appears as its card with its own blockers and age | S-08; S-21 | 2026-12-08 | CONTROL-COORDINATION |
| ~~S-23~~ | ~~The live overview shows a linked Worker~~ | The running overview's export file lists each paired Worker beside the Studio row | S-06; S-22 | 2026-12-08 | CONTROL-INTEGRATION |
| ~~S-24~~ | ~~A capture renders in the appearance it is asked for~~ | The same fixture captured with `--appearance dark` and with `--appearance light` gives a dark-surfaced and a light-surfaced image | — | 2026-12-09 | CONTROL-INTEGRATION |
| ~~S-25~~ | ~~Every tile sits in its slot's own position~~ | With slot-5 free the overview's fifth tile is the empty one and the sixth still shows slot-6's job | — | 2026-12-09 | CONTROL-OBSERVATION |
| ~~S-26~~ | ~~The overview wears the named palette~~ | A dark overview capture shows held tiles in hazard yellow on a near-black surface and an unconfirmed holder in a different colour | S-24; S-25 | 2026-12-09 | CONTROL-PRESENTATION |
| ~~S-27~~ | ~~Each pool is a row of large tiles naming its job~~ | Each held tile in the overview shows its job's label and running time inside it, and an allowance with no member takes one line | S-25; S-26 | 2026-12-09 | CONTROL-PRESENTATION |
| ~~S-28~~ | ~~One large figure says how full the build slots are~~ | The overview shows "5 of 6" large for the numbered slots with one free, and each reserved pool keeps its own small meter | S-27 | 2026-12-09 | CONTROL-OBSERVATION |
| ~~S-29~~ | ~~A capture can show any point of a change between two readings~~ | Given a previous and a current pools reading, the launcher writes a strip of frames at named points and an export naming the slots that filled and drained | S-25 | 2026-12-09 | CONTROL-INTEGRATION |
| ~~S-30~~ | ~~A slot fills when taken and drains when released~~ | The frame strip for a slot newly taken shows its tile part-filled at the midpoint and full with its label at the end; a released slot shows the reverse | S-27; S-29 | 2026-12-09 | CONTROL-PRESENTATION |
| ~~S-31~~ | ~~The window's layout stops sharing the capture's fixed frame~~ | A capture asked for 760×900 lays the same content out in that size while the default capture stays 1100×760 | S-24 | 2026-12-09 | CONTROL-INTEGRATION |
| ~~S-32~~ | ~~Waiting work stands behind its pool as ghost tiles~~ | The overview shows one outlined tile per ticket waiting for the numbered pool, in the owner's order, behind that pool's row | S-27 | 2026-12-09 | CONTROL-PRESENTATION |
| ~~S-33~~ | ~~A free slot is marked while work waits for it~~ | With slot-5 free and five tickets waiting, the free tile carries the waste colour, symbol and words; with nothing waiting it is plain hollow | S-27 | 2026-12-09 | CONTROL-OBSERVATION |
| S-34 | An idle attached device is marked while simulator work waits | An attached, unclaimed device carries the waste mark only while a recorded simulator wait exists | D-09; S-33 | | CONTROL-OBSERVATION |
| ~~S-35~~ | ~~A full pool closes into one solid track~~ | With all six numbered slots held by confirmed holders the row draws as one closed solid track; with one unconfirmed holder it does not | S-27; S-30 | 2026-12-09 | CONTROL-PRESENTATION |
| ~~S-36~~ | ~~The overview's text follows four named styles~~ | The overview capture shows the headline as the one large numeral, pool names as titles, job labels as body text and slot identifiers in monospace | S-28 | 2026-12-09 | CONTROL-PRESENTATION |
| ~~S-37~~ | ~~The overview is one surface parted by hairlines~~ | The overview capture shows pools and devices on one surface separated by hairlines, with no bordered box around any row | S-36 | 2026-12-09 | CONTROL-PRESENTATION |
| ~~S-38~~ | ~~Queues and Inspector match the overview~~ | Dark captures of Queues and Inspector show the same surface, colour roles and type styles as the overview, with no system orange, green or blue | S-37 | 2026-12-09 | CONTROL-OBSERVATION |
| ~~S-39~~ | ~~Link and replay panels match the overview~~ | Dark captures of the pairing, Worker, transfer, partition and gate panels show the same surface, colour roles and type styles as the overview | S-37 | 2026-12-09 | CONTROL-COORDINATION |
| ~~S-40~~ | ~~The app opens dark unless told otherwise~~ | On a Mac set to light the window opens dark; choosing Light or Follow system in Settings changes it, and the choice is kept at the next launch | S-38; S-39 | 2026-12-09 | CONTROL-INTEGRATION |
| ~~S-41~~ | ~~The header moves into the toolbar~~ | ~~The window shows the mark, name, connection label and view title in its toolbar, and the content starts at the top margin~~ | ~~S-31; S-37~~ | 2026-12-10 | CONTROL-INTEGRATION |
| ~~S-42~~ | ~~Standing disclaimers wait behind an info control~~ | ~~The overview shows no read-only or not-evidence paragraph until an unconfirmed holder or a gate result is on screen, and the info control lists both~~ | ~~S-41; S-46~~ | 2026-12-10 | CONTROL-PRESENTATION |
| ~~S-43~~ | ~~A read age appears only once a source is stale~~ | ~~A current source shows no age; the same source 31 seconds old shows its age and its stale mark~~ | ~~S-37~~ | 2026-12-10 | CONTROL-OBSERVATION |
| ~~S-44~~ | ~~One source's failure stays a small state on its own section~~ | ~~With pools unreadable and devices current, the capture shows a small unread state on the pools section while the title and the devices read as current~~ | ~~S-28; S-43~~ | 2026-12-10 | CONTROL-OBSERVATION |
| ~~S-45~~ | ~~A queue says what is not published once~~ | ~~A queue whose owner publishes no order says so in one line under its name, and its branches carry no per-row repeat~~ | ~~S-38~~ | 2026-12-10 | CONTROL-OBSERVATION |
| ~~S-46~~ | ~~A branch that needs him no longer looks queued~~ | ~~A needs-intervention or conflict branch shows the attention colour, a symbol and its owner's word; a queued branch stays neutral~~ | ~~S-38~~ | 2026-12-10 | CONTROL-OBSERVATION |
| ~~S-47~~ | ~~A lease label reads as project, slice and kind~~ | ~~A tile labelled `verify-app.sh orchard-ios S-12` shows orchard-ios, S-12 and its kind as separate parts, and an unlinked job is titled by them~~ | ~~S-27; S-38~~ | 2026-12-10 | CONTROL-OBSERVATION |
| ~~S-48~~ | ~~A device is a glyph: lit, locked or dimmed~~ | ~~The devices capture shows an attached device lit, a locked one with a lock and a missing one dimmed, each with its state word~~ | ~~S-37~~ | 2026-12-10 | CONTROL-OBSERVATION |
| ~~S-49~~ | ~~The Studio and its devices are one track with block sections~~ | ~~The overview draws the Studio as one track whose blocks are its pools, with its devices on a branch beneath it~~ | ~~S-31; S-37; S-48~~ | 2026-12-10 | CONTROL-PRESENTATION |
| ~~S-50~~ | ~~Each linked Worker is a track beside the Studio's~~ | ~~A capture with a paired Worker shows a second track carrying that Worker's reported places and link state~~ | ~~S-39; S-49~~ | 2026-12-10 | CONTROL-COORDINATION |
| ~~S-51~~ | ~~The service remembers who held each slot for a day~~ | The history export lists, per slot, the intervals each holder occupied it over the last 24 hours, with unobserved time marked unknown | S-25 | 2026-12-09 | CONTROL-OBSERVATION |
| ~~S-52~~ | ~~Each slot shows its last 24 hours as a strip~~ | ~~Each numbered slot carries a 24-hour strip beneath its tile whose filled spans match the history export~~ | ~~S-27; S-51~~ | 2026-12-10 | CONTROL-PRESENTATION |
| ~~S-53~~ | ~~The day's use reads as three figures~~ | ~~The overview states hours at full, peak occupancy and idle slot-minutes for the numbered pool, and how much of the day they cover~~ | ~~S-28; S-52~~ | 2026-12-10 | CONTROL-OBSERVATION |
| ~~S-54~~ | ~~The menu bar shows the build slots with the window shut~~ | ~~With the window closed the menu-bar item still shows one segment per numbered slot and changes at the next reading~~ | ~~S-26; S-28~~ | 2026-12-10 | CONTROL-INTEGRATION |
| ~~S-55~~ | ~~The motion export names the ticket admitted to a slot~~ | ~~Given a reading in which a waiting ticket's process becomes slot-5's holder, the motion export names that ticket and slot-5 as an admission~~ | ~~S-29~~ | 2026-12-10 | CONTROL-OBSERVATION |
| ~~S-56~~ | ~~An admitted ticket travels from the queue into its slot~~ | ~~The frame strip for an admission shows the ghost tile midway between the queue and slot-5, then slot-5 held with that ghost gone~~ | ~~S-30; S-32; S-55~~ | 2026-12-11 | CONTROL-PRESENTATION |
| ~~S-57~~ | ~~Running times tick between reads~~ | ~~A held tile's running time advances by one second between two readings, and stops advancing once its source is stale~~ | ~~S-27; S-29~~ | 2026-12-10 | CONTROL-PRESENTATION |
| ~~S-58~~ | ~~A changed count rolls to its new value~~ | ~~The frame strip for a headline going from 5 to 6 shows both numerals mid-roll at the midpoint and "6 of 6" at the end~~ | ~~S-28; S-29~~ | 2026-12-10 | CONTROL-PRESENTATION |
| ~~S-59~~ | ~~Held slots breathe~~ | ~~The frame strip across one breath shows a held tile at two different brightnesses, while a plain capture always shows it at rest~~ | ~~S-30~~ | 2026-12-10 | CONTROL-PRESENTATION |
| ~~S-60~~ | ~~Stale data loses its colour by degrees~~ | ~~Captures of one pool at ages of 30, 45 and 60 seconds show its tiles progressively less saturated, each still carrying its stale mark and age~~ | ~~S-29; S-44~~ | 2026-12-11 | CONTROL-PRESENTATION |
| ~~S-61~~ | ~~Views crossfade~~ | ~~The frame strip for a change of view shows both views blended at the midpoint and only the new one at the end~~ | ~~D-10; S-29; S-65~~ | 2026-12-11 | CONTROL-PRESENTATION |
| ~~S-62~~ | ~~Status symbols move with the state they stand for~~ | ~~The motion export marks the antenna as moving only while the link is listening, and a device glyph only in the reading where it connects~~ | ~~S-29; S-39; S-48~~ | 2026-12-11 | CONTROL-COORDINATION |
| ~~S-63~~ | ~~Resting on a tile shows its whole label~~ | ~~Hovering a tile whose label is truncated shows the complete label and its raw slot identifier~~ | ~~S-32~~ | 2026-12-10 | CONTROL-PRESENTATION |
| ~~S-64~~ | ~~A tile's menu copies its holder's process ID~~ | ~~Right-clicking a held tile and choosing Copy Process ID puts that holder's process ID on the pasteboard~~ | ~~S-27~~ | 2026-12-11 | CONTROL-PRESENTATION |
| ~~S-65~~ | ~~The pools and the queue share one screen~~ | ~~The window shows the pool rows and the merge queues at once, and the Queues entry is gone from the view switch~~ | ~~S-31; S-32; S-38; S-41~~ | 2026-12-11 | CONTROL-INTEGRATION |
| ~~S-66~~ | ~~Selecting a slot opens its job in a sidebar~~ | ~~Clicking a held tile opens a sidebar showing that slot's job, and a capture launched with that slot selected shows the same~~ | ~~S-65~~ | 2026-12-11 | CONTROL-PRESENTATION |
| S-67 | A tile's menu reveals its job's worktree | Choosing Reveal Worktree on a tile whose holder publishes a path selects that folder in Finder; a tile with no path offers no such entry | D-11; S-64 | | CONTROL-PRESENTATION |
| ~~S-68~~ | ~~The window resizes with its content~~ | ~~Dragging the window from 760 to 1400 points wide reflows the pools and the queue with no horizontal scroll bar~~ | ~~S-66~~ | 2026-12-11 | CONTROL-INTEGRATION |
| ~~S-69~~ | ~~A compact window stays above the others~~ | ~~Choosing Compact shrinks the window to the headline and the tile rows and keeps it above other apps' windows until it is switched off~~ | ~~S-68~~ | 2026-12-11 | CONTROL-INTEGRATION |
| ~~S-70~~ | ~~Arrow keys move the selection across slots~~ | ~~With a slot selected, Right Arrow selects the next slot in its row and Down Arrow the nearest slot in the pool below~~ | ~~S-66~~ | 2026-12-11 | CONTROL-PRESENTATION |
| ~~S-71~~ | ~~Command-1 to Command-3 reach the views~~ | ~~Each of Command-1, Command-2 and Command-3 brings up the view D-10 assigns to it~~ | ~~D-10; S-66~~ | 2026-12-11 | CONTROL-INTEGRATION |
| ~~S-72~~ | ~~Slot names read as what they mean~~ | ~~A gate slot named after a runner's process number shows as "Gate · " and that runner's project, with the raw identifier in its hover text and export~~ | ~~S-47; S-63; S-66~~ | 2026-12-11 | CONTROL-OBSERVATION |
| ~~S-73~~ | ~~Debris and a branch that needs him each raise one notification~~ | ~~The attention export lists exactly one notice for a slot whose holder is gone and one for a needs-intervention branch, and none on the next unchanged reading~~ | ~~S-29; S-40; S-46; S-54~~ | 2026-12-11 | CONTROL-INTEGRATION |
| ~~S-74~~ | ~~The slot history survives a restart~~ | A history export taken after the service host restarts on the same history file still lists the intervals held before the restart, with the stopped span marked unknown | S-51 | 2026-12-09 | CONTROL-OBSERVATION |
| S-75 | A Lockkeeper runner's file replays as its merge queue | The queues capture of a replay naming two Lockkeeper status files shows exactly those two runners, each with its runner state and its member branches in Lockkeeper's own state words | lockkeeper S-12 | | CONTROL-OBSERVATION |
| S-76 | The service reads each configured runner's file live | A live service whose runner configuration names two folders lists both runners as current, while a folder whose file is gone reads unknown, not published | S-75; D-40 | | CONTROL-OBSERVATION |
| S-77 | The old queue report is no longer read | The launcher refuses `--queue-owners`, `--queues-snapshot` and `--queues-before` with exit 2, naming `--runner-config`, `--runner-snapshot` and `--runners-before` | S-76 | | CONTROL-INTEGRATION |
| S-78 | Each runner shows the batch it is gating | The gating fixture's runner shows its batch id, tier and members with the gate's stage and elapsed time; the idle fixture's runner shows no batch | S-75 | | CONTROL-OBSERVATION |
| S-79 | Waiting and held members stand apart | The gating fixture's runner lists its waiting members in Lockkeeper's order and shows its held member with the branch it is held behind | S-78 | | CONTROL-OBSERVATION |
| S-80 | The last red names its failing tests | The after-red fixture's runner shows when its last batch went red, its two failing test ids and the branch it rejected | S-78 | | CONTROL-OBSERVATION |
| S-81 | The prose lane says what it is doing | A runner whose prose lane is landing shows the lane's state and branch beside its gating batch, and an idle lane adds no line | S-78; S-79 | | CONTROL-OBSERVATION |
| S-82 | A runner names the build slot its gate holds | The gating runner's batch line names the place whose holder is labelled `lockkeeper <key> <batch-id>` for its batch, that place's tile reading "Gate · " and the runner's title | S-78 | | CONTROL-OBSERVATION |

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

**Status 2026-12-09** Open, blocked on the real two-host run. [D-06](DECISIONS.md) (`moon-cola`) is configured in `RemoteOptInPolicy.swift` (`RemoteOptInInputs.selectedPilotQueue`) and `docs/ACCEPTANCE.md` prerequisites were checked on the Mac Studio; remote work stays switched off because no observed revisions, pilot authorization or recorded evidence exist yet. No MacBook Pro Worker is paired with the Studio, `verify-app.sh` has no candidate-receipt intake, and no real unit/whole-gate run has occurred. The row is struck only when the real unit and whole-gate evidence is recorded in `docs/ACCEPTANCE.md`.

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

**Status 2026-12-08** Open. `Apps/Control/InspectorView.swift` is now created by S-66, as the sidebar that opens when
a slot is selected (item 29, [D-07](DECISIONS.md)). This slice extends that file with the filters, attempts and
evidence links above, and still creates `ActivityView.swift` and `NavigationTests.swift`. Were this slice built first
it would create the file and S-66 would extend it. Nothing else here changes.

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

**Status 2026-12-08** Open. Two clauses above read differently since the interface rulings of this date; their wording
is left as it was. The Reduce Motion clause is superseded by [D-08](DECISIONS.md): check that every state is legible
in the still final frame and that nothing is said by motion alone, and do not test the app's response to the setting.
"12pt cards/44–52pt resource rows" is superseded by [D-07](DECISIONS.md) and the amended [interface
section](SPEC.md#interface-and-acceptance). The hierarchy this slice reviews is the one S-24 to S-73 build. Its
capture set takes both appearances from `--appearance` (S-24), sizes from `--capture-size` (S-31) and motion frame
strips from S-29.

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

### S-19 — The Studio holds its own link identity

**Feature** F-03 — Persistent service and trusted workers, mapped in `ROADMAP-LINKS.md`.

**Owns** `Services/ControlService/LinkIdentity.swift`, `Apps/Control/PairingView.swift`,
`Apps/Control/FixturePresentation.swift` (`--link-identity create|status`), `Resources/Localizable.xcstrings`,
`SignalboxControl.xcodeproj/project.pbxproj`, `Tests/ControlServiceTests/LinkIdentityTests.swift`.

**Context** [trust](SPEC.md#persistent-service-and-trust). Each Mac makes its own key where it will be used; no
private key is copied, exported or shared with a test. Create a P-256 key in the login Keychain, not extractable,
with a self-signed certificate under the label `com.signalbox.control.tls.identity`. Security.framework has no
public call that creates a certificate: encode one fixed-shape X.509 certificate by hand and sign it with the
key, rather than add a package. The Worker checks this certificate as its own anchor under the basic X.509
policy, so it must be inside its validity dates on every later day: give it a long fixed life. The fingerprint
both Macs compare is the lowercase hex SHA-256 of the certificate public key's external representation, exactly
as `signalbox-worker` `Services/WorkerService/ControllerConnection.swift` computes it. Also create once, and keep
in Application Support, the controller's installation and instance identifiers and a start counter that only
rises (Core `ControllerIdentity`); `ObservationConfig` deliberately invents no machine identity, so this slice is
its first owner. Creating is an explicit action, never automatic, and a second create changes nothing: a
replaced key would silently unpin every paired Worker.

**Tests** Swift Testing through S-01’s genuine harness; the Keychain sits behind an injected seam:
- the encoded certificate parses, passes the basic policy as its own anchor, and yields the key's fingerprint;
- create over an existing identity returns the same fingerprint and identifiers and writes nothing;
- status with no identity is a concrete setup state, never a placeholder fingerprint;
- identifiers survive a reload and the start counter never falls; an unreadable record is setup-needed, not new;
- no key bytes reach a log, capture or exported file; en/es/de/fr/ja cover the identity row, setup and errors;
- no test adds to or reads the login Keychain; real Keychain creation is observed only in Demonstrate.

**Demonstrate** On the Studio run the app with `--link-identity create` twice, then `status`: each prints the
same fingerprint and identifiers, and a native capture of the pairing panel shows that fingerprint. Record that
no password or permission prompt appeared; if one does, stop and report it rather than answer it.

**Out of scope** No listener and no network: S-20. No rotation or replacement of an identity, no certificate
authority, and nothing copied to or from another Mac.

### S-20 — A pairing request shows the Worker's code

**Feature** F-03 — Persistent service and trusted workers, mapped in `ROADMAP-LINKS.md`.

**Owns** `Services/ControlService/LinkListener.swift`, `LinkReplay.swift`, `PairingEndpoint.swift`;
`Apps/Control/PairingView.swift`, `FixturePresentation.swift` (`--link-replay`); `Resources/Localizable.xcstrings`;
the project file; `Tests/ControlServiceTests/LinkListenerTests.swift` and its test-bundle-only throwaway identity.

**Context** [trust](SPEC.md#persistent-service-and-trust). The Worker's half is built and is the contract:
`signalbox-worker` `docs/INSTALLATION.md`, endpoint contract, as amended by `signalbox-worker:S-15`. A message
is a 4-byte big-endian length then JSON; a hello over 4096 bytes is refused. Over TLS 1.3 with its client
certificate the Worker sends `{version: 1, lane, nonce, worker: {machine: {installationID}, instanceID}}`, lane
`enrollment`, `control` or `bulk`, nonce 32 bytes. Reply `{version: 1, controller, workerNonce, controllerNonce}`:
S-19's identity, the nonce echoed, 32 fresh random bytes — exactly these keys in Foundation's default JSON
coding, because the Worker re-encodes the reply and refuses any difference. The code on both screens is the
first four bytes of SHA-256 over workerNonce, controllerNonce, then the UTF-8 lowercase hex controller
fingerprint, as eight uppercase hex characters. Check the peer certificate as its own anchor and fingerprint it
by S-19's rule. Only `enrollment` is answered here: it records a pending request, grants nothing, and lapses
with the Worker's 120-second window. Trap: `requestApproval` returns an existing record unchanged — replace a
stale pending record, never an approved or revoked one, but still answer an approved Worker's same-key request
and show its new code, because the Worker's own window may lapse after the Studio approved. Listener shape:
`signalbox-worker` `PairingTests.swift` `LoopbackTLSFixture`. No test key ships: tests import a throwaway
identity into memory; the replay uses the Studio's own S-19 identity for both ends on loopback.

**Tests** Swift Testing through S-01’s genuine harness, over loopback TLS on an ephemeral port:
- a valid enrollment hello gets the reply and a pending row whose code equals one the test computes itself;
- no client certificate, TLS 1.2, wrong version, unknown lane, unnamed Worker or oversized hello: typed reason, no row;
- `control` and `bulk` hellos are refused for every peer; the reply's start counter exceeds the previous start;
- a repeat request replaces a pending record; an approved Worker's same-key request shows a new code and
  leaves its record unchanged; a revoked Worker or a changed key is refused and shown;
- the pending row lapses by the injected clock; en/es/de/fr/ja cover the row, code label, lapse and refusals.

**Demonstrate** `--link-replay`, a permanent seam beside `--pairing-replay`, starts the listener on loopback,
dials it as a stand-in Worker and captures a pending row carrying the code the stand-in logs, labelled a replay.

**Out of scope** Approval is S-21; the other lanes S-22; the live app S-23. No discovery, no plain listener.

### S-21 — Only the Worker's code approves it

**Feature** F-03 — Persistent service and trusted workers, mapped in `ROADMAP-LINKS.md`.

**Owns** `Services/ControlService/PairingEndpoint.swift`, `LinkReplay.swift`; `Apps/Control/PairingView.swift`,
`FixturePresentation.swift` (`--pairing approve|revoke`, `--pairing-store`); `Resources/Localizable.xcstrings`;
the project file; `Tests/ControlServiceTests/PairingTests.swift`, `PairingApprovalTests.swift`.

**Context** [trust](SPEC.md#persistent-service-and-trust); `signalbox-core` `docs/ARCHITECTURE.md`, Worker
enrolment: matching verification information on both Macs and an explicit approval. Nobody sits at the Studio's
screen, so an Approve button could be pressed blind. Approval here takes the eight characters as input: a person
reads them from the Worker's screen and the Studio approves only when they equal the code it derived itself.
The code is a comparison aid, not a secret — the Studio's own captures show it — so the rule that it comes from
the Worker's screen and is never read back from the Studio is procedural: state it in the field label and the
command's help. Approval must work from a second process, because the listener lives inside the running app
(S-23): keep the pending request, its code and lapse time in the pairing store file; have `--pairing approve
<worker name> --code <code>` reload, compare and save under a file lock with an atomic replace; have the
listener reload before each trust decision. Three wrong codes end a request. Change one landed rule: SPEC makes
the *request* short-lived and the identity pinned until revoked, and the Worker keeps its pin without expiry,
yet `PairingPolicy.approvalLifetime` drops an approved Worker after 600 seconds. An approved record now lasts
until revoked; only an unapproved request lapses. Amend S-07's expiry assertions and keep its other cases.

**Tests** Swift Testing through S-01’s genuine harness; use its injected clock and store seams:
- the matching code approves; a wrong, empty, lapsed or already-used code approves nothing and names why;
- case and spacing in the typed code do not matter; the third wrong code ends the request;
- an approved Worker still establishes a session past the old 600-second limit; a revoked one never does;
- approve and revoke through a second store instance reach the first without losing a record written between;
- an unreadable or half-written store refuses every peer and never reads as empty; en/es/de/fr/ja cover the
  code field, approved, mismatch, lapse and revoke, and the command names the Worker it approved.

**Demonstrate** Run `--link-replay` with `--pairing-store` naming a scratch file; from a second process approve
with a wrong code (the next capture still reads pending), then with the code the stand-in logged (approved).

**Out of scope** Lanes and readiness are S-22; live composition S-23. No approval without a code, no automatic
approval, no remembered code, no approval lifetime setting.

### S-22 — A paired Worker's own report backs its card

**Feature** F-03 — Persistent service and trusted workers, mapped in `ROADMAP-LINKS.md`.

**Owns** `Services/ControlService/LinkSession.swift`, `LinkListener.swift`, `LinkReplay.swift`,
`WorkerRegistry.swift`; `Apps/Control/WorkerCard.swift`, `FixturePresentation.swift`;
`Resources/Localizable.xcstrings`; the project file; `Tests/ControlServiceTests/LinkSessionTests.swift`.

**Context** [trust](SPEC.md#persistent-service-and-trust), [dispatch](SPEC.md#artifacts-and-dispatch). Once
approved, the Worker redials every five seconds and opens `control` then `bulk`, each with a hello. It requires
both replies to name one controller identity, start counter included, and drops the link when nothing arrives on
`control` for 30 seconds. Answer both lanes only for an approved Worker whose certificate fingerprint and named
identity match its record; send a Core heartbeat frame on `control` every 10 seconds; hold `bulk` open and
idle. Pass each inbound frame through `PairingEndpoint.receive`, then hand readiness snapshots to
`WorkerRegistry.ingest`, which requires the snapshot's source machine to equal the hello's
(`signalbox-worker:S-15` guarantees it). A controller may send only `heartbeat`, `requestSnapshot`,
`readinessContext` and `admissionRequest`; send the first two. Do not send `readinessContext`: Core forbids a
synthesized environment and no real product's environment exists before S-12, so a correctly linked Worker says
its requirements are unknown, and that is the truthful first card. Two known limits stay visible: ISSUES.md
B-03 (the replay budget fills within half a day of reports) and lease observation unavailable on that Mac.

**Tests** Swift Testing through S-01’s genuine harness, over loopback TLS with the injected clocks:
- an approved Worker's report appears as its card with the blockers, power, capabilities and age it sent;
- `control` and `bulk` from an unknown, pending, revoked or wrong-key peer, or naming a Worker other than the
  key's record, close before any frame is read;
- a report naming another machine changes no card; a replayed request and a controller-only operation are refused;
- heartbeats leave at the interval; both lane replies carry one identical controller identity;
- a dropped link turns the card stale then unavailable with its last report and age; revoking closes both lanes;
- en/es/de/fr/ja cover linked, link lost, and the requirements-not-sent wording.

**Demonstrate** `--link-replay` takes the stand-in through request, approval, both lanes and two real-shaped
reports; the capture shows a second machine card reading setup needed with those reasons, labelled a replay.

**Out of scope** No work, artifact or admission message, and no readiness requirements (owed with the S-12
pilot). S-15 owns general freshness reconciliation; S-23 composes this into the live app.

### S-23 — The live overview shows a linked Worker

**Feature** F-03 — Persistent service and trusted workers, mapped in `ROADMAP-LINKS.md`.

**Owns** `Services/ControlService/ServiceMain.swift`, `XPCBoundary.swift`; `Apps/Control/ControlApp.swift`,
`ServiceConnection.swift`, `StudioCard.swift`, `FixturePresentation.swift` (`--link live`, `--link-port`,
`--link-state`, `--link-standin`); `Resources/Localizable.xcstrings`; `scripts/run-link.sh`;
`docs/NATIVE-FOUNDATION.md`; the project file; `Tests/ControlServiceTests/LinkCompositionTests.swift`.

**Context** [persistent service](SPEC.md#persistent-service-and-trust). `ServiceSnapshot` carries no pairing or
Worker content and the live window draws only the Studio card. Add pending requests and paired Workers to the
snapshot, raise its revision when either changes, and draw them live with the S-08 card. Run the listener in
the app's in-process service host for now: it is the same object the installed background service would run, a
readiness-only link owns no work that quitting could orphan, and the installed route still lacks its embedding,
registration and signing check, all owed to S-18. Say on screen that the link ends when Control quits; S-18
removes that note. `--link live` opens no port without S-19's identity; the port defaults to 4433 and binds only
when the flag is given. `scripts/run-control.sh` holds the UI gate and a build-lease slot for the life of the
process, which would block every other session while a link is up: add `scripts/run-link.sh`, which builds
inside the lease, releases it, then launches holding neither. Nobody watches the Studio's screen, so write the
link state as JSON to `--link-state <absolute path>`, replaced atomically on every change; a second process
given that file and `--capture` renders it beside the live Studio card and shows the file's age. The real
pairing store and controller record are first composed here.

**Tests** Swift Testing through S-01’s genuine harness; use its injected seams:
- a pending request and a paired Worker each enter the service snapshot and raise its revision for a client
  attached earlier; the XPC coding round-trips the new fields and still decodes a snapshot without them;
- the export equals the snapshot's link content, holds public values only, and is absent without the flag;
- a capture rendered from an old export reads stale, never live;
- no identity means a setup state and no open port; a port in use is a concrete card state, not a crash;
- after a restart a stored pairing reads not connected; `run-link.sh` holds no UI gate or lease after launch;
- en/es/de/fr/ja cover the link row, the ends-when-Control-quits note and port/setup errors.

**Demonstrate** Run `scripts/run-link.sh` with `--link-standin` and a scratch pairing store: the export and a
capture list the Studio and a paired stand-in with its reasons, while the lease and UI gate stay free. The
attended MacBook attempt uses the same launcher with the real store; it is F-03 acceptance evidence, not this slice.

**Out of scope** Installed background service, signing check and logout survival: S-18. Readiness requirements:
S-12. No discovery; no firewall or system setting is changed.

### S-24 — A capture renders in the appearance it is asked for

**Feature** F-16 — Dark-first palette, type and appearance, mapped in `ROADMAP-LINKS.md`. Item 37.

**Owns** `Apps/Control/FixturePresentation.swift` (`PreviewOptions.appearance`, `--appearance light|dark`),
`Apps/Control/StudioCard.swift` (`NativeCapture.png(_:language:appearance:)`),
`Tests/SignalboxControlTests/FixtureTests.swift`, `docs/NATIVE-FOUNDATION.md`.

**Context** [captures](SPEC.md#captures-and-review). A test seam, ordered first: every later slice demonstrates with a
dark capture. `NativeCapture.png` renders `StudioCard` through `ImageRenderer`, and the card's surface is
`Color(nsColor: .windowBackgroundColor)`. Trap: an `NSColor` follows the current `NSAppearance`, not SwiftUI's
`colorScheme` environment, so setting only the environment gives light-mode surfaces under dark-mode text. Set both
for the render and prove it with a pixel. `signalbox-worker` already takes `--appearance light|dark`; match its
spelling and copy no code across repositories. The option applies to every `NativeCapture.write` variant, not only the
overview. With no `--appearance` a capture stays what it is today, light; S-40 changes that default.

**Tests** Swift Testing in `FixtureTests.swift`, beside the existing capture tests:
- `--appearance dark` and `light` parse; any other word is a usage error naming the two accepted values;
- for one fixture, a dark capture's corner pixel is darker than mid-grey and a light capture's is lighter;
- in both, a title's text pixels contrast with the surface beside them (no light text on a light surface);
- a capture with no `--appearance` equals, pixel for pixel, one given `--appearance light`;
- the option reaches a replay variant too (one pairing-replay capture, dark corner pixel);
- no string is added; the capture's own label stays in the requested language.

**Demonstrate** Run the overview replay twice, with `--appearance dark` and with `--appearance light`, and open both
images.

**Out of scope** The palette is S-26. The app's own appearance setting and the dark default are S-40. Capture size is
S-31.

### S-25 — Every tile sits in its slot's own position

**Feature** F-12 — Utilisation as the picture, mapped in `ROADMAP-LINKS.md`. Item 2.

**Owns** `Apps/Control/ResourceRows.swift` (`ResourceRowsContent.places(_:)` replacing `tiles(_:)`; the row's
`ForEach`), `Tests/SignalboxControlTests/QueueProjectionTests.swift`, new `Tests/Fixtures/pools-partial.json`.

**Context** [utilisation](SPEC.md#utilisation-as-the-picture), [honest occupancy](SPEC.md#honest-occupancy).
`tiles(_:)` returns every claim, then one `available` per free place, and the row draws them `id: \.offset`: with
slot-5 free the sixth box is the empty one, and no tile has an identity. Nothing can animate until a tile is keyed by
its slot. The pool report lists a numbered pool's slots in order, idle ones included, but `ResourceRowsContent.init`
drops idle slots. Return one `Place` per listed slot, `id` the owner's slot id, state held, unconfirmed (lease
`unknown`: it still occupies), free or unread. A listed idle slot is free only in a readable pool of known capacity;
in an unreadable or last-known pool it keeps its position as unread. A pool whose owner lists no idle slots (gate
places are `slot-gate-<runner pid>` and exist only while held) gets its free places after its claims, with ids
synthesised from pool and ordinal. An allowance still draws nothing. `claims` and the exported counts do not change;
add `places` to `json()`. Fixtures load through `#filePath`, so a new one needs no project-file edit:
`pools-partial.json` is `pools-full.json` with `slot-5` idle and the counts adjusted.

**Tests** Swift Testing in `QueueProjectionTests.swift`; its idle-slot test asserts the old `tiles` order and is
replaced:
- with `slot-5` idle the places read held, held, held, held, free, held, with ids `slot-1` to `slot-6`;
- the unconfirmed holder in `pools-full.json` (`ios-6`) is a place in its own position and never free;
- `pools-unavailable.json` and a last-known read yield no free place; a listed idle slot there is unread;
- unknown capacity draws claims only; an allowance draws none;
- a slot keeps its id across two reads in which a lower slot is released; gate free places keep theirs;
- the two pools fixtures differ only in `slot-5` and the counts. No string is added.

**Demonstrate** The overview replay with `pools-partial.json`: the fifth square is the hollow one. The overview export
lists `places` in order.

**Out of scope** Large tiles and labels are S-27, colours S-26, motion S-29 and S-30. The service report and `Claim`
do not change.

### S-26 — The overview wears the named palette

**Feature** F-16 — Dark-first palette, type and appearance, mapped in `ROADMAP-LINKS.md`. Items 35 and 10.

**Owns** new `Apps/Control/Palette.swift`; new colour sets in `Resources/Assets.xcassets`;
`Apps/Control/ResourceRows.swift` and `Apps/Control/PhysicalDeviceRows.swift` (`tint`);
`Apps/Control/StudioCard.swift` (surface, `FreshnessStrip`); new `Tests/SignalboxControlTests/PaletteTests.swift`; the
project file.

**Context** [palette](SPEC.md#palette-type-and-appearance); brand values in `docs/brand/README.md`. The catalogue
holds `AppIcon` and `SignalboxLogo` and no colour. Add one colour set per role, each with a dark and a light value:
surface, hairline, text, secondary text, held, free outline, unconfirmed, waste, attention, stale. Dark is designed
first: surface `#111315`, held `#FFD400`. Unconfirmed must be a hue that a person with a common colour-vision
deficiency still tells from the yellow, and it keeps its symbol and word. `Palette` exposes the roles by name; a role
with no colour set must fail a test, not fall back silently. Convert the overview only: pools, devices, card surface,
freshness strip. Queues and Inspector follow in S-38 and the link panels in S-39; until then they keep their inline
colours. Light values are needed now, because S-40 offers Light. Colour sets are folders inside a catalogue the
project already references, so only the two new Swift files are project-file additions.

**Tests** Swift Testing in new `PaletteTests.swift`, with dark and light captures from S-24:
- every role resolves in both appearances; dark surface is exactly `#111315` and dark held `#FFD400`;
- in a dark overview capture a held tile's centre pixel is the held colour and the corner pixel the surface;
- unconfirmed differs from held, and from waste, by a stated minimum colour distance in both appearances;
- text on surface and text on held each meet a 4.5 contrast ratio in both appearances;
- the three converted view files contain no `.orange`, `.green`, `.blue` or `.accentColor` literal (source scan);
- no string is added.

**Demonstrate** The overview replay with `pools-full.json`, dark then light: yellow held tiles on near-black, and the
unconfirmed holder in its own colour.

**Out of scope** Item 38, the same palette in the Worker's menu app, is `signalbox-worker`'s to adopt under its own
roadmap; nothing here edits that repository. Type styles are S-36, boxes S-37, the setting S-40.

### S-27 — Each pool is a row of large tiles naming its job

**Feature** F-12 — Utilisation as the picture, mapped in `ROADMAP-LINKS.md`. Items 1 and 20.

**Owns** new `Apps/Control/SlotTile.swift`; `Apps/Control/ResourceRows.swift` (rows draw `SlotTile`; the allowance
line); `Resources/Localizable.xcstrings`; new `Tests/SignalboxControlTests/SlotTileTests.swift`; the project file.

**Context** [utilisation](SPEC.md#utilisation-as-the-picture). A tile is a 9-point square beside a paragraph of claim
lines (`claimLine`, `renderedClaimLimit = 8`). Draw one `SlotTile` per `Place` from S-25, large enough for two lines:
the holder's label as written (S-47 parses it later) and its running time, from `Claim.ageSeconds` through
`ResourceText.age`. That is a duration, never a bar or a percentage. A free place is a hollow tile naming its slot. An
unconfirmed place keeps its colour, symbol and word, with its label when it has one. An unread place shows the unknown
symbol and no label. Tiles are equal in width and wrap to a further line before they shrink below a legible label; a
truncated label stays whole in the accessibility label. `ImageRenderer` draws no `ProgressView` and no lazy container:
build from plain stacks. The claim-line list goes once every claim is a tile, and the cap of eight must not hide a
held place: every place is drawn. An allowance owns no place: with members it lists them as today, with none it is one
line. The pool's summary sentence stays until S-28.

**Tests** Swift Testing in new `SlotTileTests.swift`:
- a held tile's text is its label and its running time; 3 700 seconds reads in hours and minutes, never as a fraction;
- free, unconfirmed and unread tiles each carry their own symbol and word;
- a pool with twelve held places draws twelve tiles;
- an allowance with no member is one line; with two members it lists both;
- a long label truncates in the tile and is whole in the accessibility label;
- the free, unread and empty-allowance words exist in en, es, de, fr and ja.

**Demonstrate** The overview replay, dark, with `pools-full.json` and then `pools-partial.json`: each held tile names
its job and time.

**Out of scope** The headline is S-28, ghost tiles S-32, waste S-33, the fill S-30, parsed labels S-47, ticking times
S-57.

### S-28 — One large figure says how full the build slots are

**Feature** F-12 — Utilisation as the picture, mapped in `ROADMAP-LINKS.md`. Item 3.

**Owns** `Apps/Control/ResourceRows.swift` (`ResourceRowsContent.headline`, the figure, the reserved pools' meters),
`Resources/Localizable.xcstrings`, `Tests/SignalboxControlTests/QueueProjectionTests.swift`.

**Context** [utilisation](SPEC.md#utilisation-as-the-picture), [honest occupancy](SPEC.md#honest-occupancy). The
figure is the numbered pool alone: occupied places out of `buildCap`, which is already "the numbered pool's capacity
and nothing added to it". Occupied counts held and unconfirmed places, since an unconfirmed holder still occupies;
when any are unconfirmed a small line under the figure says how many. This is the session's reading of "5 of 6". A
failed read after a good one shows the last figure, marked last known, with its age. No report, or unknown capacity,
shows the unknown state in words and a symbol: never "0 of 6" and never "0 of 0". Each reserved pool keeps its own
small meter beside its name, from its own places. Nothing sums across pools, and an allowance has no meter. The words
are one localised format with positional arguments, because the order of the two numbers differs by language. The
figure replaces the numbered pool's count sentence; the waiting count stays until S-32. Use the largest system text
style for now; S-36 names the style. Add `headline` to the overview export.

**Tests** Swift Testing in `QueueProjectionTests.swift`:
- `pools-partial.json` gives 5 of 6 and `pools-full.json` 6 of 6; neither moves when a reserved pool's holders change;
- an unconfirmed numbered holder counts as occupied and is named in the small line;
- `pools-unavailable.json` gives the unknown words, not a zero; a failed read after a good one gives the last figure,
  marked;
- unknown capacity gives no "of" figure;
- each reserved meter equals its own pool's occupied places and capacity; an allowance has none;
- the format carries both numbers in en, es, de, fr and ja, with the one-slot plural.

**Demonstrate** The overview replay, dark, with `pools-partial.json`: "5 of 6" large above the numbered row, each
reserved pool with its own small meter.

**Out of scope** History figures are S-53, the rolling numeral S-58, the menu-bar meter S-54, the type scale S-36.

### S-29 — A capture can show any point of a change between two readings

**Feature** F-19 — Motion, mapped in `ROADMAP-LINKS.md`. Item 27.

**Owns** new `Apps/Control/PoolMotion.swift`; `Apps/Control/ServiceConnection.swift` (`ServiceModel` keeps the reading
before); `Apps/Control/FixturePresentation.swift` (`--motion-from`, `--motion-at`, `--motion-elapsed`,
`--motion-strip`, capture format `motion-json`); `Apps/Control/StudioCard.swift` (`NativeCapture`); new
`Tests/SignalboxControlTests/MotionTests.swift`; `docs/NATIVE-FOUNDATION.md`; the project file.

**Context** [motion](SPEC.md#motion). The test seam for every motion slice, ordered before them. `ImageRenderer`
renders one still and runs no animation, and nobody watches the Studio's screen, so each motion must be a pure
function of the reading before, the reading now and a point, which the window's animation and a capture both evaluate.
`PoolMotion.changes(from:to:)` compares two `ResourceRowsContent` by `Place.id` and names the places that filled and
drained; a pool unread on either side yields no change. A `MotionPoint` (progress 0 to 1 through the change, and
seconds elapsed since the reading) travels in the SwiftUI environment and defaults to rest: progress 1, elapsed 0.
`ServiceModel.run` replaces the whole state every 2 seconds; keep the reading before beside the current one so the
window has a pair. Launcher: `--motion-from <absolute previous pools report>`, `--motion-at <0…1>`,
`--motion-elapsed <seconds>` (also added to every source's age), `--motion-strip <n>` (n frames side by side from the
start to the named point, each labelled with its point), and `motion-json` for the changes. No view reads the point
yet. Do not edit `ResourceRows.swift`: S-28 may be running beside this.

**Tests** Swift Testing in new `MotionTests.swift`:
- `pools-partial.json` to `pools-full.json` reports `slot-5` filled and nothing else; the reverse reports it drained;
- a holder replaced in one slot between reads is a drain and a fill of that slot;
- a pool unread before or after reports no change; an allowance never appears;
- the options parse; `--motion-at 1.2`, a relative path and `--motion-strip 0` are usage errors;
- a capture with no motion option equals one at `--motion-at 1`; a strip of five is five frames wide;
- frame labels are digits only, so no string is added.

**Demonstrate** The overview replay with `--motion-from` `pools-partial.json`, `pools-full.json` as the current
reading and `--capture-format motion-json` names `slot-5` filled; `--motion-strip 5` writes five frames, alike until
S-30.

**Out of scope** The fill is S-30 and admissions S-55. No slice handles Reduce Motion ([D-08](DECISIONS.md)).

### S-30 — A slot fills when taken and drains when released

**Feature** F-19 — Motion, mapped in `ROADMAP-LINKS.md`. Item 21.

**Owns** `Apps/Control/SlotTile.swift`, `Tests/SignalboxControlTests/SlotTileTests.swift`.

**Context** [motion](SPEC.md#motion), [D-08](DECISIONS.md). `SlotTile` reads S-29's `MotionPoint` and the change for
its place. Fill: the held colour rises through the tile from empty at progress 0 to full at 1 along a spring curve,
and the label's opacity follows over the last part of the travel. Drain is the reverse and ends in the hollow free
tile. Write the spring as a pure function from progress to fill fraction; it may overshoot slightly and must settle at
exactly 1. A capture evaluates that function, and the window drives the same one from a SwiftUI animation started when
`ServiceModel` delivers a new pair. An unconfirmed holder arriving fills in its own colour. A place unread before or
after is drawn in its final state without moving. Final-frame rule: at progress 1 the tile is exactly S-27's tile, so
nothing about held, free or unconfirmed is said only by the movement. The window must not replay a fill when the same
reading is delivered twice, or when it reopens on an unchanged state.

**Tests** Swift Testing in `SlotTileTests.swift`, with S-29's seam:
- the fill fraction is 0 at progress 0, exactly 1 at progress 1 and strictly between at 0.5; drain mirrors it;
- label opacity is 0 through the first half and 1 at the end;
- midway through a fill, in a dark capture, the tile's lower pixel is the held colour and its upper pixel the surface;
- the frame at progress 1 equals the plain capture of the later reading, pixel for pixel;
- a reading delivered twice yields one change, then none; an unread pool yields none;
- no string is added and no test reads the Reduce Motion setting.

**Demonstrate** The overview replay, dark, with `--motion-from` `pools-partial.json`, `pools-full.json` current and
`--motion-strip 5`: slot-5 rises frame by frame and ends labelled.

**Out of scope** Ticket travel is S-56, breathing S-59, the rolling headline S-58.

### S-31 — The window's layout stops sharing the capture's fixed frame

**Feature** F-20 — Direct interaction, mapped in `ROADMAP-LINKS.md`. The seam items 29 and 30 need.

**Owns** new `Apps/Control/WindowLayout.swift`; `Apps/Control/StudioCard.swift`; `Apps/Control/ControlApp.swift`;
`Apps/Control/FixturePresentation.swift` (`--capture-size <width>x<height>`); new
`Tests/SignalboxControlTests/WindowLayoutTests.swift`; `docs/NATIVE-FOUNDATION.md`; the project file.

**Context** [captures](SPEC.md#captures-and-review), [direct interaction](SPEC.md#direct-interaction). `StudioCard`
ends in `.frame(width: 1100, height: 760)`, and the window and `NativeCapture` share that one view, so the window is
pinned to the capture's size. Split them. `StudioCard` takes a `CardLayout`, which holds a size class (wide or
compact, from the width offered) and the `scrolling` flag the leaf views already take, and lays out in the space it is
given. `NativeCapture` supplies the frame: 1100×760 by default, or `--capture-size`. Fixed inner widths go too; the
overview's device column is a hard 440. A compact width puts devices under the pools instead of squeezing both. So
that nothing Greg sees changes before S-68, the window keeps a fixed 1100×760 frame for now, applied at the scene in
`ControlApp.swift`. That pin is scaffolding; S-68 removes it.

**Tests** Swift Testing in new `WindowLayoutTests.swift`:
- the default capture is 1100×760 and equals, pixel for pixel, one given `--capture-size 1100x760`;
- in the default capture the title, the first tile and the device column start where they did before the split;
- `--capture-size 760x900` gives an image of that size with nothing clipped at its right edge;
- widths under a stated threshold are compact, and compact puts devices under pools;
- `0x0`, a missing height and a non-number are usage errors; the size composes with `--appearance`;
- no string is added.

**Demonstrate** The overview replay at the default size and with `--capture-size 760x900`: the same content, laid out
for each.

**Out of scope** One screen is S-65, the resizable window S-68, compact mode S-69.

### S-32 — Waiting work stands behind its pool as ghost tiles

**Feature** F-12 — Utilisation as the picture, mapped in `ROADMAP-LINKS.md`. Item 5.

**Owns** `Apps/Control/SlotTile.swift` (ghost style); `Apps/Control/ResourceRows.swift` (the waiting tiles behind a
row); `Apps/Control/StudioCard.swift` (the overview hands each pool its waits); `Resources/Localizable.xcstrings`;
`Tests/SignalboxControlTests/SlotTileTests.swift`.

**Context** [utilisation](SPEC.md#utilisation-as-the-picture), [honest occupancy](SPEC.md#honest-occupancy). Waiting
is a grey count in the pool's summary (`Pool.waiting`); the tickets themselves are in `QueuesContent.waits`, each with
its pool, lane, `lanePosition` and `ahead`. Draw one outlined, unfilled tile per waiting ticket after the pool's last
place, in the owner's published order and never in the order Control saw them arrive, each with its ticket's label.
Ordinary waiting is neutral: a secondary outline and no warning colour. A pool with `waitsRecorded == false` shows
"waits not recorded" where the ghosts would stand; that is unknown, not an empty queue. An unreadable pool shows
neither ghosts nor "none". Past a stated number of ghosts the rest fold into one "+N more" tile whose count is exact.
A ghost is not a place: it is keyed by its ticket and never enters `places`, the headline or a meter. `StudioCard`
receives `resources` and `queues` separately; hand each pool its waits there.

**Tests** Swift Testing in `SlotTileTests.swift`:
- `pools-full.json` draws five ghosts behind the numbered row in the owner's order and one behind the gate row;
- a ticket for the gate pool never stands behind the numbered row;
- waits not recorded says so; an unreadable pool draws neither ghosts nor "none";
- forty waiting tickets draw the stated maximum and a "+N more" tile with the exact remainder;
- ghosts change neither `places`, the headline nor any meter, and a ghost's centre pixel is the surface colour;
- "waits not recorded" and "+N more" exist in en, es, de, fr and ja, with plurals.

**Demonstrate** The overview replay, dark, with `pools-full.json`: five outlined tiles queue behind the six held ones.

**Out of scope** Waste is S-33, ticket travel S-55 and S-56, the one-screen layout S-65.

### S-33 — A free slot is marked while work waits for it

**Feature** F-12 — Utilisation as the picture, mapped in `ROADMAP-LINKS.md`. Item 6, the build-slot half.

**Owns** `Apps/Control/ResourceRows.swift` (`Place.wasted`), `Apps/Control/SlotTile.swift` (waste style),
`Resources/Localizable.xcstrings`, `Tests/SignalboxControlTests/QueueProjectionTests.swift`.

**Context** [utilisation](SPEC.md#utilisation-as-the-picture). A free place in a readable pool, while at least one
recorded ticket waits for that same pool, is waste, and it is the one thing coloured on an otherwise neutral row: the
waste role from S-26, a symbol and words such as "free while 5 wait". `Pool.waiting` and `Pool.waitsRecorded` already
carry what is needed. On a healthy machine this state is brief, because admission takes a moment, so the mark states
what was observed and accuses nothing; no tally of wasted time is kept here. Not waste: a free place with no ticket
waiting; a free place in a pool whose waits are not recorded, since unknown is not waiting; a free place while tickets
wait only for another pool; anything in an unreadable or last-known pool. Where the owner records why a ticket is not
being admitted, show that reason beside the mark and keep the mark.

**Tests** Swift Testing in `QueueProjectionTests.swift`:
- `pools-partial.json` (slot-5 free, five waiting) marks slot-5 wasted and no other place;
- with its tickets removed nothing is marked; with only a gate ticket waiting nothing on the numbered row is marked;
- waits not recorded, an unreadable pool and a last-known pool mark nothing;
- the mark has a symbol and words as well as its colour;
- the export's place carries `wasted`, and the headline still reads 5 of 6;
- the words are plural-correct for one and for five waiting in en, es, de, fr and ja.

**Demonstrate** The overview replay, dark, with `pools-partial.json`: slot-5 is the only coloured tile and says why.

**Out of scope** The device half is S-34, behind [D-09](DECISIONS.md). Idle slot-minutes are S-53 and notifications
S-73.

### S-34 — An idle attached device is marked while simulator work waits

**Feature** F-12 — Utilisation as the picture, mapped in `ROADMAP-LINKS.md`. Item 6, the device half.

**Owns** `Apps/Control/PhysicalDeviceRows.swift`; `Apps/Control/StudioCard.swift` (the overview hands devices the
simulator waits); `Resources/Localizable.xcstrings`; `Tests/SignalboxControlTests/PhysicalDeviceTests.swift`; new
`Tests/Fixtures/pools-sim-waiting.json`.

**Context** Blocked on [D-09](DECISIONS.md). The simulator gate's owner records no waiters
(`capabilities.ui_gate_waiters` is false), so no reading says simulator work is queued. Build what D-09 rules; the
rest of this brief assumes its recommended option, a recorded waiting ticket for simulator capacity, and must be
re-read against the ruling. Under that option a device is wasted when its state is `attached`, it has no claim and no
waiter of its own, and a recorded ticket waits for simulator capacity on the same host. A locked, unavailable, missing
or unknown device is never wasted: it could not take the work. A device is not simulator capacity
([tracks](SPEC.md#machines-and-devices-as-tracks)), so the mark is advice about where work could run and never changes
a pool's figure. Reuse S-33's waste style and wording pattern. If D-09 drops the device half, park this slice and say
so in its row.

**Tests** Swift Testing in `PhysicalDeviceTests.swift`:
- attached, unclaimed, with a recorded simulator wait is wasted; without the wait it is not;
- locked, unavailable, missing and unknown devices are never wasted, and nor is a claimed one;
- waits not recorded for simulator capacity marks nothing;
- the device's own claim and waiters, and every pool figure, are the same with and without the mark;
- the mark has a symbol and words;
- the words are plural-correct in en, es, de, fr and ja.

**Demonstrate** The overview replay, dark, with `devices-mixed.json` and the new pools fixture: the attached,
unclaimed device carries the waste mark.

**Out of scope** Nothing is dispatched to the device. Any change to what the gate's owner records belongs to shared
tooling.

**Status 2026-12-09** Open, waiting on shared tooling, no longer on a decision. [D-09](DECISIONS.md) is resolved with
the option this brief already assumes: a device is marked only on a recorded waiting ticket. Read "Blocked on D-09"
and "must be re-read against the ruling" above as settled, and the parking clause as void; D-09 in the row's Depends
on is satisfied. The slice still cannot start, because no report records who waits for a simulator. It waits on the
claude-config simulator-gate waiters contract in
[docs/INTEGRATION.md](docs/INTEGRATION.md#claimed-external-contracts-not-existing-implementation): `ui-test-gate.sh`
records each process waiting for a simulator UI slot, and the pool report (`verification-fleet.py --mode pools`) then
carries `capabilities.ui_gate_waiters: true`, the `ui-gate-ios` pool's `waits` as recorded with their tickets, and
each ticket in `resource_waits.tickets` with `waits_for` naming that pool, its liveness and its identity. Take it only
once that change has landed in claude-config. Copy `pools-sim-waiting.json` from the landed report's shape, never an
invented one, and record the claude-config commit it was taken from.

### S-35 — A full pool closes into one solid track

**Feature** F-12 — Utilisation as the picture, mapped in `ROADMAP-LINKS.md`. Item 7.

**Owns** `Apps/Control/SlotTile.swift`, `Apps/Control/ResourceRows.swift` (`Pool` closed state, the joined row),
`Resources/Localizable.xcstrings`, `Tests/SignalboxControlTests/SlotTileTests.swift`.

**Context** [utilisation](SPEC.md#utilisation-as-the-picture). A pool is closed when it is readable, its capacity is
known, and every place is held by a confirmed holder. The gaps between its tiles then close and the row reads as one
solid bar in the held colour. Tiles stay individually labelled, and a small "full" word and symbol sit beside the
pool's name so the state is not said by shape alone. Quiet: no burst, glow or sound. Not closed: any unconfirmed
holder, which occupies its place without the pool being known to be fully used; any free or unread place; unknown
capacity; a last-known reading; an allowance; a pool of capacity zero. This is the session's reading of "full".
Reserved pools close by the same rule on their own places, and the headline is not affected. When a pool becomes full
between two readings the gaps close with the last tile's fill, on S-29's progress; at rest and in a plain capture the
row is simply closed.

**Tests** Swift Testing in `SlotTileTests.swift`:
- `pools-full.json`: the numbered pool is closed; `pools-partial.json`: it is not;
- one numbered holder made unconfirmed: not closed, though the headline still reads 6 of 6;
- a last-known full reading, unknown capacity, capacity zero and an allowance are each not closed;
- in a dark capture the pixels between two tiles of a closed row are the held colour, and of an open row the surface;
- at progress 0.5 of the closing change the gap is narrower than open and wider than closed;
- the export carries `closed`, and "full" exists in en, es, de, fr and ja.

**Demonstrate** The overview replay, dark, with `pools-full.json`: the numbered row is one solid yellow track marked
full.

**Out of scope** Hours at full are S-53. No celebration of any kind is added.

### S-36 — The overview's text follows four named styles

**Feature** F-16 — Dark-first palette, type and appearance, mapped in `ROADMAP-LINKS.md`. Item 11.

**Owns** new `Apps/Control/TypeScale.swift`; `Apps/Control/ResourceRows.swift`, `Apps/Control/SlotTile.swift`,
`Apps/Control/PhysicalDeviceRows.swift`, `Apps/Control/StudioCard.swift`; new
`Tests/SignalboxControlTests/TypeScaleTests.swift`; the project file.

**Context** [type](SPEC.md#palette-type-and-appearance). Nearly everything on the card is 10-point secondary grey.
Four styles and no others: numeral (the headline, and nothing else at that size), title (pool, machine and section
names), body (job labels and sentences), identifier (monospace, for slot ids, process ids, commits and fingerprints,
never for prose). Counts and durations in any style use monospaced digits, so a changing number does not shift its
neighbours; S-57 and S-58 rely on that. Build each style on a system text style so it follows the system text size: a
fixed point size anywhere breaks that requirement. Lesser information is shown in the secondary text role from S-26,
not in smaller type. Convert the overview's four view files only; Queues and Inspector follow in S-38 and the link
panels in S-39.

**Tests** Swift Testing in new `TypeScaleTests.swift`:
- each style resolves, and the numeral is larger than the title by a clear step;
- at the largest accessibility text size the headline and a tile's label are unclipped in the overview capture;
- a slot id is drawn in monospace and a job label is not;
- "1:11" and "8:88" have equal width in the running-time style;
- the four converted files contain no literal font size and no `.caption2` (source scan);
- no string is added.

**Demonstrate** The overview replay, dark, with `pools-partial.json`: one large numeral, readable titles and labels,
identifiers in monospace.

**Out of scope** Removing the boxes is S-37. Other views are S-38 and S-39.

### S-37 — The overview is one surface parted by hairlines

**Feature** F-16 — Dark-first palette, type and appearance, mapped in `ROADMAP-LINKS.md`. Item 12.

**Owns** `Apps/Control/StudioCard.swift`, `Apps/Control/ResourceRows.swift`, `Apps/Control/PhysicalDeviceRows.swift`,
`Tests/SignalboxControlTests/PaletteTests.swift`.

**Context** [surface](SPEC.md#palette-type-and-appearance). Each pool row and device row sits in its own bordered
rounded rectangle, and the host card is a `RoundedRectangle(cornerRadius: 12)` filled with `controlBackgroundColor`.
Remove every per-row box and the host card's fill. Content sits directly on the surface role; sections are parted by
space and one hairline in the hairline role; the 24 pt outer margins stay. Grouping must survive the loss of borders:
a pool's name, meter and tiles sit closer to each other than to the next pool. Tiles keep their own shape, because
they are the picture and not boxes around rows. Selection and focus (S-66, S-70) will need to show without a border
box, so keep the tiles' corner shape consistent. The spec's earlier 12 pt cards and 44–52 pt rows are superseded
([D-07](DECISIONS.md)); S-17's brief still quotes them and is read through its status note.

**Tests** Swift Testing in `PaletteTests.swift`, on dark overview captures:
- the positions where a pool row's border was drawn are the surface colour;
- the gap between two pools contains exactly one hairline, in the hairline colour;
- the outer margin is 24 pt on all four sides of the 1100×760 capture;
- the vertical gap inside a pool is smaller than the gap between pools;
- outside `SlotTile` the three owned view files draw no rounded-rectangle background (source scan);
- no string is added.

**Demonstrate** The overview replay, dark, with `pools-full.json`: pools and devices on one near-black surface with a
hairline between sections.

**Out of scope** The header is S-41, disclaimers S-42, Queues and Inspector S-38, link panels S-39.

### S-38 — Queues and Inspector match the overview

**Feature** F-16 — Dark-first palette, type and appearance, mapped in `ROADMAP-LINKS.md`. Items 35, 11 and 12.

**Owns** `Apps/Control/QueuesView.swift`, `Apps/Control/JobIdentityView.swift`,
`Tests/SignalboxControlTests/QueueProjectionTests.swift`, `Tests/SignalboxControlTests/JobIdentityTests.swift`.

**Context** [palette and type](SPEC.md#palette-type-and-appearance). Apply S-26's roles, S-36's styles and S-37's
surface to the two remaining observation views. The inline colours here carry meaning that must survive: `QueuesView`
tints owner states and stale queues, and `JobIdentityView` tells supplied, inferred, unlinked and unavailable
provenance apart. Map each to a role and keep its symbol and word. Add no new meaning: states that need Greg keep
their present relative look until S-46 recolours them on purpose, ordinary waiting stays neutral, and stale takes the
stale role. Branch names, commits and slot keys (`heldSlots`, written `pool:slot`) take the identifier style; titles
stay as their tracker wrote them. Remove the per-row boxes: a queue is a titled section with hairlines between its
items. No wording and no order changes, so the JSON exports must not move.

**Tests** Swift Testing in `QueueProjectionTests.swift` and `JobIdentityTests.swift`:
- dark captures of `--destination queues` and `--destination inspector` have the surface colour at the corner;
- neither capture contains the system orange, green or blue pixel values;
- each provenance value keeps its own symbol and word, and each owner state its own word verbatim;
- the existing export assertions in both files pass untouched;
- the two view files contain no inline system colour and no literal font size (source scan);
- no string is added.

**Demonstrate** The overview replay's arguments with `--destination queues`, then `--destination inspector`, both
`--appearance dark`.

**Out of scope** Wording changes are S-45 and S-46, parsed labels S-47, the one-screen layout S-65.

### S-39 — Link and replay panels match the overview

**Feature** F-16 — Dark-first palette, type and appearance, mapped in `ROADMAP-LINKS.md`. Items 35, 11 and 12.

**Owns** `Apps/Control/PairingView.swift`, `Apps/Control/WorkerCard.swift`, `Apps/Control/TransferDetail.swift`,
`Apps/Control/PartitionRows.swift`, `Apps/Control/GateDetail.swift`; `Apps/Control/StudioCard.swift` (`LinkPanel`
only); `Tests/SignalboxControlTests/WorkerReadinessTests.swift`.

**Context** [palette and type](SPEC.md#palette-type-and-appearance). The same conversion for the coordination views:
pairing requests, Worker cards, transfer, partition and gate detail, and the link panel inside `StudioCard.swift`.
`WorkerCard` tints ready, busy and paused. `TransferDetail.swift` and `PartitionRows.swift` draw their own bars,
because `ImageRenderer` cannot render a `ProgressView`: keep those drawn bars and give them roles. A bar there shows
real counts and never elapsed time. Gate detail keeps Tests passed, Gate passed, Landed and Accepted visibly distinct,
so one role must not stand for two of them. The pairing code keeps the identifier style and its present size, because
a person reads it aloud. Refusals and failures keep symbol and word. No wording changes and the exports do not move.
`StudioCard.swift` is shared: touch `LinkPanel` and nothing else in it.

**Tests** Swift Testing in `WorkerReadinessTests.swift`, rendering each replay through its `NativeCapture` variant,
dark:
- each of the five panels and the link panel has the surface colour at its corner;
- ready, busy, paused, draining, stale and setup-blocked Worker states each keep a distinct symbol and word;
- the four proof states in gate detail differ pairwise by word and symbol;
- the existing export assertions pass untouched;
- the five view files and `LinkPanel` contain no inline system colour and no literal font size (source scan);
- no string is added.

**Demonstrate** `scripts/run-control.sh --appearance dark --capture <out>` with each of `--pairing-replay`,
`--readiness-replay`, `--transfer-fixture`, `--partition-fixture` and `--gate-fixture` in turn.

**Out of scope** Worker tracks are S-50 and the antenna's motion S-62.

### S-40 — The app opens dark unless told otherwise

**Feature** F-16 — Dark-first palette, type and appearance, mapped in `ROADMAP-LINKS.md`. Item 36.

**Owns** new `Apps/Control/AppearanceSetting.swift`; `Apps/Control/ControlApp.swift` (a `Settings` scene);
`Apps/Control/FixturePresentation.swift` and `Apps/Control/StudioCard.swift` (the capture default);
`Resources/Localizable.xcstrings`; new `Tests/SignalboxControlTests/AppearanceTests.swift`;
`docs/NATIVE-FOUNDATION.md`; the project file.

**Context** [appearance](SPEC.md#palette-type-and-appearance). Three choices, Dark, Light and Follow system, stored in
user defaults and defaulting to Dark whatever the system says. Apply the choice through `NSApp.appearance` (nil for
Follow system), which also reaches AppKit-drawn chrome such as the toolbar, menus and the Settings window;
`preferredColorScheme` alone leaves `NSColor` surfaces wrong, which is S-24's trap again. Tests and captures must
never read or write Greg's real defaults: `isolatedDefaults()` and `--defaults-suite` exist for this. The capture
default flips here: with no `--appearance` a capture is now dark, like the app. Find every test that samples a light
pixel without naming an appearance and make it name one before flipping. This waits for S-38 and S-39 because a dark
default over unconverted views would open half dark. The Settings window is the app's first; give it this one control.
The system's own appearance is never changed.

**Tests** Swift Testing in new `AppearanceTests.swift`, on an isolated defaults suite:
- with no stored choice the appearance resolves to dark under a light and under a dark system setting;
- each stored choice resolves as named, and Follow system resolves to no override;
- a choice written by one instance is read by the next; an unreadable stored value resolves to Dark;
- a capture with no `--appearance` is dark, and `--appearance light` is still light;
- the suite never touches the standard defaults domain;
- the three choices and the Settings title exist in en, es, de, fr and ja.

**Demonstrate** The overview replay with `--defaults-suite <scratch name>` and no `--appearance`: a dark capture.
Changing the setting in the running app is Greg's look.

**Out of scope** The Worker app's appearance is its own. No accent-colour choice and no per-window appearance.

### S-41 — The header moves into the toolbar

**Feature** F-17 — Quiet chrome, mapped in `ROADMAP-LINKS.md`. Item 14.

**Owns** `Apps/Control/StudioCard.swift`, `Apps/Control/ControlApp.swift`,
`Tests/SignalboxControlTests/FixtureTests.swift`.

**Context** [quiet chrome](SPEC.md#quiet-chrome). `StudioCard` opens with a 32-point logo, "Signalbox" in a title
style and a connection label (`content.headerKey`), then a title row with `FreshnessStrip`: about a hundred points
before any content. In the window, move the mark, the name, the connection label and the view title into the native
toolbar of `ServiceStudioView`, which already holds the view picker, and start the content at the top margin. A
capture has no toolbar, so it keeps one slim line with the same four facts and what a capture must always say on its
face: that it is a fixture or a replay. Tell the two apart with S-31's `CardLayout`, not a new flag. One function
feeds both, so they cannot disagree. Freshness stays visible in both places. Reuse the existing strings; nothing is
reworded. The connection label keeps its symbol and words when it reports a problem: moving it must not turn a
disconnected service into a quiet grey word.

**Tests** Swift Testing in `FixtureTests.swift`:
- in a capture the first pool's title starts within a stated distance of the top margin;
- the slim line carries the name, connection label, view title and fixture or replay label for three fixtures;
- a disconnected service still shows its symbol and words in the slim line;
- the toolbar's values and the slim line's values come from one function and are equal;
- the slim line is not truncated at 1100 points wide in en, es, de, fr or ja;
- no string is added.

**Demonstrate** The overview replay, dark: content starts at the top under one slim line. The window's toolbar is
Greg's look; no test opens a window.

**Out of scope** Disclaimers and the footer are S-42, the view switch S-65, Settings S-40.

### S-42 — Standing disclaimers wait behind an info control

**Feature** F-17 — Quiet chrome, mapped in `ROADMAP-LINKS.md`. Item 13.

**Owns** new `Apps/Control/InfoNotes.swift`; `Apps/Control/StudioCard.swift` (the note lines and footer);
`Apps/Control/ControlApp.swift` (the toolbar's info control); `Resources/Localizable.xcstrings`; new
`Tests/SignalboxControlTests/InfoNotesTests.swift`; the project file.

**Context** [quiet chrome](SPEC.md#quiet-chrome). The card carries standing paragraphs: that the view is read-only
(`content.noteKey` and `detailKey` sentences) and that nothing shown is gate or landing evidence
(`content.footerKey`). Both are true and must stay reachable; both are noise when nothing on screen invites the
mistake. `InfoNotes` decides from the content which notes are triggered, and the rest wait behind one info control in
the toolbar, a popover listing all of them. The triggers are the session's reading, since the list does not enumerate
them: the read-only note appears in line beside an unconfirmed holder or a branch on S-46's list, the moments a person
looks for a button that is not there; the not-evidence note appears beside a gate result or "tests passed", the
moments a row could be read as proof. A capture has no popover: it shows triggered notes in line and no others, and it
always keeps its fixture or replay label, which is not a disclaimer. "The link ends when Control quits" (S-23) is a
state note: leave it. Reuse the sentences' existing keys.

**Tests** Swift Testing in new `InfoNotesTests.swift`, on the composed text, not pixels:
- an overview with only confirmed holders triggers no note;
- one unconfirmed holder triggers the read-only note once, however many holders are unconfirmed;
- a gate result triggers the not-evidence note, and both notes can show together;
- the full list always holds every note;
- a capture with no trigger contains neither sentence and still carries its fixture label;
- the control's label and the popover's title exist in en, es, de, fr and ja.

**Demonstrate** The overview replay, dark, with `pools-full.json` (an unconfirmed holder: the read-only note sits in
line) and with that holder made confirmed (no note).

**Out of scope** A failed source's size is S-44 and per-queue repeats S-45.

### S-43 — A read age appears only once a source is stale

**Feature** F-17 — Quiet chrome, mapped in `ROADMAP-LINKS.md`. Item 31.

**Owns** `Apps/Control/StudioCard.swift` (`FreshnessStrip`), `Tests/SignalboxControlTests/FreshnessTests.swift`.

**Context** [quiet chrome](SPEC.md#quiet-chrome), [freshness](SPEC.md#freshness). `FreshnessStrip` prints an age for
every source at every read, as in "Observed 0 s ago" (`observed.age`, `freshness.label.aged`). A current source now
shows its name and its current symbol only. The age appears when the source is stale, 30 seconds without a successful
observation, or unavailable, 60 seconds, from monotonic receipt age as `SourceAge` computes it; change no threshold.
Last-known data always shows its age, however young, because it is by definition not current. The spoken form follows
the same rule: no "zero seconds ago", though it still names the source and says it is current. Ages that are not read
ages are untouched: a claim's running time, a Worker report's age, and the link-state file's age in a capture rendered
from an export. `freshness.label`, without an age, already exists beside `freshness.label.aged`, so no key should be
needed. This file is shared: touch `FreshnessStrip` and nothing else in it.

**Tests** Swift Testing in `FreshnessTests.swift`, with the injected clock and the `freshness-*.jsonl` journals:
- at 0, 5 and 29 seconds a source shows no age; at 30 it shows stale with its age; at 60 unavailable with its age;
- a last-known source 3 seconds old shows its age;
- the spoken form at 5 seconds names the source and "current" and contains no number;
- one stale source shows its age while the others show none;
- the current and aged forms resolve in en, es, de, fr and ja, and no key is added or removed.

**Demonstrate**
`scripts/run-control.sh --freshness-replay <abs>/Tests/Fixtures/freshness-stale.jsonl --capture <out>`: only the stale
source carries an age.

**Out of scope** The size of a failed source's state is S-44, gradual loss of colour S-60, the per-queue stale mark
S-45.

### S-44 — One source's failure stays a small state on its own section

**Feature** F-17 — Quiet chrome, mapped in `ROADMAP-LINKS.md`. Item 15.

**Owns** `Apps/Control/StudioCard.swift`; `Apps/Control/ResourceRows.swift` (`statusLine`),
`Apps/Control/PhysicalDeviceRows.swift`, `Apps/Control/QueuesView.swift`; `Resources/Localizable.xcstrings`;
`Tests/SignalboxControlTests/FreshnessTests.swift`.

**Context** [quiet chrome](SPEC.md#quiet-chrome), [honest occupancy](SPEC.md#honest-occupancy). When one source cannot
be read, its sentence can be the largest text on the card (`content.statusKey` and `detailKey`, in the title position)
while every other source is current. Rule: the title position speaks only for the whole, which is the service
connection. Each source (Studio jobs, pools, queues, devices, each Worker) reports its own failure as a small state in
its own section's header: a symbol, two or three words, and its age under S-43's rule, with the owner's reason in the
accessibility label and the export. The section keeps its last-known content, marked last known; it never empties and
never draws a free tile. When every source is unread the title may say so, because that is the whole. The headline
figure follows the pools source alone. Do not shrink a failure out of sight: it keeps its role colour, symbol and
words, and only stops being the biggest thing on screen.

**Tests** Swift Testing in `FreshnessTests.swift`:
- pools unreadable with devices current: the title reads connected, the pools header carries the small state, the
  devices header none;
- the small state is drawn in a style no larger than a section title;
- with every source unread the title says so;
- last-known pools keep their places, marked, and draw no free tile;
- the owner's reason is in the accessibility label and the export;
- the short state words exist in en, es, de, fr and ja.

**Demonstrate** The overview replay, dark, with `pools-unavailable.json` and `devices-mixed.json`: a small unread
state on the pools section, devices plainly current.

**Out of scope** Gradual loss of colour is S-60 and notifications S-73.

### S-45 — A queue says what is not published once

**Feature** F-17 — Quiet chrome, mapped in `ROADMAP-LINKS.md`. Item 16.

**Owns** `Apps/Control/QueuesView.swift`, `Resources/Localizable.xcstrings`,
`Tests/SignalboxControlTests/QueueProjectionTests.swift`.

**Context** [quiet chrome](SPEC.md#quiet-chrome). `QueuesView.position` returns `queues.position.unpublished` for
every item of a queue whose owner publishes no order, so a ten-branch queue says "order not published" ten times, and
a stale queue repeats a whole orange sentence. Say a queue-wide fact once, in the queue's header: one line under its
name when no item has a position, and one stale mark (symbol, word, age) when its source is stale. Items then show
only what is their own. Mixed case: when the owner publishes a position for some items and not for others, the marker
stays on those without, because there it is information. Keep "not published" (the owner does not say) apart from
"unknown" (the source could not be read): they are different sentences and neither means none. Each runner's own state
words stay verbatim. VoiceOver reads the header's fact once and does not repeat it on each row.

**Tests** Swift Testing in `QueueProjectionTests.swift`, on `queues-mixed.json` and edited copies of it:
- a queue with no positions shows the line once and no item repeats it;
- a queue with positions on some items keeps the marker on the others only;
- a stale queue has one stale mark on its header and none on its items;
- an unreadable queue source reads unknown, not unpublished;
- an item's accessibility text no longer contains the queue-wide sentence, and the export does not move;
- the header line and the stale mark exist in en, es, de, fr and ja.

**Demonstrate** The overview replay's arguments with `--destination queues`, dark: each queue states "order not
published" once, under its name.

**Out of scope** Colouring states is S-46. A failed source's state is S-44.

### S-46 — A branch that needs him no longer looks queued

**Feature** F-18 — Legible work, mapped in `ROADMAP-LINKS.md`. Item 17.

**Owns** `Apps/Control/QueuesView.swift` (`QueuesContent.MergeItem`, the attention list),
`Resources/Localizable.xcstrings`, `Tests/SignalboxControlTests/QueueProjectionTests.swift`.

**Context** [legible work](SPEC.md#legible-work). Merge queues keep each runner's own state word, such as
`needs-intervention`, `conflict`, `gating`, `held`, `queued` and `defrosting`, and today they share one look. Add one
list, in one place, of the words that mean Greg must act: `needs-intervention` and `conflict`. That is the session's
reading of the item; no other word joins the list without a ruling. An item in the list takes the attention role from
S-26, an attention symbol and a short localised gloss beside the owner's word, which stays verbatim and is never
translated. Everything else stays neutral, including a word Control has never seen: unfamiliar vocabulary is neither
alarming nor hidden. Attention reorders nothing; the owner's order stands. A queue's header says how many of its items
need him, so a long queue still tells. Put `needsAttention` on each item in the queues export. S-73 notifies from this
same list, which must stay the only definition.

**Tests** Swift Testing in `QueueProjectionTests.swift`:
- in `queues-mixed.json` the needs-intervention and conflict items carry the role, symbol and gloss; queued, gating
  and held do not;
- an invented state word is shown verbatim and neutral;
- item order is the same with and without attention;
- the gloss stands beside the owner's word and never replaces it; the export carries `needsAttention`;
- the composed label says attention in symbol and text with colour removed;
- the header count is absent at none and plural-correct at one and three in en, es, de, fr and ja.

**Demonstrate** The overview replay's arguments with `--destination queues`, dark: the two branches that need him
stand out and the rest are neutral.

**Out of scope** Notifications are S-73. No action on a branch is offered anywhere.

### S-47 — A lease label reads as project, slice and kind

**Feature** F-18 — Legible work, mapped in `ROADMAP-LINKS.md`. Item 18.

**Owns** new `Apps/Control/WorkLabel.swift`; `Apps/Control/SlotTile.swift`; `Apps/Control/JobIdentityView.swift`
(`JobRowView`'s title); `Resources/Localizable.xcstrings`; new `Tests/SignalboxControlTests/WorkLabelTests.swift`; the
project file.

**Context** [legible work](SPEC.md#legible-work). Holder labels are free text written by tooling. Shapes in the
fixtures include `verify-app.sh orchard-ios S-12`, `verify-app.sh lantern-mac (render)`,
`verify-app.sh harbour-ios (simulator reserved)`, `verify-app.sh harbour-ios --ui`, `canary:slice/s07-tide-table`,
`coverage sweep` and `sim-gesture orchard`. Fixtures are not the vocabulary: read real labels from an `--observe live`
export on the Studio before writing the parser. `WorkLabel.parse` is total and conservative. It returns project, work
item (as written) and kind (the tool, or a parenthesised qualifier) only for shapes it recognises, and otherwise the
whole label as one part. It never guesses a project from a substring and never drops text. A tile shows the project
first, with item and kind beneath; the raw label stays in the accessibility label and the export. In the inspector
every row whose provenance is `unlinked` is titled `job.unlinked`: title it by its parsed label and keep unlinked as
its provenance mark, symbol and word. Supplied and inferred identity still win over anything parsed, and a parsed
label never becomes identity.

**Tests** Swift Testing in new `WorkLabelTests.swift`:
- each shape above parses to the expected parts, and an unrecognised label comes back whole;
- joining the parts loses no character of the original;
- a label holding a path, a quote or a shell metacharacter is displayed verbatim and nothing is run or opened;
- an unlinked inspector row is titled by its label and still marked unlinked; a supplied identity's title is
  unchanged;
- project and item are never translated; any kind word that is shown translated exists in en, es, de, fr and ja.

**Demonstrate** The overview replay, dark, with `pools-full.json`, then with `--destination inspector`: tiles read as
project, item and kind, and unlinked rows carry real titles.

**Out of scope** Humanised slot names are S-72. No tracker-title lookup is added.

### S-48 — A device is a glyph: lit, locked or dimmed

**Feature** F-14 — Machines and devices as tracks, mapped in `ROADMAP-LINKS.md`. Item 19.

**Owns** `Apps/Control/PhysicalDeviceRows.swift`, `Resources/Localizable.xcstrings`,
`Tests/SignalboxControlTests/PhysicalDeviceTests.swift`.

**Context** [devices](SPEC.md#machines-and-devices-as-tracks). A device row is a column of sentences (`statusLines`,
`facts`), several of them negations: not locked, not claimed, no waiters. Draw the device as one object: a device
glyph that is lit when its state is `attached`, carries a lock when `locked`, and is dimmed when `unavailable` or
`missing`. For `unknown` draw the unknown symbol: unknown must never take the dimmed look, which reads as absent but
fine. Beside the glyph stand the device's name, its state word (`stateWord`, always present, since the glyph does not
replace the word) and only facts that are true and positive: its claim, with holder and running time, and its waiters.
Drop sentences that only say nothing is wrong. A claimed device shows the held colour on its glyph. A blocked device
keeps its blocker sentence, which is information. Stale device data follows S-43. `tile(_:)` and the JSON export keep
their values, and a device's claim and waiters stay its own, apart from simulator capacity.

**Tests** Swift Testing in `PhysicalDeviceTests.swift`:
- in `devices-mixed.json` attached, locked, unavailable, missing and unknown each get their own glyph treatment and
  keep their word;
- unknown is not drawn with the dimmed treatment;
- a claimed device shows holder and running time; an unclaimed attached device shows no "not claimed" sentence;
- `devices-blocked.json` keeps its blocker text; `devices-no-lease.json` reads as an unknown claim, not as free;
- the export does not move, and VoiceOver text names device, state and claim;
- the state words exist in en, es, de, fr and ja.

**Demonstrate** The overview replay, dark, with `devices-mixed.json`, then `devices-blocked.json`: each device is one
glyph with its word.

**Out of scope** Tracks are S-49, the connect effect S-62, the waste mark S-34.

### S-49 — The Studio and its devices are one track with block sections

**Feature** F-14 — Machines and devices as tracks, mapped in `ROADMAP-LINKS.md`. Item 8.

**Owns** new `Apps/Control/MachineTracks.swift`; `Apps/Control/StudioCard.swift` (the overview's composition);
`Resources/Localizable.xcstrings`; new `Tests/SignalboxControlTests/MachineTrackTests.swift`; the project file.

**Context** [tracks](SPEC.md#machines-and-devices-as-tracks). A signal-box diagram draws each line as a track divided
into block sections, each showing whether it is occupied. Here there is one horizontal track per machine. Its block
sections are that machine's pools in a stable order: numbered first, then reserved pools as discovered; an allowance
is a one-line note, not a block. Inside a block sit that pool's tiles from S-27. The track is the thin line and the
labels that join them, not a second drawing of occupancy, and it carries no state of its own. Devices hang beneath
their host on a short branch, each as S-48's glyph: under, never beside, so a device is not read as simulator
capacity. The overview put devices in a side column; after S-31 that is a layout choice, and the branch goes below the
Studio's track at every width. An unread machine's track is drawn broken, with the unknown symbol and words, and no
free tile. Leave room for a second machine's track (S-50) beneath the first. Order and ids must be the same from read
to read: motion and selection depend on it.

**Tests** Swift Testing in new `MachineTrackTests.swift`:
- `pools-full.json` yields one Studio track whose blocks are its pools in the stated order;
- the order is the same when the report lists its pools in another order;
- an allowance is not a block, and devices appear only on the branch under their host;
- an unread pools source gives a broken track with the unknown words and no free tile;
- a block's tiles carry the same `Place` ids as S-25's;
- track, block and branch accessibility labels exist in en, es, de, fr and ja.

**Demonstrate** The overview replay, dark, with `pools-full.json` and `devices-mixed.json`: one Studio track of blocks
with its devices on a branch below.

**Out of scope** Worker tracks are S-50, history S-52, the queue beside the pools S-65.

### S-50 — Each linked Worker is a track beside the Studio's

**Feature** F-14 — Machines and devices as tracks, mapped in `ROADMAP-LINKS.md`. Item 8.

**Owns** `Apps/Control/MachineTracks.swift`, `Apps/Control/WorkerCard.swift`, `Apps/Control/StudioCard.swift`,
`Resources/Localizable.xcstrings`, `Tests/SignalboxControlTests/WorkerReadinessTests.swift`.

**Context** [tracks](SPEC.md#machines-and-devices-as-tracks). A paired Worker reaches the overview through the service
snapshot (S-23) as a `WorkerCardRow`, with its `places` (pool and count), `state`, `link`, blockers and age. Draw each
as a track under the Studio's, with one block per pool it reported. A Worker reports counts, not slots, so its block
shows that many places with no holder detail, in a treatment and words that cannot be taken for the Studio's free
tiles: a Worker's place is capacity it says it has, not a slot observed free. Its readiness state and blockers sit at
the head of its track with symbol and word, from `WorkerCard`. A Worker whose requirements were never sent reads setup
needed, which is true today (F-03's remaining work), and is not drawn as available. A dropped link turns the track
stale and then unavailable, keeping the last report and its age, under S-43's rule. A pending or revoked Worker has no
track; pairing requests stay where they are.

**Tests** Swift Testing in `WorkerReadinessTests.swift`, from the readiness replay:
- a paired Worker yields one track with the pools and counts it reported;
- a Worker's places are not free places and enter neither the headline nor any Studio meter;
- each readiness state keeps its symbol and word at the head of the track;
- a stale or unavailable Worker keeps its last report and age;
- pending and revoked Workers draw no track, and two Workers keep one stable order;
- the capacity wording is plural-correct in en, es, de, fr and ja.

**Demonstrate**
`scripts/run-control.sh --readiness-replay <abs>/Tests/Fixtures/readiness-replay.json --appearance dark --capture <out>`:
a Worker's track under the Studio's.

**Out of scope** No lease observation on the Worker's Mac, no dispatch, and nothing in the Worker's own app.

### S-51 — The service remembers who held each slot for a day

**Feature** F-13 — Utilisation history, mapped in `ROADMAP-LINKS.md`. Item 4.

**Owns** new `Services/ControlService/HoldHistory.swift`; `Services/ControlService/ServiceMain.swift`
(`ServiceSnapshot.history`, host wiring), `Services/ControlService/XPCBoundary.swift`;
`Apps/Control/FixturePresentation.swift` (`--history-replay`, capture format `history-json`);
`Apps/Control/StudioCard.swift` (`NativeCapture`); new `Tests/ControlServiceTests/HoldHistoryTests.swift`; new
`Tests/Fixtures/history-day.jsonl`; `docs/NATIVE-FOUNDATION.md`; the project file.

**Context** [history](SPEC.md#utilisation-history). `ControlServiceHost` publishes each pools reading and keeps
nothing of the one before. `HoldHistory` extends or closes, on every reading and for every numbered and reserved
place, an interval of holder label, process ID, start and end, and whether the holder was confirmed. Time is
`MonotonicClock` receipt time, as `SourceLedger` uses. Between two good readings, the same holder at both ends is held
and idle at both ends is idle. A span with no good reading (a failed source, a stopped service, a sleeping Mac) is
unknown: neither idle nor held. Bounded: 24 hours, and a cap of intervals per place that merges adjacent equal ones
and then drops the oldest, reporting a shorter window. In memory only, which is the session's reading: a restart
begins an empty day whose earlier part is unknown. The snapshot's `history` is optional, so an older snapshot still
decodes. A gate place's id changes with every hold: key its history by the pool's ordinal place.
`--history-replay <absolute .jsonl>` feeds timed readings through the injected clock.

**Tests** Swift Testing in new `HoldHistoryTests.swift`, with the injected monotonic clock:
- a holder seen across three readings is one interval; a change of holder closes one and opens another;
- a failed read between two holds leaves an unknown span, and a restart leaves the earlier day unknown;
- intervals older than 24 hours go; the cap merges, then reports a shortened window;
- an unconfirmed holder is recorded as unconfirmed occupancy; a reserved pool never appears under the numbered pool;
- a snapshot without `history` decodes and the XPC coding round-trips it; an injected lease root's fingerprint does
  not change;
- two exports of one replay are byte-identical. No user-facing string is added.

**Demonstrate**
`scripts/run-control.sh --history-replay <abs>/Tests/Fixtures/history-day.jsonl --capture-format history-json --capture <out>`:
per-slot intervals, with the unobserved span marked unknown.

**Out of scope** The strip is S-52 and the figures S-53. Keeping the history across a restart is S-74.

**Status 2026-12-09** Open. [D-12](DECISIONS.md) rules that the history survives a restart; that is S-74, built after
this slice. Build this one in memory as written. "In memory only, which is the session's reading" now describes this
slice's scope, not the product, and the test that a restart leaves the earlier day unknown still holds for a host with
no store. On this date the Out of scope sentence "Keeping history across a restart is not cut." was replaced by the
pointer to S-74. Keep the retained intervals a plain `Codable` value that S-74 can write and read back.

### S-52 — Each slot shows its last 24 hours as a strip

**Feature** F-13 — Utilisation history, mapped in `ROADMAP-LINKS.md`. Item 4.

**Owns** new `Apps/Control/HistoryStrip.swift`; `Apps/Control/ResourceRows.swift` (a strip under each tile);
`Apps/Control/StudioModel.swift` and `Apps/Control/ServiceConnection.swift` (`CardContent` carries history);
`Resources/Localizable.xcstrings`; new `Tests/SignalboxControlTests/HistoryStripTests.swift`; the project file.

**Context** [history](SPEC.md#utilisation-history). Under each numbered slot's tile draw a thin strip whose left edge
is 24 hours ago and whose right edge is now. Held spans take the held role, unconfirmed spans their own, idle is
hollow, and unknown is hatched in the stale role, so unknown is visibly neither held nor idle. Position is linear in
time, and a hold narrower than one pixel still draws one pixel. Where the retained window is shorter than 24 hours the
uncovered part is unknown, not blank. Reserved pools get their own strips only where they fit; they are never stacked
into the numbered pool's. A strip of colour says nothing to VoiceOver, so each strip has a summary in words: held,
idle and unknown durations. This is data, not decoration ([D-07](DECISIONS.md)): no smoothing and no gradient. Draw
with shapes or `Canvas`, which `ImageRenderer` can render. The fixture is S-51's `history-day.jsonl`, through its
replay.

**Tests** Swift Testing in new `HistoryStripTests.swift`:
- a hold from 6 hours ago to 3 hours ago covers the matching eighth of the strip, to the pixel;
- an unknown span is drawn in the unknown treatment and differs from idle by pixel;
- a 20-second hold draws at least one pixel;
- an empty history draws a wholly unknown strip, never an idle one, and a snapshot with no history draws no strip;
- a strip's summary durations add up to its window;
- the summary is plural-correct in en, es, de, fr and ja.

**Demonstrate** The S-51 replay with `--appearance dark --capture <out>` in place of the JSON format: each numbered
slot carries its day beneath it.

**Out of scope** The three figures are S-53. No hover on a span and no scrolling back past a day.

### S-53 — The day's use reads as three figures

**Feature** F-13 — Utilisation history, mapped in `ROADMAP-LINKS.md`. Item 4.

**Owns** `Services/ControlService/HoldHistory.swift` (`summary`); `Apps/Control/ResourceRows.swift` (the figures under
the headline); `Resources/Localizable.xcstrings`; `Tests/ControlServiceTests/HoldHistoryTests.swift`,
`Tests/SignalboxControlTests/QueueProjectionTests.swift`.

**Context** [history](SPEC.md#utilisation-history). Three figures for the numbered pool over the retained window:
hours at full, peak, and idle slot-minutes. The list leaves their definitions open; these are the session's reading.
Hours at full is the time every numbered place was observed occupied, and a span in which any place is unknown is not
full. Peak is the most places occupied at once, stated with the cap. Idle slot-minutes is the sum, over places, of
observed idle time. Occupied includes unconfirmed holders, as in the headline. Unknown time counts toward none of the
three, and whenever any exists a coverage line says how much of the day the figures cover, so a quiet day and a blind
day cannot look alike. Reserved pools are never included. These are observations for Greg's eye: nothing is compared,
ranked or called a speedup, and none of it is evidence. Keep every unit explicit in the wording.

**Tests** Swift Testing in `HoldHistoryTests.swift` (the figures) and `QueueProjectionTests.swift` (their wording):
- a replayed day of known shape yields the three expected figures exactly;
- a span with one unknown place is left out of hours at full and out of idle;
- an unconfirmed holder counts as occupied, and a reserved pool's holds change nothing;
- with no history the words say there is none yet, and no zero is shown;
- the coverage line appears only when part of the window is unknown;
- each figure's wording is plural-correct in en, es, de, fr and ja.

**Demonstrate** The S-51 replay with `--appearance dark --capture <out>`: three figures under the headline, with a
coverage line because the fixture has an unobserved span.

**Out of scope** No export for other tools, no per-project breakdown, no persistence.

**Status 2026-12-09** Open. "No persistence" above means this slice stores nothing itself. Since [D-12](DECISIONS.md)
the history it summarises survives a restart through S-74; the figures need no change for that, and unknown time,
including the span the service was stopped, still counts toward none of them.

### S-54 — The menu bar shows the build slots with the window shut

**Feature** F-15 — Menu-bar meter, mapped in `ROADMAP-LINKS.md`. Item 9.

**Owns** new `Apps/Control/MenuBarMeter.swift`; `Apps/Control/ControlApp.swift` (a `MenuBarExtra` scene, the app-owned
model); `Apps/Control/ServiceConnection.swift` (`ServiceModel`'s lifetime); `Apps/Control/FixturePresentation.swift`
(capture format `menubar-png`); `Apps/Control/StudioCard.swift` (`NativeCapture`); `Resources/Localizable.xcstrings`;
new `Tests/SignalboxControlTests/MenuBarMeterTests.swift`; `docs/NATIVE-FOUNDATION.md`; the project file.

**Context** [menu-bar meter](SPEC.md#menu-bar-meter). The Worker app has a `MenuBarExtra` and the Studio app has none.
Trap: the refresh loop belongs to the window. `ServiceStudioView` starts `model.run()` in its `.task` and detaches in
`.onDisappear`, so with the window shut nothing would update a meter. Move `ServiceModel` and its loop to the app, one
model shared by the window and the menu-bar scene: closing the window must not stop it and reopening must not start a
second. The meter is one small segment per numbered place in slot order: held filled, unconfirmed in its own shape,
free hollow, and an unread pool one unknown mark, never a row of empty segments. The system tints template images, and
a template cannot carry the yellow; choose a non-template image on purpose, check it on a light and a dark bar, and
keep state readable by shape. Its menu has the headline in words, Open Signalbox Control and Quit, and nothing that
touches a lease. ISSUES.md B-05: no launcher may surface interface unasked on the Studio, so a capture installs no
menu-bar item.

**Tests** Swift Testing in new `MenuBarMeterTests.swift`:
- the segments equal the numbered places, in order, for `pools-partial.json` and `pools-full.json`; reserved pools are
  absent;
- an unread pool gives the unknown mark and no hollow segment; unconfirmed differs from held by shape;
- closing the window leaves the one loop running, and opening it twice leaves exactly one;
- `menubar-png` renders the meter on a light and on a dark bar, and a capture run creates no status item;
- the menu's items and its spoken label ("5 of 6 build slots held") are plural-correct in en, es, de, fr and ja.

**Demonstrate** The overview replay with `--capture-format menubar-png` and `pools-partial.json`: six segments, the
fifth hollow. The item in the real menu bar is Greg's look.

**Out of scope** The Worker's menu item is its own. Notifications are S-73 and the floating compact window S-69.

### S-55 — The motion export names the ticket admitted to a slot

**Feature** F-19 — Motion, mapped in `ROADMAP-LINKS.md`. Item 22.

**Owns** `Services/ControlService/ResourceObservation.swift` (a ticket's `identity.pid`);
`Apps/Control/QueuesView.swift` (`QueuesContent.Wait` carries it); `Apps/Control/PoolMotion.swift` (`admissions`);
`Tests/SignalboxControlTests/MotionTests.swift`; new `Tests/Fixtures/pools-admitted.json`.

**Context** [motion](SPEC.md#motion). A ticket's travel (S-56) may be drawn only where the readings show that the new
holder is that ticket, since motion never invents a change. Join on process identity. A waiting ticket's record
carries `identity.pid`, which is in the pool report and not decoded today; a holder's is decoded as `Claim.processID`.
An admission is a ticket present in the reading before and absent now, with a place filled now (S-29) whose holder has
that ticket's process ID and, where both records carry a process start, the same start, so a reused process ID is not
an admission. Anything short of that is a plain fill and a vanished ticket: an ID missing on either side, a pool
unread on either side, or two fills whose IDs match no ticket. Each admission names its ticket, place and pool, and a
ticket or place appears in at most one. `motion-json` gains `admissions`. The pool report belongs to shared tooling:
decode leniently and never require the field. `pools-admitted.json` follows `pools-partial.json`: its first numbered
ticket is gone and `slot-5` is held by that ticket's process.

**Tests** Swift Testing in `MotionTests.swift`:
- `pools-partial.json` to `pools-admitted.json` yields one admission, that ticket into `slot-5`;
- the same process ID with a different start yields none, and so does a missing ID;
- two admissions in one reading pair each ticket with its own slot;
- a ticket that vanished with no matching holder pairs with nothing; a gate ticket never pairs with a numbered slot;
- a report with no ticket identity decodes and gives the content it gave before;
- no string is added.

**Demonstrate** The overview replay with `--motion-from` `pools-partial.json`, `pools-admitted.json` current and
`--capture-format motion-json`: one admission, naming the ticket and `slot-5`.

**Out of scope** Drawing the travel is S-56.

### S-56 — An admitted ticket travels from the queue into its slot

**Feature** F-19 — Motion, mapped in `ROADMAP-LINKS.md`. Item 22.

**Owns** `Apps/Control/SlotTile.swift`, `Apps/Control/ResourceRows.swift`,
`Tests/SignalboxControlTests/SlotTileTests.swift`.

**Context** [motion](SPEC.md#motion). The showpiece. For each admission from S-55 the ticket's ghost tile (S-32)
leaves its place behind the pool and moves to its slot, arriving as the slot fills (S-30): one object the eye can
follow from waiting to running. Its position is a pure function of the `MotionPoint`'s progress between the ghost's
frame and the slot's frame. `ImageRenderer` will not run a matched-geometry animation, so compute both frames and
interpolate; the window may use matched geometry driven by the same values. The label travels with the tile and
becomes the held tile's label, and the outline becomes fill on arrival. The remaining ghosts close up by one place
over the same progress. A fill that is not an admission fills in place, as in S-30, and a vanished ticket with no
admission fades where it stood: never send a ghost to a slot the readings do not tie it to. An admitted ticket that
was folded into "+N more" emerges from that tile. Final frame: slot held and labelled, one ghost fewer, nothing in
mid-air.

**Tests** Swift Testing in `SlotTileTests.swift`, with S-29's seam and S-55's fixture:
- at progress 0.5 the travelling tile's centre lies between the ghost's centre and the slot's;
- at progress 1 the frame equals the plain capture of the later reading, pixel for pixel;
- a fill that is not an admission produces no travelling tile;
- a vanished ticket with no admission never moves toward a slot;
- two admissions resolve to two distinct slots, and the remaining ghosts end where the later reading puts them;
- no string is added.

**Demonstrate** The overview replay, dark, with `--motion-from` `pools-partial.json`, `pools-admitted.json` current
and `--motion-strip 5`: the first ghost crosses into slot-5 as it fills.

**Out of scope** No travel between machines, no sound, and no change to any order.

### S-57 — Running times tick between reads

**Feature** F-19 — Motion, mapped in `ROADMAP-LINKS.md`. Item 23.

**Owns** `Apps/Control/SlotTile.swift`, `Tests/SignalboxControlTests/SlotTileTests.swift`.

**Context** [motion](SPEC.md#motion). A tile's running time is `Claim.ageSeconds` as read, so it jumps at each
two-second read. Show the age as read plus the time since that reading was received, re-rendered each second: a
`TimelineView` in the window, and `MotionPoint.elapsed` in a capture (S-29). Honest limits: tick only while the tile's
source is current. Once it is stale, at 30 seconds, the time stops at its last value and carries the stale mark,
because a clock ticking over dead data claims knowledge Control does not have. An unconfirmed holder's time does not
tick: its process may be gone. When a new reading arrives, adopt its age; if that is lower than the time shown, show
the reading's value directly and do not run backwards through the difference. Use monospaced digits so the tile does
not shimmer. The time stays a duration and never becomes a bar. Read ages are a different thing and stay hidden while
current (S-43).

**Tests** Swift Testing in `SlotTileTests.swift`, with S-29's seam:
- at 0, 1 and 1.9 seconds elapsed the tile reads the age, the age plus one, and the age plus one;
- with its source stale the time stays at its last value and is marked;
- an unconfirmed holder's time does not advance;
- a new reading with a lower age shows that age;
- a plain capture shows the age as read;
- 59 seconds to one minute is worded correctly in en, es, de, fr and ja through the existing `age.*` keys; none is
  added.

**Demonstrate** The overview replay, dark, with `pools-full.json`, once plainly and once with `--motion-elapsed 1`:
every confirmed tile's time is one second on.

**Out of scope** Rolling numerals are S-58.

### S-58 — A changed count rolls to its new value

**Feature** F-19 — Motion, mapped in `ROADMAP-LINKS.md`. Item 23.

**Owns** new `Apps/Control/RollingNumeral.swift`; `Apps/Control/ResourceRows.swift` (the headline and meters use it);
new `Tests/SignalboxControlTests/RollingNumeralTests.swift`; the project file.

**Context** [motion](SPEC.md#motion). When the headline's count or a reserved meter changes between two readings, the
old digit rolls out and the new one rolls in, vertically, upward for an increase and downward for a decrease.
`RollingNumeral` is a pure layout from old value, new value and S-29's progress to digit offsets and opacities, and
only digits that changed move: "5 of 6" to "6 of 6" rolls the 5. The words around the number are a localised format
with positional arguments, so roll the number where its language puts it and never assume it comes first. A count that
is or was unknown does not roll: change to or from the unknown words directly, because rolling through digits would
draw numbers nobody observed. At progress 1 the text is exactly the plain text, and VoiceOver reads only the final
value, once. The item also names ages. Read ages are hidden while current (S-43) and running times tick (S-57), so
nothing else rolls; do not invent a rolling age.

**Tests** Swift Testing in new `RollingNumeralTests.swift`:
- 5 to 6 at progress 0.5 shows both numerals in part, clipped to one line's height; at 1 only the 6;
- 9 to 10 rolls into two digits without moving the text after it;
- a decrease rolls the other way, and an unchanged value does not move;
- unknown on either side does not roll;
- in ja and de the rolling number sits where the format places it;
- the spoken value is the final text, and no string is added.

**Demonstrate** The overview replay, dark, with `--motion-from` `pools-partial.json`, `pools-full.json` current and
`--motion-strip 5`: the headline's 5 rolls up into a 6.

**Out of scope** History figures do not roll, and nor does the menu-bar meter.

### S-59 — Held slots breathe

**Feature** F-19 — Motion, mapped in `ROADMAP-LINKS.md`. Item 24.

**Owns** `Apps/Control/SlotTile.swift`, `Tests/SignalboxControlTests/SlotTileTests.swift`.

**Context** [motion](SPEC.md#motion), [D-08](DECISIONS.md). A held tile's fill brightens and dims very slightly and
very slowly, so a full row looks alive and not painted. It is a pure function from elapsed time to a brightness
factor, inside a narrow stated band and over a long stated period, in one phase for every tile so the row breathes as
one. Only confirmed held places breathe. Unconfirmed, free, unread, last-known and stale tiles are still, and their
stillness reads as not known to be alive, which is true. The breath carries no state: colour, label and time already
say held, and a still frame lacks nothing. The window drives it with one repeating animation, not a timer that
re-renders the card. A capture evaluates the function at `MotionPoint.elapsed`, and the default point is rest, so
plain captures never differ from run to run. Keep the band narrow enough that held never nears the unconfirmed or
waste roles and text on the tile keeps its contrast at the dimmest point.

**Tests** Swift Testing in `SlotTileTests.swift`, with S-29's seam:
- the factor is 1 at rest, stays inside the band through one period and returns to 1;
- at the dimmest point text on held still meets a 4.5 contrast ratio;
- at the dimmest point the colour distance from held to unconfirmed is still above S-26's minimum;
- unconfirmed, free, unread and stale tiles have factor 1 at every elapsed value;
- two plain captures of one fixture are pixel-identical;
- a strip across one period shows at least two held brightness values, and no string is added.

**Demonstrate** The overview replay, dark, with `pools-full.json`, `--motion-elapsed` set to one period and
`--motion-strip 5`: the yellow dims a little and returns.

**Out of scope** Loss of colour when stale is S-60 and status symbols S-62.

### S-60 — Stale data loses its colour by degrees

**Feature** F-19 — Motion, mapped in `ROADMAP-LINKS.md`. Item 24.

**Owns** `Apps/Control/SlotTile.swift`, `Apps/Control/ResourceRows.swift`, `Apps/Control/PhysicalDeviceRows.swift`,
`Apps/Control/QueuesView.swift`, `Tests/SignalboxControlTests/FreshnessTests.swift`.

**Context** [motion](SPEC.md#motion), [freshness](SPEC.md#freshness). A source that goes stale snaps to orange text.
Now its section's colours drain toward grey as its receipt age grows: full colour while current, a continuous ramp
from the stale threshold at 30 seconds to the unavailable threshold at 60, and no colour beyond. Saturation is a pure
function of age from `SourceAge` and `FreshnessContract`'s existing thresholds; change neither. The fade is an
addition and never the signal. The stale mark, word and age still appear at 30 seconds exactly as S-43 and S-44
define, because a slow fade alone would be state carried by motion ([D-08](DECISIONS.md)). At the grey end a held tile
must still not read as free: it keeps its fill, label and last-known mark, and hollow stays reserved for free. Each
source fades alone, so a healthy devices section keeps its colour beside grey pools. On recovery the colour returns at
once, since fresh data should not look doubtful. Attention and waste marks fade with their section.

**Tests** Swift Testing in `FreshnessTests.swift`, with the injected clock:
- saturation is 1 at 29 seconds, strictly decreasing from 30 to 60, and 0 from 60 on;
- at 45 seconds a held tile's pixel is less saturated than at 30 and more than at 60, and never equals the surface;
- the stale mark and age are present at 30 seconds whatever the saturation;
- with pools stale and devices current only the pools lose colour;
- the next good reading restores saturation 1;
- no string is added.

**Demonstrate** The overview replay, dark, with `pools-full.json` and `--motion-elapsed` 30, 45 and 60 in turn: the
pools grow greyer, still marked stale with their age.

**Out of scope** No threshold changes. Breathing is S-59.

**Status 2026-12-11** Landed. The pools' rows, the device rows and the resource waits fade by `SlotTile.saturation`; each section's title, stale mark and status line keep their colour, and the merge queues keep theirs because their content carries no age of the queue source ([D-30](DECISIONS.md)). The demonstration runs headless in `FreshnessTests` through the launcher's `--motion-elapsed` seam; the look on glass is Greg's.

### S-61 — Views crossfade

**Feature** F-19 — Motion, mapped in `ROADMAP-LINKS.md`. Item 25.

**Owns** `Apps/Control/StudioCard.swift`, `Apps/Control/ControlApp.swift`, `Apps/Control/FixturePresentation.swift`
(`--motion-from-view`), `Tests/SignalboxControlTests/MotionTests.swift`, `docs/NATIVE-FOUNDATION.md`.

**Context** Blocked on [D-10](DECISIONS.md). Once S-65 puts the pools and the queue on one screen, what "the views"
are is undecided. Build what D-10 rules; the rest of this brief assumes its recommended option, that the three views
remain what a narrow or compact window shows one at a time, and must be re-read against the ruling. Under that option
a change of view in the compact layout crossfades ([motion](SPEC.md#motion)): the outgoing view's opacity falls as the
incoming one's rises over S-29's progress, with no slide, so nothing appears to move to a place it does not occupy. In
the wide layout nothing is replaced, so nothing fades. The capture seam gains the view before,
`--motion-from-view overview|queues|inspector`, beside the existing `--destination`. Both views draw from the same
reading during the fade; never hold a copy of the outgoing view's data. The final frame is the destination's plain
capture, and S-66's selection survives a change of view. If D-10 rules item 25 overtaken, park this slice and say so
in its row.

**Tests** Swift Testing in `MotionTests.swift`, with S-29's seam at a compact `--capture-size`:
- at progress 0.5 a pixel unique to each view is present at partial strength;
- at progress 1 the frame equals the destination's plain capture, pixel for pixel;
- in the wide layout the same change yields no fade;
- a reading that arrives mid-fade is drawn by both views;
- an unknown view name is a usage error;
- no string is added.

**Demonstrate** The overview replay, dark, with
`--capture-size 760x900 --motion-from-view overview --destination queues --motion-strip 5`: the pools fade out as the
queue fades in.

**Out of scope** Shortcuts are S-71. No slide or page-turn transition.

**Status 2026-12-09** Open, no longer blocked on a decision. [D-10](DECISIONS.md) is resolved with the option this
brief already assumes: the three views are what a narrow or compact window shows one at a time, and they crossfade
there; the wide window replaces nothing and fades nothing. Build it as written once S-65 has landed (S-29 has). Read
"Blocked on D-10" and "must be re-read against the ruling" above as settled, and the parking clause as void; D-10 in
the row's Depends on is satisfied.

**Status 2026-12-11** Landed. `ViewFade.layers` draws the view left and the destination over one surface from the card's
own reading; `--motion-from-view` needs `--destination`; the window's switch drives the same fade, which shows once S-68
lets the window be compact. S-66's selection does not exist yet, so keeping it through a change of view is S-66's to do
([D-31](DECISIONS.md)). The fade on glass is Greg's look.

### S-62 — Status symbols move with the state they stand for

**Feature** F-19 — Motion, mapped in `ROADMAP-LINKS.md`. Item 26.

**Owns** `Apps/Control/StudioCard.swift` (`LinkPanel` only), `Apps/Control/WorkerCard.swift`,
`Apps/Control/PairingView.swift`, `Apps/Control/PhysicalDeviceRows.swift`, `Apps/Control/PoolMotion.swift` (`symbols`
in the export); `Tests/SignalboxControlTests/WorkerReadinessTests.swift`,
`Tests/SignalboxControlTests/PhysicalDeviceTests.swift`.

**Context** [motion](SPEC.md#motion), [D-08](DECISIONS.md). Two symbols move. The antenna
(`antenna.radiowaves.left.and.right`, in `LinkPanel`, `WorkerCard` and `PairingView`) pulses its waves while the link
is listening for or holding a Worker, and is still when the link is not running, has no identity, or could not open
its port. A device glyph (S-48) plays one short effect in the reading where the device goes from not attached to
attached, and not again until it has left and returned. Use the system's symbol effects, available at this project's
macOS 14 target. Trap: `ImageRenderer` cannot capture a symbol effect in flight, so frames cannot be the test; the
trigger is. Compute as pure values which symbols are active for a content and which one-shot effects a pair of
readings fires, and write them to `motion-json` as `symbols`. The state word beside each symbol already says
listening, linked or attached, so a still frame lacks nothing. A waiting listener must not look connected: the word
tells listening from linked. A device already attached at the first reading after launch fires nothing, because no
change was observed.

**Tests** Swift Testing in `WorkerReadinessTests.swift` (antenna) and `PhysicalDeviceTests.swift` (device):
- listening and linked mark the antenna active; stopped, no identity and port in use do not;
- not attached to attached fires once, and attached to attached does not;
- the first reading fires nothing, and unknown to attached fires nothing;
- every active symbol has its state word in the same view;
- the export lists `symbols` with sorted keys, and no string is added.

**Demonstrate** The link replay and a devices pair, each with `--capture-format motion-json`: the antenna is listed
active while listening and the device once, on connecting. Movement on glass is Greg's look.

**Out of scope** No hand-drawn symbol animation and no moving menu-bar icon.

**Status 2026-12-11** Landed. `SymbolMotion` (`PoolMotion.swift`) is the pure values: the antenna is active while the live
link is listening, linked or not, and wherever a replay shows its listener; a device fires once in the reading where it
goes from disconnected to attached. `motion-json` carries them as `symbols`, sorted. A link state file or a pairing or
readiness replay exports them alone with `--capture-format motion-json`, and an observed capture compares the devices of
`--devices-before`. The antenna pulses with the system's variable-colour effect and a connecting device's glyph bounces
once; the glyph is drawn as images, not text, so the effect can take it ([D-41](DECISIONS.md)). Movement is Greg's look.

### S-63 — Resting on a tile shows its whole label

**Feature** F-20 — Direct interaction, mapped in `ROADMAP-LINKS.md`. Item 28.

**Owns** `Apps/Control/SlotTile.swift`, `Apps/Control/ResourceRows.swift` (`help` on each place in the export),
`Tests/SignalboxControlTests/SlotTileTests.swift`.

**Context** [direct interaction](SPEC.md#direct-interaction). Nothing under `Apps/Control` has a hover, tooltip or
help text. A tile truncates its label (S-27); resting the pointer on it now shows the whole label as written, with the
raw slot identifier, the pool, the state word and the running time. Use `.help` on the tile and give the same text as
its accessibility hint, so keyboard and VoiceOver users get it without a pointer. Compose it from words already in the
catalog, which keeps this slice off the string catalog. The label and identifier are never translated or tidied; a
control character is shown escaped, on one line, and nothing in the text is a link or runnable. A free tile gives its
slot and "free". An unread tile says unread and gives the source's reason. A ghost (S-32) gives its ticket's whole
label and its place in the owner's order. Nobody hovers on the unattended Studio and a hover cannot be captured, so
the demonstration is the text itself: export it as `help` on every place.

**Tests** Swift Testing in `SlotTileTests.swift`:
- a 120-character label is whole in `help` and truncated in the tile;
- `help` for held, unconfirmed, free, unread and ghost tiles each holds the slot or ticket identifier and the state
  word;
- a label with a newline or an escape sequence is shown escaped on one line;
- `help` equals the accessibility hint;
- the text resolves in en, es, de, fr and ja from existing keys, and the catalog gains none;
- the overview export carries `help` on every place.

**Demonstrate** The overview export for `pools-full.json` lists each place's `help`. Hovering in the running window is
Greg's look.

**Out of scope** Selecting a tile is S-66, its menu S-64, humanised names S-72.

### S-64 — A tile's menu copies its holder's process ID

**Feature** F-20 — Direct interaction, mapped in `ROADMAP-LINKS.md`. Item 28.

**Owns** `Apps/Control/SlotTile.swift`, `Resources/Localizable.xcstrings`,
`Tests/SignalboxControlTests/SlotTileTests.swift`.

**Context** [direct interaction](SPEC.md#direct-interaction). A held or unconfirmed tile gets a context menu with Copy
Process ID, enabled when `Claim.processID` is present. It puts the decimal process ID, and nothing else, on the
general pasteboard. Read-only is the whole design: the menu never offers to stop, signal, release, prune or retry
anything, and a comment at its definition says so for whoever adds the next entry. A gate place also has a runner
process (`Claim.runnerPID`), which is the number in its slot's name: offer Copy Runner Process ID as a second entry
there. A free, unread or ghost tile has no process, and gets no menu, not an empty one. Offer the same entries as
accessibility actions so the keyboard reaches them. Put the pasteboard behind a small protocol so a test injects one:
other sessions share this Mac's real pasteboard and a test must not write to it. Build the menu from a model of
entries that a test can read without a pointer.

**Tests** Swift Testing in `SlotTileTests.swift`, on the menu's model and an injected pasteboard:
- a held tile offers Copy Process ID, and choosing it writes exactly the digits;
- a gate place offers both entries and each copies its own number;
- free, unread and ghost tiles have no menu; a held tile with no recorded process ID shows the entry disabled;
- every entry is on an allow-list of copy and reveal actions, so a test fails when another kind is added;
- the real pasteboard is the same after the suite as before;
- both entries exist in en, es, de, fr and ja.

**Demonstrate** In the running window, right-click a held tile, choose Copy Process ID and paste: the holder's number.
That click is Greg's look; the headless evidence is the menu-model tests.

**Out of scope** Reveal Worktree is S-67, behind [D-11](DECISIONS.md).

### S-65 — The pools and the queue share one screen

**Feature** F-20 — Direct interaction, mapped in `ROADMAP-LINKS.md`. Item 29.

**Owns** `Apps/Control/StudioCard.swift`; `Apps/Control/ControlApp.swift` (the view switch);
`Apps/Control/QueuesView.swift` (`Destination`, `CardContent.showing`); `Apps/Control/FixturePresentation.swift`
(`--destination`); `Resources/Localizable.xcstrings`; `Tests/SignalboxControlTests/FixtureTests.swift`;
`docs/NATIVE-FOUNDATION.md`.

**Context** [native overview](SPEC.md#native-overview), [direct interaction](SPEC.md#direct-interaction). A segmented
picker in the toolbar (`Destination.offered`: overview, queues, inspector) swaps the whole card. In S-31's wide layout
show at once the pool rows with their ghosts in the centre and the merge queues in a column beside them. Resource
waits already stand behind their pools (S-32), so the column holds merge queues only: never show one ticket twice. In
the compact layout the two stack, pools first. Merge and resource queues stay separate, titled sections. The picker
loses Overview and Queues and keeps two entries, this screen and Inspector. That switch is scaffolding; S-66 removes
it. `--destination overview` now renders the one screen. `--destination queues` still renders the queues alone,
because a capture of one region stays useful and existing tests name it, but the parser checks the flag against
`Destination.offered`: separate the two. Record in `docs/NATIVE-FOUNDATION.md` that queues is now a capture region and
no longer a place in the app. A queue that does not fit states how many items are below; nothing is cut silently.

**Tests** Swift Testing in `FixtureTests.swift`:
- the one screen for `pools-full.json` and `queues-mixed.json` holds every pool, every ghost and every merge queue's
  name;
- no resource-wait ticket appears both as a ghost and in the queue column;
- the wide layout sets them side by side and the compact layout stacks them;
- `Destination.offered` lists no separate overview or queues entry, and `--destination queues` still captures;
- the existing queue export assertions pass untouched;
- a queue with more items than fit says how many more, plural-correct in en, es, de, fr and ja.

**Demonstrate** The overview replay, dark, at the default size and with `--capture-size 760x900`: pools and merge
queues on one screen.

**Out of scope** The inspector sidebar is S-66, resizing S-68, filters S-16, the crossfade S-61.

### S-66 — Selecting a slot opens its job in a sidebar

**Feature** F-20 — Direct interaction, mapped in `ROADMAP-LINKS.md`. Items 28 and 29.

**Owns** new `Apps/Control/InspectorView.swift`, new `Apps/Control/SlotSelection.swift`;
`Apps/Control/SlotTile.swift`, `Apps/Control/StudioCard.swift`, `Apps/Control/ControlApp.swift`;
`Apps/Control/FixturePresentation.swift` (`--select <pool:slot>`); `Resources/Localizable.xcstrings`; new
`Tests/SignalboxControlTests/SelectionTests.swift`; `docs/NATIVE-FOUNDATION.md`; the project file.

**Context** [direct interaction](SPEC.md#direct-interaction). Clicking a tile selects its place, and the inspector
opens as a trailing sidebar on that place's job. `SlotSelection` holds the place as `pool:slot`, the key
`JobInspectorContent.Row.heldSlots` already uses, and the join is by that key alone. `InspectorView.swift` is the
sidebar's container and hosts the existing `JobIdentityView` rows for the selection. S-16 names this file in its Owns:
this slice creates it and S-16 extends it (see S-16's status note); `ActivityView.swift` and `NavigationTests.swift`
stay S-16's to create. A held place with no joined job shows the place's own facts and says no job is linked, never an
empty sidebar; a free place says free and an unread one unread. Selection is by identity: it survives a new reading,
stays on its place when the holder changes (with a line saying the holder changed), and clears only when the place
disappears or the user dismisses it. With no selection the sidebar takes no width; in a narrow window it overlays the
tiles. S-65's two-entry switch goes here. `--select` selects for a capture, since no test clicks.

**Tests** Swift Testing in new `SelectionTests.swift`:
- selecting `numbered:slot-2` shows the job whose `heldSlots` holds that key, and a `--select` capture shows the
  sidebar and a ring on that tile;
- a held place with no joined job, a free place and an unread place each show their own words;
- a new reading with the same holder keeps the selection; a changed holder keeps the place and shows the line; a
  vanished place clears it;
- with no selection the capture equals S-65's, and `Destination.offered` has no switch left;
- `--select` with an unknown key is a usage error that states the form;
- the new words exist in en, es, de, fr and ja.

**Demonstrate** The overview replay, dark, with `pools-full.json` and `--select numbered:slot-2`: that tile is ringed
and its job is in the sidebar.

**Out of scope** Filters, attempts, evidence links and activity are S-16. Arrow keys are S-70.

**Status 2026-12-11** Landed. `SlotSelection` and `InspectorView` are new; the selected tile is ringed in the text role, the
sidebar trails the pools 300 points wide (over the tiles where compact), and the switch is gone (`Destination.offered` is
empty). `QueuesView.swift`, `QueueProjectionTests.swift` and `FixtureTests.swift` were held by temporary transfer for the
switch's removal ([D-32](DECISIONS.md)). Clicking a tile in the window is Greg's look.

### S-67 — A tile's menu reveals its job's worktree

**Feature** F-20 — Direct interaction, mapped in `ROADMAP-LINKS.md`. Item 28.

**Owns** `Services/ControlService/ResourceObservation.swift`; `Apps/Control/ResourceRows.swift` (`Claim` carries the
path); `Apps/Control/SlotTile.swift`; `Resources/Localizable.xcstrings`;
`Tests/SignalboxControlTests/SlotTileTests.swift`.

**Context** Blocked on [D-11](DECISIONS.md). No report or run record says where a holder is working. Build what D-11
rules; the rest of this brief assumes its recommended option, that shared tooling publishes each holder's working
directory in the pool report, and must be re-read against the ruling. Under that option decode the path leniently, as
an optional field, and add Reveal Worktree in Finder to S-64's menu on a claim that has one ([direct
interaction](SPEC.md#direct-interaction)). A report is untrusted text. Accept only an absolute path; resolve symbolic
links and require the result to lie under a configured list of approved roots; otherwise offer no entry. Reveal with
`NSWorkspace.activateFileViewerSelecting`, which selects the folder and never opens, runs or previews it. If the
directory is gone, say so in a short message; do not open its parent. Put the workspace call behind a protocol so
tests inject it: a test must never open a Finder window on the build machine, and no launcher path may trigger a
reveal. S-64's allow-list still holds: copy and reveal only.

**Tests** Swift Testing in `SlotTileTests.swift`, with an injected revealer:
- a claim with an approved absolute path offers the entry, and choosing it calls the revealer with that folder;
- a relative path, a path outside the roots, a link that leaves the roots and a path with `..` each offer no entry;
- a missing directory gives the message and no reveal;
- a report without the field decodes as before and offers no entry;
- the allow-list test from S-64 still passes;
- the entry and the message exist in en, es, de, fr and ja.

**Demonstrate** In the running window, right-click a held tile and choose Reveal Worktree in Finder: its folder is
selected. That click is Greg's look; the headless evidence is the tests.

**Out of scope** No terminal or editor is opened. Publishing the path is shared tooling's change.

**Status 2026-12-09** Open, waiting on shared tooling, no longer on a decision. [D-11](DECISIONS.md) is resolved with
the option this brief already assumes: the pool report publishes each holder's working directory, and the entry is
offered only where it does. Read "Blocked on D-11" and "must be re-read against the ruling" above as settled; D-11 in
the row's Depends on is satisfied. The slice still cannot start, because no report carries a path. It waits on the
claude-config holder working-directory contract in
[docs/INTEGRATION.md](docs/INTEGRATION.md#claimed-external-contracts-not-existing-implementation): the lease and gate
owners (`build-lease.sh`, `ui-test-gate.sh`) record the claiming process's absolute working directory when a slot is
taken, and the pool report publishes it as an optional field of the holder record. Take it only once that change has
landed in claude-config, decode the field under the name the landed report uses rather than one guessed here, and
record the claude-config commit. Everything else above stands, the approved-roots check and the injected revealer
included.

### S-68 — The window resizes with its content

**Feature** F-20 — Direct interaction, mapped in `ROADMAP-LINKS.md`. Item 30.

**Owns** `Apps/Control/ControlApp.swift`, `Apps/Control/StudioCard.swift`, `Apps/Control/WindowLayout.swift`,
`Tests/SignalboxControlTests/WindowLayoutTests.swift`.

**Context** [direct interaction](SPEC.md#direct-interaction). S-31 left the window pinned at 1100×760 at the scene, as
scaffolding; remove the pin. The window takes a stated minimum size, the smallest at which the headline and one row of
tiles are legible, and no maximum, and the system restores its frame. `.defaultSize(width: 1100, height: 760)` stays
as the first-launch size. Content follows `CardLayout`. Under the compact threshold the queue stacks beneath the pools
and the sidebar overlays (S-65, S-66); above it they sit side by side. Extra width goes to the tiles, for longer
labels, up to a stated tile maximum and then to the margins: tiles do not grow into billboards. Vertical overflow
scrolls, through the `scrolling` flag that already tells a window from a render; basic content never scrolls sideways
at or above the minimum width. Wrapping must be stable while dragging: a pool's tiles wrap at a threshold and do not
flicker between line counts at a boundary width. Captures are unaffected and still name their size.

**Tests** Swift Testing in `WindowLayoutTests.swift`, on computed layouts, opening no window:
- at 760, 1100 and 1400 points wide no element's frame exceeds the width, and compact or wide is chosen as stated;
- at the minimum size the headline and the first row of tiles lie wholly inside the frame;
- tile width stops growing at the stated maximum;
- a pool's line count never increases as width grows;
- the window's layout mode is flexible, the default capture does not move, and no string is added.

**Demonstrate** The overview replay, dark, with `--capture-size` 760x900, 1100x760 and 1400x900: one layout at three
widths, with no sideways clipping. Dragging the window's edge is Greg's look.

**Out of scope** The compact floating mode is S-69.

**Status 2026-12-11** Landed. The window opens at 1100×760, can be made as small as 640×600 and has no maximum; its card is laid
out for its own size. A tile stops at 588 points, the default capture's pools column, so that capture does not move. A pool's
line count falls as the width grows within each size class, and can rise once at the compact threshold, where the host's
column comes beside the pools ([D-33](DECISIONS.md)). `SlotTile.swift` was held by temporary transfer. Dragging is Greg's look.

### S-69 — A compact window stays above the others

**Feature** F-20 — Direct interaction, mapped in `ROADMAP-LINKS.md`. Item 30.

**Owns** `Apps/Control/ControlApp.swift`, `Apps/Control/WindowLayout.swift`, `Apps/Control/FixturePresentation.swift`
(`--capture-layout compact`), `Resources/Localizable.xcstrings`,
`Tests/SignalboxControlTests/WindowLayoutTests.swift`, `docs/NATIVE-FOUNDATION.md`.

**Context** [direct interaction](SPEC.md#direct-interaction). A Compact command in the View menu, with a toolbar
button, shrinks the window to a small meter (the headline figure and the tile rows; no queue column, no sidebar,
minimal chrome) and raises its level so it stays above other apps' windows. Choosing it again restores the earlier
frame, layout and level. [Honest occupancy](SPEC.md#honest-occupancy) holds at this size: an unread pool still draws
unknown, unconfirmed keeps its colour and symbol, and a failed source keeps its small state (S-44). Compact drops
detail, not truth. It is never on by default and never restored as floating at launch: a floating window nobody asked
for on the unattended Studio covers whatever is there. No launcher or capture option turns floating on;
`--capture-layout compact` only renders the layout. ISSUES.md B-05 records that starting the live link can already
bring the window forward: add no other path that takes focus. Raise the level in one place, through AppKit's window
level, behind a small seam so a test opens no window, and reset it when the window closes.

**Tests** Swift Testing in `WindowLayoutTests.swift`, with an injected window-level seam:
- the compact layout for `pools-partial.json` holds the headline and every numbered tile, and no queue or sidebar;
- toggling twice restores the earlier frame and layout, and the level is raised only while compact;
- a launch after compact was left on starts normal;
- no launcher flag yields a raised level;
- unread and unconfirmed keep their symbol and word in compact;
- the command and the button's label exist in en, es, de, fr and ja.

**Demonstrate** The overview replay, dark, with `pools-partial.json` and `--capture-layout compact`: a small meter
with the figure and tiles. Floating above other windows is Greg's look.

**Out of scope** The menu-bar meter is S-54. No second window, and no shortcut for this command.

**Status 2026-12-11** Landed. Compact, in the View menu (checked while on) and the toolbar, keeps the window's frame,
shrinks it to a 480×420 meter of the Studio's headline and tile rows, and raises it to the floating level through
`WindowSeam`, AppKit's window behind a seam; choosing it again gives back the frame, the layout and the level, and closing
the window puts the level back. The mode is per window, never stored and never on at launch. `--capture-layout compact`
renders the meter at its size and raises nothing ([D-37](DECISIONS.md)). Floating above other windows is Greg's look.

### S-70 — Arrow keys move the selection across slots

**Feature** F-20 — Direct interaction, mapped in `ROADMAP-LINKS.md`. Item 33, the arrow keys.

**Owns** `Apps/Control/SlotSelection.swift`, `Apps/Control/SlotTile.swift`,
`Tests/SignalboxControlTests/SelectionTests.swift`.

**Context** [direct interaction](SPEC.md#direct-interaction). With S-66's selection, Left and Right move to the
previous and next place in the pool's slot order. Up and Down move to the place nearest the same horizontal position
in the row above or below, and cross from one pool, or one machine, to the next. At an edge the selection stays where
it is: wrapping from the last slot to the first would mislead about order. A pool's ghosts are reached after its last
place, in the owner's order, and devices below their host's pools wherever the layout puts them. Escape clears the
selection and closes the sidebar. `SlotSelection.move(_:in:)` is a pure function over the laid-out grid of ids and
positions, so it is tested without a window or a key event. Focus must show without a border box (S-37): a ring in a
palette role around the tile's own shape, visible at increased contrast. With nothing selected, the first arrow key
selects the first numbered place. Where a pool's tiles wrap (S-68), Up and Down move within the pool's lines before
leaving it. Keys are not taken while a text field has focus.

**Tests** Swift Testing in `SelectionTests.swift`, on `move`:
- Right from `slot-2` gives `slot-3`; from the last place the first ghost; from the last ghost it stays;
- Down from numbered `slot-5` gives the gate pool's place nearest that position, and Up returns to `slot-5`;
- with wrapped rows Down goes to the same pool's second line first;
- with no selection an arrow selects the first numbered place, and Escape clears it;
- a selection reached by keys gives the same sidebar content as a click on that tile;
- no string is added; the tile's existing accessibility label is what is announced.

**Demonstrate** The overview replay, dark, with `--select` on the key the test's move table names for Right from
`slot-2`: the ring is on `slot-3`. Pressing the keys is Greg's look.

**Out of scope** Command-1 to Command-3 are S-71. No type-to-search.

**Status 2026-12-11** Landed. `SlotSelection.move(_:from:in:)` is pure over a `SlotGrid` of keys, pools and frames, read
from the tiles' and ghosts' own layout. Left and Right keep to a pool's order, places then ghosts; Up and Down take the
nearest cell on the next line above or below, so a wrapped pool's lines come first; edges stay; no selection starts at
the numbered pool's first place; Escape clears. A ghost reached by keys is ringed and opens no sidebar. Devices are not
reached, since a device is no place a selection can hold ([D-36](DECISIONS.md)). Pressing the keys is Greg's look.

### S-71 — Command-1 to Command-3 reach the views

**Feature** F-20 — Direct interaction, mapped in `ROADMAP-LINKS.md`. Item 33, the view shortcuts.

**Owns** `Apps/Control/ControlApp.swift` (View menu commands), `Apps/Control/WindowLayout.swift`,
`Resources/Localizable.xcstrings`, `Tests/SignalboxControlTests/WindowLayoutTests.swift`.

**Context** Blocked on [D-10](DECISIONS.md), which settles what the three views are once S-65 and S-66 have put them
on one screen. Build what D-10 rules; the rest of this brief assumes its recommended option and must be re-read
against the ruling. Under that option, in a compact or narrow window Command-1, Command-2 and Command-3 show the
pools, the queue and the inspector one at a time; in the wide window, where all three are on screen, the same keys
move keyboard focus to the pools, the queue column and the sidebar ([direct interaction](SPEC.md#direct-interaction)).
Command-3 with nothing selected selects the first numbered place, so the sidebar has something to show. Add them as
commands in the View menu, each with its title: a shortcut with no menu item cannot be found, and VoiceOver cannot
reach it. Resolving a key to a target is a pure function of the key and the layout. No other shortcut is added here.
If D-10 rules the view shortcuts overtaken, park this slice and say so in its row.

**Tests** Swift Testing in `WindowLayoutTests.swift`, on the resolving function:
- in the compact layout each key resolves to its view;
- in the wide layout each key resolves to its focus region;
- Command-3 with no selection selects the first numbered place;
- resolving a key gives the same target whichever view is current;
- the menu holds three items with these key equivalents;
- the three titles exist in en, es, de, fr and ja.

**Demonstrate** In the running window, open the View menu: three items with their shortcuts, each bringing up its
view. That is Greg's look; the headless evidence is the tests.

**Out of scope** Arrow keys are S-70 and the crossfade S-61.

**Status 2026-12-09** Open, no longer blocked on a decision. [D-10](DECISIONS.md) is resolved with the option this
brief already assumes: in a compact or narrow window Command-1 to Command-3 show the pools, the queue and the
inspector one at a time, and in the wide window they move keyboard focus to the pools, the queue column and the
sidebar. Build it as written once S-66 has landed. Read "Blocked on D-10" and "must be re-read against the ruling"
above as settled, and the parking clause as void. "The view D-10 assigns to it" in the row means exactly that mapping,
and D-10 in its Depends on is satisfied.

**Status 2026-12-11** Landed. `ViewShortcut` resolves each key from the layout alone: compact, Command-1 to Command-3 show
the one screen, the queues and the job inspector, crossfading as S-61 does; wide, they bring up the one screen and focus
the pools, the queue column and the sidebar. Command-3 with nothing selected selects the numbered pool's first place. The
View menu holds the three commands, titled in five languages. The regions take focus only in a window, through one
modifier in `StudioCard.swift`, so captures do not move ([D-35](DECISIONS.md)). Using the keys is Greg's look.

### S-72 — Slot names read as what they mean

**Feature** F-18 — Legible work, mapped in `ROADMAP-LINKS.md`. Item 32.

**Owns** `Services/ControlService/ResourceObservation.swift` (a queue owner's `current.authority.pid`);
`Apps/Control/QueuesView.swift` (carries it); `Apps/Control/WorkLabel.swift` (`SlotName`);
`Apps/Control/SlotTile.swift`, `Apps/Control/InspectorView.swift`; `Resources/Localizable.xcstrings`;
`Tests/SignalboxControlTests/WorkLabelTests.swift`.

**Context** [legible work](SPEC.md#legible-work). The gate pool's owner names a place `slot-gate-<runner pid>`: a
process number in a name. What it means is the landing gate of the project whose merge-queue runner that is. The data
ties them: the place carries `runnerPid` (`Claim.runnerPID`), and each queue owner's report gives its runner's process
ID at `current.authority.pid`, which is present and not decoded today. Where exactly one observed queue's runner
matches, show "Gate · " and that queue's project, named as its owner names it. With no match, two matches or an unread
queue source, fall back to the project parsed from the holder's label (S-47) where one parsed, and otherwise to the
pool's name with the raw id. Never name a project the data does not tie to the slot. A numbered slot reads as the
pool's localised name and its ordinal, and an id of no known shape is shown raw. The raw identifier stays wherever the
readable name is shown: in the hover text (S-63), as an identifier line in the sidebar (S-66), and as the key in every
export. Readable names are added beside raw ids and never replace them, so selection, history and motion keep joining
on raw ids.

**Tests** Swift Testing in `WorkLabelTests.swift`:
- a gate place whose runner matches one queue reads "Gate · " and that project;
- no match, two matches and an unread queue source each fall back as stated and name no unmatched project;
- `slot-3` reads as the pool's name and 3, and an unrecognised id is shown raw;
- the hover text, the sidebar and the export still hold the raw id, and `--select` still takes the raw key;
- a queue owner's report without the field decodes as before;
- "Gate" and the pool names exist in en, es, de, fr and ja; project names are never translated.

**Demonstrate** The overview replay, dark, with `pools-full.json` and `queues-mixed.json`: the gate tile reads "Gate ·
" and its project, and the overview export still keys it by its raw id.

**Out of scope** Nothing in shared tooling is renamed. A Worker's pool names are left as reported.

### S-73 — Debris and a branch that needs him each raise one notification

**Feature** F-21 — Attention, mapped in `ROADMAP-LINKS.md`. Item 34.

**Owns** new `Apps/Control/AttentionNotices.swift`; `Apps/Control/ControlApp.swift` (the app-level observer, the
Settings toggle); `Apps/Control/MenuBarMeter.swift` (an attention mark); `Apps/Control/FixturePresentation.swift`
(`--queues-before`, capture format `attention-json`); `Apps/Control/StudioCard.swift` (`NativeCapture`);
`Resources/Localizable.xcstrings`; new `Tests/SignalboxControlTests/AttentionTests.swift`;
`docs/NATIVE-FOUNDATION.md`; the project file.

**Context** [attention](SPEC.md#attention). Debris is a place whose holder's process is gone: a claim whose liveness
word says the process is absent, not every unconfirmed holder, since a half-written or unreadable claim is not known
to be gone. The other notice is for a branch entering a state on S-46's list. `AttentionNotices.diff` is pure: it
emits a notice when an item first becomes true, keyed by place and process or by queue, branch and state; nothing
while it stays true; and again only after it has cleared and returned. Items already true at the first reading after
launch are notified once, and more than three at once fold into one notification. Last-known and stale data raise
nothing. A notification says what and where, and its one action opens the window on that item; it never offers to
prune, release or retry. Permission is requested only when Greg turns on a toggle in Settings (S-40), never at launch
or from a launcher: the Studio is usually unattended, a system prompt nobody answers would sit on its screen, and a
refused prompt cannot be shown again. Until permission is granted the same items mark the menu-bar item (S-54) and the
window.

**Tests** Swift Testing in new `AttentionTests.swift`, with an injected notification centre:
- a holder becoming gone emits one notice, the next identical reading none, and gone again after clearing one more;
- a branch entering needs-intervention emits one and a queued branch none, using S-46's list alone;
- last-known and stale sources emit none;
- no permission request happens without the toggle, no test posts, and a refusal leaves only the menu-bar mark;
- the only action is open, and four items at once fold into one notice;
- titles, bodies and the folded count are plural-correct in en, es, de, fr and ja.

**Demonstrate** The overview replay with a `--motion-from` pools pair, a `--queues-before` pair and
`--capture-format attention-json`: one notice per new item, and none when the pair is identical. A real banner needs
Greg to grant permission at the Studio himself; that is F-21's acceptance, not this slice.

**Out of scope** No sound and no email. Debris is never cleared from here. Nothing is raised about a Worker.

### S-74 — The slot history survives a restart

**Feature** F-13 — Utilisation history, mapped in `ROADMAP-LINKS.md`. Item 4, kept across a restart by D-12.

**Owns** `Services/ControlService/HoldHistory.swift` (`HoldHistoryStore`, its file and memory stores, loading at
start); `Services/ControlService/ServiceMain.swift` (`ControlServiceHost`, `ServiceMain.run` and `isolatedService`
take a store); `Apps/Control/ControlApp.swift` (`liveLink` opens the file); `Apps/Control/FixturePresentation.swift`
(`--history-file`); `Tests/ControlServiceTests/HoldHistoryTests.swift`; new `Tests/Fixtures/history-resume.jsonl`,
starting an hour after `history-day.jsonl` ends; `docs/NATIVE-FOUNDATION.md`.

**Context** [history](SPEC.md#utilisation-history), amended by [D-12](DECISIONS.md). After each pools reading it takes
in, write S-51's history to `hold-history.json` beside `link-identity.json` in the service's Application Support
folder (found as `LiveLink.records` is): one versioned JSON document, atomic like `FileLinkIdentityRecordStore.save`,
mode 0600, refusing a link or a file not the user's own like `FileJournalStore`, held to 24 hours and S-51's cap. The
trap: `MonotonicClock` restarts at zero after a reboot, so the file holds wall-clock times from the injected
`PresentationClock`, against one monotonic anchor per service life. At start, drop what is older than a day and close
the rest at the last written time; from then to the first new reading is unknown, even if the same holder shows on
both sides. A file undecodable, of another version, unreadable, refused or dated after now gives an unknown earlier
day, never an idle one: the host starts and reads as usual, and its next write replaces the file. A refused write
keeps memory only. Nothing writes a file unless `--history-file <abs>` names one or the live service runs; a replay
takes both clocks from its fixture.

**Tests** Swift Testing in `HoldHistoryTests.swift`, beside S-51's, with both clocks injected and the memory store:
- a second host on the first's store lists its intervals unchanged, and the gap between them as unknown;
- a second host whose monotonic clock restarts at zero, as after a reboot, places them by wall-clock time;
- a stored day older than 24 hours adds nothing, one straddling the window keeps its part, and the cap holds;
- garbage, another version, a truncated file, an unreadable store or a later time: unknown day, host still reading;
- a refused write keeps the history and the next saves it; in a temporary folder the file store refuses a link;
- with no store S-51's restart test passes; one replay twice writes identical bytes. No user-facing string is added.

**Demonstrate** The S-51 replay with `--history-file <abs scratch>/hold-history.json`, then the same with
`--history-replay <abs>/Tests/Fixtures/history-resume.jsonl`: the second export lists the first run's intervals, an
unknown hour, then the resumed ones. Garble the file and rerun the second: an unknown earlier day, exit 0.

**Out of scope** The strip (S-52) and the figures (S-53) are unchanged. Nothing older than 24 hours is kept.

### S-75 — A Lockkeeper runner's file replays as its merge queue

**Feature** F-22 — Lockkeeper status as the only merge-queue source, mapped in `ROADMAP-LINKS.md`. Walking skeleton.

**Owns** new `Services/ControlService/RunnerObservation.swift` (`RunnerPublication`, decoder, reader rules);
`Apps/Control/QueuesView.swift` (a `QueuesContent` initializer from runner publications);
`Services/ControlService/ResourceObservation.swift` (`ObserveOptions.resourceClient()`); new
`Tests/SignalboxControlTests/RunnerObservationTests.swift`; new `Tests/Fixtures/lockkeeper/` (Lockkeeper's
`schemas/fixtures/queue-observation-v2/valid/` copied unchanged, and a `SOURCE.md` naming its commit); by hub handoff
`Apps/Control/FixturePresentation.swift` (`--runner-snapshot <abs file>`, repeatable) and the project file;
`docs/NATIVE-FOUNDATION.md`.

**Context** [Merge runners](SPEC.md#merge-runners), [D-38](DECISIONS.md). Lockkeeper is private
(`~/Projects/Tools/lockkeeper`): read its SPEC §6.2 and §7 and its S-12 and S-13 briefs, copy only its fixtures
(example names, its D-02), never its code; its landed schema wins over its S-12 brief. Decode `schema`, `source.key`
and `version`, `authority.pid`, `observed_at`, `expires_at`, `membership`, `runner.state` and member `items[]`; ignore
unknown keys. Map into today's `QueuesContent.MergeQueue` and `MergeItem`, so the column, S-46's attention words,
S-73's notices and S-72's `runnerPID` keep working: owner is `source.key`, titled by `QueuesView.ownerName`. Reader
rules, each an unknown queue with a word already in `QueuesContent.reasons`: another schema `unsupported_format`;
over 1,048,576 bytes `publication_unreadable`; undecodable `malformed`; at or past `expires_at` `expired`, rows kept
as last known; `observed_at` after now `from_future`. A replay judges each file at its own `observed_at`, so a fixture
always reads current; tests inject the clock. The trap: `--queues-snapshot`, `--queue-owners` and the five fixed rows
stay until S-77; `--runner-snapshot` beside either is exit 2, never a merge of the two.

**Tests** Swift Testing in new `RunnerObservationTests.swift`, clock injected:
- every copied fixture decodes, and its member items, runner state and authority pid reach `QueuesContent`;
- a non-member item is not shown; only a positive `position` is a place;
- a v1 schema, 1 MiB plus one byte (built in the test) and truncated JSON each read unknown with their reason;
- one second before `expires_at` is current, at it `expired` with rows last known; `observed_at` ahead `from_future`;
- a `needs-intervention` member needs him and a `rejected` one stays neutral (S-46's list is unchanged);
- two files with one `source.key`, a relative path, and `--runner-snapshot` beside `--queues-snapshot` exit 2.

**Demonstrate** The overview replay with a `--runner-snapshot <abs>/Tests/Fixtures/lockkeeper/<file>` per fixture in
place of `--queues-snapshot`, `--destination queues`: one runner per file, titled by its key, with its state and
branches; with `--capture-format inspector-json` the export lists exactly those merge queues.

**Out of scope** Live reading (S-76). Coexisting with `--queues-snapshot` is scaffolding S-77 removes. Batch,
waiting, held, last red and prose lane are S-78 to S-81.

### S-76 — The service reads each configured runner's file live

**Feature** F-22 — Lockkeeper status as the only merge-queue source, mapped in `ROADMAP-LINKS.md`.

**Owns** `Services/ControlService/RunnerObservation.swift` (the configuration and the bounded read);
`Services/ControlService/ResourceObservation.swift` (`ResourceObservationClient` reads every configured runner on the
queues cycle); `RunnerObservationTests.swift`, `FreshnessTests.swift`; by hub handoff
`Apps/Control/FixturePresentation.swift` (`--runner-config <abs file>`); `docs/NATIVE-FOUNDATION.md`.

**Context** [Merge runners](SPEC.md#merge-runners). Build [D-40](DECISIONS.md) as ruled; this brief assumes its
recommended form, a JSON list of `{key, home}`, `home` the absolute folder holding `queue-observation-v2.json`, and is
rewritten first if the ruling differs. Open exactly that file as claude-config's
`scripts/verification_fleet/queue_owners.py` `_read` does: a directory descriptor, `O_NOFOLLOW`, a regular file only,
at most 1 MiB plus one byte read. No lock, no git, no write. Missing is `publication_missing`; refused or oversized
`publication_unreadable` with the error's name; a `source.key` other than the configured key `identity_mismatch`;
then S-75's rules against `PresentationClock`. Each runner is its own row; one failing marks no other. The queues
source's age (S-15, `FreshnessContract`) stays the monotonic age of the whole read. Without `--runner-config` or
`--queue-owners` the merge queues read `not_configured`; both together are exit 2. Reuse S-02's fingerprint helper
(`ObservationTests.swift`) for the read-only proof. The trap: the service is a LaunchAgent, which gets EPERM under
`~/BuildDrive` on the Studio, so a home there reads `publication_unreadable`; real homes are git common directories
under `~/Projects`.

**Tests** in `RunnerObservationTests.swift`, on temporary folders:
- two entries are read; a relative home, a repeated key, an unknown field and a non-list are refused, exit 2; an
  empty list shows no runner;
- a missing file, a symlink at its name, a folder in its place and a 1 MiB-plus-one file each read unknown with their
  reason; a key mismatch reads `identity_mismatch`; one runner's failure leaves the other current;
- the folder's fingerprint is unchanged after ten reads and nothing is created beside the file;
- in `FreshnessTests.swift`: a failed whole read keeps every runner last known with the source's age, as S-15's do.

**Demonstrate** A configuration naming two scratch folders, each with a copied fixture whose times are moved to now
(the script kept in the evidence folder); `scripts/run-control.sh --observe live --runner-config <abs> --destination
queues --capture <abs> --capture-format inspector-json`: both current. Delete one file and capture again: that runner
unknown, `publication_missing`, the other current.

**Out of scope** Removing `--queue-owners` and the v1 decoder (S-77). Writing the Studio's configuration is setup.

### S-77 — The old queue report is no longer read

**Feature** F-22 — Lockkeeper status as the only merge-queue source, mapped in `ROADMAP-LINKS.md`.

**Owns** Removed: `QueueOwnerReport` and `ResourceObservationConfig.queueOwners`/`queueArguments`
(`ResourceObservation.swift`); `ProcessExecutor`'s `queues` mode (`ObservationClient.swift`); the v1 initializer and
the five fixed rows, `QueuesContent.owners` (`QueuesView.swift`; `ownerNames` stays); `Tests/Fixtures/queues-mixed.json`.
Changed: `AttentionNotices.swift` (`before` reads runner files); `FixturePresentation.swift` (`--queue-owners`,
`--queues-snapshot`, `--queues-before` refused; new repeatable `--runners-before <abs file>`); `StudioCard.swift` (only
`NativeCapture`'s `AttentionNotices.before` call); new `Tests/Fixtures/lockkeeper/mixed.json`; argument lists and
decoders in `QueueProjectionTests`, `AttentionTests`, `MotionTests`, `WorkLabelTests`, `PhysicalDeviceTests`,
`FixtureTests`, `JobIdentityTests`, `PaletteTests`, `SelectionTests`, `WindowLayoutTests`; `docs/NATIVE-FOUNDATION.md`.

**Context** [D-38](DECISIONS.md): no backwards compatibility, so nothing of v1 stays behind a flag; this removes
S-75's scaffolding. `MergeQueue` and `MergeItem` keep their shape, so the `freshness-*.jsonl` journals and S-72's
`runnerPID` need no rewrite. `mixed.json` is Control's own: a copied fixture with one member `needs-intervention` and
one `conflict`, standing in for `queues-mixed.json`; check it with `bin/lockkeeper validate` from the maintainer's
Lockkeeper checkout before committing (private, never in CI). Most test edits swap a fixture in an argument list; a
test that edited `queues-mixed.json` in memory (S-72's runner pid, S-73's reading before) edits `mixed.json` the same
way. From here the overview replay is the one the SLICES.md preamble names for S-77. It holds four lanes' files by
temporary transfer ([LANES.md](LANES.md#views-before-s-16)) and runs alone. Afterwards `git grep -n
'QueueOwnerReport\|queues-mixed\|queue-owners\|queues-snapshot\|queues-before'` finds only docs history and landed briefs.

**Tests** in the files above:
- `--queue-owners`, `--queues-snapshot` and `--queues-before` each exit 2 with a usage line naming the replacement;
- `ProcessExecutor.permits` refuses `--mode queues` and every queue flag;
- `--runners-before` with `attention-json` raises one notice for a member that became `needs-intervention`, against
  `mixed.json` with it `queued`, and none against itself;
- with no runner named the column draws nothing and the export lists no merge queue;
- every test that named `queues-mixed.json` passes on `mixed.json`, its expectations changed only in owner keys.

**Demonstrate** The overview replay as named for S-77, dark: the column shows the named runners and no others.
`scripts/run-control.sh` with `--queues-snapshot <abs>` exits 2 naming `--runner-snapshot`.

**Out of scope** The runner's batch and the rest (S-78 to S-82). Nothing in claude-config is changed or removed.

### S-78 — Each runner shows the batch it is gating

**Feature** F-23 — Runners drawn as they run, mapped in `ROADMAP-LINKS.md`.

**Owns** `Services/ControlService/RunnerObservation.swift` (`batch`); `Apps/Control/QueuesView.swift`
(`MergeQueue.batch`, optional; the batch line in `MergeQueueRows`, the folded `MergeQueueLine`,
`MergeQueueColumn.candidates`); by hub handoff `Resources/Localizable.xcstrings` (`queues.batch.*`);
`Tests/SignalboxControlTests/RunnerObservationTests.swift`, `QueueProjectionTests.swift`; `docs/NATIVE-FOUNDATION.md`.

**Context** [Merge runners](SPEC.md#merge-runners), [D-39](DECISIONS.md). `batch` is null or `{id, tier, members[],
base, tip, gate}`, `gate` null or `{stage, started_at, elapsed_seconds}` (Lockkeeper S-12; its landed schema wins).
Tier (`prose`, `smoke`, `full`, its SPEC §3) and stage (the gate's own word) are verbatim, never translated; only the
labels round them are localised. Elapsed is `elapsed_seconds` plus the publication's age while current, formatted as
tiles format running times (`SlotTile.swift`, read only); a last-known runner keeps the published figure under S-43's
stale mark. `base` and `tip` go to the export only. Members follow Lockkeeper's order, at most
`QueuesView.renderedItemLimit` in a render with `queues.more`; the window lists all. The line sits under the runner's
line; a queue folded by S-65's fitting shows tier and stage after its state. The trap: S-65's `candidates` measure
each queue's height, so the new line must be counted there or a compact render overlaps the host card. A branch drawn
in the batch is drawn once; S-79 regroups the rest.

**Tests** Swift Testing:
- in `RunnerObservationTests.swift`: the gating fixture's batch decodes with id, tier, members and gate; the idle
  fixture's is null; a batch whose `gate` is null (batched, not yet gating) decodes;
- in `QueueProjectionTests.swift`: at a clock 30 s after `observed_at` the line reads id, tier, member count, stage and
  elapsed plus 30 s; no gate reads `queues.batch.notGating`; a last-known runner's elapsed is the same at two clocks;
- an export written before this slice, without `batch`, still decodes;
- a runner with a batch is one line taller in `candidates` than without;
- the new keys exist in en, es, de, fr and ja; tier and stage are never translated.

**Demonstrate** The overview replay with the gating fixture, dark, `--destination queues`: the runner's line, then
its batch id, tier, stage and elapsed, then its members. With the idle fixture there is no batch line.

**Out of scope** Waiting and held (S-79), last red (S-80), prose lane (S-81), the slot its gate holds (S-82). The
elapsed time does not tick between reads (S-57 ticks tiles only).

### S-79 — Waiting and held members stand apart

**Feature** F-23 — Runners drawn as they run, mapped in `ROADMAP-LINKS.md`.

**Owns** `Services/ControlService/RunnerObservation.swift` (`waiting`, `held`); `Apps/Control/QueuesView.swift`
(`MergeQueue.waiting` and `held`, optional; the grouping in `MergeQueueRows`; `QueuesView.orderLine`); by hub handoff
`Resources/Localizable.xcstrings` (`queues.waiting.*`, `queues.held.*`); `RunnerObservationTests.swift`,
`QueueProjectionTests.swift`; `docs/NATIVE-FOUNDATION.md`.

**Context** [Merge runners](SPEC.md#merge-runners). `waiting[]` lists branches in the order the runner will take
them; `held[]` is `{branch, behind}`, a member that conflicts only with a batch-mate ahead of it, held until that one
lands or leaves, or stacked one deep on a queued member (Lockkeeper SPEC §6.3). Group a runner's member rows: its
batch (S-78), then the waiting in Lockkeeper's order with their places, then the held each with the branch it is
behind, then every other member as today. A place is Lockkeeper's order and nothing worked out by Control: a branch
in no list has no place. Each branch is drawn once, the first group that names it winning; a listed branch that is
no member item is not drawn (Lockkeeper's S-13 refuses that file; Control only skips it). A `behind` naming a branch
that is not a member is still shown, by its name. S-45's one line saying the owner publishes no order is not drawn for
a runner that publishes `waiting`. Group headings take the column's existing type styles (S-36); an empty group draws
nothing.

**Tests** Swift Testing:
- in `RunnerObservationTests.swift`: the gating fixture's waiting and held decode in order;
- in `QueueProjectionTests.swift`: waiting branches carry places 1, 2, … in Lockkeeper's order; the held member reads
  held behind its branch; a branch in both the batch and `waiting` is drawn once, in the batch; a listed non-member
  is not drawn; a `behind` naming a non-member is shown by name;
- `orderLine` is nil for a runner publishing `waiting`, and as before for one that does not;
- the new keys exist in en, es, de, fr and ja, plural-correct where they count.

**Demonstrate** The overview replay with the gating fixture, `--destination queues`: its waiting branches in order,
then its held branch with the one it is held behind.

**Out of scope** Any control to reorder, withdraw or retry: Control never has one ([SPEC](SPEC.md#merge-runners)).

### S-80 — The last red names its failing tests

**Feature** F-23 — Runners drawn as they run, mapped in `ROADMAP-LINKS.md`.

**Owns** `Services/ControlService/RunnerObservation.swift` (`last_red`); `Apps/Control/QueuesView.swift`
(`MergeQueue.lastRed`, optional; its lines in `MergeQueueRows`); by hub handoff `Resources/Localizable.xcstrings`
(`queues.red.*`); `RunnerObservationTests.swift`, `QueueProjectionTests.swift`; `docs/NATIVE-FOUNDATION.md`.

**Context** [Merge runners](SPEC.md#merge-runners). `last_red` is null or `{batch, at, failing_tests[], rejected}`
(Lockkeeper S-12); `failing_tests` are the gate's test ids and `rejected` the member that broke the batch, or null
when no member was found to blame, such as a master that fails the same tests (Lockkeeper SPEC §6.5). Draw it under
the runner's batch: when it went red as an age from `at` on the wall clock, its batch id, the failing test ids, and
the rejected branch or a line saying none was rejected. Test ids are verbatim, never translated, in the monospace
style (S-36, `TypeScale`); a render shows the first three and `queues.more` for the rest, a long id is truncated with
its whole text in the hover (S-63's pattern), and the export lists every id. No new colour: the lines take the
secondary text role and a symbol (D-07's palette); `rejected` is not one of S-46's attention words and stays neutral.
A runner shown as last known keeps its last red under S-43's stale mark.

**Tests** Swift Testing:
- in `RunnerObservationTests.swift`: the after-red fixture's `last_red` decodes; the idle fixture's is null;
- in `QueueProjectionTests.swift`: the after-red runner shows its batch, both test ids and the rejected branch; five
  ids show three and "2 more"; a null `rejected` shows the none-rejected line; a null `last_red` adds no line;
- the export lists every failing id unshortened;
- the new keys exist in en, es, de, fr and ja, plural-correct for the count; test ids are never translated.

**Demonstrate** The overview replay with the after-red fixture, `--destination queues`: the runner's last red with
its age, batch, two failing test ids and the branch it rejected.

**Out of scope** Opening a log or a test report: no evidence link is followed from here (S-16 owns evidence links).

### S-81 — The prose lane says what it is doing

**Feature** F-23 — Runners drawn as they run, mapped in `ROADMAP-LINKS.md`.

**Owns** `Services/ControlService/RunnerObservation.swift` (`prose_lane`); `Apps/Control/QueuesView.swift`
(`MergeQueue.proseLane`, optional; its line in `MergeQueueRows`); by hub handoff `Resources/Localizable.xcstrings`
(`queues.prose.*`); new `Tests/Fixtures/lockkeeper/prose-landing.json`; `RunnerObservationTests.swift`,
`QueueProjectionTests.swift`; `docs/NATIVE-FOUNDATION.md`.

**Context** [Merge runners](SPEC.md#merge-runners). `prose_lane` is `{state, branch}` with state `idle`, `checking`
or `landing` (Lockkeeper S-12): a member whose whole range is prose is checked on the side and pushed without waiting
for a code gate in progress (its SPEC §6.4), so a runner can be landing prose while its batch is gating. Draw one line
under the runner's line, beside the batch, with the lane's state word verbatim and its branch; an idle lane draws
nothing, and an unfamiliar word is shown neutral and verbatim. `prose-landing.json` is Control's own: the gating
fixture with its prose lane `landing` a prose branch that is also a member item, since Lockkeeper's fixtures may all
hold an idle lane; check it with `bin/lockkeeper validate` from the maintainer's Lockkeeper checkout before committing
(private, never in CI). The prose branch is drawn on the lane's line and not again among the waiting (S-79's
draw-once rule, with the lane after the batch).

**Tests** Swift Testing:
- in `RunnerObservationTests.swift`: `prose-landing.json` decodes with its lane; the idle fixture's lane is idle;
- in `QueueProjectionTests.swift`: `checking` and `landing` each show their word and branch; idle adds no line; a lane
  with no branch shows its word alone; `resting` is shown verbatim and neutral; the lane's branch is drawn once;
- the new keys exist in en, es, de, fr and ja; the state word is never translated.

**Demonstrate** The overview replay with `prose-landing.json`, `--destination queues`: the runner's batch gating and,
beside it, the prose lane landing its branch.

**Out of scope** The slot its gate holds (S-82). A prose landing's history is Croisquessein's journey view (D-39).

### S-82 — A runner names the build slot its gate holds

**Feature** F-23 — Runners drawn as they run, mapped in `ROADMAP-LINKS.md`. Also serves F-18's legible work.

**Owns** `Apps/Control/WorkLabel.swift` (the `lockkeeper <key> <batch-id>` shape; `SlotName`'s tie);
`Apps/Control/QueuesView.swift` (`CardContent.showing` joins places onto each runner; `MergeQueue.heldPlaces`, raw ids,
exported); by hub handoff `Resources/Localizable.xcstrings` (`queues.batch.slots`); new
`Tests/Fixtures/pools-lockkeeper.json`; `Tests/SignalboxControlTests/WorkLabelTests.swift`, `QueueProjectionTests.swift`;
`docs/NATIVE-FOUNDATION.md`.

**Context** [Merge runners](SPEC.md#merge-runners), [legible work](SPEC.md#legible-work). A Lockkeeper gate takes
lease slots through `build-lease.sh` labelled `lockkeeper <repo-key> <batch-id>` (Lockkeeper SPEC §4.1), numbered
slots or a landing gate. Teach S-47's label reader that shape (project = the key, the batch id as the item, a kind of
its own, per D-18's rules). Join in `CardContent.showing`, as S-72 joined runners onto pools ([D-34](DECISIONS.md)):
a place ties to a runner read now whose key and current `batch.id` its holder's label names exactly. The batch line
(S-78) then names each tied place by `SlotName`; a gate place tied this way reads "Gate · " and the runner's title even
when S-72's process-number tie finds nothing, which stays the fallback. A label naming another batch id, a runner
shown as last known, or two runners with one key tie nothing. Raw ids stay in the hover, the sidebar and every export
([D-34](DECISIONS.md)). `pools-lockkeeper.json` is `pools-full.json` with one landing-gate place and numbered slot 3
held under the gating fixture's key and batch id; every other byte is unchanged.

**Tests** Swift Testing:
- in `WorkLabelTests.swift`: `lockkeeper glass-darkly b-0042` reads project, kind and batch; an extra word, a missing
  id or another prefix is not this shape and falls to S-47's other shapes or the whole label;
- the gate place reads "Gate · " and the runner's title by label alone; numbered slot 3 keeps its pool name and 3;
- in `QueueProjectionTests.swift`: the batch line names both places; another batch id, a last-known runner and two
  runners with one key tie nothing; `heldPlaces` exports the raw ids;
- the new key exists in en, es, de, fr and ja.

**Demonstrate** The overview replay with `--pools-snapshot pools-lockkeeper.json` and the gating fixture, dark: the
gate tile reads "Gate · " and the runner's key, and the runner's batch line names that gate and Build slots · 3.

**Out of scope** Nothing in build-lease or Lockkeeper is renamed. A Worker's slots are not tied to runners.

---

## v1.1.0 — Native Studio monitoring

The authenticated Mac reading comes first. The iPad uses the same remote client after
its trust and recovery path has landed. [Lane ownership and readiness](LANES.md#native-studio-monitoring-stream)
cover this stream while v1.0.0 remains current.

| ID | Slice | Done when | Depends on | Landed | Lane |
|---|---|---|---|---|---|
| S-83 | An authenticated Mac window shows one Studio slot | The Mac's remote mode names the authenticated Studio and draws its one published numbered slot | S-06; S-15 | | CONTROL-INTEGRATION |
| S-84 | A Studio owner can remove a viewer's access | A separately approved viewer reads the Studio slot until the owner revokes that viewer, when reads stop | S-83 | | CONTROL-COORDINATION |
| S-85 | A Mac viewer keeps the Studio reading through a lost connection | After transport loss the window marks the retained Studio reading last known, then replaces it with a fresh Studio snapshot after reconnect | S-84 | | CONTROL-INTEGRATION |
| S-86 | The Mac menu bar follows the selected Studio | With the Mac window closed, the existing menu-bar meter updates from the same selected Studio session | S-85; S-54 | | CONTROL-INTEGRATION |
| S-87 | A remote job opens its Studio-recorded result | Selecting a Studio job on Mac opens its correlated result with Studio provenance and known or missing evidence | S-83; S-03; S-11 | | CONTROL-OBSERVATION |
| S-88 | A remote queue shows the Studio's runners and waits | The Mac window shows each published Lockkeeper runner separately from waits for Studio resources | S-83; S-76; S-80; S-81; S-82 | | CONTROL-OBSERVATION |
| S-89 | An iPad reads the Studio in a native dashboard | The app on iPad opens the authenticated Studio slot dashboard at both regular and narrow widths | S-85 | | CONTROL-PRESENTATION |
| S-90 | A touch opens Studio work and its result | Selecting a Studio slot or queue job on iPad opens the matching native detail, with a return to its prior selection | S-87; S-88; S-89 | | CONTROL-PRESENTATION |
| S-91 | MacBook and iPad read the same live Studio | A receipt correlates a live Studio observation on the Studio, MacBook and physical iPad through the authorized read-only route | S-86; S-90; authorized signed setup and available hardware | | CONTROL-INTEGRATION |

### S-83 — An authenticated Mac window shows one Studio slot

**Feature** F-24 — Authenticated Studio connection.

**Owns** New `Apps/Control/Monitoring/MonitorReading.swift`, `MonitorClient.swift`,
`MacMonitorView.swift` in that folder, `Services/ControlService/Monitoring/MonitorListener.swift`
and `MonitorPublisher.swift` in that folder. `ControlServiceHost` in `Services/ControlService/ServiceMain.swift`,
`Apps/Control/ControlApp.swift`, the project membership, catalog, `scripts/run-control.sh`,
`docs/NATIVE-FOUNDATION.md` and new `Tests/ControlServiceTests/MonitorConnectionTests.swift`.

**Context** [Viewer read boundary](SPEC.md#viewer-trust-and-read-boundary).
Use the published service reading and the current SwiftUI slot rendering in `SlotTile.swift`
and `ResourceRows.swift`, with a small adapter at the Mac remote view. The local `ServiceEndpoint` includes
`drain`; neither it nor the Worker protocol is the remote interface. Inject viewer authorization,
identity, transport and a published-reading source for a bounded versioned whole snapshot. Start with a
disabled-by-default listener and isolated, explicitly supplied test trust. S-84 adds owner enrollment.

**Tests** Swift Testing in `MonitorConnectionTests.swift`, using the injected seams and one slot:
- One trusted viewer receives one correctly labelled slot; a missing slot remains unknown.
- A wrong Studio identity, unknown viewer, unsupported version or non-read request yields no reading.
- The wire contains only allowlisted fields; no lease, executor, queue or service-control effect occurs.
- The local window still uses XPC; remote failure never tries XPC; catalog covers en/es/de/fr/ja.

**Demonstrate** Extend the gated launcher for a headless remote window capture with an isolated
loopback service and test trust. Compare the native slot label and Studio identity with its input.

**Out of scope** S-84 owns real viewer enrollment, S-85 reconnect and S-86 menu-bar wiring.

### S-84 — A Studio owner can remove a viewer's access

**Feature** F-24 — Authenticated Studio connection.

**Owns** New `Services/ControlService/Monitoring/MonitorAuthorization.swift`,
`Apps/Control/Monitoring/MonitorCredentials.swift`, `MonitorSetupView.swift` in that folder and
`Tests/ControlServiceTests/MonitorAuthorizationTests.swift`. Take the listener/client injection points
and the setup entry in `MacMonitorView.swift`; hold the project and catalog for membership and strings.

**Context** [Viewer trust](SPEC.md#viewer-trust-and-read-boundary). Review `LinkIdentity.swift`'s
Keychain boundary and `LinkListenerTests.swift`'s injected identity patterns. Viewer credentials
need their own role and store. Provide owner-local provisioning and revocation. The native
setup view explicitly selects the Studio endpoint, confirms its identity and saves the
approved viewer credential to the platform Keychain. Keep the test trust seam.

**Tests** Swift Testing in `MonitorAuthorizationTests.swift`, exercising one viewer and a separate Worker identity:
- Selecting a configured Studio restores its trusted identity and Keychain credential on relaunch.
- An unknown or Worker credential fails; a missing endpoint stays in setup.
- Revocation refuses the next read, including on an open session; rotated Studio identity requires explicit re-trust.
- Denied Keychain access gives an actionable state; stored or logged diagnostics include no credential material.
- Cover setup and refusal text in en/es/de/fr/ja and with spoken labels.

**Demonstrate** Run the S-83 loopback route with isolated trust storage. Record the allowed
Studio selected in native setup, the allowed reading and the denied app state after revocation.

**Out of scope** S-85 owns recovery from transient failure; S-91 proves real signed identity storage.

### S-85 — A Mac viewer keeps the Studio reading through a lost connection

**Feature** F-24 — Authenticated Studio connection.

**Owns** `Apps/Control/Monitoring/MonitorClient.swift`, `MacMonitorView.swift` in that folder,
the shared catalog and new `Tests/SignalboxControlTests/MonitorRecoveryTests.swift`
with its project membership. Extend the S-83 launcher option and document it in `docs/NATIVE-FOUNDATION.md`.

**Context** [Viewer readings](SPEC.md#viewer-readings-and-reconnect).
Model failures through S-83's transport seam and an injected monotonic clock. Follow the
receipt-age and generation tests in `FreshnessTests.swift` and the local `SnapshotReconciler`
ordering semantics. The viewer requests a current whole snapshot after reconnect.

**Tests** Swift Testing in `MonitorRecoveryTests.swift`, advancing the clock and using two readings:
- Loss before a first reading is unavailable; loss after a read marks last known with per-source age.
- A temporary failure backs off; reconnect with a new generation replaces cache and drops a late reply.
- A refusal, protocol mismatch or identity change stops retries and hides cached data until trusted again.
- Remote recovery never forwards to local XPC; state and accessibility text cover en/es/de/fr/ja.

**Demonstrate** Use the remote loopback capture for the same Studio name in current, last
known and reconnected frames. Compare a terminal trust failure capture with no retained readings.

**Out of scope** S-86 owns the meter and S-89 owns iPad lifecycle wiring.

### S-86 — The Mac menu bar follows the selected Studio

**Feature** F-25 — MacBook dashboard and menu-bar meter.

**Owns** `Apps/Control/ControlApp.swift` at its model and scene composition,
`Apps/Control/MenuBarMeter.swift` and `Tests/SignalboxControlTests/MenuBarMeterTests.swift`.
Use the existing service capture route; update `Resources/Localizable.xcstrings` if new labels are needed.

**Context** [Viewer readings](SPEC.md#viewer-readings-and-reconnect) and [menu-bar meter](SPEC.md#menu-bar-meter).
`ServiceModel` in `ServiceConnection.swift` already owns the local app-level loop for S-54.
Drive the window and bar from one remote session in remote mode. Keep the local meter's
numbered/reserved and unknown semantics.

**Tests** Swift Testing in `MenuBarMeterTests.swift`, using the S-83 transport seam:
- One changed numbered slot updates the remote meter after the window closes; reopen starts no second loop.
- A lost source gets the unknown or last-known treatment; a trust failure clears the old view.
- Switching to an explicitly selected local source restores the S-54 route without carrying over remote data.
- Spoken state distinguishes the selected Studio from local data in en/es/de/fr/ja.

**Demonstrate** Run the S-54 light and dark meter exports and the remote loopback route.
Compare the changed segments and single-loop evidence while cycling the window state.

**Out of scope** iPad shell (S-89) and physical MacBook check (S-91).

### S-87 — A remote job opens its Studio-recorded result

**Feature** F-25 — MacBook dashboard and menu-bar meter.

**Owns** New `Apps/Control/Monitoring/MonitorJobDetail.swift` and
`Tests/SignalboxControlTests/MonitorJobTests.swift`; extend the job fields in `MonitorReading.swift`,
`MonitorPublisher.swift` and `MacMonitorView.swift`. Hold project and catalog for their membership and labels.

**Context** [Viewer readings](SPEC.md#viewer-readings-and-reconnect).
Reuse S-03 `JobIdentityView.swift` and S-11 `GateDetail.swift` presentation and records
where their dependencies permit. Adapt the read projection to stable job, candidate and result IDs. S-16's full
queue-to-proof journey includes separate Worker pilot dependencies; this viewer reads
already published Studio facts. A missing join remains unknown. Paths and raw logs stay on the Studio.

**Tests** Swift Testing in `MonitorJobTests.swift`, using the S-83 published-reading seam:
- One candidate with a verified result links by identity and retains Studio provenance.
- A missing or mismatched result shows no proof; a prior valid result never gets assigned to another job.
- The projection contains allowed identifiers and summaries only. Cover en/es/de/fr/ja and spoken status.

**Demonstrate** Use the remote fixture launcher to open one row, then compare its native
detail and emitted state with the supplied matching and missing result cases.

**Out of scope** Queue runner display (S-88), proof production or evidence file access.

### S-88 — A remote queue shows the Studio's runners and waits

**Feature** F-25 — MacBook dashboard and menu-bar meter.

**Owns** New `Apps/Control/Monitoring/MonitorQueueView.swift`,
`Tests/SignalboxControlTests/MonitorQueueTests.swift`; extend the queue fields in
`MonitorReading.swift`, `MonitorPublisher.swift` and `MacMonitorView.swift`. Hold the
project and catalog for membership and strings.

**Context** [Viewer readings](SPEC.md#viewer-readings-and-reconnect),
[merge runners](SPEC.md#merge-runners) and [handoffs](docs/INTEGRATION.md#native-studio-monitor-handoffs).
Project the landed `QueuesContent` and reuse the read-only sections of `QueuesView.swift`;
source waits from `ResourceReading` in `ResourceObservation.swift`. Clients never open a runner file. Show existing runner state,
current batch, waiting and held members, last red, prose lane and gate-slot link as published.

**Tests** Swift Testing in `MonitorQueueTests.swift`, feeding two runners and one resource wait:
- Distinct runner states, held/wait order and gate-slot link survive projection; the resource wait stays separate.
- An absent runner publication shows unknown; no legacy or local queue fills it.
- Last-red IDs and the prose lane follow the supplied result; empty and stale labels cover en/es/de/fr/ja and VoiceOver.

**Demonstrate** Use the remote fixture launcher to capture the runner and wait sections.
Compare their source ages and runner identities to the two supplied publications.

**Out of scope** Runner/queue changes and iPad detail wiring (S-90).

### S-89 — An iPad reads the Studio in a native dashboard

**Feature** F-26 — Native iPad dashboard and inspection.

**Owns** New `Apps/Control/iPad/ControlPadApp.swift`, `PadDashboard.swift` in that folder and
`Tests/SignalboxControlPadTests/PadDashboardTests.swift`; iPad target, test scheme, shared-source
membership, entitlements and signing settings in `SignalboxControl.xcodeproj`. Own the catalog,
the iPad fixture entry in `docs/NATIVE-FOUNDATION.md` and any isolation of dependencies required in
`Apps/Control/Monitoring/MonitorClient.swift` and `MonitorCredentials.swift`. Hold `Apps/Control/SlotTile.swift`, `Palette.swift` and
`TypeScale.swift` only if their platform code needs isolation.

**Context** [Native monitoring](SPEC.md#native-studio-monitoring) and
[Core handoff](docs/INTEGRATION.md#native-studio-monitor-handoffs). Share the monitor connection and
reading types. AppKit, local XPC, ServiceManagement and service execution belong to the Mac;
keep iPad out of those target memberships. Share platform-neutral setup and slot views; place
AppKit pasteboard code in `SlotTile.swift` behind the Mac boundary and isolate `Palette.swift`
and `TypeScale.swift` platform code if needed. Add the iPad app-hosted fixture route here.

**Tests** Swift Testing in `PadDashboardTests.swift` with S-83 transport and S-85 clock:
- An authenticated Studio slot renders in regular and narrow widths, with a spoken Studio and slot label.
- Inactive/active lifecycle refreshes without duplicate sessions; refused trust stays refused.
- Native setup selects and trusts the Studio using the S-84 credential seam.
- Dynamic Type retains labels; connection/empty text is covered in en/es/de/fr/ja.
- Record a real app-target build and package compatibility. A Mac build cannot prove the iPad target.

**Demonstrate** Run the iPad scheme on a simulator with a deterministic monitor fixture, capturing
the dashboard at regular and narrow widths through its test runner. The physical route is S-91.

**Out of scope** Tap-through detail (S-90), live device installation and distribution.

### S-90 — A touch opens Studio work and its result

**Feature** F-26 — Native iPad dashboard and inspection.

**Owns** `Apps/Control/iPad/PadDashboard.swift`, new `Apps/Control/iPad/PadJobInspector.swift`,
`Tests/SignalboxControlPadTests/PadDashboardTests.swift` and new
`Tests/SignalboxControlPadTests/PadInspectionTests.swift`; hold the project and catalog.

**Context** [Viewer readings](SPEC.md#viewer-readings-and-reconnect). Reuse S-87's job detail
reading, S-88's queue reading, and share their platform-neutral list and detail views. Reuse
selection and presentation patterns from `InspectorView.swift` and `SlotSelection.swift`. Keep stable job selection across adaptive split and stack navigation.
Unavailable sources must stay marked in detail as well as on the dashboard.

**Tests** Swift Testing in `PadInspectionTests.swift` with one job and one resource wait:
- Touch-sized controls open the stable job identity from a slot or queue and return to it after Back.
- A width change preserves selection; loss of the selected job shows unavailable without picking another.
- The result reports Studio provenance; large text and VoiceOver expose the route, state and return.
- Cover detail and unavailable labels in en/es/de/fr/ja.

**Demonstrate** Use the iPad fixture route to capture one navigation journey at regular width
and at narrow width with large text. Pair the capture with the app-hosted selection test.

**Out of scope** Signed physical-host evidence (S-91) and remote controls.

### S-91 — MacBook and iPad read the same live Studio

**Feature** F-27 — Live Studio monitoring from both devices.

**Owns** `docs/ACCEPTANCE.md`, new `Tests/SignalboxControlTests/LiveMonitorContractTests.swift`
and project membership. Keep private endpoints, credentials and raw evidence out of the repository;
link sanitized observations from the authorized evidence location.

**Context** [Viewer verification](SPEC.md#viewer-verification). A signed setup, private connectivity,
authorized viewer identities and the three machines must be available first. An unattended run
may take the fixture checks; where a prompt, permission or device access needs a person, record
the missing prerequisite. No ordinary slice installs or changes the Studio service.

**Tests** Swift Testing in `LiveMonitorContractTests.swift` at the S-83/S-85 seams:
- Two sessions follow the same Studio source identity and revision without mutating admission or queues.
- Close either viewer and the other keeps reading; an epoch change replaces both retained readings.
- The revoked client cannot subscribe or read again. Physical route, signing, wake/resume and platform
  permission behaviour require the real-device demonstration.

**Demonstrate** With authorized signed builds, compare a Studio-originated source change on
the Studio and in the MacBook window/menu bar and physical iPad. Record stable IDs, source ages,
loss/reconnect, Mac window close/reopen, iPad background/foreground, viewer revocation and no
admission or queue changes from viewing. Use the device lease for scoped iPad tests and retain
the repository's required simulator gate. Record fixture, native gate and physical results separately.

**Out of scope** Service installation or rollout, release, submission, uploads and Worker pilots.

---

## Parked

None. Release, submission and upload are outside this construction stream.
