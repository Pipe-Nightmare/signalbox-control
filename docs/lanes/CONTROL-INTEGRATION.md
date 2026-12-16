# CONTROL-INTEGRATION

## Studio board redesign

[S-115](../slices/v1.1.1/S-115.md) → [S-116](../slices/v1.1.1/S-116.md) → [S-127](../slices/v1.1.1/S-127.md) → [S-128](../slices/v1.1.1/S-128.md) → [S-129](../slices/v1.1.1/S-129.md) → [S-130](../slices/v1.1.1/S-130.md) → [S-132](../slices/v1.1.1/S-132.md) → [S-133](../slices/v1.1.1/S-133.md)

Reserve the window, launcher and shared publication changes. Take the viewer additions in sequence and review the full native matrix last. Follow the [shared handoffs](../../LANES.md#studio-board-redesign).

## Earlier streams

Pending and landed lists below record the state at the layout change. Consult the live slice and issue records for current status.

Own S-108, S-113, S-110, S-111, S-12 and S-112. Serialize installation, pilot and viewer evidence. S-83 retains its active service changes until landed.

## Native Studio monitoring stream

| Lane | Queue in order | Initial readiness |
|---|---|---|
| CONTROL-INTEGRATION | S-83, S-85, S-86, S-91 | S-83 ready; S-85 waits on S-84; S-86 waits on S-85; S-91 waits on S-86/S-90 and needs the authorized signed three-device setup |

## [Unit pilot handoff](../INTEGRATION.md#unit-pilot-handoff)

S-98 can start with the landed opt-in policy. S-94 joins it to S-93. After S-95,
take S-96 when the Studio verifier intake has landed and S-97 independently of that
external change. Both are required for the exclusive S-12 pilot. Take temporary
ownership of the coordination files named in each brief during these service changes.

## Agent observations

Reserve project membership for each item and the Core revision window for S-105. S-106 joins S-104 and S-105 after the native monitor dependencies in its row. S-107 waits on pilot proof and [actual Worker S-40 through S-42](../INTEGRATION.md#agent-observation-handoff). Own the monitor and final evidence serially. No extra pilot.
