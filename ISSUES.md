# Signalbox Control — Issues

Open defects (`B-NN`) and housekeeping (`H-NN`) only. IDs are local, permanent and never
reused. Planned work lives in ROADMAP.md; standards violations in FIX-BACKLOG.md;
choices in DECISIONS.md. A recurring cross-repo defect is a standards promotion candidate.
P1 blocks delivery/loses data; P2 affects correctness/reproducibility; P3 is hygiene.
Evidence cells say how each item was found; an item found by reading source says so.

## Bugs

| ID | Sev | Evidence and next action |
|---|---|---|
| B-01 | P2 | A gate that was part-way through when Control restarted cannot be finished by the restarted Control from the results it kept, so the whole run would have to start again. Found by reading source on 2026-12-08, not by a failing test: the Core completeness check at `d56f1ca` (`Sources/SignalboxCore/Completeness.swift` lines 41 and 53) requires every partition's current attempt to carry the same run as the gate request, and a run includes the controller epoch (restart counter); Core also refuses to re-assign a partition that already succeeded (`retryNotAllowed`). After the S-13 restart the kept successes carry the old epoch and new attempts the new one. Next action: write a Control test that restarts mid-gate, keeps one success, finishes the rest and asks for completeness; if it refuses, this needs a ruling in signalbox-core on whether completeness accepts kept results from an earlier epoch of the same machine and run ID. Nothing in Control reaches this yet because no service run owns a dispatcher across a restart. |
| B-02 | P3 | A Studio-run partition that ended without its cleanup being confirmed is still labelled as holding no Studio simulator place, which claims more than is known. Found by reading source on 2026-12-08: `holdsStudioSimulator` in `Services/ControlService/PartitionDispatch.swift` returns false for any attempt that is no longer active, and `Apps/Control/PartitionRows.swift` then shows `partition.noHold`; the recovery account added in S-13 shows the same attempt's claim as unavailable. Next action: give the partition row a third wording for an ended attempt with unconfirmed cleanup, in five languages, with a render test. |

## Housekeeping

| ID | Sev | Evidence and next action |
|---|---|---|
