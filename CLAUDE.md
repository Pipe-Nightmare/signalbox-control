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
Builds stay on the configured internal build drive; evidence uses its evidence root. No
main-checkout edits. Resolve sibling packages through registered paths and record exact
landed dependency commits. [DECISIONS.md](DECISIONS.md) records actual direction only.

## Verification and demonstration

Docs-only planning runs canonical roadmap reconciliation and mechanical checks, no build.
S-01 provides real Swift Testing suites, executable `test/run.sh`, native gate settings,
isolated app defaults and `scripts/run-control.sh` fixture/headless capture launcher. Never
satisfy a standard with a no-op test. Later use the narrowest meaningful suite, then one full
`~/.claude/scripts/verify-app.sh --repo <owned-worktree>` gate after the final source edit
before a code push. A package pass does not prove the app/service. Standalone Swift/Xcode
commands use `~/.claude/scripts/build-lease.sh --reason verify --label <purpose> -- ...`.
GitHub Actions (`.github/workflows/ci.yml`) runs `test/run.sh` on pull requests: a filter, not the gate.

Before a macOS UI/capture run, inspect `~/.claude/scripts/build-lease-status.sh`; take the
UI gate before the build lease and never compete for the pointer or bypass an unavailable
gate. Use fixture-produced rendered files for headless review; a locked host is not a reason
to claim visual acceptance. Real OS permission/service/pairing results and Greg's first look
are separate pending acceptance. String catalogs include en/es/de/fr/ja and accessibility.
No cost report or whole-scene benchmark exists. No ordinary slice requires a timing; the
separate rollout experiment is quiet `spike` work with occupancy beside every figure.

## Landing

No merge queue owns this repository. Once authorized work is checked, commit only owned
paths, fetch origin, rebase on `origin/master`, push `HEAD:refs/heads/master`, fetch again
and require `git rev-list --count origin/master..HEAD` to print `0`. Never force push or
merge/edit the shared main checkout. Docs-only ranges need no build. Reconcile roadmap,
slices and feature mappings together; publication alone completes no planned feature.
An outside pull request lands the same way: fetch its branch into an owned worktree, gate, and push its commits unrebased where they apply cleanly so GitHub records it merged.
