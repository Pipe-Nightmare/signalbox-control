# Signalbox Control — agent instructions

Outside contributors and their agents: start with [CONTRIBUTING.md](CONTRIBUTING.md). The lease, BuildDrive, `~/.claude/scripts` and push-to-`master` rules below are the maintainer's machine rules; `test/run.sh` runs without them, and outside work lands by pull request.

Read [SPEC.md](SPEC.md), the [canonical architecture](https://github.com/Pipe-Nightmare/signalbox-core/blob/master/docs/ARCHITECTURE.md),
[integration map](docs/INTEGRATION.md), [lane ownership](LANES.md) and the selected [slice brief](SLICES.md).
S-01 establishes the native fixture app and genuine app-hosted Swift Testing harness.
[Native foundation](docs/NATIVE-FOUNDATION.md) records the stable seams and launcher.
Live observation, persistent service and dispatch remain subsequent slices. No service
installation, permission changes, release or upload is authorized by ordinary construction.

## Ownership and safety

Own the Studio SwiftUI app and per-user ControlService. Core owns shared values/protocol;
Worker owns remote execution. `claude-config` owns lease/verifier/queue adapters. Preserve
all existing queue authority, capacities, ticket order and local-only fallback. Observation
must not call mutating status/prune/acquire functions or trigger builds/tests/fetch/cleanup.
Never send credentials or arbitrary commands. Journal/fence attempts; only Studio verifier
writes final proof. Keep tests passed, gate passed, landed and accepted distinct.

Work only in an owned linked worktree under resolved `~/BuildDrive`; preserve others' work.
Studio builds and profiling use external `~/BuildDrive`. Evidence uses its evidence root. No
main-checkout edits. Resolve sibling packages through registered paths and record exact
landed dependency commits. [DECISIONS.md](DECISIONS.md) records actual direction only.

## Verification and demonstration

Docs-only planning runs canonical roadmap reconciliation and mechanical checks, no build.
S-01 provides real Swift Testing suites, executable `test/run.sh`, native gate settings,
isolated app defaults and `scripts/run-control.sh` fixture/headless capture launcher. Never
satisfy a standard with a no-op test. Later use the narrowest meaningful suite, then one full
`test/run.sh` gate from the owned worktree after the final source edit before a code push: it
runs `~/.claude/scripts/verify-app.sh` for the Mac app, then for the iPad app on a simulator
(B-16). A package pass does not prove the app/service; a Mac pass does not prove the iPad app. Standalone Swift/Xcode
commands use `~/.claude/scripts/build-lease.sh --reason verify --label <purpose> -- ...`.
For board changes use the [focused Mac checks](docs/STUDIO-BOARD.md#first-board-check) early.
GitHub Actions (`.github/workflows/ci.yml`) runs `test/run.sh` on pull requests: a filter, not the gate.

Before a macOS UI/capture run, inspect `~/.claude/scripts/build-lease-status.sh`; take the
UI gate before the build lease and never compete for the pointer or bypass an unavailable
gate. Use fixture-produced rendered files for headless review; a locked host is not a reason
to claim visual acceptance. Real OS permission/service/pairing results and Greg's first look
are separate pending acceptance. String catalogs include en/es/de/fr/ja and accessibility.
No cost report or whole-scene benchmark exists. No ordinary slice requires a timing; the
separate rollout experiment is quiet `spike` work with occupancy beside every figure.


## Tracker records

Use the version directories in [SLICES.md](SLICES.md) and the record directories for
[issues](docs/issues/), [decisions](docs/decisions/) and [lanes](docs/lanes/).
In an implementation pull request, mark the slice landed or strike the issue ID in
its record. Keep completed briefs and closed issue records in place. Read readiness from the item
records and the existing dependency and concurrency rules. The lane snapshots record
historical assignments. Edit lane ownership only when it changes. Run the canonical
roadmap check and use `roadmap-links.rb --render` for current progress. Change the roadmap
and its mappings when the plan, feature mapping or acceptance record changes.

## Landing

Every change lands by pull request: `master` is protected, refuses direct and force pushes, and
merges only a pull request whose CI `test` check has passed. No approving review is required. After
the authorized change and its proportionate checks, commit only owned paths on a branch in the
owned worktree, fetch, rebase onto `origin/master` and push the branch. Open one pull request per
slice or issue. In multi-slice runs only, allow [the chart pair](LANES.md#one-chart-pull-request)
S-121 + S-122 and [ordered visibility pairs](LANES.md#ordered-visibility-pairs)
S-135 + S-136 (trial), then S-138 + S-139, S-147 + S-148 and S-152 + S-153
only after the trial review permits expansion. Require agreement with the fetched
[pair list](docs/landing-pairs.json). Use the [handoff and evidence recipe](docs/SLICE-CHECKS.md).
Use a Conventional Commit title ending in the ID or both ordered IDs, e.g.
`(S-135, S-136)`. List the checks run, then merge it yourself with `gh pr merge <n> --squash --auto`, which squash-merges once
the check passes. A change has landed when its pull request shows merged and its merge commit is on
`origin/master`; a queued auto-merge is not landed. If CI fails, fix the branch and push again.
Never bypass the protection, never force push, and never edit or merge in the primary checkout.
Docs-only ranges need no local build; the CI check still runs.
An outside pull request lands the same way once the gate passes on its branch: merge that pull request through GitHub rather than pushing its commits.
