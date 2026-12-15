# Signalbox Control acceptance

No acceptance has happened. Nothing below has been observed on a real host.

This file holds the checks that only a real Studio, a real paired MacBook, a real merge queue
or Greg can settle, with the dependency identities they must be run against. Construction
evidence (fixtures, replays, app-hosted tests, headless captures) never ticks a box here.
Tests passed, Gate passed, Landed and Accepted are four separate claims and are recorded
separately. No timing or speed-up figure belongs in this file.

## Unit pilot and whole gate (F-04, F-05, constructed by S-12)

S-12 built the rule that switches remote unit work on
(`Services/ControlService/RemoteOptInPolicy.swift`) and tested it over records the tests
wrote themselves. No actual run occurred: no product was built for it, no Worker ran a test
and no queue landed anything. Remote work is switched off, and stays off until the items
below are observed and accepted.

### Dependency identities

Resolved on 2026-12-08. A run made with anything else is refused by the rule, and its
record does not count for these.

| Dependency | Identity |
|---|---|
| Control | The commit of this repository the run is made with; record it beside each item. |
| Core contracts | `signalbox-core` `c2fa3b2bc36b20e4642f4ca8d80d3a4ad898f10b` (also the package revision in the project file; moved from `21a52e5` on 2026-12-13 for S-95, paired evidence. No run had been recorded against the old revision.) |
| Worker | `signalbox-worker` `735fe2c26477784a58a7a8b067d9aa635704fdee` (unit execution owner and receipts are source only) |
| Shared verifier tooling | `claude-config` `5fd2ca133acfbc5854bb5f401dbd68424ea11bfd` |
| Unit-execution front | `scripts/worker-unit-executor.py`, SHA-256 `705760af70c66efbd45c30e04baaf2b68d05f6b4e813ea121300d1cdf87169a2`, contract `verifier-unit-executor-v1` |
| Lease script the Worker pins | `scripts/simulator-lease.py`, SHA-256 `94532e4f67565fb6210b1248b28c421ec40f3f1e531a6abdff20c9a3a5e166d2` |
| Whole-gate completeness report | `verifier-gate-aggregate-v1`, receipt `verifier-gate-candidate-receipt-v1` |
| Selected queue | `moon-cola` (Moon Cola, shared verifier), resolved by [D-06](../DECISIONS.md) on 2026-12-08 and set in `RemoteOptInInputs.selectedPilotQueue`. Custom gates (`yield`) stay local. |

### Not in place yet

Each of these has to exist before the first item below can be run. Refreshed on 2026-12-15; the
first two items it named on 2026-12-08 have since been built (Core S-09 to S-12, Control S-92 to S-98,
claude-config S-106 and S-108). Greg approved the run itself on 2026-12-15.

- Nothing in the shipping service calls the dispatch and return paths those slices built, so no
  Control run owns a dispatcher and a collector for a real job. [S-108](slices/v1.0.0/S-108.md) is that caller.
- The Studio's running Control service predates S-92 to S-98 (started 2026-12-11 from `2d482dd`) and
  must be rebuilt and restarted from a build that includes S-108.
- The MacBook's Worker must be updated to a build carrying signalbox-worker B-14 (its silence on the
  link), and must write its owner descriptor and enrol so the unit-execution front can run there.
- The pins above are older than what is installed. Both hosts' tooling was activated at
  claude-config `98ea79b6b6ea7527ffcbc37e11a21078f833edca` on 2026-12-15, where the unit-execution
  front and lease script hashes differ from the pinned ones. The pins are refreshed together, to
  the revisions the run uses, once the Worker revision is known.
- Moon Cola's queue runs its gate in parts, and the verifier's intake accepts only an unsharded
  whole unit gate, so the queue needs an intake route from its owner.
- [S-98](NATIVE-FOUNDATION.md#service-decisions-from-studio-records--s-98) reads the protected owner
  records. No pilot grant has been written. Its synthetic fixtures supply no pilot authority or
  acceptance for a real run.

### Real unit partition

Run one unit partition of the selected queue's real candidate on the MacBook, from the
product the Studio built for that candidate. Record the date, both hosts' roles, the
Control commit, the candidate tree, the manifest digest and the evidence path beside each
item when it is observed.

Pending:

- [ ] The Studio's record and the MacBook's record name the same manifest digest.
- [ ] Both records name the same Xcode version and build, and the same SDK, architecture
      and simulator runtime.
- [ ] Both records name the same candidate tree, and it is the tree the queue submitted.
- [ ] The MacBook compiled nothing and resolved no packages for the run.
- [ ] The partition executed its expected tests and the Studio verifier read the raw
      result itself; the raw result's digest is recorded.
- [ ] The Studio held no simulator place for the remote partition while it waited or ran.

### One MacBook place

Pending:

- [ ] The MacBook reports exactly one simulator place.
- [ ] With two gates asking at once, one runs and the other waits with its own ticket;
      no reading of the MacBook's lease shows two simulators running.
- [ ] With a simulator started by hand on the MacBook, a gate's request waits and no
      second simulator is started beside it.

### Complete local-plus-remote gate

Run the selected queue's ordinary gate for one candidate with at least one partition on the
Studio and one on the MacBook.

Pending:

- [ ] The Studio verifier's completeness report is complete for every required partition
      of the unchanged candidate, and Control returned the verifier's own candidate
      receipt once.
- [ ] The remote partition's manifest digest is the one the unit run above recorded on
      both hosts, for the same candidate tree.
- [ ] Only the Studio verifier wrote whole-run proof. Neither Control nor the MacBook
      wrote a pass stamp.
- [ ] The queue's own runner landed the candidate and verified it on the remote, in its
      ordinary way.
- [ ] Logs, manifests, raw results and the runner's landing proof are retained under the
      evidence root and their paths recorded here.

### Honest failure

Pending:

- [ ] A deliberately failing test assigned to the MacBook fails the gate, with verdict 1,
      and the failure stays visible.
- [ ] Running the same candidate again does not turn that failure into a pass.

### Acceptance

The rule switches remote unit work on for a repository and a Worker only when both the
unit record and the gate record are present, sound by the checks above, made with the
identities above, and each accepted by a person against that exact record. A record edited
after it was accepted is no longer accepted.

Pending:

- [ ] The real unit record is accepted, with who accepted it and when.
- [ ] The complete gate record is accepted, with who accepted it and when.

Accepted evidence here is the prerequisite for simulator UI work on a Worker (S-14). The
signed two-host lifecycle, the visual first look and the separate quiet comparison are
recorded by their own slices.
