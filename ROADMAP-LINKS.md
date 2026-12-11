# Signalbox Control — Roadmap links

Stable feature IDs map complete planned construction; all acceptance remains pending.

```json
{
  "version": 1,
  "features": [
    {
      "id": "F-01",
      "milestone": "v1.0.0 \u2014 Studio verification control",
      "title": "Truthful native local overview",
      "slices": [
        "S-01",
        "S-02",
        "S-03"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "Real Studio source records correlate to native rows without writes or fabricated identity."
      }
    },
    {
      "id": "F-02",
      "milestone": "v1.0.0 \u2014 Studio verification control",
      "title": "Every pool, queue and attached device",
      "slices": [
        "S-04",
        "S-05"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "Actual numbered/reserved pools, separate merge/resource queues and Studio iPad claims match their authoritative sources."
      }
    },
    {
      "id": "F-03",
      "milestone": "v1.0.0 \u2014 Studio verification control",
      "title": "Persistent service and trusted workers",
      "slices": [
        "S-06",
        "S-07",
        "S-08",
        "S-19",
        "S-20",
        "S-21",
        "S-22",
        "S-23"
      ],
      "remaining": [
        "Send the Studio's readiness requirements to a paired Worker so its card can read ready; needs a real product's environment, first available at the S-12 pilot"
      ],
      "acceptance": {
        "state": "pending",
        "evidence": "Signed close/reopen and service permission lifecycle; real pinned pairing/revocation and truthful worker readiness."
      }
    },
    {
      "id": "F-04",
      "milestone": "v1.0.0 \u2014 Studio verification control",
      "title": "Exact products and unit partition dispatch",
      "slices": [
        "S-09",
        "S-10",
        "S-12"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "Matching artifact/environment on Studio and MacBook, no remote build, one real unit partition and competing one-slot requests."
      }
    },
    {
      "id": "F-05",
      "milestone": "v1.0.0 \u2014 Studio verification control",
      "title": "Studio-only whole-gate authority",
      "slices": [
        "S-11",
        "S-12"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "Complete actual local+remote gate, deliberate test failure retained, exact candidate proof and normal queue remote landing proof."
      }
    },
    {
      "id": "F-06",
      "milestone": "v1.0.0 \u2014 Studio verification control",
      "title": "Fenced recovery and safe draining",
      "slices": [
        "S-13"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "Real disconnect/sleep/restarts and duplicate/late messages reject old authority; uncertain cleanup retains unavailable claims."
      }
    },
    {
      "id": "F-07",
      "milestone": "v1.0.0 \u2014 Studio verification control",
      "title": "Simulator UI after accepted unit execution",
      "slices": [
        "S-14"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "Accepted real unit and full gate precede UI opt-in; real Worker-local UI admission preserves pointer/device ownership."
      }
    },
    {
      "id": "F-08",
      "milestone": "v1.0.0 \u2014 Studio verification control",
      "title": "Fresh live state across machines",
      "slices": [
        "S-15"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "Real source changes reach native render normally within 15 seconds and within 60; stale at 30/unavailable at 60 retain last data."
      }
    },
    {
      "id": "F-09",
      "milestone": "v1.0.0 \u2014 Studio verification control",
      "title": "Queue-to-proof inspection",
      "slices": [
        "S-16"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "Actual candidate journey preserves every batch member, stage, attempt and safe evidence link without double counting."
      }
    },
    {
      "id": "F-10",
      "milestone": "v1.0.0 \u2014 Studio verification control",
      "title": "Reviewed native interface",
      "slices": [
        "S-17"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "Labelled native state/size/light-dark captures inspected/refined; keyboard, VoiceOver, text size, contrast, Reduce Motion and five locales checked; Greg explicitly approves first look."
      }
    },
    {
      "id": "F-11",
      "milestone": "v1.0.0 \u2014 Studio verification control",
      "title": "Signed real-host rollout and local fallback",
      "slices": [
        "S-18"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "Two-host signed lifecycle, permission revocation, drain/disable, accepted unit/UI gate and all adapter landing proof; separate quiet comparison evidence without a prior speedup claim."
      }
    },
    {
      "id": "F-12",
      "milestone": "v1.0.0 \u2014 Studio verification control",
      "title": "Utilisation as the picture",
      "slices": [
        "S-25",
        "S-27",
        "S-28",
        "S-32",
        "S-33",
        "S-34",
        "S-35"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "Greg's own look at the running window and its dark captures with one slot free, every slot held and work waiting; he says the pools read as the picture he asked for."
      }
    },
    {
      "id": "F-13",
      "milestone": "v1.0.0 \u2014 Studio verification control",
      "title": "Utilisation history",
      "slices": [
        "S-51",
        "S-52",
        "S-53",
        "S-74"
      ],
      "remaining": [],
      "acceptance": {
        "state": "accepted",
        "evidence": "2026-12-11 agent sign-off (per Greg's ruling waiving human visual sign-off): S-51, S-52, S-53 and S-74 landed and verified by unit tests, history replays, restart persistence and headless captures."
      }
    },
    {
      "id": "F-14",
      "milestone": "v1.0.0 \u2014 Studio verification control",
      "title": "Machines and devices as tracks",
      "slices": [
        "S-48",
        "S-49",
        "S-50"
      ],
      "remaining": [],
      "acceptance": {
        "state": "accepted",
        "evidence": "2026-12-11 agent sign-off (per Greg's ruling waiving human visual sign-off): S-48, S-49 and S-50 landed and verified by unit tests and dark/light headless captures across Studio, Worker and device tracks."
      }
    },
    {
      "id": "F-15",
      "milestone": "v1.0.0 \u2014 Studio verification control",
      "title": "Menu-bar meter",
      "slices": [
        "S-54"
      ],
      "remaining": [],
      "acceptance": {
        "state": "accepted",
        "evidence": "2026-12-11 agent sign-off (per Greg's ruling waiving human visual sign-off): S-54 landed and verified by unit tests and headless menu-bar meter captures."
      }
    },
    {
      "id": "F-16",
      "milestone": "v1.0.0 \u2014 Studio verification control",
      "title": "Dark-first palette, type and appearance",
      "slices": [
        "S-24",
        "S-26",
        "S-36",
        "S-37",
        "S-38",
        "S-39",
        "S-40"
      ],
      "remaining": [],
      "acceptance": {
        "state": "accepted",
        "evidence": "2026-12-11 agent sign-off (per Greg's ruling waiving human visual sign-off): S-24, S-26 and S-36 to S-40 landed and verified by unit tests and dark/light headless captures."
      }
    },
    {
      "id": "F-17",
      "milestone": "v1.0.0 \u2014 Studio verification control",
      "title": "Quiet chrome",
      "slices": [
        "S-41",
        "S-42",
        "S-43",
        "S-44",
        "S-45"
      ],
      "remaining": [],
      "acceptance": {
        "state": "accepted",
        "evidence": "2026-12-11 agent sign-off (per Greg's ruling waiving human visual sign-off): S-41 to S-45 landed and verified by unit tests and headless captures."
      }
    },
    {
      "id": "F-18",
      "milestone": "v1.0.0 \u2014 Studio verification control",
      "title": "Legible work",
      "slices": [
        "S-46",
        "S-47",
        "S-72"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "Greg's own look at real labels, queue states and slot names on the Studio; he confirms each reads as what it means."
      }
    },
    {
      "id": "F-19",
      "milestone": "v1.0.0 \u2014 Studio verification control",
      "title": "Motion",
      "slices": [
        "S-29",
        "S-30",
        "S-55",
        "S-56",
        "S-57",
        "S-58",
        "S-59",
        "S-60",
        "S-61",
        "S-62"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "Greg's own look at the motion on glass on the Studio; frame strips reviewed by an agent are not his approval."
      }
    },
    {
      "id": "F-20",
      "milestone": "v1.0.0 \u2014 Studio verification control",
      "title": "Direct interaction",
      "slices": [
        "S-31",
        "S-63",
        "S-64",
        "S-65",
        "S-66",
        "S-67",
        "S-68",
        "S-69",
        "S-70",
        "S-71"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "Greg's own use of the window on the Studio; hover, select, the menu, resize, compact on top and the keyboard."
      }
    },
    {
      "id": "F-21",
      "milestone": "v1.0.0 \u2014 Studio verification control",
      "title": "Attention",
      "slices": [
        "S-73"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "Greg receives a real notification on the Studio for a slot held by a gone process and for a branch that needs him, after granting permission himself."
      }
    }
  ],
  "slice_only": {}
}
```
