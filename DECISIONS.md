# Signalbox Control — Decisions

This records product direction supplied in the 2026-12-05 Signalbox request and retained
in the canonical architecture. These are summaries of that direction, not invented quotes,
new rulings or evidence of implementation. D-06 is open and blocks S-12; D-05 gates slices on adapters that are still being built.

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
