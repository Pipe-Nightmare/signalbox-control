# Signalbox Control — Fix Backlog

Planning-only internal tool, registered under `tool_repos`. First portfolio audit completed
2026-12-05 against `c0ddbe7434447f4a2b6e629d138b2c95333cca5e`. REPO-01, REPO-02, REPO-03,
REPO-04 and REPO-07 passed; REPO-05 failed: `no test/run.sh at the repo root`.
This is repository evidence; no native application build or runtime test has run.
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
