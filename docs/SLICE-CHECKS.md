# Control slice handoff

During the previous GitHub check, draft from local origin/master in an owned checkout.
Use a fresh output path under the run directory. For a single, pass just its ID.

```sh
preview() {
  python3 ~/.claude/scripts/slice-handoff.py preview --repo "$PWD" --version v1.1.2 \
    S-135 S-136 --previous-receipt "$RECEIPT" "$@"
}
preview > "$RUN/viewer-draft.json"
# Only after verified merge and git fetch origin
preview --recheck "$RUN/viewer-draft.json" > "$RUN/viewer-current.json"
```

Read the result and full records. Resolve every pending external dependency.
A draft reserves nothing. Recheck [eligibility and reservations](../LANES.md#ordered-visibility-pairs).
Give the worker the base, IDs, scope, exact members to inspect, selectors, fixture paths,
acceptance plan per ID, evidence directory and one relevant prior finding. For example,
check MonitorMachinesSection.shown against an interrupted session as well as an older peer.
Batch targeted reads and keep full logs in files. Send only relevant failures and paths.

## Checks per item

1. Before edits, measure the exact parent (first checkpoint for the second item).
   Match toolchain, dependency pins, platform, destination, configuration, suite list
   and fixture inputs before reusing any baseline. Remeasure on mismatch. For example,
   for the viewer refusal run this before and after in the corresponding clean source trees.

   ```sh
   ~/.claude/scripts/verify-app.sh --repo "$PWD" --platform macos --scheme SignalboxControl \
     --skip-package --coverage --only SignalboxControlTests/MonitorRecoveryTests \
     --only SignalboxControlTests/MonitorConnectionTests
   xcrun xccov view --report --json "$RESULT" > "$OUT/coverage.json"
   ```

   Set RESULT to that passing run’s new xcresult and OUT to a fresh evidence directory.
   Check nonzero passing cases for every selector. Compare covered and executable lines
   for each touched unit. Report missing evidence as unknown. Use each record’s Tests
   for the actual selectors, including separate iPad coverage where applicable.
2. Follow [capture and lease rules](../CLAUDE.md#verification-and-demonstration).
   Preview with `scripts/check-board.sh --plan layout MonitorRecoveryTests MonitorConnectionTests`
   for refusal, then run the exact Demonstrate command without --plan. Use each next
   record’s own profile and extras. The script captures its tested product. Use
   `scripts/run-control.sh --built` for extra Mac fixtures only with that unchanged
   product and arena. Follow the [review matrix](../SPEC.md#review-matrix) and
   [iPad examples](STUDIO-BOARD.md) separately. Compare summaries and small sheets
   first, decode and inspect every required image locally and retain originals.
   Keep simulator, device, real-window and fixture proof distinct.

## Receipt

Return one short receipt with a row per ID giving base → checkpoint, changed members,
test counts, coverage delta, demonstrations, issue evidence, limits and evidence links.
Append shared final rechecks, gate results, pull request, fetched merge proof and any
pending acceptance once. Preserve retries and repairs.

Record dispatch, opening and merge times, calls and token totals by category (uncached
input, cache reads, cache writes and output) when available. Deduplicate by message ID.
Count coordinator, worker and repair effort once. Keep shared waits once. Compare
total tokens and dispatch-to-merge elapsed time divided by accepted slices with similar
single assignments on the same client and counting basis. Keep missing data unknown.
Record the comparison and expansion decision in the run ledger before another pair.
