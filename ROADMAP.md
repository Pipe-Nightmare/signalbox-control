---
roadmap:
  updated: 2026-12-18
  milestone: "v1.0.0 — Studio verification control"
  state: in-progress
  target: null
  blocked_by: []
---

# Signalbox Control — Roadmap

## First usable journey

A change started in Croisquessein on iPad should run tests on the Studio and
MacBook, show both results in Signalbox and land through the project's own queue.
Use Moon Cola for the test pilot. Only Glass Darkly is moving to Lockkeeper.
A viewer never dispatches work or authorizes a result.

1. **Run one gate.** The [Worker plan](https://github.com/Pipe-Nightmare/signalbox-worker/blob/master/SLICES.md#pilot-order)
   gets the MacBook ready. In Control, build the service caller and the owner
   preparation path, rehearse the queue handoff and verify the installed pair.
   S-12 proves one real build, two nonempty test shares and one full verdict.
2. **Watch from both clients.** In parallel finish authenticated viewing and
   reconnect, then the iPad dashboard before secondary detail. S-91 proves
   the same live Studio in both native clients on real hardware.
3. **Trace the change.** S-112 ties the dispatched item to the real run,
   the Studio verdict and fetched landing. Keep it open if those identities differ.

Follow [current ordering](LANES.md#running-the-lanes) and [the specification](SPEC.md).
Use the canonical roadmap check with `--render` for live record progress.
The board redesign follows the MVP. Versions from v1.2.0 onward stay parked. No release or general remote execution is scheduled.

## v1.0.0 — Studio verification control

| Feature | Notes | Progress |
| --- | --- | --- |
| ~~Truthful native local overview~~ | F-01; Real Studio source records correlate to native rows without writes or fabricated identity. | F-01: 3/3 slices; acceptance: not-required |
| ~~Every pool, queue and attached device~~ | F-02; Actual numbered/reserved pools, separate merge/resource queues and Studio iPad claims match their authoritative sources. | F-02: 2/2 slices; acceptance: not-required |
| Persistent service and trusted workers | F-03; Signed close/reopen and service permission lifecycle; real pinned pairing/revocation and truthful worker readiness. | F-03: 8/8 slices; remaining: Send the Studio's readiness requirements to a paired Worker so its card can read ready; needs a real product's environment, first available at the S-12 pilot; acceptance: not-required |
| One owner prepares a real two-host gate | F-33. Stage the correct product and authority, check the queue invocation and verify installed identities. | F-33: 0/3 slices; open: S-109, S-110, S-111; acceptance: not-required |
| Exact products and unit partition dispatch | F-04; Matching artifact/environment on Studio and MacBook, no remote build, one real unit partition and competing one-slot requests. | F-04: 5/7 slices; open: S-12, S-108; acceptance: not-required |
| Studio-only whole-gate authority | F-05; Complete actual local+remote gate, deliberate test failure retained, exact candidate proof and normal queue remote landing proof. | F-05: 1/2 slices; open: S-12; acceptance: not-required |
| ~~Fenced recovery and safe draining~~ | F-06; Real disconnect/sleep/restarts and duplicate/late messages reject old authority; uncertain cleanup retains unavailable claims. | F-06: 1/1 slices; acceptance: not-required |
| ~~Fresh live state across machines~~ | F-08; Real source changes reach native render normally within 15 seconds and within 60; stale at 30/unavailable at 60 retain last data. | F-08: 1/1 slices; acceptance: not-required |
| Utilisation as the picture | F-12; D-07 items 1, 2, 3, 5, 6, 7 and 20. Pools drawn as rows of slot tiles in slot order, one headline figure, waiting work behind its pool, waste marked and a full pool closed. | F-12: 6/7 slices; open: S-34; acceptance: not-required |
| ~~Utilisation history~~ | F-13; D-07 item 4. A 24-hour strip per slot with hours at full, peak and idle slot-minutes, from hold intervals the service retains and keeps across a restart (D-12). | F-13: 4/4 slices; acceptance: accepted; 2026-12-11 agent sign-off (per Greg's ruling waiving human visual sign-off): S-51, S-52, S-53 and S-74 landed and verified by unit tests, history replays, restart persistence and headless captures. |
| ~~Machines and devices as tracks~~ | F-14; D-07 items 8 and 19. The Studio, each linked Worker and the devices under their host as tracks with block sections; a device is a glyph that is lit, locked or dimmed. | F-14: 3/3 slices; acceptance: accepted; 2026-12-11 agent sign-off (per Greg's ruling waiving human visual sign-off): S-48, S-49 and S-50 landed and verified by unit tests and dark/light headless captures across Studio, Worker and device tracks. |
| ~~Menu-bar meter~~ | F-15; D-07 item 9. The numbered build slots as segments in the menu bar with the window shut. | F-15: 1/1 slices; acceptance: accepted; 2026-12-11 agent sign-off (per Greg's ruling waiving human visual sign-off): S-54 landed and verified by unit tests and headless menu-bar meter captures. |
| ~~Dark-first palette, type and appearance~~ | F-16; D-07 items 10, 11, 12, 35, 36 and 37. Named colours with dark and light values, the brand yellow on near-black, a four-style type scale, one surface with hairlines, an appearance setting defaulting to Dark, and captures in either appearance. | F-16: 7/7 slices; acceptance: accepted; 2026-12-11 agent sign-off (per Greg's ruling waiving human visual sign-off): S-24, S-26 and S-36 to S-40 landed and verified by unit tests and dark/light headless captures. |
| ~~Quiet chrome~~ | F-17; D-07 items 13, 14, 15, 16 and 31. Disclaimers behind an info control, the header in the toolbar, one failed source shown small, queue-wide facts said once, ages only when stale. | F-17: 5/5 slices; acceptance: accepted; 2026-12-11 agent sign-off (per Greg's ruling waiving human visual sign-off): S-41 to S-45 landed and verified by unit tests and headless captures. |
| ~~Legible work~~ | F-18; D-07 items 17, 18 and 32. States that need him coloured apart from queued, lease labels read as project, slice and kind, and slot names read as what they mean with the raw identifier reachable. | F-18: 3/3 slices; acceptance: not-required |
| ~~Motion~~ | F-19; D-07 items 21 to 27. Fill and drain, a ticket travelling into its slot, rolling counts and ticking times, breathing and gradual staleness, crossfades and moving status symbols; captures stay a still final frame. Reduce Motion is not honoured (D-08). | F-19: 10/10 slices; acceptance: not-required |
| Direct interaction | F-20; D-07 items 28, 29, 30 and 33. Hover for the whole label, select a slot for its job, a read-only menu, one window, a resizable window with a compact always-on-top mode, and the keyboard. | F-20: 9/10 slices; open: S-67; acceptance: not-required |
| ~~Attention~~ | F-21; D-07 item 34. One notification for a slot held by a process that is gone and one for a branch that needs him; nothing is cleared or acted on. | F-21: 1/1 slices; acceptance: not-required |
| Lockkeeper status as the only merge-queue source | F-22; D-38. Each configured Lockkeeper runner's `queue-observation-v2.json` is read as its merge queue, live and in replay; the old runners' v1 files and the claude-config queue report are no longer read, so a queue on its old runner is not shown. | F-22: 0/3 slices; open: S-75, S-76, S-77; acceptance: not-required |
| Runners drawn as they run | F-23; D-39. Each runner's state, its batch and tier, the gate's stage and elapsed time, the build-lease slot its gate holds, the members waiting and held, the last red with its failing test ids, and the prose lane. | F-23: 0/5 slices; open: S-78, S-79, S-80, S-81, S-82; acceptance: not-required |

F-12 to F-21 are the interface features added on 2026-12-08 from the list of 38 improvements Greg
accepted that day ([D-07](DECISIONS.md), [D-08](DECISIONS.md)). Item numbers are that list's.

F-22 and F-23 were added on 2026-12-11 for Lockkeeper, the one merge-queue runner every queue is moving to, under
Greg's rulings [D-38](DECISIONS.md) (read its status file only, no backwards compatibility) and
[D-39](DECISIONS.md) (Control shows the runners; Croisquessein shows each item's journey to master). They are planned
to land before Glass Darkly, the first queue to move, cuts over to Lockkeeper.

Observation is independently useful and lands before remote opt-in. Contracts land before
consumers; runtime acceptance follows local endpoint construction. Separate documented
acceptance keeps construction, gate proof, remote landing and Greg's review distinct.

## v1.1.0 — Native Studio monitoring

Use the same native Signalbox Control app on the MacBook and iPad to watch the Mac
Studio while it continues running the service and doing the work. Prove the shared
authenticated connection on macOS first, then use it from the iPad. The current
milestone remains Studio verification control.

With S-12 this is the MVP ([D-48](DECISIONS.md)): the Studio sends unit tests to the MacBook, and the MacBook and iPad watch the Studio.

| Feature | Notes | Progress |
| --- | --- | --- |
| ~~Authenticated Studio connection~~ | F-24. One shared read-only connection with explicit Studio identity, viewer authorization, freshness and recovery. | F-24: 3/3 slices; acceptance: not-required |
| ~~MacBook dashboard and menu-bar meter~~ | F-25. The native window and existing menu-bar meter follow the selected Studio, including when the window closes. The window shows Studio jobs, results and runner queues. | F-25: 3/3 slices; acceptance: not-required |
| ~~Native iPad dashboard and inspection~~ | F-26. The same app adapts to wide and narrow iPad windows, with touch and VoiceOver navigation to Studio work and results. | F-26: 2/2 slices; acceptance: not-required |
| Live Studio monitoring from both devices | F-27. Record the real authenticated route from the MacBook and physical iPad to the Studio with live observations and no changes to running work. | F-27: 0/1 slices; open: S-91; acceptance: not-required |
| One dispatched change reaches both Macs and lands | F-34. Correlate the real Croisquessein job, both test shares and the final commit. | F-34: 0/1 slices; open: S-112; acceptance: not-required |

## v1.1.1 — Studio board redesign

The [approved design](docs/STUDIO-BOARD.md) follows the [MVP](#first-usable-journey).
Keep the pilot and installed viewers first. This schedules construction only.

| Feature | Notes | Progress |
| --- | --- | --- |
| ~~One board on launch~~ | F-35. Open on the Studio, keep source failures local and bring the compact meter back to full size. | F-35: 3/3 slices; acceptance: not-required |
| ~~Numbered slots and waiting work~~ | F-36. Keep all six places together in landscape, then show waits, secondary pools and merge runners separately. | F-36: 5/5 slices; acceptance: not-required |
| ~~Studio activity by time and slot~~ | F-37. Inspect a covered interval in the total and per-slot views over one, six or 24 hours. | F-37: 2/2 slices; acceptance: not-required |
| ~~Current work on each machine and device~~ | F-38. Show observed assignments beneath the right host with evidence, readiness and local pairing details. | F-38: 3/3 slices; acceptance: not-required |
| ~~The board on both viewers~~ | F-39. Read the same bounded board on Mac and iPad through the existing authorized Studio connection. | F-39: 4/4 slices; acceptance: not-required |
| ~~Changes and native review~~ | F-40. Follow real state changes and compare native layouts, accessibility and both appearances. | F-40: 2/2 slices; acceptance: not-required |

## v1.1.2 — Work visibility and interface refinement

Follow the [board redesign](#v111--studio-board-redesign) with the [queue and interface plan](SPEC.md#work-visibility-and-interface-refinement). Earlier MVP work retains priority.

| Feature | Notes | Progress |
| --- | --- | --- |
| Reachable boards | F-41. Keep the last queue accessible under a fixed header. | F-41: 0/1 slices; open: S-134; acceptance: not-required |
| Trustworthy viewer identity | F-42. Name the observed Studio and guide refused viewers to setup. | F-42: 0/2 slices; open: S-135, S-136; acceptance: not-required |
| Waiting work and its blockers | F-43. Inspect separate queues and follow confirmed links into active work. | F-43: 0/6 slices; open: S-137, S-138, S-139, S-140, S-141, S-142; acceptance: not-required |
| Queues on every surface | F-44. Keep Compact, menu bar, remote Mac and iPad consistent with the Studio. | F-44: 0/4 slices; open: S-143, S-144, S-145, S-146; acceptance: not-required |
| Board hierarchy and focus | F-45. Distinguish work, capacity and trouble at short heights and normal sizes. | F-45: 0/5 slices; open: S-147, S-148, S-149, S-150, S-157; acceptance: not-required |
| Work and verdict details | F-46. Lead with observed progress and evidence, including incomplete results. | F-46: 0/3 slices; open: S-151, S-154, S-155; acceptance: not-required |
| Settings and alerts | F-47. Explain exit effects and open the subject of a notice. | F-47: 0/2 slices; open: S-152, S-153; acceptance: not-required |
| Native comparison | F-48. Trace a wait into a slot across clients and record limits of the evidence. | F-48: 0/1 slices; open: S-156; acceptance: not-required |

## v1.2.0 — Verification observations for agents

Parked 2026-12-15 ([D-48](DECISIONS.md)): not scheduled.

An agent can inspect what the Studio has seen, explain a wait and compare completed
checks without taking a slot. The Studio verifier still decides the gate. Start with
local examples while the [paired handoff](docs/INTEGRATION.md#agent-observation-handoff)
and native monitoring proceed. Keep v1.0.0 current.

| Feature | Notes | Progress |
| --- | --- | --- |
| Capacity by resource and source | F-28. Identify busy, available, unavailable and unknown resources separately from environment eligibility. | F-28: 0/1 slices; parked: S-99; acceptance: not-required |
| Verification progress and blockers | F-29. Distinguish admission waits, actual advances, evidenced stalls and gaps. | F-29: 0/2 slices; parked: S-100, S-101; acceptance: not-required |
| Whole-gate evidence | F-30. Compare the exact requested work with observed stages and the Studio verifier’s own result. | F-30: 0/1 slices; parked: S-102; acceptance: not-required |
| Wait breakdown and repeated work | F-31. Explain recorded wait and execution costs and identify possible duplicate gates without changing verification. | F-31: 0/2 slices; parked: S-103, S-104; acceptance: not-required |
| Read-only agent observations | F-32. Read bounded, redacted snapshots through the existing service and verify recovery with a paired Worker. | F-32: 0/3 slices; parked: S-105, S-106, S-107; acceptance: not-required |
## v1.3.0 — After the first real remote gate

Parked 2026-12-15 from v1.0.0 ([D-48](DECISIONS.md)): not scheduled. Their slices are in [SLICES.md](SLICES.md#parked).

| Feature | Notes | Progress |
| --- | --- | --- |
| Simulator UI after accepted unit execution | F-07; Accepted real unit and full gate precede UI opt-in; real Worker-local UI admission preserves pointer/device ownership. | F-07: 0/1 slices; parked: S-14; acceptance: not-required |
| Queue-to-proof inspection | F-09; Actual candidate journey preserves every batch member, stage, attempt and safe evidence link without double counting. | F-09: 0/1 slices; parked: S-16; acceptance: not-required |
| Reviewed native interface | F-10; Labelled native state/size/light-dark captures inspected/refined; keyboard, VoiceOver, text size, contrast, Reduce Motion and five locales checked; Greg explicitly approves first look. | F-10: 0/1 slices; parked: S-17; acceptance: not-required |
| Signed real-host rollout and local fallback | F-11; Two-host signed lifecycle, permission revocation, drain/disable, accepted unit/UI gate and all adapter landing proof; separate quiet comparison evidence without a prior speedup claim. | F-11: 0/1 slices; parked: S-18; acceptance: not-required |

## Deliberately not doing

No release, submission, upload, queue migration, cloud scheduler, remote compilation,
remote physical-device execution, remote macOS pointer automation or browser client.
No item's journey to master, which is Croisquessein's ([D-39](DECISIONS.md)), and no reading of the old
runners' queue publications ([D-38](DECISIONS.md)).
