---
roadmap:
  updated: 2026-12-11
  milestone: "v1.0.0 — Studio verification control"
  state: in-progress
  target: null
  blocked_by: []
---

# Signalbox Control — Roadmap

[SPEC.md](SPEC.md) wins. The native fixture foundation is implemented; no complete feature,
visual approval or real-host acceptance is complete. There is no committed delivery date.

## v1.0.0 — Studio verification control

| Feature | Notes | Progress |
| --- | --- | --- |
| Truthful native local overview | F-01; Real Studio source records correlate to native rows without writes or fabricated identity. | F-01: 3/3 slices; acceptance: pending; Real Studio source records correlate to native rows without writes or fabricated identity. |
| Every pool, queue and attached device | F-02; Actual numbered/reserved pools, separate merge/resource queues and Studio iPad claims match their authoritative sources. | F-02: 2/2 slices; acceptance: pending; Actual numbered/reserved pools, separate merge/resource queues and Studio iPad claims match their authoritative sources. |
| Persistent service and trusted workers | F-03; Signed close/reopen and service permission lifecycle; real pinned pairing/revocation and truthful worker readiness. | F-03: 8/8 slices; remaining: Send the Studio's readiness requirements to a paired Worker so its card can read ready; needs a real product's environment, first available at the S-12 pilot; acceptance: pending; Signed close/reopen and service permission lifecycle; real pinned pairing/revocation and truthful worker readiness. |
| Exact products and unit partition dispatch | F-04; Matching artifact/environment on Studio and MacBook, no remote build, one real unit partition and competing one-slot requests. | F-04: 2/3 slices; open: S-12; acceptance: pending; Matching artifact/environment on Studio and MacBook, no remote build, one real unit partition and competing one-slot requests. |
| Studio-only whole-gate authority | F-05; Complete actual local+remote gate, deliberate test failure retained, exact candidate proof and normal queue remote landing proof. | F-05: 1/2 slices; open: S-12; acceptance: pending; Complete actual local+remote gate, deliberate test failure retained, exact candidate proof and normal queue remote landing proof. |
| Fenced recovery and safe draining | F-06; Real disconnect/sleep/restarts and duplicate/late messages reject old authority; uncertain cleanup retains unavailable claims. | F-06: 1/1 slices; acceptance: pending; Real disconnect/sleep/restarts and duplicate/late messages reject old authority; uncertain cleanup retains unavailable claims. |
| Simulator UI after accepted unit execution | F-07; Accepted real unit and full gate precede UI opt-in; real Worker-local UI admission preserves pointer/device ownership. | F-07: 0/1 slices; open: S-14; acceptance: pending; Accepted real unit and full gate precede UI opt-in; real Worker-local UI admission preserves pointer/device ownership. |
| Fresh live state across machines | F-08; Real source changes reach native render normally within 15 seconds and within 60; stale at 30/unavailable at 60 retain last data. | F-08: 1/1 slices; acceptance: pending; Real source changes reach native render normally within 15 seconds and within 60; stale at 30/unavailable at 60 retain last data. |
| Queue-to-proof inspection | F-09; Actual candidate journey preserves every batch member, stage, attempt and safe evidence link without double counting. | F-09: 0/1 slices; open: S-16; acceptance: pending; Actual candidate journey preserves every batch member, stage, attempt and safe evidence link without double counting. |
| Reviewed native interface | F-10; Labelled native state/size/light-dark captures inspected/refined; keyboard, VoiceOver, text size, contrast, Reduce Motion and five locales checked; Greg explicitly approves first look. | F-10: 0/1 slices; open: S-17; acceptance: pending; Labelled native state/size/light-dark captures inspected/refined; keyboard, VoiceOver, text size, contrast, Reduce Motion and five locales checked; Greg explicitly approves first look. |
| Signed real-host rollout and local fallback | F-11; Two-host signed lifecycle, permission revocation, drain/disable, accepted unit/UI gate and all adapter landing proof; separate quiet comparison evidence without a prior speedup claim. | F-11: 0/1 slices; open: S-18; acceptance: pending; Two-host signed lifecycle, permission revocation, drain/disable, accepted unit/UI gate and all adapter landing proof; separate quiet comparison evidence without a prior speedup claim. |
| Utilisation as the picture | F-12; D-07 items 1, 2, 3, 5, 6, 7 and 20. Pools drawn as rows of slot tiles in slot order, one headline figure, waiting work behind its pool, waste marked and a full pool closed. | F-12: 6/7 slices; open: S-34; acceptance: pending; Greg's own look at the running window and its dark captures with one slot free, every slot held and work waiting; he says the pools read as the picture he asked for. |
| ~~Utilisation history~~ | F-13; D-07 item 4. A 24-hour strip per slot with hours at full, peak and idle slot-minutes, from hold intervals the service retains and keeps across a restart (D-12). | F-13: 4/4 slices; acceptance: accepted; 2026-12-11 agent sign-off (per Greg's ruling waiving human visual sign-off): S-51, S-52, S-53 and S-74 landed and verified by unit tests, history replays, restart persistence and headless captures. |
| ~~Machines and devices as tracks~~ | F-14; D-07 items 8 and 19. The Studio, each linked Worker and the devices under their host as tracks with block sections; a device is a glyph that is lit, locked or dimmed. | F-14: 3/3 slices; acceptance: accepted; 2026-12-11 agent sign-off (per Greg's ruling waiving human visual sign-off): S-48, S-49 and S-50 landed and verified by unit tests and dark/light headless captures across Studio, Worker and device tracks. |
| ~~Menu-bar meter~~ | F-15; D-07 item 9. The numbered build slots as segments in the menu bar with the window shut. | F-15: 1/1 slices; acceptance: accepted; 2026-12-11 agent sign-off (per Greg's ruling waiving human visual sign-off): S-54 landed and verified by unit tests and headless menu-bar meter captures. |
| ~~Dark-first palette, type and appearance~~ | F-16; D-07 items 10, 11, 12, 35, 36 and 37. Named colours with dark and light values, the brand yellow on near-black, a four-style type scale, one surface with hairlines, an appearance setting defaulting to Dark, and captures in either appearance. | F-16: 7/7 slices; acceptance: accepted; 2026-12-11 agent sign-off (per Greg's ruling waiving human visual sign-off): S-24, S-26 and S-36 to S-40 landed and verified by unit tests and dark/light headless captures. |
| ~~Quiet chrome~~ | F-17; D-07 items 13, 14, 15, 16 and 31. Disclaimers behind an info control, the header in the toolbar, one failed source shown small, queue-wide facts said once, ages only when stale. | F-17: 5/5 slices; acceptance: accepted; 2026-12-11 agent sign-off (per Greg's ruling waiving human visual sign-off): S-41 to S-45 landed and verified by unit tests and headless captures. |
| Legible work | F-18; D-07 items 17, 18 and 32. States that need him coloured apart from queued, lease labels read as project, slice and kind, and slot names read as what they mean with the raw identifier reachable. | F-18: 2/3 slices; open: S-72; acceptance: pending; Greg's own look at real labels, queue states and slot names on the Studio; he confirms each reads as what it means. |
| Motion | F-19; D-07 items 21 to 27. Fill and drain, a ticket travelling into its slot, rolling counts and ticking times, breathing and gradual staleness, crossfades and moving status symbols; captures stay a still final frame. Reduce Motion is not honoured (D-08). | F-19: 6/10 slices; open: S-56, S-60, S-61, S-62; acceptance: pending; Greg's own look at the motion on glass on the Studio; frame strips reviewed by an agent are not his approval. |
| Direct interaction | F-20; D-07 items 28, 29, 30 and 33. Hover for the whole label, select a slot for its job, a read-only menu, one window, a resizable window with a compact always-on-top mode, and the keyboard. | F-20: 2/10 slices; open: S-64, S-65, S-66, S-67, S-68, S-69, S-70, S-71; acceptance: pending; Greg's own use of the window on the Studio; hover, select, the menu, resize, compact on top and the keyboard. |
| Attention | F-21; D-07 item 34. One notification for a slot held by a process that is gone and one for a branch that needs him; nothing is cleared or acted on. | F-21: 0/1 slices; open: S-73; acceptance: pending; Greg receives a real notification on the Studio for a slot held by a gone process and for a branch that needs him, after granting permission himself. |

F-12 to F-21 are the interface features added on 2026-12-08 from the list of 38 improvements Greg
accepted that day ([D-07](DECISIONS.md), [D-08](DECISIONS.md)). Item numbers are that list's.

Observation is independently useful and lands before remote opt-in. Contracts land before
consumers; runtime acceptance follows local endpoint construction. Separate documented
acceptance keeps construction, gate proof, remote landing and Greg's review distinct.

## Deliberately not doing

No release, submission, upload, queue migration, cloud scheduler, remote compilation,
remote physical-device execution, remote macOS pointer automation or mobile viewer.
