# Signalbox Control — Decisions

D-01 to D-03 record product direction supplied in the 2026-12-05 Signalbox request and retained
in the canonical architecture. They are summaries of that direction, not invented quotes,
new rulings or evidence of implementation. Later entries are dated rulings by Greg, quoted where his
words were recorded. D-09 to D-12 were ruled on 2026-12-09 by options Greg chose in a question dialog, so
their rulings carry the option's words, not his. No decision is open.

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
