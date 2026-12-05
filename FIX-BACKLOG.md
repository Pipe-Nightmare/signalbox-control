# Signalbox Control — Fix Backlog

Planning-only internal tool, registered under `tool_repos`. Evidence checked 2026-12-05
against the seed README and owned planning worktree. Parent onboarding records the first
portfolio audit after publication; this is a direct filesystem finding, not an audit pass.
Only applicable failures are listed. App Store, Firebase, IAP and marketing are inapplicable.
Read the named canonical rule, implement its scope, run its exact Check, then close its
row and refresh portfolio status through `/fix-standard`. Unrun checks remain unknown.

## P2 — Correctness and reproducibility

| Rule | State | Current evidence and next action |
|---|---|---|
| `REPO-05` | ❌ | There is no runnable test entrypoint, so this planning repo cannot verify future code. `test/run.sh` and `.gitlab-ci.yml` are absent. S-01 establishes a genuine executable test harness; any later CI must invoke it. **Check:** `test/run.sh` exists at the repo root, is executable, and when `.gitlab-ci.yml` exists its `script` section references `test/run.sh`. |

## No rule yet

No additional rule gap is asserted. Signed internal installation, hardened runtime,
entitlement access, service permission and actual two-host lifecycle are explicit product
acceptance in SPEC.md and ROADMAP-LINKS.md; planning does not claim they were verified.
