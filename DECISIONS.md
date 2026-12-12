# Signalbox Control — Decisions

D-01 to D-03 record product direction supplied in the 2026-12-05 Signalbox request and retained
in the canonical architecture. They are summaries of that direction, not invented quotes,
new rulings or evidence of implementation. Later entries are dated rulings by Greg, quoted where his
words were recorded. D-09 to D-12 were ruled on 2026-12-09 by options Greg chose in a question dialog, so
their rulings carry the option's words, not his. D-38 and D-39 are Greg's rulings of 2026-12-11 on Lockkeeper, the
shared merge-queue runner. D-40 is open.

## D-01 · Where does control live? — RESOLVED

**RESOLVED 2026-12-05 — recorded design scope:** the Studio hosts native Control and its persistent
per-user service; additional Macs run Worker. Core is a separate shared contract repo.
Existing lease/verifier adapters stay in `claude-config`. A web dashboard and migration of
queue ownership were excluded because the request retains native apps and existing runners.

## D-02 · Who owns verification proof? — RESOLVED

**RESOLVED 2026-12-05 — recorded design scope:** build once on the Studio; remote Macs execute eligible
unit partitions first and return evidence. The Studio verifier alone validates the full
gate. Worker-generated pass stamps and remote compilation are excluded because they change
the existing gate authority and requested capacity model. Simulator UI is a separately
proved second phase; macOS pointer UI and physical-device work remain with their host.

## D-03 · Can closing the dashboard stop jobs? — RESOLVED

**RESOLVED 2026-12-05 — recorded design scope:** closing/quitting the UI leaves its per-user service and
owned jobs running. Explicit drain/stop has its own lifecycle. A window-owned scheduler is
excluded because closing the app must not interrupt verification. This promises no pre-login
execution, OS permission bypass or weakened security settings.

## D-04 · Where is the public project hosted? — RESOLVED

**RESOLVED 2026-12-06 by Greg:** move Signalbox from GitLab to public GitHub
repositories owned by Pipe Nightmare (`Pipe-Nightmare`). Preserve the three repository
owners and their existing histories. GitHub becomes authoritative; the private GitLab
repositories remain recovery copies. Local Git operations use the authorised SSH account.
This supersedes the earlier private-hosting direction without changing construction,
verification, installation or product-acceptance requirements.

## D-05 · May the Signalbox run build the three shared-tooling adapters that every remaining Control slice waits on? — RESOLVED

> **RESOLVED 2026-12-08 by Greg: "Build them. Do whatever you need to do to get this finished." — the recommended option, given in the run's tracking session in answer to the D-05 digest. The run may build the three adapters as their own gated items in the tooling repository, the gate-completeness adapter first, then resume Control.**
>
> **What was rejected and why.** Building only the gate-completeness adapter and narrowing S-04 and S-05 to unknown sources was not chosen: it leaves pools, queues and devices unread. Leaving Control parked was not chosen: it leaves Signalbox unfinished.

**What it blocks:** `S-04`, `S-05`, `S-11` directly, and through them `S-12` to `S-18` — all ten open Control slices.

Control cannot be finished until three read-only adapters exist in the private tooling repository, and building them means changing shared verification tooling that every other project's gate runs through; the alternative is that Control stays where it is.

Options:
- **(Recommended — the loop's proposal, not a ruling)** Build them as their own gated items in the tooling repository, the gate-completeness adapter first because it needs no other repository, then resume Control.
- Build only the gate-completeness adapter now, and narrow `S-04` and `S-05` to show the pools the existing snapshot already reports, with every other pool, queue and device shown as an unknown source.
- Leave Control parked and finish only Worker.

Context: the 2026-12-08 run was scoped by Greg to the three Signalbox repositories, so it did not widen itself into the tooling repository. What is missing, as established by the 2026-12-07 run and re-checked on 2026-12-08: (1) the queue and lease snapshot contract `S-04` reads, where the Studio snapshot still reports `all_queues: false`, and which needs a read-only current-state seam in each of LVLA, Exodrive, Moon Cola, Matter and YIELD first; (2) the physical-device snapshot contract `S-05` reads (`physical_devices: false`); (3) the authoritative aggregate adapter contract `S-11` reads, which has no source and no roadmap row. The first is the tooling roadmap's "Configured pools and authoritative current queue observation", authorised on 2026-12-06 as a prerequisite and not yet built. The earlier Signalbox runs built four such adapters the same way. No Control code was written for these three slices and no branch exists for them.

## D-06 · Which project's merge queue is the first to have unit tests run on the MacBook? — RESOLVED

> **RESOLVED 2026-12-08 by Greg: "Probably moon cola" — the recommended option, Moon Cola. He said "probably"; the answer is one configuration value and can be changed before any pilot starts.**
>
> **What was rejected and why.** LVLA, Exodrive and Matter were not chosen; no reason was given.

**What it blocks:** `S-12` — the first real remote unit run and whole gate cannot be set up until one queue is named, and `S-14` and `S-18` wait on that evidence.

Remote unit testing may be switched on for only one project's merge queue at first, and nothing written says which; whichever is chosen has its real landing gate carry the first trial, so a fault in the trial delays that project's merges and no other's.

Options:
- **(Recommended — the loop's proposal, not a ruling)** Moon Cola. It is the only queue whose real verifier run the whole-gate completeness reader has already read end to end (31 unit tests, the same count the verifier recorded), and a small suite keeps a first trial short.
- LVLA.
- Exodrive.
- Matter.

Context: the architecture says to observe all five queues and "initially opt only one proven shared-verifier queue" into remote execution; SPEC.md keeps YIELD on its own custom gate, so it is not a candidate. The other four are iOS projects and the architecture names no verifier of their own for them; that each one's gate goes wholly through the shared verifier was not re-checked here and is part of setting the pilot up. None has run a partition remotely. S-12's rule (`Services/ControlService/RemoteOptInPolicy.swift`, 2026-12-08) is landed with no queue selected, so every repository is refused; the answer is one configuration value and needs no other code. Choosing a queue starts nothing by itself: the pilot also needs the items listed as not in place in `docs/ACCEPTANCE.md`.

## D-07 · What should the Studio app look like, and what is it for? — RESOLVED

> **RESOLVED 2026-12-08 by Greg: "I am looking for a beautiful, minimalistic UI. There should be lovely animations too. This thing should be a work of art." — and: "This tool is to help me visualise the various 'slots' and devices we're using here, I take great satisfaction in seeing stuff being utilised to its full potential so we need to work that into the tool." — and: "Note: I'd like a dark mode." Given in the run's tracking session, where he was shown the 38 numbered interface improvements listed below and accepted them as a list ("Log all of these as roadmap items, slice them, and arrange the slices into lanes."). The session recorded the ruling as: the 38 items are wanted as listed, and where one contradicts SPEC.md as it stood, the item wins and the spec is amended.**
>
> **What was rejected and why.** The interface the spec described until now is superseded where the list contradicts it; no reason beyond the words above was given. Superseded: "warm near-white light mode, neutral charcoal dark mode, quiet semantic colors" (dark is now the primary design, in the brand's yellow on near-black); "No decorative gauges, wallpaper graphs" (a headline figure, meters and a history strip are now wanted, as data); "Overview, Queues and Activity are the three destinations" (one window); "restrained 12 pt cards", "Resource rows are 44–52 pt" and the stated type sizes (large tiles, a four-style type scale, one surface with hairlines).

The spec now states these as requirements under [Interface and acceptance](SPEC.md#interface-and-acceptance). Roadmap features F-12 to F-21 and slices S-24 to S-73 cite the list by number, as "item N". The rules the list had to keep are in [Honest occupancy](SPEC.md#honest-occupancy); none of them was relaxed.

The list as accepted, shortened to one line each by the session:

1. Each pool is a row of large tiles, one per slot, with the job's name and running time inside the tile.
2. Tiles sit in slot order, each keyed by its slot and drawn in its slot's position.
3. One large headline figure for the numbered build slots ("5 of 6"); reserved pools stay separate smaller meters, never added to the numbered cap.
4. A 24-hour history strip per slot, plus hours at full, peak and idle slot-minutes; the service retains hold intervals.
5. Waiting work queues visibly behind its pool as ghost tiles, not a count in grey.
6. Waste is marked: a free slot while tickets wait, or an attached device idle while runs queue for simulators.
7. A full pool gets a quiet completed state: the track closes and goes solid.
8. Machines as tracks with block sections, as on a signal-box diagram: the Studio, each linked Worker, and the devices under their host.
9. A menu-bar meter for the Studio app, so the build-slot segments are visible with the window shut.
10. The brand, dark first: hazard yellow `#FFD400` for held on near-black `#111315`, hollow for free, and a distinct colour for unconfirmed.
11. A type scale: one large numeral, titles, body text, and monospace for identifiers only.
12. One surface, spacing and hairlines, in place of a bordered box around every row.
13. The standing "read-only" and "not gate or landing evidence" paragraphs move behind an info control and appear in line only when a state triggers one.
14. The header (logo, name, connection label, view title) folds into the toolbar.
15. One source's failure is a small state on its own section, never the largest text on the screen.
16. Repeated non-information goes: "order not published" once per queue, and one stale mark per queue.
17. "needs-intervention" and "conflict" are coloured apart from "queued".
18. Lease labels are read as project, slice and kind; "Unlinked job" stops being the title of every inspector row.
19. A device is a glyph that is lit, locked or dimmed, in place of five negations.
20. Empty allowances collapse to one line.
21. A slot fills on acquire and drains on release, with a spring, the label fading in.
22. A waiting ticket travels from the queue into the slot it is admitted to.
23. Counts and ages roll as numerals; running times tick between reads.
24. Held slots breathe very slowly; stale data desaturates gradually.
25. Views crossfade between Overview, Queues and Inspector.
26. Status symbols animate: the antenna while listening, a device on connect.
27. The capture renderer always draws a static final frame. (As first listed it also honoured Reduce Motion; D-08 removes that half.)
28. Hover gives the full label; click a slot for its job; right-click copies the process ID or reveals the worktree. Read-only actions only.
29. One window instead of three tabs: pools in the centre, the queue feeding them, the inspector as a sidebar on selection.
30. A resizable window, with a compact always-on-top mode.
31. Age is shown only when stale.
32. Identifiers are humanised (`slot-gate-10299` reads as "Gate · LVLA"); the raw identifier stays reachable.
33. Command-1 to Command-3 for the views, arrow keys across slots.
34. Notifications for debris (a slot held by a process that is gone) and for a branch that needs him.
35. A designed dark palette as named colours with light and dark values in the asset catalogue.
36. An appearance setting: Dark, Light or Follow system, defaulting to Dark.
37. An appearance option on the Studio app's capture launcher.
38. The same palette in the Worker's menu app. This one is `signalbox-worker`'s to adopt under its own roadmap; nothing here builds it.

## D-08 · Does the app change its motion when the system's Reduce Motion setting is on? — RESOLVED

> **RESOLVED 2026-12-08 by Greg: "Don't honour reduced motion." Given in the run's tracking session with the ruling above. The app does not change, shorten or remove its motion when the setting is on.**
>
> **What was rejected and why.** Honouring the setting was rejected by that sentence; no reason was given. It was what the spec required ("Reduce Motion ... required") and what item 27 of the list first proposed.

The consequence below is the session's reading, not his words. Since nothing will turn a motion into a still for someone who needs one, no state may be carried by motion alone: whatever a motion says, the still final frame must also say, in text and a symbol. That is a rule in [Motion](SPEC.md#motion) and each motion slice tests its final frame for it.

No slice adds handling for the setting and no test asserts on it.

Two existing texts still name Reduce Motion and are deliberately left as written: the roadmap row F-10 ("...contrast, Reduce Motion and five locales checked") and the brief of S-17 ("...text size and Reduce Motion preserve meaningful state"). Read both as a check that every state stays legible in the still final frame and that nothing is said by motion alone. Neither is a check that the app responds to the setting.

## D-09 · What tells Control that work is waiting for a simulator? — RESOLVED

> **RESOLVED 2026-12-09 by Greg: option 1, the recommended one — wait for the shared tooling to record who is waiting at the simulator gate, and mark a device only on a recorded waiting ticket. Chosen as an option in a question dialog in the tracking session; these are the option's words, not his.**
>
> **What was rejected and why.** Treating a full simulator gate as "work is waiting" was not chosen: a full gate with nobody behind it would mark a device as wasted. Reading it from label text such as "(simulator reserved)" was not chosen: labels are free text, so it is guesswork. Dropping the device half of item 6 was not chosen. Until the tooling records those waiters the device half is not drawn; the change it needs is a handoff in [docs/INTEGRATION.md](docs/INTEGRATION.md#claimed-external-contracts-not-existing-implementation).

**What it blocks:** `S-34` — marking an attached device as wasted while simulator work queues. The other half of item 6, a free build slot while tickets wait, does not depend on this and is cut as `S-33`.

Item 6 wants an idle attached device marked while runs queue for simulators, but the owner of the simulator gate records no waiters, so Control cannot see that anything is queued there; a mark drawn from a guess would call a device wasted when nothing was waiting.

Options:
- **(Recommended — the loop's proposal, not a ruling)** Wait for the shared tooling to record who is waiting at the simulator gate, and mark a device only on a recorded waiting ticket. Costs a change in the tooling repository first; until then the device half is not drawn.
- Treat a full simulator gate as "work is waiting". Buildable now, but a full gate with nobody behind it would mark the device as wasted.
- Read it from label text such as "(simulator reserved)". Buildable now, and guesswork: labels are free text.
- Drop the device half of item 6 and keep only the free-slot mark.

Context: the pool report states `capabilities.ui_gate_waiters: false`, and Control already carries that as pools whose waits are unrecorded (`QueuesContent.unrecordedPools`, `Pool.waitsRecorded`). The spec rule that an unrecorded wait is unknown, never none, is why the proxy options are not recommended.

## D-10 · Once pools, queue and inspector share one window, what are "the views"? — RESOLVED

> **RESOLVED 2026-12-09 by Greg: option 1, the recommended one — the three views remain what a narrow or compact window shows, one at a time: they crossfade there, and Command-1 to Command-3 pick them; in the wide window the same three shortcuts move keyboard focus to the pools, the queue and the inspector sidebar. Chosen as an option in a question dialog in the tracking session; these are the option's words, not his.**
>
> **What was rejected and why.** Keeping a three-way switch in the wide window as well was not chosen. Treating item 25 and the first half of item 33 as overtaken by item 29 was not chosen, so the crossfade and the view shortcuts are both built. No reason was given for either.

**What it blocks:** `S-61` (views crossfade, item 25) and `S-71` (Command-1 to Command-3, item 33).

Item 29 puts the pools, the queue and the inspector on one screen, while items 25 and 33 still speak of moving between three views; what the crossfade joins and what the three shortcuts select has to be chosen, because the list does not say.

Options:
- **(Recommended — the loop's proposal, not a ruling)** The three views remain what a narrow or compact window shows, one at a time: they crossfade there, and Command-1 to Command-3 pick them. In the wide window the same three shortcuts move keyboard focus to the pools, the queue and the inspector sidebar.
- Keep a three-way switch in the wide window as well, so one screen is the default and each view can still be shown alone.
- Treat item 25 and the first half of item 33 as overtaken by item 29: no crossfade and no view shortcuts; arrow keys across slots still land.

Context: today's switch is a segmented picker over `Destination` (`overview`, `queues`, `inspector`) in the toolbar; `S-65` removes its first two entries and `S-66` the third. The spec's Activity journal (`S-16`) is not one of the three views in the list.

## D-11 · Where does "reveal the worktree" get a path from? — RESOLVED

> **RESOLVED 2026-12-09 by Greg: option 1, the recommended one — the shared tooling publishes each holder's working directory in the pool report, and the action is offered only on a holder that has one. Chosen as an option in a question dialog in the tracking session; these are the option's words, not his.**
>
> **What was rejected and why.** Having Control read the holder process's working directory itself, by process ID, was not chosen: Control would begin inspecting other processes directly, and a reused process ID could reveal the wrong folder. Offering the action only for runs whose own metadata names a worktree was not chosen: none does today, so it would never appear. The tooling change is a handoff in [docs/INTEGRATION.md](docs/INTEGRATION.md#claimed-external-contracts-not-existing-implementation).

**What it blocks:** `S-67` — the reveal action of item 28. Copying the process ID does not depend on this and is cut as `S-64`.

Item 28 wants a slot's menu to reveal its job's worktree, but nothing Control reads says where a holder is working: no pool report, queue report or run record carries a path.

Options:
- **(Recommended — the loop's proposal, not a ruling)** Ask the shared tooling to publish each holder's working directory in the pool report, and offer the action only on a holder that has one. Costs a change in the tooling repository first.
- Have Control read the holder process's working directory itself, by process ID. Buildable now, but Control would begin inspecting other processes directly, and a reused process ID would reveal the wrong folder unless its start time is checked first.
- Offer the action only for runs whose own metadata names a worktree. None does today, so the action would never appear until one does.

Context: the holder record carries `identity.pid` and a start identity, decoded today as `Claim.processID`; Core's run envelope names repository, branch and commit, not a directory. Revealing a folder writes nothing, so every option stays read-only.

## D-12 · Should the 24-hour slot history survive a restart of the service? — RESOLVED

> **RESOLVED 2026-12-09 by Greg: "Survive restarts", the recommended option — one more slice writes the history to disk, bounded to a day, so the strip stays full across restarts and reboots. Chosen as an option in a question dialog in the tracking session; these are the option's words, not his.**
>
> **What was rejected and why.** "Memory only", as planned, was not chosen: the history would be kept in memory alone and the strip would empty whenever the background service restarts.

**What it blocks:** nothing waits on it. It adds `S-74` under F-13, and it replaces the reading "kept in memory only" that the 2026-12-08 cut wrote into `S-51`'s brief, its Out of scope, and [Utilisation history](SPEC.md#utilisation-history).

As planned, the 24-hour slot history is kept in memory, so the strip empties whenever the background service restarts. Should the history survive a restart?

Options:
- **(Recommended — the tracking session's proposal, not a ruling)** Survive restarts: one more slice writes the history to disk, bounded to a day, so the strip stays full across restarts and reboots.
- Memory only, as planned.

Context: raised in the tracking session on 2026-12-09, after the interface cut, and answered there the same day; it was never listed as open here. The history is S-51's `HoldHistory`, keyed by monotonic receipt time, which starts again at zero after a reboot, so what is written to disk has to carry wall-clock times; `S-74`'s brief says how. Time the service did not observe, including while it was stopped, stays unknown, and a stored file that cannot be read is unknown history, never an idle day.
## D-13 · In S-41, what in the slim line says a capture is a fixture or a replay? — unattended agent decision — RESOLVED

> **RESOLVED 2026-12-10 by Greg: Keep the agent's choice as recorded in this entry.**
>
> **What was rejected and why.** The other options listed in this entry, for the reasons the entry gives.

> **Unattended agent decision, 2026-12-10, made while building `S-41` in an unattended run. It is not a ruling by Greg and records no approval or first look of his.**

**Context.** `S-41`'s brief asks a capture's slim line to carry the name, the connection label, the view title "and what a capture must always say on its face: that it is a fixture or a replay", and also that "no string is added". The card has no separate fixture or replay label: what says it is the connection label (`content.headerKey`: "Fixture preview", "Freshness replay", "Link state file") and the footer ("Fixture data is not gate or landing evidence."), which `S-42` treats as a disclaimer. The brief also asks that a disconnected service's label not become "a quiet grey word", while the label had always been drawn in the secondary text role.
**Options.** (a) Treat the connection label as the fixture or replay label and add nothing. (b) Repeat the footer's sentence in the slim line. (c) Add a new "Fixture" or "Replay" word to the catalog.
**Choice.** (a). The slim line and the toolbar both draw `CardHeader`, whose connection label is the fixture or replay label for the cards that are one. The label is drawn in the attention role, with its symbol and words, when the card's state is "Setup needed" (every `SetupState`, `unreachable` included); otherwise it stays in the secondary text role. Where a language's source ages do not fit beside the facts in 1100 points (German, Spanish and French for the overview replay), the ages take a second line under them rather than any word being cut.
**Reasons.** (a) is the only option that adds no string, says nothing twice and keeps the footer, which `S-42` owns. It is the smallest change and is undone by changing `CardHeader` alone.
**Consequences.** Captures of the panel replays (pairing, readiness, transfer, partition, gate, recovery) name their panel in the connection label ("Worker pairing") and still say "replay" or "fixture" only in their footer and notes. When `S-42` hides the footer behind the info control, it has to keep a replay label on those captures' faces, as its brief already says.
**Affected items.** `S-41`, `S-42`.
**Reconsider when** Greg looks at the header, or when `S-42` needs a fixture or replay label that is not the connection label.
## D-14 · In S-43, does the host card's "observed … ago" follow the stale-only rule? — unattended agent decision — RESOLVED

> **RESOLVED 2026-12-10 by Greg: Keep the agent's choice as recorded in this entry.**
>
> **What was rejected and why.** The other options listed in this entry, for the reasons the entry gives.

> **Unattended agent decision, 2026-12-10, made while building `S-43` in an unattended run. It is not a ruling by Greg and records no approval or first look of his.**
**Context.** `S-43`'s brief says "touch `FreshnessStrip` and nothing else" in `StudioCard.swift`, and its Demonstrate says that in the stale replay "only the stale source carries an age". Its Context cites "Observed 0 s ago" (`observed.age`) as what the strip prints, but that line is the host card's, drawn in the overview, not by `FreshnessStrip`; since S-15 it shows the Studio source's receipt age. [Quiet chrome](SPEC.md#quiet-chrome) says "a read age is shown only once its source is stale". Left alone, the stale replay's host card would still say "Observed 0 s ago" beside a current Studio source.
**Options.** (a) Change `FreshnessStrip` alone and leave the host card's age. (b) Also hide the host card's age while the service says the Studio source is current, with a two-line change to the overview in `StudioCard.swift`. (c) Hide it in `ServiceConnection.swift`, where the card's age is set.
**Choice.** (b). `FreshnessStrip.hostAge` applies the strip's rule to the host card: no age while the Studio source is current, its age otherwise. A card that carries no source ages (a fixture, or a service built before S-15) keeps its age as before.
**Reasons.** SPEC.md wins over a brief, and the Demonstrate and the cited key show the brief means this line too. The "nothing else" guard kept the file clear for `S-59`, which ran beside it, touched only `SlotTile.swift` and has landed. (b) keeps the change inside the hub this slice holds; (c) is CONTROL-INTEGRATION's file and named in no brief. Undoing it is one function.
**Consequences.** A service-connected card is one line shorter while its Studio source is current. No string is added or removed; `observed.age` stays for fixtures and for stale or last-known Studio reads.
**Affected items.** `S-43`, `S-44` (its small state carries "its age under S-43's rule").
**Reconsider when** Greg looks at the running window, or a fixture needs to say whether its Studio read is current.
## D-15 · In S-44, what is "the title", and what does it say while one source is unread? — unattended agent decision — RESOLVED

> **RESOLVED 2026-12-10 by Greg: Keep the agent's choice as recorded in this entry.**
>
> **What was rejected and why.** The other options listed in this entry, for the reasons the entry gives.

> **Unattended agent decision, 2026-12-10, made while building `S-44` in an unattended run. It is not a ruling by Greg and records no approval or first look of his.**
**Context.** `S-44`'s brief names the title position as the host card's `content.statusKey` and `detailKey`, and says it "speaks only for the whole, which is the service connection", while each source shows its own failure small on its own section. Since S-41 the connection label sits in the toolbar or slim line, and the host card's state row still said the Studio's jobs, which become "Unknown" with a sentence when that source is unread. The brief gives no words for the connected title, and names Worker cards, which are CONTROL-COORDINATION's files and not in its **Owns**. Since S-36 every failure sentence is already body text.
**Options.** (a) Leave the state row alone and only add small states to section headers. (b) Keep the state row for the Studio's own state while that source is current, and once the service says it is not current and no jobs can be counted, have the row say "Connected to the background service", or "Nothing read" when no source is current, with the jobs' failure as a small state on the host's name line. (c) Make the row always say the service connection and move the Studio's state elsewhere.
**Choice.** (b). `HostTitle` holds the rule and `SourceState` the small state. A partial Studio read whose jobs are still shown keeps its own state. Each section keeps its body-text reason sentence under the small state, so nothing that was said is lost, and the reason is also in the spoken label and the export. Worker cards are left as they are.
**Reasons.** (a) leaves the case the brief names unchanged. (c) rebuilds the host card, which no brief asks for. (b) changes only the case where the jobs cannot be shown, keeps every layout in the default replays where they were, and is undone by removing `HostTitle`.
**Consequences.** A connected card whose Studio source is unread reads "Connected" in its state row. Captures of a pool, device or queue failure gain a small state on that section's title line. Seven strings were added.
**Affected items.** `S-44`, `S-60` (its gradual loss of colour keeps the stale mark and age these states carry), `S-73`.
**Reconsider when** Greg looks at the running window, or a Worker slice wants the same small state on its cards.
## D-16 · In S-46, what words and symbol mark a branch that needs him? — unattended agent decision — RESOLVED

> **RESOLVED 2026-12-10 by Greg: Keep the agent's choice as recorded in this entry.**
>
> **What was rejected and why.** The other options listed in this entry, for the reasons the entry gives.

> **Unattended agent decision, 2026-12-10, made while building `S-46` in an unattended run. It is not a ruling by Greg and records no approval or first look of his.**
**Context.** `S-46`'s brief asks for "an attention symbol and a short localised gloss beside the owner's word" and a header count of how many branches need him, but names neither the words nor the symbol. The catalog addresses no one in the second person in any language. `exclamationmark.triangle` already marks a source that could not be read and `exclamationmark.octagon` a refusal. The queues export is also read back from the service's snapshot, which an older service build writes without the new field.
**Options.** (a) A gloss that speaks to him ("needs you") and the triangle. (b) An impersonal gloss, "needs action", with "N branches need action" under the queue's name, and `exclamationmark.circle`, which no other state uses. (c) No gloss word of its own: repeat the owner's word in a translated form.
**Choice.** (b). `QueuesContent.attentionStates` holds `needs-intervention` and `conflict`, matched exactly as the owner writes them. `MergeItem.needsAttention` is worked out from that list whenever an item is made or decoded, so an older snapshot without the field still reads and an export cannot override the list. Two strings were added: `queues.attention.gloss` and the plural `queues.attention.count`.
**Reasons.** (b) keeps the catalog's impersonal voice, keeps the owner's word the only state word on the row, and keeps the attention symbol apart from the unread and refusal symbols. (c) would translate the owner's word, which the brief forbids. Each part is undone by changing one string or one constant.
**Consequences.** A near miss such as `Conflict` or `needs_intervention` stays neutral until a ruling adds it. The row of a branch that needs him is spoken with the gloss after the owner's word. `S-73` notifies from the same list.
**Affected items.** `S-46`, `S-73`.
**Reconsider when** Greg looks at the Queues view, or an owner publishes another word that means he must act.
## D-17 · In S-42, which sentences are disclaimers, where does a triggered one sit, and what keeps a replay labelled? — unattended agent decision — RESOLVED

> **RESOLVED 2026-12-10 by Greg: Keep the agent's choice as recorded in this entry.**
>
> **What was rejected and why.** The other options listed in this entry, for the reasons the entry gives.

> **Unattended agent decision, 2026-12-10, made while building `S-42` in an unattended run. It is not a ruling by Greg and records no approval or first look of his.**
**Context.** `S-42`'s brief names the read-only note as "`content.noteKey` and `detailKey` sentences" and the not-evidence note as `content.footerKey`, and asks that each appear "in line beside" what triggers it. But `detailKey` is the host's state ("Verification job in progress"), and `noteKey` is the read-only sentence only on a live or service card; on a fixture, a freshness replay or a panel replay it is the card's fixture or replay label ("Presentation data only. No live sources connected.") or a state note ("No jobs are shown until the service is available."). The pools, devices and queues sections carry their own "Read-only." sentences in `ResourceRows.swift`, `PhysicalDeviceRows.swift` and `QueuesView.swift`, which are CONTROL-OBSERVATION's and not in the brief's **Owns**. Since D-13 a panel replay's footer ("Gate replay is not a gate pass, a landing or an acceptance.") is the one thing on its face that says it is a replay. "Tests passed" is drawn only in the gate panel. Two pixel tests asserted the footer's rows: `WindowLayoutTests` (CONTROL-INTEGRATION's) and `PaletteTests`.
**Options.** (a) Hide every card's note and footer unless triggered. (b) Treat only "Read-only observation of the Studio lease source." and the footer as the two disclaimers; draw a triggered read-only note under the host's state, where the note always was and beside the pools column, or where the footer was in the queues view, which has no host; draw a triggered not-evidence note where the footer was; keep a panel replay's footer always as its replay label; leave every other note, and the sections' own sentences, as they are. (c) Add a new "Replay" word for panel replays and hide their footers too.
**Choice.** (b). `InfoNotes` (`Apps/Control/InfoNotes.swift`) decides from the content. The read-only note is triggered by a place or device whose holder nothing confirms, in the overview, or by a branch on `QueuesContent.attentionStates`, in the queues view; the not-evidence note by a gate result. The window's toolbar has one info control (`info.circle`, "Notes") whose popover, "About this view", lists both, with the card's own footer sentence as the not-evidence note. Two strings were added: `info.control` and `info.title`. The two pixel tests now expect the footer to be absent where nothing calls for it.
**Reasons.** (a) would remove the only replay label from panel replays and the fixture's own label, which the brief says must stay. (c) adds a string the brief does not ask for and rewords every panel. (b) keeps to the brief's **Owns**, reuses every sentence's key, and is undone by drawing `content.noteKey` and `content.footerKey` again in `StudioCard.swift`.
**Consequences.** A service overview with only confirmed holders draws neither sentence, and the default overview replay ends at its pools (row 658, where its footer ended at 703). A panel replay looks as it did. A capture says it is a fixture by its connection label and its own note. The sections' "Read-only." sentences still stand until a slice that owns those files moves them.
**Affected items.** `S-42`, `B-09` (the overview replay is 45 points shorter where nothing calls for the footer).
**Reconsider when** Greg looks at the running window or the info control, or a slice that owns the pools, devices or queues files takes up their own "Read-only." sentences.
## D-18 · In S-47, which label shapes are read, where do the parts go, and is a kind translated? — unattended agent decision
> **Unattended agent decision, 2026-12-10, made while building `S-47` in an unattended run. It is not a ruling by Greg and records no approval or first look of his.**
**Context.** `S-47`'s brief asks for a total, conservative `WorkLabel.parse` that returns project, work item and kind "only for shapes it recognises", and says to read real labels from an `--observe live` export on the Studio before writing it. The run's machine has no build-lease root (`/private/tmp/claude-build-lease.d` does not exist) and no `~/.claude/scripts`, and the run's rules forbid launching the app outside the test run, so no live export could be read. The brief names the tile's two lines only as "the project first, with item and kind beneath"; a tile has room for two lines, and a holder nothing confirms already uses its second line for its word. It says a kind word "that is shown translated" must exist in five languages, but names none to translate.
**Options.** (a) Read any `<word> <word> …` label as tool, project and item. (b) Read only `verify-app.sh`, `sim-gesture` and `review-simulator` labels as `<tool> <project> [<item>] [flags] [(qualifier)]`, and `canary:<branch>` as kind and item with no project; give everything else back whole. (c) Read nothing until a live export has been seen.
**Choice.** (b). `WorkLabel.tools` lists the three tools. A work item is an ID such as `S-12`; a flag may carry one value word (`--device bench-ipad`); the kind is the parenthesised qualifier without its brackets where there is one, and otherwise the tool and its flags. A held tile is headed by the project (or the item, where no project is named) and its second line is item, kind and running time, giving way in the middle so the item and the time stay. A holder nothing confirms is headed by its project and keeps its word on the second line; its item and kind are in what is spoken and the resting text. What is spoken, the resting text and every export keep the label as written. No kind is translated: each is the tooling's own text, as the owner's state words are under D-16, so no string was added. An unlinked inspector row is titled "project · item · kind", or by its label whole, with the label as written beneath where they differ.
**Reasons.** (a) would take a project from words such as `coverage sweep`, which the brief forbids. (c) leaves the slice undone when the parser can be undone by editing one list. (b) splits every shape the brief names and gives back whole anything it does not know, so an unfamiliar real label looks as it did before.
**Consequences.** A real label of a shape the fixtures do not hold is shown whole until its tool is added to `WorkLabel.tools`. `SlotTileTests` (CONTROL-PRESENTATION's) was held by temporary transfer for this item and now expects the parsed titles.
**Affected items.** `S-47`, `S-72` (it falls back to the project parsed here).
**Reconsider when** a live `--observe live` export has been read on the Studio and holds a shape this does not read, or Greg looks at the tiles or the inspector.
## D-19 · In S-48, which symbol is a device, how dim is dimmed, and which sentences are left off the row? — unattended agent decision
> **Unattended agent decision, 2026-12-10, made while building `S-48` in an unattended run. It is not a ruling by Greg and records no approval or first look of his.**
**Context.** `S-48`'s brief asks for a device glyph that is lit, carries a lock or is dimmed, with the unknown symbol for `unknown`, and for the row to drop "sentences that only say nothing is wrong" while keeping a blocker's sentence. It names no symbol, no amount of dimming and no exact list of the sentences to drop, and says "stale device data follows S-43". The device fixtures name iPads and iPhones by model, and one has no model or name. Since S-36 a capture fits device rows by a fixed cost of three lines each, which `WindowLayoutTests` (CONTROL-INTEGRATION's) asserts.
**Options.** (a) One symbol for every device, the glyph worked out from the owner's state word, and the three-line row kept with blank lines. (b) `ipad` or `iphone` from the model or name, `ipad.and.iphone` where neither says, the glyph worked out from Core's connection word (attached, disconnected, anything else), a locked state adding `lock.fill`, dimmed at 45 % in the secondary text role, the held colour for a device a confirmed run holds; the row leaves off "unlocked", a lock fact its state word already says, "Nobody holds it" and "nobody waiting", and draws a line only when it has something on it. (c) As (b), with a new fit cost per line.
**Choice.** (b). `PhysicalDeviceRows.glyph` holds the rule and `Glyph.Look` names the four looks. "Lock state not asked" and "lock state unknown" stay, so an attached device with no lock badge is never read as unlocked. A kept read, a stale list and an unfamiliar state word have no current connection and take the unknown symbol, never lit and never dimmed. VoiceOver still says every sentence, the claim and waiters left off the row included. The fit cost is unchanged and is now the most a row takes.
**Reasons.** (a) would draw a kept read as lit and blank lines where nothing is wrong. (c) moves every capture's device count and another lane's tests for no gain the brief asks for. (b) adds no string, keeps `tile(_:)` and the export as they were, and each part is undone by changing one function or constant.
**Consequences.** A capture with plain attached devices leaves room under its last row, since a row costs three lines but may draw one. A device whose list names neither an iPad nor an iPhone is drawn as both. `S-49` draws these glyphs on its branch and `S-62` moves them.
**Affected items.** `S-48`, `S-49`, `S-62`.
**Reconsider when** Greg looks at the devices in the running window, or a device of another kind is attached to the Studio.
## D-20 · In S-49, what order do the blocks stand in, what is the track drawn as, and where do the devices go at every width? — unattended agent decision
> **Unattended agent decision, 2026-12-10, made while building `S-49` in an unattended run. It is not a ruling by Greg and records no approval or first look of his.**
**Context.** `S-49`'s brief asks for one horizontal track per machine whose blocks are its pools "numbered first, then reserved pools as discovered", the same from read to read and when a report lists its pools in another order; allowances as one-line notes; the devices on a branch below the Studio's track at every width; and an unread track drawn broken. A pure view has no memory of what it discovered earlier, the full fixture also lists a `shared` pool, and the pool rows (`ResourceRows.swift`, CONTROL-OBSERVATION's) are not in the slice's **Owns**. Moving the devices out of the host's column changes measured pictures in `WindowLayoutTests`, `PaletteTests` and `PhysicalDeviceTests`, which other lanes own.
**Options.** (a) Lay the blocks left to right along one drawn line, redrawing each pool's row in `MachineTracks.swift`. (b) Keep each pool's row as `ResourceRows` draws it and make the track around it: a head line with the machine's name and a thin rail, the blocks in the track's order, each allowance one line after them, a hairline, then the devices on a short branch inset beneath; the order is the pool the headline counts first, then the pools the app names in the order it learnt of them (`MachineTrack.discovered`), then any other by its id. (c) As (b), keeping the report's order after the numbered pool.
**Choice.** (b). `MachineTrack` holds the order, blocks, allowances, branch and broken state; `MachineTrackView` draws them in the pools column when the card is wide and under the host when it is compact, so the branch is below the track at every width. A track is broken where the pools source is unread (`SourceState.pools` says unread, or there is none): its rail is dashed in the attention role with the unknown symbol and "Track not read". A kept read is marked as before and is not broken. `WindowLayoutTests`, `PaletteTests` and `PhysicalDeviceTests` were held by temporary transfer for this item and now measure the devices beneath the track; their device pictures use a 1100×1400 capture so the rows fit.
**Reasons.** (a) redraws the headline, meters, ghosts and waste marks of four slices for a horizontal line that six pools cannot fit in 588 points, and moves every pool test. (c) fails the brief's own test that another listing gives the same track. (b) keeps every tile, `Place` id and export as they were, adds four strings, and each part is undone by changing one function or the overview's composition.
**Consequences.** The default 1100×760 capture of the full overview has room under the blocks only for the device section's title and count (B-09's fixed size); a taller `--capture-size` shows the rows. A pool the app has no name for stands after the named ones. With two pools of the numbered class the one the headline counts leads, as `S-28` already chose it. `S-50` adds each Worker's track beneath the Studio's through `MachineTrack.tracks`.
**Affected items.** `S-49`, `S-50`, `S-62`, `B-09`.
**Reconsider when** Greg looks at the tracks in the running window, a pool report names a pool this app does not, or `B-09` is decided.
## D-21 · In S-50, what is a Worker's block drawn as, which Workers get a track, and where does the readiness replay draw them? — unattended agent decision
> **Unattended agent decision, 2026-12-10, made while building `S-50` in an unattended run. It is not a ruling by Greg and records no approval or first look of his.**
**Context.** `S-50`'s brief asks for each paired Worker as a track under the Studio's, one block per pool it reported, in "a treatment and words that cannot be taken for the Studio's free tiles", its readiness state at the head, a dropped link turning it stale then unavailable with its last report kept, and no track for a pending or revoked Worker. It does not say how a block is drawn, how a revoked Worker is told apart when the registry still holds its last report, or where the readiness replay, whose card reads none of the Studio's pools and whose Demonstrate asks for "a Worker's track under the Studio's", draws its tracks.
**Options.** (a) Draw a Worker's block as tiles in a distinct outline, one per place it reports. (b) Draw a Worker's block as one line, the pool's name and "N places it reports", with no tile at all. For revoked Workers: (c) trust the registry rows; (d) drop a row whose host has pairing rows and none of them approved. For the replay: (e) keep its Worker cards and add tracks beside them; (f) draw the Studio's track by its head, broken, and each Worker's track under it, in place of the cards.
**Choice.** (b), (d) and (f). `MachineTrack.worker` builds a Worker's track from its `WorkerCardRow`, with no Studio blocks, allowances or branch; `MachineTrack.tracks` appends the link's Workers (or a replay's) after the Studio's, ordered by host; `MachineTrackView` draws the head with the host, `WorkerCard`'s symbol, word and role, a rail dashed once the report is stale or unavailable, then the card's link, power, age, last-known state and reasons, then one line per reported pool. The readiness panel draws the Studio's track by its head ("Track not read") and each Worker's track under it. The link panel keeps its Worker cards beside its pairing requests. One new plural string, `tracks.worker.places`, in five languages.
**Reasons.** (a) draws something shaped like a slot for capacity no one observed, which is what the brief rules out. (c) would draw a track for a revoked Worker, whose last report the registry keeps on purpose. (e) says every Worker twice. (b), (d) and (f) change no export, no headline, meter or capacity grouping, and each is undone by changing one function or one view.
**Consequences.** A Worker's place is never a tile, so selection (`S-66`) and motion (`S-55` to `S-62`) have nothing of a Worker's to select or move until a Worker reports slots. The default 1100×760 readiness capture shows the first Workers and runs the rest off the bottom, as its cards did. A host the pairing rows do not name, as in a replay, keeps its track.
**Affected items.** `S-50`, `S-55`, `S-62`, `S-66`.
**Reconsider when** Greg looks at a linked Worker's track in the running window, a Worker reports its own slots, or the Studio sends Workers its requirements (F-03's remaining work).
## D-22 · In S-52, how are idle and unknown drawn, which pools get strips, and how does the replay become a picture? — unattended agent decision
> **Unattended agent decision, 2026-12-10, made while building `S-52` in an unattended run. It is not a ruling by Greg and records no approval or first look of his.**
**Context.** `S-52`'s brief asks for a thin strip under each numbered slot's tile, held and unconfirmed spans in their roles, idle "hollow", unknown "hatched in the stale role", a summary in words of held, idle and unknown durations, and reserved pools' strips "only where they fit". It names no height, hatching or wording, and its Demonstrate is "the S-51 replay with `--appearance dark --capture <out>`", which the launcher refused: a history replay could only be exported as JSON. The tiles are drawn by `SlotTileRows` (`SlotTile.swift`) and the Studio's rows by `MachineTrackView` (`MachineTracks.swift`), neither named in **Owns**, and the replay's picture needs `FixturePresentation.swift`, `StudioCard.swift` (`NativeCapture`) and `HoldHistory.swift`, which **Owns** does not name either. The strips make every overview with a pools source taller, which moves a measured extent in `WindowLayoutTests` (CONTROL-INTEGRATION's).
**Options.** (a) Draw strips under numbered tiles only and leave the Demonstrate unrunnable. (b) A strip of 4 points under every numbered and reserved place's tile, 2 points below it; held and unconfirmed filled in their roles; idle as its top and bottom pixel rows in the free outline; unknown as a stale dot on every third pixel, moved one on each row; a summary "Last 24 hours: held …, unconfirmed …, idle …, unknown …" in whole hours and minutes that add up to 1,440; and the replay made a picture by small additions to the files that draw and launch it. (c) As (b), with the replay's picture as a new launcher option.
**Choice.** (b). `HistoryStrip` (new `Apps/Control/HistoryStrip.swift`) builds each place's strip from the export, matched by pool and position, and `HistoryStripView` draws it on a `Canvas`. `CardContent.history` carries the snapshot's day; `MachineTrack.history` hands the Studio's to `ResourceRows`, which hands each pool's own strips to `SlotTileRows`; a tile line's tops are now aligned so a ghost stands level with the tiles. A reserved place's strip is drawn under its own tile, which is as wide as the strip needs, and never added to the numbered pool's. A span of no length (a holder seen at one reading only) covers no time and is not drawn. `--history-replay` with a PNG capture draws `CardContent.historyReplay`, the overview of the replay's last pools reading labelled "History replay", with the replay's day; with `--history-file` it stays JSON only. Twelve strings were added (`history.*`). `SlotTile.swift` and `MachineTracks.swift` are this lane's; the two hubs, `HoldHistory.swift` (`HoldHistoryReplay.replay`), `HoldHistoryTests` (one refused-arguments line is now a picture) and `WindowLayoutTests` (the extent ends at 693, 30 points lower) were held by temporary transfer for this item, with no other lane running.
**Reasons.** (a) leaves the slice's own Demonstrate failing with exit 2. (c) adds a launcher option for what `--capture` already says. (b) keeps every export and every capture without history as it was, makes unknown and idle differ on every row, and each part is undone by changing one function or constant.
**Consequences.** Every overview with a pools source is 6 points taller per line of tiles; the default 1100×760 overview still fits. A service that just started draws every strip wholly unknown until its readings fill the day. Hours at full, peak and idle slot-minutes (`S-53`) are not drawn here.
**Affected items.** `S-52`, `S-53`, `S-66` (selection), `S-68` (the window resizes with its content), `B-09`.
**Reconsider when** Greg looks at the strips in the running window or the replay's dark capture, or a slice gives the strips hover or a scale.
## D-23 · In S-53, which time do the three figures count, what is the peak stated with, and what does a snapshot with no history say? — unattended agent decision
> **Unattended agent decision, 2026-12-10, made while building `S-53` in an unattended run. It is not a ruling by Greg and records no approval or first look of his.**
**Context.** `S-53`'s brief defines hours at full ("every numbered place was observed occupied, and a span in which any place is unknown is not full"), peak ("the most places occupied at once, stated with the cap") and idle slot-minutes ("the sum, over places, of observed idle time"), asks that unknown time count toward none of the three, that "a span with one unknown place is left out of hours at full and out of idle", and that a coverage line say how much of the day the figures cover. It does not say whether a place's idle time counts while another place is unknown, what "the cap" is when the history and the latest reading list different places, how the words read, or what rows handed no history show. Its Demonstrate draws the replay's overview, and the new line under the headline moves the measured layout in `WindowLayoutTests` (CONTROL-INTEGRATION's), which **Owns** does not name.
**Options.** (a) Count each place's own observed time: idle from any observed place, full and peak only where all are observed; the coverage line then describes only part of the figures. (b) Count every figure only in the time every numbered place was observed, and say that time in the coverage line. For the cap: (c) the latest reading's capacity; (d) the places the history keeps for the pool. For rows with no history: (e) "No history yet"; (f) nothing, as the strips draw nothing.
**Choice.** (b), (d) and (f), with "No history yet" where a history is handed but covers no time. `HoldHistory.Export.summary` cuts the window at every span edge and counts a piece only where every place the history keeps for the numbered pool is held, unconfirmed or idle: full where all are occupied, the most occupied at once, and idle slot-time summed over places, in whole milliseconds. `ResourceRows.figures` words it under the headline as "Last 24 hours: 3 hours at full · peak 2 of 3 slots · 1,240 idle slot-minutes", parted by the row's own " · " (idle rounded down, exactly no time at full as "0 minutes"), and, where any of the window is uncovered, "These figures cover 18 hours 59 minutes of the last 24 hours". Six strings were added (`history.figures.*`), in five languages, by hand as the last commit. `WindowLayoutTests` was held by temporary transfer for this item, with no other lane running: its first tile starts 18 points lower and its extent ends at 711.
**Reasons.** (a) lets one blind slot leave the others' idle time in a figure the coverage line does not describe, so a quiet day and a blind day could read alike; (b) makes the one coverage line true of all three. (c) would count places the history never kept as never full. (f) keeps every capture without history as it was, as `D-22` did for the strips. Each part is undone by changing one function.
**Consequences.** On real readings every change of holder leaves the time between two readings unknown (`S-51`), so a busy day almost always shows the coverage line. A capacity change during the day leaves the dropped places unknown from then on, which narrows coverage. The live overview shows "No history yet" until two readings of the numbered pool have been taken.
**Affected items.** `S-53`, `S-68` (the window resizes with its content), `B-09`.
**Reconsider when** Greg looks at the figures in the running window or the replay's dark capture, or a slice gives the history a per-place breakdown.
## D-24 · In S-54, what does the meter draw for a kept or partial read, what owns the loop, and what is the capture? — unattended agent decision
> **Unattended agent decision, 2026-12-10, made while building `S-54` in an unattended run. It is not a ruling by Greg and records no approval or first look of his.**
**Context.** `S-54`'s brief asks for one segment per numbered place in slot order (held filled, unconfirmed in its own shape, free hollow), an unread pool as one unknown mark, a non-template image checked on a light and a dark bar, one model shared by the window and the menu-bar scene, a menu with the headline in words, Open Signalbox Control and Quit, and a `menubar-png` capture that installs no item. It does not say what a read kept after a failed one draws, which shapes stand for each state, whether closing the window still detaches from the service, which launches get the item, or how one capture shows two bars.
**Options.** For a kept read: (a) its last-known segments; (b) the one unknown mark. For the window's close: (c) detach as before, so the item's next refresh attaches again; (d) detach nothing while the app runs. For the item: (e) every launch with a window; (f) only a live source outside a capture and the test run. For the capture: (g) one bar in `--appearance`; (h) a light bar above a dark one in one picture.
**Choice.** (b), (d), (f) and (h). The segments are a filled bar (held), a filled diamond (unconfirmed) and a hollow bar (free) in the palette's held, unconfirmed and free-outline roles; a pool that is missing, not read now, kept, or holding an unread place is one "?" in the text role. The app makes and starts the one loop; the window's open asks for it and its close does nothing. The item is in the menu bar for `--service`, `--observe*` and `--link live` without `--capture`, outside the test run. `menubar-png` draws both bars on the palette's surface at 2 pixels per point. The spoken label counts held places ("5 of 6 build slots held") and adds holders nothing confirms; the menu's headline is the overview's own spoken headline. Open brings an open window forward and opens one only when none is open.
**Reasons.** The menu bar has no room to say a figure is last known, so (a) would show a past reading as the present; the spec says the item draws unknown as unknown. (c) would attach and detach every time the window closed while the item still reads the service. A fixture window has no service to show, and (f) keeps the app-hosted test run and every capture from putting an item in the menu bar (B-05). (h) shows the light and dark check in one file, at the scale a Retina bar draws. Each part is undone in one function.
**Consequences.** After a failed read the item shows "?" until the next good one, while the window still shows the last-known figure. The service counts this app as one client for as long as it runs, window open or not. The real menu bar's own tint and translucency are not the capture's surface, so the capture is a check of shape and role, not of the bar.
**Affected items.** `S-54`, `S-73` (its notices mark this item until permission is granted), `S-69`, `B-05`.
**Reconsider when** Greg looks at the item in the real menu bar with the window shut, or S-73 changes what marks the item.
## D-25 · In S-57, where does a stopped time stop, what marks it, and what does the window count from? — unattended agent decision
> **Unattended agent decision, 2026-12-10, made while building `S-57` in an unattended run. It is not a ruling by Greg and records no approval or first look of his.**
**Context.** `S-57`'s brief asks for a held tile's running time to be its age as read plus the time since that reading was received, from a `TimelineView` in the window and `MotionPoint.elapsed` in a capture; to tick only while the tile's source is current; once it is stale, at 30 seconds, to stop "at its last value" and carry "the stale mark"; not to tick for an unconfirmed holder; to adopt a new reading's age without running backwards; and to add no string. It does not say which second is the last value, what the mark is, what a tile drawn from a read kept from before shows when nothing saw it tick, or when the window's count starts. The tile is handed one pool, not the reading's last-known flag, and `ResourceRows.swift`, which builds the rows, is not in its **Owns**.
**Options.** For the last value: (a) the age as read; (b) the last whole second shown while current, the age plus 29; (c) the age plus 30. For the mark: (d) a colour; (e) the last-known symbol `clock.arrow.circlepath` before the second line, with "Last known" spoken. For a kept read drawn with no tick seen: (f) the age as read, marked; (g) the age plus a guessed 29. For the window's count: (h) from when the tile first drew the reading's age, again whenever the age or whether it is current changes; (i) from the service's own receipt age.
**Choice.** (b), (e), (f) and (h). A tile in a pool read now shows its age plus the whole seconds since its reading, up to the age plus 29; from 30 seconds on it stays there and is marked. In the window, when the same holder's reading comes back kept from before with the same age, the time stops at the value it showed then and stays until a new reading arrives; a tile drawn first from a kept read shows the age as read, marked. The mark is `ResourceRows.lastKnownSymbol` before the tile's second line, and what is spoken ends with `source.state.lastKnown`, a key the catalog already had in five languages. The window redraws a ticking tile once a whole second after its reading, through `TickSchedule`, and stops redrawing at the stale age. The resting text (S-63) keeps the age as read.
**Reasons.** (a) would run the time backwards by up to 30 seconds the moment the source went stale, which the brief forbids; (c) would show a second that was never current. (d) belongs to `S-60`, which owns gradual staleness. (g) would claim a time nobody watched pass. (i) needs a field the tile is not handed, and (h) can only undercount, by at most the two seconds between two reads, never overclaim. Capping the tick at the stale age also stops a clock over a refresh loop that has stalled, where no stale reading ever arrives. Each part is undone in one function in `SlotTile.swift`.
**Consequences.** A service capture with `--motion-elapsed` of 30 or more shows a held tile's age as read, marked, while the window would have shown it stopped at up to 29 seconds later. A held tile in a pool kept from before now carries the mark and "Last known" in every capture. The resting text can be up to 29 seconds behind the tile's own time.
**Affected items.** `S-57`, `S-58` (it rolls no time), `S-60` (it adds the colour), `S-63`, `B-08`.
**Reconsider when** Greg looks at a ticking tile in the running window, `S-60` lands its stale colour, or the tile is handed the reading's receipt age.
## D-26 · In S-55, which files carry the identity, when does a join fail, and where does the export find the waits? — unattended agent decision
> **Unattended agent decision, 2026-12-10, made while building `S-55` in an unattended run. It is not a ruling by Greg and records no approval or first look of his.**
**Context.** `S-55`'s brief joins a waiting ticket to the holder of a place filled now on process ID and, where both records give one, process start, and adds `admissions` to `motion-json`. Its **Owns** names the report decoder, `QueuesView.swift`, `PoolMotion.swift`, `MotionTests.swift` and the new fixture, and no hub. A holder's process start is not decoded today, and the export is built in `NativeCapture.write` in `StudioCard.swift`, which hands `PoolMotion` the pools alone. The brief does not say what happens when one ticket's process holds two filled places, or two tickets name one process.
**Options.** For the holder's start: (a) add it to `ResourceRowsContent.Claim` in `ResourceRows.swift`, a CONTROL-OBSERVATION file no running item holds; (b) join on process ID alone. For the export: (c) change the one line in `StudioCard.swift` that compares the readings so it passes the waits too; (d) carry the tickets inside the pools content so the hub need not change; (e) record a blocker. For an ambiguous match: (f) pair the first in order; (g) pair none.
**Choice.** (a), (c) and (g). The ticket's and the holder's identity are decoded leniently (anything but a number or text is nothing, and the report still decodes). `PoolMotion.changes(from:to:)` gains an overload over `ResourceReading`, pools and waits both, that fills `Changes.admissions`; the pools-only comparison is unchanged and names none. `NativeCapture.write` builds the reading now from its pools and waits and the reading before with `PoolMotion.resourceReading`, adding to `StudioCard.swift` by hand and reformatting nothing. Waits that are not read now, on either side, admit nothing. A ticket that would pair with two places, or a place two tickets would pair with, pairs with none.
**Reasons.** Without the holder's start, (b) cannot tell a reused process ID from the same process, which the brief rules out. (d) would put queue data in the pools content and its inspector export, a wider change than one line. The `StudioCard.swift` change is held by no other item in this wave (S-57 holds `SlotTile.swift` alone), so (e) would stop the slice for nothing. Motion never invents a change, so (g) draws a plain fill where the readings cannot say which ticket went where.
**Consequences.** The pools and queues inspector exports gain `processStart` beside a holder's `processID` and `processID` and `processStart` on each ticket. The window's own pair (`ServiceModel.changes`) still compares the pools alone, so it names no admission until S-56 hands it the waits. A process that holds two filled places at once is never shown as admitted.
**Affected items.** `S-55`, `S-56` (draws the admissions and must give the window's pair the waits), `S-62`.
**Reconsider when** S-56 draws the travel, or the owner's report names a holder's ticket directly.
## D-27 · In S-56, where does a ghost leave from, what else moves behind the pool, and does the window travel too? — unattended agent decision
> **Unattended agent decision, 2026-12-11, made while building `S-56` in an unattended run. It is not a ruling by Greg and records no approval or first look of his.**
**Context.** `S-56`'s brief sends each admitted ticket's ghost from its place behind the pool to its slot as the slot fills, closes the remaining ghosts up by one place, fades a ticket that left with no admission where it stood, and lets an admitted ticket folded into "+N more" emerge from that tile. Its **Owns** names `SlotTile.swift`, `ResourceRows.swift` and `SlotTileTests.swift`. The rows are handed only the reading now, so nothing they hold says where a ghost stood before; the reading before reaches a view only as `PoolMotion.Changes`, built in `PoolMotion.swift`, and the window's own pair (`ServiceModel.changes` in `ServiceConnection.swift`) compared the pools alone, so it named no admission (D-26). The brief does not say what a ghost the reading now folds into "+N more" does, what is drawn on top, how the label "becomes" the held tile's, or where a ghost leaves from when the reading now has no tile at its old index.
**Options.** For the reading before: (a) `Changes` keeps the tickets that waited before, beside the admissions, in `PoolMotion.swift`; (b) hand the rows the waits before through `StudioCard.swift`, a hub; (c) guess that an admitted ticket left from the front of its line; (d) record a blocker. For the window: (e) give `ServiceModel.changes` both readings' waits, one function in `ServiceConnection.swift`, and drive the same frames from the rows' own animation; (f) leave the window drawing a plain fill. For the label: (g) the travelling ghost gives way to the slot's own words over the second half, as a crossfade; (h) redraw the ghost as the held tile in flight.
**Choice.** (a), (e) and (g). `Changes.waitedBefore` holds the tickets of the reading before, in the owner's order, where both readings' pools and waits were read now; it is not part of what a change is, so `Changes` compares equal on fills, drains and admissions alone and `motion-json` is unchanged. `ResourceRows.ghostMotion` draws those tickets as ghosts, as it draws the reading now, and `SlotTile.ghostMotion` pairs them: an admitted ticket goes from its own ghost, or the fold it was counted in, to its place; a ghost that still waits goes to its place now; a ticket the reading now folds goes into the fold; anything else the reading now lacks fades where it stood. Every frame comes from the row's own measured tiles, with the fill's spring as the path's pace, and a ticket on its way is drawn over the ghosts that wait. The ghost's opacity falls as the slot's words come in (S-30's label opacity), so the two are briefly both half drawn. A ghost whose old index has no tile now leaves from the next tile along that line. `ServiceModel.changes` builds both readings with their waits, as `NativeCapture.write` does, and the rows start their own animation when a new motion appears, as a tile does.
**Reasons.** (b) is a hub held by S-65, B-08 and S-73 in this wave, and (d) would stop the slice for a small change to files no running item holds. (c) would draw a travel the readings do not show, which the brief forbids. `PoolMotion.swift` and `ServiceConnection.swift` are named by none of S-65, B-08 and S-73; D-26 had left S-56 to give the window its waits. (h) would need the held tile's words in mid-air over other tiles. Each part is undone in one function: drop `waitedBefore` and every row draws as before.
**Consequences.** At the point the travelling ghost is about to arrive (progress near 0.75) its label and the slot's are both half drawn over each other. A ghost that leaves past the end of the reading now's last line starts just outside it. The window's travel ends on the row as the reading now lays it out, so nothing jumps, but the window's look is Greg's and no agent has seen it. A ticket that moved from the fold to a drawn ghost appears in its place without moving.
**Affected items.** `S-56`, `S-55` (its comparison now carries the tickets before), `S-62` (its export goes through the same `Changes`), `S-61`.
**Reconsider when** Greg looks at an admission in the running window, or the owner's report names which ticket a holder came from.
## D-28 · In S-65, where does the queue column stand, what is the picker's first entry called, and what does a render too short for it draw? — unattended agent decision
> **Unattended agent decision, 2026-12-11, made while building `S-65` in an unattended run. It is not a ruling by Greg and records no approval or first look of his.**
**Context.** `S-65`'s brief puts the pools "in the centre" and the merge queues "in a column beside them" in S-31's wide layout, stacks them pools first in the compact one, keeps two picker entries, "this screen and Inspector", and says a queue that does not fit states how many items are below. It does not say which side the column stands on, what the first entry is called, what a render draws when even the queues' headers do not fit, or whether a branch that needs him in the one screen calls for the read-only note (S-42), which `InfoNotes.swift` and `InfoNotesTests.swift` decide and the brief's **Owns** does not name. `QueueProjectionTests.swift` and `PaletteTests.swift` assert the old picker and the old host column.
**Options.** For the column: (a) a third column on the right, narrowing the pools; (b) the host's column, under the host, so the pools keep the width and place S-31 gave them and the S-66 sidebar trails them. For the entry: (c) keep the "Overview" key, which the spec's "Native overview" names the one screen by; (d) a new key in five languages. For a render too short: (e) let the column run off the bottom as any too-tall render does; (f) try fewer branches, then fold each queue that lists none to one line, then the title line alone with how many branches are below. For the note: (g) leave `InfoNotes` as it is; (h) let the overview call for it, holding `InfoNotes.swift` and `InfoNotesTests.swift` by temporary transfer, as `QueueProjectionTests.swift` and `PaletteTests.swift` are held for their changed assertions.
**Choice.** (b), (c), (f) and (h). A source that reads no queues draws no column. The tests' expectations changed only where the one screen changes what they measure.
**Reasons.** (a) moves every tile, and the tile tests that measure them are in a file another lane holds in this wave (`SlotTileTests.swift`, S-56); (b) moves no tile and reads as the queue feeding the pools. (c) adds no string and is the name the spec gives the screen. (e) cuts silently, which the brief forbids. (g) would leave a branch that needs him on screen without the note S-42 puts beside it. No item in flight names the transferred files.
**Consequences.** At the default capture the column lists as many branches as fit above the pools column's end, folding a queue that lists none to one line where the room asks for it. Compact, the devices under the pools take their room first: at 760 by 900 and at 760 by 1300 with every pool full, the column is its title line, with the count of branches below, at the bottom of the picture, and at 760 by 1800 it lists them. The wide host column is now as tall as the card's room (`StudioCard.hostColumnHeight`). The toolbar still says "Overview" over the one screen. The overview replay now draws the read-only note under the host, since `queues-mixed.json` has a branch that needs him.
**Affected items.** `S-65`, `S-66` (removes the switch, opens the sidebar beside the pools), `S-68` (the resizable window decides the compact height), `S-61`, `S-71`, `H-03`.
**Reconsider when** S-68 lets the window be resized, S-66 places the sidebar, or Greg looks at the one screen.
## D-29 · In B-08, are renders made to repeat themselves, or are they compared to within one step? — unattended agent decision
> **Unattended agent decision, 2026-12-11, made while fixing `B-08` in an unattended run. It is not a ruling by Greg and records no approval or first look of his.**
**Context.** `B-08` asks what changes between a card's second and third render in one process, then either to draw a card until it stops changing before a capture is taken or to make the tests that compare two renders byte for byte compare to within one step. Measured on 2026-12-11 by one test run alone in a fresh process: of eight renders of the pairing-replay card, the second and third differed in 1,446 pixels, 1,409 of them grey, all on the anti-aliased edges of text and symbols across the card, each by one step in 255. A pause of three seconds between the first and second render changed nothing, so the change follows the second render and not a time. After it the renderer repeated itself exactly, and a fixture card drawn next did too. Two more byte-for-byte comparisons of a capture with a render, in `ObservationTests.swift` and `QueueProjectionTests.swift`, could fail by the same chance and are not in the issue's list.
**Options.** (a) Have `NativeCapture` draw throwaway pictures before its first capture in a process; (b) compare renders to within one step in the tests, as S-24's tests already do with `Pixels.distance`; (c) both.
**Choice.** (b), through one helper, `samePicture` in `FixtureTests.swift`, used by every comparison of two renders: the four the issue names and the two it missed, the latter by temporary transfer of those CONTROL-OBSERVATION files for this item. No capture changes.
**Reasons.** A launcher capture is one picture in its own process, so (a) would change no picture anyone receives and would add two renders to every capture process. The count of renders that settles the renderer is measured, not documented, and could change with the system. A one-step difference on text edges is invisible and is not what any of these tests guards against.
**Consequences.** Two renders of a card count as the same picture when no channel of any pixel is more than one step apart. A change smaller than that would not be caught by these six checks; the tests that look for a particular colour or position still read the pixels themselves.
**Affected items.** `B-08`; the six comparisons in `FixtureTests.swift`, `LifecycleTests.swift`, `LinkCompositionTests.swift`, `FreshnessTests.swift`, `ObservationTests.swift` and `QueueProjectionTests.swift`.
**Reconsider when** a capture made in a running app, rather than in its own process, becomes evidence, or a test needs two renders to match exactly.
## D-30 · In S-60, which parts of a section fade, how is the fade drawn, and do the merge queues fade? — unattended agent decision
> **Unattended agent decision, 2026-12-11, made while building `S-60` in an unattended run. It is not a ruling by Greg and records no approval or first look of his.**
**Context.** `S-60`'s brief drains a stale source's section toward grey as its receipt age goes from 30 to 60 seconds, keeps the stale mark, word and age as S-43 and S-44 define them, and has each source fade alone. Its **Owns** names `SlotTile.swift`, `ResourceRows.swift`, `PhysicalDeviceRows.swift`, `QueuesView.swift` and `FreshnessTests.swift`. The pools and devices contents carry their source's age once it is kept as last known, and the resource waits carry the pool source's. The merge queues do not: `ServiceSnapshot.presented` (in `Reconciliation.swift`, CONTROL-OBSERVATION's, not in the brief's **Owns**) adds the queue source's age to each publication's own age and keeps no age of the source itself. Measured on 2026-12-11 in a test render: a capture's `ImageRenderer` draws `.grayscale` and ignores `.saturation`, so a `.saturation` fade would pass in the window and be absent from every capture.
**Options.** For what fades: (a) the whole section, title and stale mark included; (b) the rows under the title, with the title, its stale mark and the status line keeping their colour. For the drawing: (c) `.saturation(s)`; (d) `.grayscale(1 - s)`, the same colour matrix toward grey; (e) recolour every role by hand. For the merge queues: (f) carry the queue source's age through `presented`, changing `Reconciliation.swift`; (g) fade them by each publication's age; (h) leave them in colour for now.
**Choice.** (b), (d) and (h). Saturation is `SlotTile.saturation(ageSeconds:)`: 1 to 30 seconds, falling in a straight line to 0 at 60, 0 beyond, and 1 for a source read now or one whose age cannot be told. The pools' rows (tiles, ghosts, meters, history strips and their attention and waste marks), the device rows and the resource-wait tickets fade by it; each section's title line, stale mark and status sentence do not.
**Reasons.** (a) would grey the one mark that says the data is stale, and the brief keeps that mark as it was. (c) would leave the captures, which are the only evidence an agent can make, without the fade. (e) touches every colour in four files for what one modifier does. (f) changes a file another lane owns and the brief does not name; (g) would fade a queue whose source was read a second ago because its owner published long ago, which is not the source's age. Each part is undone in one line.
**Consequences.** A merge queue whose source has gone stale keeps its colours, with its stale mark and age as before. A held tile at 60 seconds is a grey filled tile, never hollow. A source with no countable age (`clockBeforeReceipt`) keeps its colour beside its undated stale line.
**Affected items.** `S-60`; `S-61` and `S-62`, which draw in the same sections.
**Reconsider when** a slice that may change `Reconciliation.swift` carries the queue source's own age into `QueuesContent`, or Greg looks at a stale overview on the Studio.
## D-31 · In S-61, what fades during a change of view, what does the window do, and what of S-66's selection? — unattended agent decision
> **Unattended agent decision, 2026-12-11, made while building `S-61` in an unattended run. It is not a ruling by Greg and records no approval or first look of his.**
**Context.** `S-61`'s brief, as D-10 ruled, crossfades a change of view in the compact layout over S-29's progress, fades nothing in the wide layout, adds `--motion-from-view` beside `--destination`, draws both views from one reading, and keeps "S-66's selection" across a change of view. It does not say whether the render's slim line, which names the view, fades too, how long the window's fade takes, or what `--motion-from-view` means with no `--destination`. S-66 has not landed, so there is no selection yet. The window is pinned to its wide size until S-68.
**Options.** For the slim line: (a) fade it with the views; (b) keep it naming the destination throughout. For the window: (c) the same fade, driven by its switch, over the time a place takes to fill (`SlotTile.travelSeconds`, 0.6 s); (d) captures only. For no destination: (e) a usage error; (f) fade to the card as it was before S-04. For the selection: (g) leave it to S-66, which creates it; (h) build a stand-in now.
**Choice.** (b), (c), (e) and (g). The views are layers of one card over one surface (`ViewFade.layers`), each made from the card's reading whenever it is drawn.
**Reasons.** (b) keeps the header a single line of facts that is never half drawn, and the end frame is the destination's capture either way. (c) gives the window the behaviour the spec names at no cost while it is wide, and S-68 turns it on by letting the window be compact. (e) matches every other motion option, which refuses what nothing would read. (h) would build part of S-66 here.
**Consequences.** Mid-fade the slim line already names the destination. The window does not fade until S-68 lets it be compact. S-66 must keep its selection through a change of view; nothing here holds or clears one.
**Affected items.** `S-61`, `S-66`, `S-68`, `S-71`.
**Reconsider when** S-66 adds the selection, S-68 makes the window resizable, or Greg looks at a change of view.
## D-32 · In S-66, how is a place ringed, where does the sidebar stand, what counts as a changed holder, and which other files does it touch? — unattended agent decision
> **Unattended agent decision, 2026-12-11, made while building `S-66` in an unattended run. It is not a ruling by Greg and records no approval or first look of his.**
**Context.** `S-66`'s brief selects a place by its `pool:slot` key, opens the inspector as a trailing sidebar on that place's job, rings the selected tile, keeps the selection through new readings, says when the holder changed, clears it when the place goes or it is dismissed, removes S-65's two-entry switch, and adds `--select`. It does not say how the ring is drawn, how wide the sidebar is, what makes a holder "changed", whether `--select` works outside the one screen, or how a window dismisses. `Destination.offered`, which the switch reads, is in `QueuesView.swift`, and two existing tests assert its two entries: `QueueProjectionTests.swift` and `FixtureTests.swift`. The brief's **Owns** names none of the three.
**Options.** For the ring: (a) a new colour role, which needs the asset catalogue (H-05's open question); (b) an outline in the text role just outside the tile, which leaves its fill, words and outline as they were. For the sidebar: (c) a fixed 300-point column trailing the pools, which narrows them; (d) an overlay at every width. For the holder: (e) its label and its process (ID and start) together; (f) the label alone. For `--select`: (g) the one screen only; (h) any destination. For the switch: (i) empty `Destination.offered` and change the two assertions, holding the three files by temporary transfer; (j) delete `offered`.
**Choice.** (b), (c) with an overlay where the card is compact, (e), (g) and (i). The window dismisses with the sidebar's close control or Escape. A place selected again after its holder changed starts with no line.
**Reasons.** (a) waits on a person's choice of colour, and the text role is already the brightest neutral in both appearances. (c) keeps the pools readable beside the job at the default size, and the brief puts the sidebar over the tiles only in a narrow window. (f) would miss a new run under the same label. (g) is where the brief's sidebar is. (j) would break every test that names it for no gain. No item in flight names the three transferred files.
**Consequences.** At 1100 by 760 with a selection the pools column is 300 points narrower, and the numbered pool wraps to fewer tiles a line. A capture with `--select` and any destination but the one screen is exit 2. The window has no way to the inspector view until S-71's shortcuts; the sidebar takes its place. The `destination.picker` string stays in the catalogue, unused, because strings are added and never removed by a slice.
**Affected items.** `S-66`, `S-70` (arrow keys move this selection), `S-71` (shortcuts reach the views without the switch), `S-68`, `S-16` (extends `InspectorView.swift`), `S-72`.
**Reconsider when** S-68 lets the window be resized, S-71 adds the shortcuts, H-05 settles an accent colour, or Greg looks at a selection.
## D-33 · In S-68, what is the window's minimum, how wide may a tile grow, and what of the line count at the compact threshold? — unattended agent decision
> **Unattended agent decision, 2026-12-11, made while building `S-68` in an unattended run. It is not a ruling by Greg and records no approval or first look of his.**
**Context.** `S-68`'s brief unpins the window, gives it a stated minimum and no maximum, gives extra width to the tiles "up to a stated tile maximum and then to the margins", keeps the default capture where it is, and asks that a pool's line count never rise as the width grows. It states no number for the minimum or the maximum. In the default capture a pool of one place already fills the pools column, 588 points wide. At the compact threshold, 1000 points, the host's column moves beside the pools, so the pools column falls from 951 to 531 points and a pool of twelve goes from two lines to three. The tile maximum lives in `SlotTile.swift`, which the brief's **Owns** does not name.
**Options.** For the minimum: (a) 640 by 600, compact, the least found where the headline and the first line of tiles fit under the host's lines in both replays, a render's slim line included; (b) the compact threshold, 1000 wide. For the tile maximum: (c) 588 points, the default capture's pools column, so nothing in it moves; (d) a smaller figure such as 300, which would narrow every pool of one or two places in the default capture; (e) cap the whole card's width and centre it. For the threshold: (f) read "never rises" within each size class, with one rise where the class changes; (g) move the threshold or the host column, which moves the default capture.
**Choice.** (a), (c) and (f). `SlotTile.swift` is held by temporary transfer for the maximum; no item in flight names it. The window's card is laid out for the window's own size through a `GeometryReader`, and every branch of the window takes that size.
**Reasons.** (b) would make a window narrower than a laptop's half screen impossible for no gain. (d) and (g) break "the default capture does not move", which the brief also asks for. (e) leaves single places as wide as their line. With (c), a pool of one place stops at its default-capture width while pools of more places keep growing until they reach it.
**Consequences.** A pool of one place is never wider than 588 points at the default text size, so at 760 compact and at 1400 wide the rest of its line is bare. Pools of two or more grow with the window up to that. At 1000 points a pool's tiles can take one more line than at 999. The window at 640 by 600 shows the host's lines and the start of the pools and scrolls the rest. Captures are unchanged.
**Affected items.** `S-68`, `S-69` (the compact floating window), `S-70`, `S-71`, `B-09` (a capture is a fixed size).
**Reconsider when** Greg drags the window, S-69 settles the compact window's size, or a pool of one place reads badly at its width.
## D-34 · In S-72, how does a tile learn the queue runners, where is a readable name shown, and which other files does it touch? — unattended agent decision
> **Unattended agent decision, 2026-12-11, made while building `S-72` in an unattended run. It is not a ruling by Greg and records no approval or first look of his.**
**Context.** `S-72`'s brief names a landing-gate place "Gate · " and the project whose merge-queue runner holds it, falls back to the holder's label and then to the pool's name with the raw id, reads `slot-<n>` as its pool's name and n, and keeps the raw id in the resting text, the sidebar and every export. Its **Owns** are `ResourceObservation.swift`, `QueuesView.swift`, `WorkLabel.swift`, `SlotTile.swift`, `InspectorView.swift`, the catalogue and `WorkLabelTests.swift`. Since S-50 and S-66 a tile is built from its pool alone, inside `ResourceRows.swift` and `MachineTracks.swift`, from a card that `StudioCard.swift` draws; none of those is named, `StudioCard.swift` is a hub held by S-68, and no path in the named files hands a tile the queues. Two existing tests pin what this changes: the queue export's keys (`QueueProjectionTests.swift`) and every fixture tile's heading (`SlotTileTests.swift`).
**Options.** For the runners: (a) hand the queues down through `StudioCard.swift`, `MachineTracks.swift` and `ResourceRows.swift`; (b) join them onto the pool in `CardContent.showing` (in `QueuesView.swift`), which every window and capture path already calls, as a `Pool.runners` field that is neither compared, sent nor exported; (c) an environment value, which only `StudioCard.swift` or `ControlApp.swift` could set. For where names show: (d) on every tile that shows a slot's name, numbered ones included; (e) on a gate's tile only, where the name says what the place is for, with every name in the export.
**Choice.** (b) and (e). A gate tied by its queue or its label is headed by its name, which is also spoken after the raw id and written in the resting text beside it, so the sidebar's facts carry it too. Each exported place gains `name` beside its raw `id` and `help`. A free or unread tile keeps its short id, since it stands in a row named for its pool. `ResourceRows.swift` (the field and the export) is CONTROL-OBSERVATION's own; `SlotTileTests.swift` (the heading loop now expects the gate's name) and `QueueProjectionTests.swift` (`runnerPID` joins the pinned keys) are held by temporary transfer for this item, as are the four committed `Tests/Fixtures/freshness-*.jsonl` journals, rewritten as the scenarios now write them (each current queue gains its `runnerPID`, nothing else changes), as S-55 rewrote them. `InspectorView.swift` is not changed: its raw key line stays, and its facts are the resting text.
**Reasons.** (a) and (c) need a hub that S-68 holds and two more lanes' files. (b) touches no hub, and leaving the joined runners out of equality keeps every "the same content" check meaning the same content: they are the card's queues seen from the pool. (d) would put "Build slots · 3" inside the row called Build slots and change every free tile's assertions for no gain; the export carries the numbered name for any reader without the row.
**Consequences.** With today's fixtures no queue's runner matches a gate place, so the gate tiles read "Gate · " and the project their labels name; a queue report whose current runner is the gate's runner names the queue's project instead. A queue shown from its last word, a queue source not read now, or two queues with one runner name no project from the queues.
**Affected items.** `S-72`, `S-70` (selection by raw key is unchanged), `S-16` and `S-17` (the sidebar and the native review read the same names).
**Reconsider when** Greg looks at a gate tile, a queue owner stops publishing its runner's process ID, or S-16 gives the sidebar a title line of its own.
## D-35 · In S-71, what do the keys show in a compact window, how does a wide window take focus, and which other files does it touch? — unattended agent decision
> **Unattended agent decision, 2026-12-11, made while building `S-71` in an unattended run. It is not a ruling by Greg and records no approval or first look of his.**
**Context.** `S-71`'s brief, as D-10 ruled, has Command-1 to Command-3 show the pools, the queue and the inspector one at a time in a compact window, and move keyboard focus to the pools, the queue column and the sidebar in a wide one, with Command-3 selecting the first numbered place when nothing is selected. Since S-65 the compact one screen already stacks the queue under the pools, and the window's own destinations are `overview`, `queues` and `inspector`. The brief's **Owns** does not name `StudioCard.swift`, where the three wide regions are drawn, and a region can take focus only where its view says so. A window last left on the queues alone and then widened would show the queues alone.
**Options.** For the compact views: (a) the one screen, the queues view and the job inspector view, the destinations a capture already names; (b) a new pools-only view, which changes what the compact one screen draws. For focus: (c) a `focusRegion` modifier on the three regions in `StudioCard.swift`, active only where the window supplies a focus binding; (d) focus the whole card and leave the regions alone, which moves no focus to any region. For the wide window: (e) a key brings up the one screen before focusing; (f) focus whatever is shown.
**Choice.** (a), (c) and (e). `StudioCard.swift` is a CONTROL-INTEGRATION hub and is held with this item; the edit adds one modifier to each of three views in the wide branch and reorders nothing. The system's own focus ring marks the focused region.
**Reasons.** (a) reuses views every capture already draws, adds no layout and keeps S-65's compact screen as it is. (c) is the least that actually moves focus, and a render has no binding, so every capture is unchanged. (d) would not meet the brief. (e) keeps D-10's "where all three are on screen" true whichever view was shown last.
**Consequences.** In a compact window Command-1 shows the one screen, with the queue stacked under the pools as before, not the pools alone. While S-71 is in flight no other item naming `StudioCard.swift` (S-62) runs. A region with focus shows the system focus ring, which S-37's "no border box" does not cover; S-70's tile ring is separate.
**Affected items.** `S-71`, `S-70` (arrow keys act within the focused pools), `S-69` (the compact window), `S-62`.
**Reconsider when** Greg uses the keys, S-69 settles what the compact meter shows, or the focus ring reads as a border.
## D-36 · In S-70, where do the window's arrow keys come from, what of ghosts and devices, and which other files does it touch? — unattended agent decision
> **Unattended agent decision, 2026-12-11, made while building `S-70` in an unattended run. It is not a ruling by Greg and records no approval or first look of his.**
**Context.** `S-70`'s brief moves S-66's selection with the arrow keys over "the laid-out grid of ids and positions", across pools and machines, reaching a pool's ghosts after its last place and "devices below their host's pools", with Escape clearing and no key taken while a text field has focus. Its **Owns** names `SlotSelection.swift`, `SlotTile.swift` and `SelectionTests.swift`. The selection is a place's `pool:slot` key and opens that place's job (S-66); a ghost is a waiting ticket and a device is no place in a pool, so neither can be such a selection. The grid spans every pool and machine, so it can only be read above all the tracks, in `StudioCard.swift`, a hub the brief does not name. Nothing in the window has keyboard focus at launch.
**Options.** For the keys: (a) a key-down monitor for the window, installed by a modifier on the card's tracks; (b) SwiftUI `onKeyPress`, which needs a focused view and so does nothing until something is focused. For ghosts: (c) ring the ghost the keys rest on and clear the selection; (d) leave ghosts out of the window's grid. For devices: (e) leave them out until a device can be selected; (f) take `PhysicalDeviceRows.swift` by transfer and invent a device selection. For the grid: (g) one `.slotKeys` line on the tracks in each branch of `StudioCard.swift`, held with this item, with all logic in `SlotSelection.swift`.
**Choice.** (a), (c), (e) and (g). The ghost ring uses the place ring's role, gap and width.
**Reasons.** (a) answers the first arrow with nothing selected, as the brief asks, without a hub edit in `ControlApp.swift`. (c) keeps the order the brief states and the tested `move` honest in the window, without inventing a sidebar for a ticket. (e) and not (f): a device selection would be a new kind of selection, its sidebar and a third lane's file, well past this slice. (g) is the least hub edit that reads every pool's frames.
**Consequences.** Devices are skipped by Up and Down. A ghost reached by keys shows no sidebar, and a new reading without that ticket drops the ring; the next arrow starts again at the numbered pool's first place. While S-70 is in flight no other item naming `StudioCard.swift` (S-62) runs. The window's arrow keys no longer scroll the card where it scrolls.
**Affected items.** `S-70`, `S-66`, `S-16` (a sidebar for a waiting ticket or a device would let keys select them), `S-69` (the compact meter keeps the keys), `S-62`.
**Reconsider when** Greg presses the keys, S-16 gives a ticket or a device a sidebar, or the monitor takes a key something else needs.
## D-37 · In S-69, how small is the meter, what does it draw, and which other files does it touch? — unattended agent decision
> **Unattended agent decision, 2026-12-11, made while building `S-69` in an unattended run. It is not a ruling by Greg and records no approval or first look of his.**
**Context.** `S-69`'s brief adds a Compact command and toolbar button that shrink the window to "a small meter (the headline figure and the tile rows; no queue column, no sidebar, minimal chrome)" above other apps' windows, restored by choosing it again, never on at launch, with the level set in one place behind a seam, and `--capture-layout compact` to render the layout. It names no size, does not say whether the meter keeps devices, other machines or the toolbar, and does not say where a capture of it is drawn; a capture is drawn in `StudioCard.swift`, a hub its **Owns** does not name. The window's least size is 640 by 600 (S-68, D-33).
**Options.** For the size: (a) 480 by 420 content, which holds the headline and every numbered tile of `pools-partial.json` and scrolls the other pools; (b) the numbered pool alone, at its own height. For what it draws: (c) the Studio's track as the one screen draws it, without its devices; (d) the numbered pool only. For chrome: (e) keep the window's toolbar, whose connection label and ages are facts; (f) hide it, and with it the way back. For the capture: (g) three lines in `NativeCapture.picture` in `StudioCard.swift`, held with this item after S-70 landed; (h) a capture path of its own.
**Choice.** (a), (c), (e) and (g). The mode is per window and kept in memory only; `--capture-layout compact` is a `png` option, refused with `--motion-strip`.
**Reasons.** (a) is small enough to sit beside other work and still shows the headline and the numbered pool whole; the window's least size drops to it only while compact, so a frame left small at quit is enlarged at the next launch. (c) keeps every pool's honest state, unread and unconfirmed included, from the same view as the one screen, and devices are detail. (e) keeps the connection's truth and the way back to the normal window. (g) reuses the one rendering path every capture takes.
**Consequences.** In compact the window shows no host lines, merge queues, sidebar, devices or Worker tracks; a selection made before is kept for when it is switched off. A card with no pools read shows the compact card instead of a meter. While S-69 is in flight no other item naming `StudioCard.swift` (S-62) runs.
**Affected items.** `S-69`, `S-54` (the menu-bar meter is separate), `S-70`, `B-05` (the link can still bring the window forward; no other path takes focus).
**Reconsider when** Greg uses the compact window, a pool's rows outgrow the meter, or the Studio gains a second display layout.

## D-38 · Which merge-queue publications does Control read? — RESOLVED

> **RESOLVED 2026-12-11 by Greg: only Lockkeeper's status file, `queue-observation-v2.json` (schema
> `lockkeeper-observation/v2`), which each Lockkeeper runner writes under its repository's git common directory. No
> backwards compatibility:** Control stops reading the old runners' `queue-owner-observation/v1` files and stops running
> the claude-config queue report (`verification-fleet.py --mode queues --queue-owners`, through `queue_owners.py`). A
> queue still on its old runner does not appear until it moves to Lockkeeper. In his words: "we haven't started using
> either of these tools yet so let's not put too much work into making them backwards compatible."
>
> **What was rejected and why.** Reading v1 from the old runners and v2 from Lockkeeper until the last queue moves,
> which Lockkeeper's own D-13 named as the consequence of a v2-only file and its SPEC §7 planned ("the shared reader
> learns v2 … so Signalbox never loses a queue it can see now"): two readers and two fixture sets kept for tools
> nobody uses yet. Having claude-config's shared reader learn v2 and Control keep running it: an adapter process and a
> second contract between Control and a file the service can read itself.

**What it supersedes.** [SPEC.md](SPEC.md#pure-observation-and-identity)'s "Observe LVLA, Exodrive, Moon Cola, Matter
and YIELD with explicit adapters" (rewritten the same day); the queue half of S-04, which stays landed and unreworded
while S-77 removes its code; the queue half of "claude-config queue and lease snapshot contracts" in
[docs/INTEGRATION.md](docs/INTEGRATION.md) (the pools half stands); and the five rows every reading always had
(`QueuesContent.owners`). The pool, device and Studio reports, and the runner's process ID that S-72 joins on, are
unchanged in kind: v2 carries the runner lock holder's `pid` as v1 did.

**What it blocks:** nothing. It adds S-75 to S-77 under F-22. Until a queue moves, Control shows no merge queue for it;
Glass Darkly is the first to move (Lockkeeper D-10, at its v0.3.0), and Signalbox's reading is planned to land before
that cut-over.

## D-39 · What does Control show of a merge queue, and what is Croisquessein's? — RESOLVED

> **RESOLVED 2026-12-11 by Greg: Signalbox Control shows the runners, the machine view:** each runner's state, its
> current batch and tier, the gate's stage and elapsed time, which build-lease slot it holds (a gate labels its lease
> slots `lockkeeper <repo-key> <batch-id>`), the members waiting and held, the last red with its failing test ids, and
> the prose lane. **Croisquessein shows only each item's journey to master**, and is planned in its own repository.
>
> **What was rejected and why.** Control drawing an item's journey to master (which batch carried a branch, which test
> turned it red, through to its landing): that is Croisquessein's view, and two apps drawing it would give two answers
> to one question. Recorded from the ruling as given; no other option was put to him.

**What it blocks:** nothing. It adds S-78 to S-82 under F-23.

**Affected items.** S-16 (F-09) stays Control's: it follows one gate run's candidate, partitions, attempts and evidence
across the machines, not an item's path to master. S-46 and S-73, which mark and notify a branch in `needs-intervention`
or `conflict`, stand: both are Lockkeeper states (its SPEC §6.2), and the list of attention words still changes only by
a ruling.

## D-40 · How does Control find each Lockkeeper runner's status file? — RESOLVED

> **RESOLVED 2026-12-11 by Greg: the recommended option, a caller-owned file named by `--runner-config <absolute
> file>`, listing each queue as `{key, home}`,** where `home` is the absolute directory holding
> `queue-observation-v2.json`. Control opens exactly that file read-only, checks the publication's `source.key`, shows
> `source.version` without pinning it, and lists only queues that have moved to Lockkeeper. One line is added on the
> Studio as each queue moves.
>
> **What was rejected and why.** Naming each repository's root and having Control resolve the git common directory:
> less to write, but it ties Control to a folder inside the common directory that Lockkeeper's spec has not fixed.
> Discovery through a machine-wide list Lockkeeper keeps: nothing kept by hand, but it is Lockkeeper work on none of
> its roadmap rows and relaxes Control's rule that it discovers no queue configuration.


**What it blocks:** `S-76`, the live reading. `S-75` (the replay) and the runner view slices `S-78` to `S-82` do not
wait on it, and neither does `S-77` beyond its dependency on `S-76`.

Control must know where each runner writes its file. Today the caller's descriptor file (`--queue-owners`) names, per
queue, its owner, repository, the directory holding the file (`home`), remote, remote URL, target and the runner code
revisions it accepts, and claude-config's reader opens `<home>/queue-observation-v1.json` and checks the publication's
identity against them. [SPEC.md](SPEC.md#merge-runners) keeps the rule that Control bundles, defaults and discovers
no queue configuration. Lockkeeper's SPEC §7 names the file and places it under the git common directory without fixing
the folder (§6.2 puts its event journal under `<common>/lockkeeper/`), and each publication names its queue in
`source.key` (Lockkeeper D-12).

Options:
- **(Recommended)** A caller-owned file named by `--runner-config <absolute file>`, listing each queue as `{key, home}`,
  where `home` is the absolute directory that holds `queue-observation-v2.json`. Control opens exactly that file,
  read-only, refusing a symlink, a non-regular file and anything past 1 MiB, and shows the queue unknown
  (`identity_mismatch`) when its `source.key` differs. No code pin: the runner's `source.version` is shown, not checked,
  since one versioned runner replaces the per-runner adapters the pins guarded. Only queues on Lockkeeper are listed, so
  the old ones do not appear. Cost: whoever sets up the Studio adds one line per queue as it moves; naming the folder
  rather than the repository means Control runs no git and does not depend on where in the common directory
  Lockkeeper writes.
- The same file naming each repository's root instead, with Control resolving the git common directory itself
  (reading `.git` and `commondir`, no git process) and appending Lockkeeper's folder. Less to write per queue, but
  Control then depends on an in-directory path Lockkeeper's spec has not fixed.
- Discovery: Lockkeeper keeps a machine-wide list of its runners' folders and Control reads it. Nothing to keep by hand,
  but it needs a Lockkeeper change on none of its roadmap rows, and relaxes "discovers none".
## D-41 · In S-62, how is a devices pair exported, which sources export the antenna, and how is the glyph drawn? — unattended agent decision
> **Unattended agent decision, 2026-12-11, made while building `S-62` in an unattended run. It is not a ruling by Greg and records no approval or first look of his.**
**Context.** `S-62`'s brief computes which symbols are active and which one-shot effects a pair of readings fires, writes them to `motion-json` as `symbols`, and demonstrates "the link replay and a devices pair, each with `--capture-format motion-json`". Until now `motion-json` needed `--motion-from`, a pools report, and an observed source or the service; a link source could not export it, and nothing named the devices of the reading before. The export is written in `NativeCapture` in `StudioCard.swift` and the options are parsed in `FixturePresentation.swift`, hubs its **Owns** does not name (it names `StudioCard.swift` for `LinkPanel` only). The device glyph is drawn as symbols inside a `Text` (S-48), which a symbol effect does not take.
**Options.** For the devices pair: (a) a `--devices-before <absolute devices report>` option for `motion-json`; (b) read devices out of the `--motion-from` pools report, which has none. For the link: (c) let a link state file and the pairing, readiness and link replays export `motion-json` alone, with no reading before; (d) only from an observed source, which has no listener. For the glyph: (e) draw it as images in the title style; (f) keep the text and lay an image over it while the effect plays.
**Choice.** (a), (c) and (e). `symbols` is always in the export, so `MotionTests`' key list gains it. Both hubs are edited by hand while no other item holds them; `StudioCard.swift` outside `LinkPanel` only in `NativeCapture`'s export lines.
**Reasons.** (a) is the least that gives a pair of device readings, and keeps them in the one export the brief names. (c) is the only way the antenna, which moves by state rather than by change, can be exported from the sources that draw it. (e) lets the system's bounce play on the glyph itself; the existing device captures and tests pass with it. (f) cannot trigger an effect on a view that appears with the change.
**Consequences.** A `motion-json` from a link source says nothing filled or drained and lists the antenna when it listens. `--devices-before` with anything but `motion-json` is a usage error. The glyph may sit a point or so differently on its line than the text glyph did.
**Affected items.** `S-62`, `S-48` (the glyph), `S-29` (the export), `S-54` (no moving menu-bar icon).
**Reconsider when** Greg looks at the motion, a device list reports a connection change of its own, or the export gains a reader that wants symbols apart from pools.
## D-42 · H-05: does the app get an accent from the palette, or keep the system's blue? — Greg's decision
> **Greg's decision, 2026-12-11, given in chat: option A, "add an AccentColor colour set that carries a palette value", in his words "A, you decide the colour."** Which palette value it carries was delegated to the agent; that pick is [D-43](#d-43--h-05-which-palette-role-is-the-apps-accent--unattended-agent-decision), an unattended agent decision, not his.
>
> **What was not chosen.** Removing `ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME` from the app target, which would also silence the warning but leave every selected control, focus ring and default button in the system's blue, in no palette role.
**What it unblocks:** `H-05`, whose row recorded "Blocked by (2026-12-10, not resolved): S-65 and Greg's look". S-65 has landed and this is the look, so the row was runnable and is resolved by the change that records this.
**Context.** Both configurations of the app target name `AccentColor` as the app's accent and the asset catalogue held no colour set by that name, so every build printed `warning: Accent color 'AccentColor' is not present in any asset catalogs` and the standard controls took the system's blue. [SPEC.md](SPEC.md#palette-type-and-appearance) says views use the palette's roles, never inline system colours.
## D-43 · H-05: which palette role is the app's accent? — unattended agent decision
> **Unattended agent decision, 2026-12-11, made while building `H-05` in an unattended run, under the choice of colour Greg delegated in [D-42](#d-42--h-05-does-the-app-get-an-accent-from-the-palette-or-keep-the-systems-blue--gregs-decision). It is not a ruling by Greg and records no approval or first look of his.**
**Context.** The accent colours a selected segment, a focus ring and a default button, where AppKit writes white words on it. Every coloured role already stands for a state ([SPEC.md](SPEC.md#palette-type-and-appearance)): held, unconfirmed, waste, attention and stale. A colour set cannot name another, so the accent carries a copy of one role's two values.
**Options.** (a) `held`, the brand's yellow: a selected control would read as a held place, and white words on it are 1.4 to 1 in dark. (b) `attention`, `waste`, `unconfirmed` or `stale`: each would say a state that is not there. (c) `text`, the brightest neutral, which D-32 rings a selected place in: in dark it is near-white and a default button's white words on it are 1.1 to 1. (d) `secondaryText`: white words on it are 2.6 to 1 in dark. (e) `freeOutline`, the edge of a free place: 3.8 to 1 off the surface in dark and 3.5 to 1 in light, with white words on it at 4.9 to 1 in dark and 3.8 to 1 in light.
**Choice.** (e). `Resources/Assets.xcassets/AccentColor.colorset` carries `freeOutline`'s values exactly, `#6B727A` dark and `#7C838B` light, and `PaletteTests` holds it to that role in both appearances, to 3 to 1 against the surface, and to the built app naming it as its accent.
**Reasons.** It is the only neutral role that stands 3 to 1 off the surface in both appearances, the least for a control's edge or a focus ring, and still carries a default button's white words in dark, the primary design. A grey accent says no state, as macOS's own graphite accent does.
**Consequences.** The build no longer prints the accent warning. Selected controls, focus rings and default buttons are grey where they were blue. In light a default button's white words are 3.8 to 1 on it, under the 4.5 the palette holds words on the surface to. The selection ring (D-32) stays in the text role and is not the accent. No string, view or capture changed; a capture draws no system control.
**Affected items.** `H-05`, `D-32` (its "reconsider when H-05 settles an accent colour"), `S-17` (the native review).
**Reconsider when** Greg looks at a selected control or a default button, a light default button's words need 4.5 to 1, or the palette gains a role for chrome.
## D-44 · How is the pairing code made so that nobody between the two Macs can steer it? — RESOLVED
> **RESOLVED 2026-12-11 by Greg, in chat, in his own words: "This isn't going to happen. I run this on my home network.
> Approved. Just do whatever you recommend."** He approved the recommendation in this repository's B-11 row and in
> `signalbox-worker` B-05: in one change across both repositories, each side commits to its nonce before either is
> revealed and both public keys go into the code, with the endpoint contract in `signalbox-worker` `docs/INSTALLATION.md`
> and this repository's listener, reply and stand-in changed together, and a test that a controller choosing its nonce
> second cannot steer the code.
**Record.** The full entry, with what was rejected, is `signalbox-worker` DECISIONS.md D-10, because that repository owns
the endpoint contract. The details it left open (SHA-256 commitments of the 32 nonce bytes, four messages with the Worker
first, the same eight-character code over both nonces and both keys, version 1) are `signalbox-worker` D-11, an
unattended agent decision and not Greg's ruling.
**Here.** `LinkListener` answers a pairing request with `ControllerCommitment`, reads the Worker's reveal, records the
request only when that reveal matches the Worker's commitment, then reveals its own nonce; a reveal that does not match is
refused as `link.malformed`, so no new catalogue entry is needed. `LinkCode.derive` covers both keys, and `LinkStandIn`
speaks the Worker's half the same way. `control` and `bulk` are unchanged. A refused pairing request now receives the
commitment before it is closed, without this Mac's nonce, so it still shows no code.
**Affected items.** B-11 here; `signalbox-worker` B-05.
## D-45 · B-09: does a capture grow to fit its pools, or does the default size change? — Greg's decision
> **Greg's decision, 2026-12-11, given in chat: option A, "a capture grows to fit its pools", in his words "A, I don't really care, you could be deciding this."** How a capture grows is left to the change that builds it, which records its own choices as an unattended agent decision.
>
> **What was not chosen.** Changing the default size, 1100×760, to a taller one: every capture would be taller, and a big enough Mac would still run off its bottom.
**What it unblocks:** `B-09`, whose row recorded "Blocked by (2026-12-10, not resolved): Greg's choice". Its next action is now to make a capture grow to fit its pools and test a 13-slot report at the default.
**Context.** A capture is a fixed size, and since S-27 the pools column grows with what it has to show, so a picture with more in it than the card has room for runs off the bottom of the card. The window is not affected: it scrolls.
## D-46 · B-09: which captures grow, in which direction, and what of the devices? — unattended agent decision
> **Unattended agent decision, 2026-12-11, made while building `B-09` in an unattended run, under Greg's choice in [D-45](#d-45--b-09-does-a-capture-grow-to-fit-its-pools-or-does-the-default-size-change--gregs-decision) that a capture grows to fit its pools. It is not a ruling by Greg and records no approval or first look of his.**
**Context.** D-45 says a capture grows; it does not say which captures, which way, or what the devices under the pools then draw. A render gives each device branch the height the pools leave, as many rows as fit and a line for the rest, falling to the branch's title and count where not even one row fits. `--capture-size` (S-31) names an exact size, and the tests lay the card out in fixed frames on purpose.
**Options.** Which captures: (a) every capture; (b) only one that names no `--capture-size` and no compact layout; (c) also `NativeCapture.png` called with no size. Which way: (d) taller only, at the default width; (e) wider too. The devices: (f) grow to fit them as well; (g) grow to fit the pools with each device branch at its smallest, and let the devices take what room that leaves. Which views: (h) every view; (i) the overview, which draws the pools.
**Choice.** (b), (d), (g) and (i). `PreviewOptions.captureFits` is true for a capture that names no size; `NativeCapture.fitted` measures the card at 1100 wide with no height asked of it and its device branches at their smallest, and the capture is drawn at 1100 by that height or 760, whichever is taller, up to the 8000 a side may be. A motion strip's frames all take the height found at its point.
**Reasons.** (b) keeps a named size exact, which is what S-31 promised and what a reviewer asks for when comparing pictures, and (c) would move every test that lays the card out at the default. (d) keeps the default's layout: a wider card would put the pools and the host in different places. (f) would grow captures whose pools already fit, such as the default replay of `pools-partial.json`, only to draw one more device row. (i) is where the pools are; the other views keep the room they had.
**Consequences.** The default capture of a report that fits is 1100×760 as before, and its picture does not change. A 13-slot report at the default is drawn taller, with the slim line at the top and the whole card above the bottom margin; there its devices show the branch's title and count. A capture with `--select` grows when the sidebar's narrower pools need more lines. A named size, the compact meter and every view but the overview are drawn exactly as before. The window is unchanged.
**Affected items.** `B-09`, `S-31` (the capture size), `S-66` (`--select`), `S-29` (motion strips).
**Reconsider when** Greg looks at a grown capture, a reviewer wants every device drawn, or a capture needs a fixed height again without naming one.
## D-47 · B-01: which Core does Control link, and which controller does a restart present? — unattended agent decision
> **Unattended agent decision, 2026-12-12, made while closing B-01. Not Greg's ruling: an unattended run chose these
> and records them here for him to keep or overturn.** Greg's ruling is `signalbox-core` D-05 ("A": completeness accepts
> kept results from an earlier restart of the same machine and the same run), built there as Core B-03 and landed at
> `27c1028`.
**Choice.** Control links `signalbox-core` `27c1028b3cd6d3ab8d797ab37ae802a4fcc5f731`, the commit that landed D-05: the
package revision in the project file and `Package.resolved` (resolved by `xcodebuild -resolvePackageDependencies`),
`PilotRevisions.resolved.core`, and the Core row of `docs/ACCEPTANCE.md`'s dependency identities all move from `d56f1ca`
together. The only Core source change between the two is `Completeness.swift`. B-01's test restarts Control the way this
Mac's link identity numbers a start (`LinkIdentityManager.beginStart`): the same machine and instance, the next epoch.
**Reasons.** Core's own unattended reading of D-05 counts a kept result only when the attempt's controller has the
gate's machine and instance and an epoch no later than the gate's. A real Control keeps its instance across starts and
raises only the start counter, so its kept results count. `RecoveryRig.next`, the fixture restart the other recovery
tests use, names a different instance; under Core's reading its kept results would not count. It is left as it is,
because those tests are about fencing and journals, not completeness.
**Consequences.** `RecoveryTests.aGateInterruptedByARestartIsCompleteFromTheSuccessItKeptAndTheRestFinishedAfterIt`
fails at `d56f1ca` with `invalidRequirements` on the kept partition and passes at `27c1028`. No pilot run had been
recorded against the old revision, so no evidence is invalidated. `docs/NATIVE-FOUNDATION.md`'s dependency record notes
the move beside S-02's. Nothing in Control yet owns a dispatcher across a real restart.
**Affected items.** B-01; S-12 (its pinned Core revision).
**Reconsider if** a restarted Control is ever given a new instance identifier, or Core narrows or widens what counts as
the same controller.
