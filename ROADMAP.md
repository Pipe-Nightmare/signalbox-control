---
roadmap:
  updated: 2026-12-08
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
| Every pool, queue and attached device | F-02; Actual numbered/reserved pools, separate merge/resource queues and Studio iPad claims match their authoritative sources. | F-02: 0/2 slices; open: S-04, S-05; acceptance: pending; Actual numbered/reserved pools, separate merge/resource queues and Studio iPad claims match their authoritative sources. |
| Persistent service and trusted workers | F-03; Signed close/reopen and service permission lifecycle; real pinned pairing/revocation and truthful worker readiness. | F-03: 3/8 slices; open: S-19, S-20, S-21, S-22, S-23; remaining: Send the Studio's readiness requirements to a paired Worker so its card can read ready; needs a real product's environment, first available at the S-12 pilot; acceptance: pending; Signed close/reopen and service permission lifecycle; real pinned pairing/revocation and truthful worker readiness. |
| Exact products and unit partition dispatch | F-04; Matching artifact/environment on Studio and MacBook, no remote build, one real unit partition and competing one-slot requests. | F-04: 2/3 slices; open: S-12; acceptance: pending; Matching artifact/environment on Studio and MacBook, no remote build, one real unit partition and competing one-slot requests. |
| Studio-only whole-gate authority | F-05; Complete actual local+remote gate, deliberate test failure retained, exact candidate proof and normal queue remote landing proof. | F-05: 1/2 slices; open: S-12; acceptance: pending; Complete actual local+remote gate, deliberate test failure retained, exact candidate proof and normal queue remote landing proof. |
| Fenced recovery and safe draining | F-06; Real disconnect/sleep/restarts and duplicate/late messages reject old authority; uncertain cleanup retains unavailable claims. | F-06: 1/1 slices; acceptance: pending; Real disconnect/sleep/restarts and duplicate/late messages reject old authority; uncertain cleanup retains unavailable claims. |
| Simulator UI after accepted unit execution | F-07; Accepted real unit and full gate precede UI opt-in; real Worker-local UI admission preserves pointer/device ownership. | F-07: 0/1 slices; open: S-14; acceptance: pending; Accepted real unit and full gate precede UI opt-in; real Worker-local UI admission preserves pointer/device ownership. |
| Fresh live state across machines | F-08; Real source changes reach native render normally within 15 seconds and within 60; stale at 30/unavailable at 60 retain last data. | F-08: 0/1 slices; open: S-15; acceptance: pending; Real source changes reach native render normally within 15 seconds and within 60; stale at 30/unavailable at 60 retain last data. |
| Queue-to-proof inspection | F-09; Actual candidate journey preserves every batch member, stage, attempt and safe evidence link without double counting. | F-09: 0/1 slices; open: S-16; acceptance: pending; Actual candidate journey preserves every batch member, stage, attempt and safe evidence link without double counting. |
| Reviewed native interface | F-10; Labelled native state/size/light-dark captures inspected/refined; keyboard, VoiceOver, text size, contrast, Reduce Motion and five locales checked; Greg explicitly approves first look. | F-10: 0/1 slices; open: S-17; acceptance: pending; Labelled native state/size/light-dark captures inspected/refined; keyboard, VoiceOver, text size, contrast, Reduce Motion and five locales checked; Greg explicitly approves first look. |
| Signed real-host rollout and local fallback | F-11; Two-host signed lifecycle, permission revocation, drain/disable, accepted unit/UI gate and all adapter landing proof; separate quiet comparison evidence without a prior speedup claim. | F-11: 0/1 slices; open: S-18; acceptance: pending; Two-host signed lifecycle, permission revocation, drain/disable, accepted unit/UI gate and all adapter landing proof; separate quiet comparison evidence without a prior speedup claim. |

Observation is independently useful and lands before remote opt-in. Contracts land before
consumers; runtime acceptance follows local endpoint construction. Separate documented
acceptance keeps construction, gate proof, remote landing and Greg's review distinct.

## Deliberately not doing

No release, submission, upload, queue migration, cloud scheduler, remote compilation,
remote physical-device execution, remote macOS pointer automation or mobile viewer.
