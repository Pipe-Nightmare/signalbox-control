# CONTROL-COORDINATION

Pending and landed lists below record the state at the layout change. Consult the live slice and issue records for current status.

## Native Studio monitoring stream

| Lane | Queue in order | Initial readiness |
|---|---|---|
| CONTROL-COORDINATION | S-84 | Waits on S-83 |

## [Unit pilot handoff](../INTEGRATION.md#unit-pilot-handoff)

Start S-92 on the existing readiness protocol. Take S-93 after Core S-09 and S-10
and Control S-92, then S-95 after
Core S-12 and Control S-94. Hand off the Core pin and service composition to
CONTROL-INTEGRATION inside each item. S-98 can overlap the S-92 or S-93 leaves
only outside those exclusive handoffs and with disjoint paths.
