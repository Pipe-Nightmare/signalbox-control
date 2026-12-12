# Signalbox Control — Roadmap links

Stable feature IDs map complete planned construction and record acceptance state.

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
      "acceptance": {"state": "not-required"}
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
      "acceptance": {"state": "not-required"}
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
      "acceptance": {"state": "not-required"}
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
      "acceptance": {"state": "not-required"}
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
      "acceptance": {"state": "not-required"}
    },
    {
      "id": "F-06",
      "milestone": "v1.0.0 \u2014 Studio verification control",
      "title": "Fenced recovery and safe draining",
      "slices": [
        "S-13"
      ],
      "remaining": [],
      "acceptance": {"state": "not-required"}
    },
    {
      "id": "F-07",
      "milestone": "v1.0.0 \u2014 Studio verification control",
      "title": "Simulator UI after accepted unit execution",
      "slices": [
        "S-14"
      ],
      "remaining": [],
      "acceptance": {"state": "not-required"}
    },
    {
      "id": "F-08",
      "milestone": "v1.0.0 \u2014 Studio verification control",
      "title": "Fresh live state across machines",
      "slices": [
        "S-15"
      ],
      "remaining": [],
      "acceptance": {"state": "not-required"}
    },
    {
      "id": "F-09",
      "milestone": "v1.0.0 \u2014 Studio verification control",
      "title": "Queue-to-proof inspection",
      "slices": [
        "S-16"
      ],
      "remaining": [],
      "acceptance": {"state": "not-required"}
    },
    {
      "id": "F-10",
      "milestone": "v1.0.0 \u2014 Studio verification control",
      "title": "Reviewed native interface",
      "slices": [
        "S-17"
      ],
      "remaining": [],
      "acceptance": {"state": "not-required"}
    },
    {
      "id": "F-11",
      "milestone": "v1.0.0 \u2014 Studio verification control",
      "title": "Signed real-host rollout and local fallback",
      "slices": [
        "S-18"
      ],
      "remaining": [],
      "acceptance": {"state": "not-required"}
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
      "acceptance": {"state": "not-required"}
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
      "acceptance": {"state": "not-required"}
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
      "acceptance": {"state": "not-required"}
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
      "acceptance": {"state": "not-required"}
    },
    {
      "id": "F-21",
      "milestone": "v1.0.0 \u2014 Studio verification control",
      "title": "Attention",
      "slices": [
        "S-73"
      ],
      "remaining": [],
      "acceptance": {"state": "not-required"}
    },
    {
      "id": "F-22",
      "milestone": "v1.0.0 \u2014 Studio verification control",
      "title": "Lockkeeper status as the only merge-queue source",
      "slices": [
        "S-75",
        "S-76",
        "S-77"
      ],
      "remaining": [],
      "acceptance": {"state": "not-required"}
    },
    {
      "id": "F-23",
      "milestone": "v1.0.0 \u2014 Studio verification control",
      "title": "Runners drawn as they run",
      "slices": [
        "S-78",
        "S-79",
        "S-80",
        "S-81",
        "S-82"
      ],
      "remaining": [],
      "acceptance": {"state": "not-required"}
    },
    {
      "id": "F-24",
      "milestone": "v1.1.0 \u2014 Native Studio monitoring",
      "title": "Authenticated Studio connection",
      "slices": [
        "S-83",
        "S-84",
        "S-85"
      ],
      "remaining": [],
      "acceptance": {
        "state": "not-required"
      }
    },
    {
      "id": "F-25",
      "milestone": "v1.1.0 \u2014 Native Studio monitoring",
      "title": "MacBook dashboard and menu-bar meter",
      "slices": [
        "S-86",
        "S-87",
        "S-88"
      ],
      "remaining": [],
      "acceptance": {
        "state": "not-required"
      }
    },
    {
      "id": "F-26",
      "milestone": "v1.1.0 \u2014 Native Studio monitoring",
      "title": "Native iPad dashboard and inspection",
      "slices": [
        "S-89",
        "S-90"
      ],
      "remaining": [],
      "acceptance": {
        "state": "not-required"
      }
    },
    {
      "id": "F-27",
      "milestone": "v1.1.0 \u2014 Native Studio monitoring",
      "title": "Live Studio monitoring from both devices",
      "slices": [
        "S-91"
      ],
      "remaining": [],
      "acceptance": {
        "state": "not-required"
      }
    }
  ],
  "slice_only": {}
}
```
