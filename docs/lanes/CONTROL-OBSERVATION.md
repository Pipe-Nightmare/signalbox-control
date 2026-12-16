# CONTROL-OBSERVATION

## Studio board redesign

[S-118](../slices/v1.1.1/S-118.md) → [S-119](../slices/v1.1.1/S-119.md) → [S-120](../slices/v1.1.1/S-120.md) → [S-121](../slices/v1.1.1/S-121.md) → [S-123](../slices/v1.1.1/S-123.md)

Return the wait model to Integration for Compact, the history sweep to Presentation for By slot and the device branch to Coordination for inspection. Follow the [shared handoffs](../../LANES.md#studio-board-redesign).

## Earlier streams

Pending and landed lists below record the state at the layout change. Consult the live slice and issue records for current status.

## Native Studio monitoring stream

| Lane | Queue in order | Initial readiness |
|---|---|---|
| CONTROL-OBSERVATION | S-87, S-88 | Both wait on S-83; S-88 also waits on the landed Control runner projections listed in its row |

## Agent observations

S-99 starts with local resources, then S-100 correlates phases, S-101 diagnoses waits and S-103 attributes recorded costs. Join S-102 at S-104. Own the local projections and tests only. Reserve membership per the [integration rule](../../LANES.md#agent-observations).
