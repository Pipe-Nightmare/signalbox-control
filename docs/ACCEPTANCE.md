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

Resolved on 2026-12-08 and replaced on 2026-12-16 by S-111 with the pair installed on the Studio
and the MacBook (observed values under **Installed pair** below). A run made with anything else
is refused by the rule, and its record does not count for these.

| Dependency | Identity |
|---|---|
| Control | The commit of this repository the run is made with; record it beside each item. |
| Core contracts | `signalbox-core` `b1a8b66664bd168901f1f1436f5b44eb6dea31fd` (B-08, B-60 here: a source recovers after two collector restarts, B-05, and a superseded restart's late report cannot replace current values; on top of B-04: a Worker reports an ordered attempt it ended before any test, `attemptRefused`, B-27 here; B-03's whole product manifest in one control frame and B-01; the package revision in this project file since B-24); the Worker below is built against `dd4ced1`, which differs only in the snapshot reducer the Worker does not use |
| Worker | `signalbox-worker` `73c22031d8a131c46d087777f219b73e6e3ebb57` (B-30, B-33 here: the service agent runs as `ProcessType` `Standard`, so a unit's simulator setup is not throttled; B-29, B-32 here: the lease script and adapter of claude-config B-124 pinned, so a lease status question is never queued behind a simulator boot; B-28, B-31 here: an attempt that ended inconclusive after its test process was launched is settled in the same service life and reported `inconclusive`; B-27, B-30 here: the adapter pinned at claude-config `9ac17a2`; B-26, B-29 here: the adapter pinned at claude-config `ba00a55` and its recorded runtime rewrite accepted; B-25, B-28 here: a re-export of a held product, sealed for a later intake, replaces the held object once received and validated in full unless an attempt is using it; B-23 and B-24, B-27 here: the execution adapter pinned at claude-config `a1bea3a`, whose authority check reads the Worker's sleep-counting clock, and an attempt the adapter refused before any test given back through the lease backend and reported to Control as `attemptRefused`; on B-22's adapter-accepted working folder, B-20's refusal reason and B-21's recovery, and Core `dd4ced1`) |
| Paired Worker owner | `SignalboxWorkerService`, SHA-256 `6ec2e5f40bcf754b15528f8383d50a3d891f3830f9daf626444b52a156b5cc84`, the signed service the MacBook runs from `~/Applications` (B-30 Worker, B-33 here; installed 2026-12-17) |
| Shared verifier tooling | `claude-config` `scripts/` tree `b3ebe89bbd0a8af1f32b6d0f5939256cb881ec57`, read as `git -C ~/.claude rev-parse HEAD:scripts` on both Macs; the tree at `1266f52` (B-61, BuildDrive executor), on top of `86be92b` (B-125, B-36 here: a red Signalbox intake run hands back its real verdict and waits for the combined report before it exits with its own code), on top of the tree at `8980eb8` (`0a6aafc1…`, B-124, B-32 here: the lease answers a held claim's poll from its own record and the adapter paces its lease questions), on top of the tree at `9ac17a2` (`84752274…`, B-122, B-30 here: a universal image's load commands are fingerprinted without its own folder, and the runtime rewrite leaves the host's own libRPAC entry alone), which also contains B-121's identity match and checker rewrite, B-119's sleep-counting authority clock and B-118's long residual log and B-117's export search folder. The tree at `ba00a55` (`ba304140…`, the B-29 pin) refused every Studio-made product on the MacBook "native dependency bytes/modes/signatures changed" and is refused. The tree at `a1bea3a` (`0b032a06…`, the B-27 pin) refused every Studio-made product on the MacBook "native dependency host/toolchain/runtime changed" and is refused. The tree at `53442c9` (`fbd2e057…`, the B-26 pin) refused every MacBook unit "authority clock unavailable" and is refused |
| Unit-execution front | `scripts/worker-unit-executor.py`, SHA-256 `86b5ef67d0de9f4af084f33ca43cf075ef742b7251c151c32d1b8f44ac2ec0e4`, contract `verifier-unit-executor-v3`, engine closure `04a387811e0b2847…` (B-61). Source pin only. The installed Worker and verifier tooling must be aligned before dispatch. |
| Lease script the Worker pins | `scripts/simulator-lease.py`, SHA-256 `396a97357bdc76ff6f2f56679d20184d7fd20ad82319a5c02352df46ea5f140d` (B-124) |
| Whole-gate completeness report | `verifier-gate-aggregate-v1`, receipt `verifier-gate-candidate-receipt-v1` |
| Selected queue | `moon-cola` (Moon Cola, shared verifier), resolved by [D-06](../DECISIONS.md) on 2026-12-08 and set in `RemoteOptInInputs.selectedPilotQueue`. Custom gates (`yield`) stay local. |

The owner's protected reading (`authority.json`) now also carries `observedAt` (seconds since
1970) and `leaseObserved`. The rule refuses a reading older than a day, without a time or from
the future (`observationStale`), one the Worker's own lease did not answer (`leaseUnobserved`),
and a Worker service other than the pinned one (`revisionMismatch(["workerService"])`). The
tooling revision in that reading is the tree of the Studio checkout's `scripts/`
(`git -C ~/.claude rev-parse HEAD:scripts`), never its commit (B-14). The checkout takes routine
notes and memory commits, which leave that tree unchanged; a change to any script changes it and
needs a re-pin here first.

### Before the pilot

- [S-108](slices/v1.0.0/S-108.md) and S-109 supply the service caller and protected input.
- S-110 proves Moon Cola requests an export and an intake in the same run.
- Worker S-46 proves the enrolled signed owner and link. S-111 pins and confirms the installed
  services and scripts. S-114 sends a verified compatible product's requirements over the live
  pair and records the fresh readiness reply (observed below).
- S-12 uses the protected S-98 grant for one Worker and candidate. Keep the
  underlying gate, real failure proof and one-place checks below intact.

### Installed pair (S-111)

Observed on 2026-12-16 between 00:09 and 00:18 UTC, after the Studio service was replaced. These
are readings of the installed pair, not a run: nothing was dispatched, transferred or granted.

- **Studio Control.** The Debug build of this repository's tree `88bc282841c2c94c8925b660062f374790ca06d2`
  (S-111 on `38d6191`) replaced the build started on 2026-12-11, which predated the pilot route
  (S-95 to S-113). Installed as `~/Applications/Signalbox Control Development.app` and started with
  `scripts/run-link.sh --built` and the same state file, port, pairing store and machine identity:
  executable SHA-256 `6019bdf29bb618fd8494684a33638de5dc309cac0251d713dc6c1ef29a7f0b33`, its
  `Signalbox Control.debug.dylib` `bd5a7dcd7b2a0c7bea1a6912b557e9a0e82c61537e0a11a7d41ade99eab73367`,
  the same designated requirement and team as the replaced build, `codesign --verify --strict` clean.
  The link kept its installation and instance identifiers and raised its start counter by one.
  The pairing store was not changed and the MacBook relinked without pairing again. No privacy
  request appeared in the system log, and the state file on the build drive was written within a
  second of the start. No pilot authority file exists, so remote work stays off.
- **Studio tooling.** `~/.claude` at `1f2295c`: `worker-unit-executor.py` `da3a0431…`
  (`verifier-unit-executor-v3`, closure `f9b5083b8234b09b…`, engine prepared) and
  `simulator-lease.py` `a19e7211…`, both the pins above.
- **MacBook Worker.** The `724dc23` build installed on 2026-12-15: `Signalbox Worker`
  `42e0a99a686857db9af3a03bd89fce109e06921c1a2fe1f28962cfac55b6b1b5` and the running
  `SignalboxWorkerService` `b41e407f…`, `codesign --verify --strict --deep` clean, the owner record
  (mode 600) naming that service. `--service enrolment` reads `enrolled`; `--service permission`
  reads `none`. `~/.claude/build-lease.conf` holds `simulator_slots=1`.
- **MacBook tooling.** `~/.claude` at `14cae2d` (contains S-110 and B-103): launcher `da3a0431…`,
  closure check clean, engine `21da2b9f…` matching its record, lease script `a19e7211…`.
- **Pinned execution (claude-config S-103, S-107).** The S-107 probe, read-only, at 00:17: the
  installed service as owner stops only at the missing claim; the probe itself, another
  installation and the hardware identifier used as the installation are refused; the launcher
  refuses an order naming the service from the probe; the lease root and Signalbox directory
  are unchanged.
- **Fresh paired observation.** 150 one-second readings of the live card from 00:15:09 to
  00:17:39: all `linked`, report age at most 11 s, no silence drop (B-10 stays closed), one
  simulator place, external power, state `setupBlocked` with the single blocker
  `requirementsUnknown` and `requirementsSent` false.

**Unresolved prerequisite.** No requirements reached the Worker: the service sends a product's
requirements only inside a granted pilot dispatch. S-114 adds the readiness exchange for a
verified compatible product before the grant (resolved below).

### Fresh readiness on the live pair (S-114)

Observed on 2026-12-16 between 09:20 and 09:25 UTC. This is a readiness exchange, not a run: no
product bytes were sent, nothing was ordered or acquired, and no grant or permission was written.

- **Both Macs match (D-51).** The MacBook runs Xcode 27.3 (27C47) from `/Applications/Xcode-27.3.app`
  with the iOS 27.2 runtime `iOS-27-2-iPhone19-4` (24B91016s), which supports the iPhone Duo model.
  The Studio has the same Xcode and runtime. The Worker reports the SHA-256 of its own `verify-app.sh`
  as `verifierVersion`, and a product names the exporting verifier's, so the MacBook's `~/.claude`
  (at `14cae2d`, scripts tree `e96f8a7d…`) was fast-forwarded to `f66e388`, the Studio's scripts tree
  `690994bc…` (the B-14 pin). Both now read `verify-app.sh` `1b6582c8…`; the unit-execution front
  `da3a0431…` and lease script `a19e7211…` are unchanged. Its own local edits were kept.
- **Product.** A build-only export by the installed Studio verifier of S-106's owned fixture
  (`signalbox-prepared-native` at `158d5fd`, tree `c04cb6db…`), using S-106's procedure on a
  disposable simulator that was never booted and is now deleted. Manifest `36e9af94…`, a
  `simulatorUnit` partition, Xcode 27.3 (27C47), `iphonesimulator27.3`, runtime 24B91016s, iPhone Duo,
  verifier `1b6582c8…`, `fullGateProof` false. Moon Cola's own export waits on the S-109 staged
  declaration, which `--pilot stage` refuses without the S-12 grant.
- **Studio Control.** The gated build of tree `1d2f1e19d5a50cb12fcbdb42fc115338dba16869` (791 tests
  passed) replaced the S-111 build by the same route, with the same state file, port, pairing store
  and machine identity: executable `4fadbfa3…`, `Signalbox Control.debug.dylib` `15bf13a3…`, the
  same designated requirement, `codesign --verify --strict` clean. The start counter rose from 19 to
  20, the pairing store was unchanged (`2c17010a…`), and the MacBook relinked without pairing again.
- **Before.** `linked`, `setupBlocked`, the single blocker `requirementsUnknown`, `requirementsSent`
  false, report age at most 10 s in 14 one-second readings.
- **The exchange.** The owner wrote one request (mode 600, in a mode 700 `readiness` directory)
  naming the MacBook's installation and the export. At 09:21:11 the card read `requirementsSent`
  true and still `requirementsUnknown`; at 09:21:12 the Worker's full reply to requirement
  `3bfe999f-67c9-4f36-853f-9280c7997506` arrived, and the result file read `cleared`.
- **After.** `ready`, no blockers, `requirementsSent` true: 224 one-second readings to 09:24:56,
  every one `linked` and `ready`, report age at most 12 s.
- **Nothing else moved.** The Worker's arena, cache objects and evidence folders are empty and
  unchanged since 2026-12-15. `--service permission` reads `none` and `--service enrolment` reads
  `enrolled`. No `pilot/` authority directory exists on the Studio, so remote work stays off.

The prepared product lives only in the running service. A restart returns the card to
`requirementsUnknown` until the owner asks again.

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

## Joint proof with Croisquessein

Pending [S-112](slices/v1.1.0/S-112.md). Record each installed app version,
one dispatched item, submitted revision, run and product, both hosts' test counts,
combined verdict and confirmed remote commit. Keep a sanitized reference to the
device observations from S-91. No viewer action can authorize execution.

## Studio board review (F-40, constructed by S-133)

S-133 reviewed the redesigned board through construction evidence only: fixture captures through
`scripts/run-control.sh --built` (the overview, compact, loopback, history and recovery replays),
the hosted `WindowLayoutTests`, `FixtureTests` and `FreshnessTests` renders, and the iPad's
`PadDashboardTests` renders on a simulator. Each matrix cell of
[the review](STUDIO-BOARD.md#review) has a render, a state check and a mechanical check of its own
bytes (size, ink, side margins, foot). The index of those renders is private evidence, outside the
repository. None of it ticks a box below. Greg's approval of the design direction does not
certify the implementation, and nothing here was approved by him.

A bitmap cannot prove these. Each needs a real host, the physical iPad or Greg:

- [ ] **Real titlebar.** The board under the native Mac titlebar on one continuous surface, with
      real traffic lights, dragging, double-click zoom and the window menus, at 1024 × 768 and
      at the 640 × 600 minimum (B-43 says what a capture suggests there).
- [ ] **VoiceOver output.** What VoiceOver actually says for the places, the waiting line, the
      chart, the meters, the machines and the merge queues, in order, on the Mac and the iPad.
      The tests hold the labels and their order, not the speech.
- [ ] **Keyboard and focus on a real window.** Command-1 to -3, the arrows, Return and Escape
      moving real focus, and the focus ring drawn.
- [ ] **Motion smoothness.** An admission, a release and a reconnect watched on a live board,
      against S-132's frames. Frames prove the positions, not the smoothness.
- [ ] **Physical iPad.** The board on the Studio iPad in landscape, in a narrow split window and
      at accessibility3, by touch and with a keyboard. The review's iPad renders are a simulator's.
- [ ] **Installed build.** The same states on the installed Control app reading the real Studio,
      not a fixture.
- [ ] **Greg's visual verdict** on the implementation against the approved prototype.
