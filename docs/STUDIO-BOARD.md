# Signalbox Control · Studio board

[Decision](decisions/D-52.md) · [Construction order](../LANES.md#studio-board-redesign) · [Slices](slices/v1.1.1/)

The first screen should answer three questions at a glance. How full is the Studio?
Where is each job running? What is waiting? This is the native reference for v1.1.1.
The sample below uses invented values. The interactive study’s scenario picker,
preview footer, simulated data and controls do not ship.

## Window

Use the continuous Poison Powder window treatment. The near-black surface
(`#111315`) runs behind the native Mac titlebar. Keep real traffic lights, dragging,
double-click zoom behaviour and window menus. No imitation controls, gear, Overview
title, four ticks, standing disclaimer or notes popover. Keep the appearance setting
in Settings. One yellow mark and Signalbox wordmark lead the header. Align the
selected Studio name, connection state and labelled Compact command at the trailing
edge. Keep actionable setup and failure notices. Name a failing source and its
last successful reading once at the affected section, including its spoken label.
Mute retained readings immediately on failure. Never show yesterday’s yellow as live.

At 1024 × 768 landscape with default text, use this order and proportion.

```text
Signalbox                                           Mac Studio   ● Live    Compact
──────────────────────────────────────────────────────────────────────────────────
6 / 6  Studio build slots                                              At capacity
┌───────────┐ ┌───────────┐ ┌───────────┐ ┌───────────┐ ┌───────────┐ ┌───────────┐
│01        ━│ │02        ━│ │03        ━│ │04        ━│ │05        ━│ │06        ━│
│North      │ │West       │ │East       │ │South      │ │Jetty      │ │Cove       │
│Unit tests │ │Build      │ │Gate       │ │Coverage   │ │Build      │ │UI tests   │
│04:32      │ │01:17      │ │08:46      │ │02:46      │ │00:38      │ │03:15      │
└───────────┘ └───────────┘ └───────────┘ └───────────┘ └───────────┘ └───────────┘
2 waiting    Harbour  1m 24s    Coast  38s
──────────────────────────────────────────────────────────────────────────────────
Studio activity             Average 47%   Peak 6/6   At capacity 33m   1h [6h] 24h   By slot
6                      ┌──┐                                      ┌──┐       ┌────
4         ┌───┐    ┌───┘  └──┐                 ┌──┐          ┌───┘  └───────┘
2   ┌─────┘   └────┘         └───┐         ┌───┘  └──────────┘
0 ──┘                            └──       ┘
  03:00        04:00        05:00        06:00        07:00        08:00       Now
─────────────────────────────────     ───────────────────────────────────────────
Other resources                       Machines & devices
Landing checks     ▰ ▱        1/2     Mac Studio    ▰ ▰ ▰ ▰ ▰ ▰      6 of 6 builds
UI builds          ▰          1/1       Studio iPad ━━━━━━━     Cove · UI    02:09
Interactive        ▰          1/1     MacBook       ━━━━━━━     North · Unit 03:41
Mac UI tests       ▰          1/1
Simulators         ▰▰▰▰▰▰     6/6
──────────────────────────────────────────────────────────────────────────────────
Merge queues                                                             1 running
East                 Testing                08:46            Slot 03     2 waiting ›
```

Use system type, tabular figures and fine `#303538` separators. Reference dimensions
in points are 22 side margins, 48 header height, 36 headline numeral, 17 section
headings, 15 project names, 13 secondary text. Six approximately 156 × 115 tiles
with 9-point gaps and 11-point corners span the board. Below the chart, divide the
width about 44/56 with a 26-point gap. Scale for text, safe areas and native controls.
Give extra space to tiles and the time axis on larger windows. Stack secondary
sections vertically at narrow widths. Vertical scrolling preserves access to overflow.

On Mac the View menu and the always visible Compact / Expand button operate the
same command by pointer or keyboard. Keep the reverse command reachable without
toolbar overflow. At 480 × 420 retain one slim row of six positions, occupancy, waits
and actionable alerts. Selection must expose detail even here. Float only on request.
Restore the prior size, position, minimum size and window level when leaving.
Preserve the menu-bar reading on close. Command-1, -2 and -3 reach places, queues
and inspection. Arrows navigate places, Return opens detail and Escape restores focus.

## Work

- The headline and At capacity refer solely to occupied numbered Studio slots over
  their discovered capacity. No reading means unavailable. A successful empty read
  can show free places. Never hardcode six. Wrap more places in order as needed.
- Use bright `#FFD400` with dark ink for confirmed occupancy and hollow charcoal
  for free. A number and state mark sit above project, activity and elapsed time.
  Use text and distinct symbols for unconfirmed holds, unknown and last known.
  A dubious hold still consumes capacity. Preserve full labels in detail and hover.
- Keep resource tickets on their own line in owner order. Summarize overflow and
  open the full list. Reserved pools have aligned independent counts with compact
  segmented meters. Select for places, waits and observed reasons. Retain waste marks.
- Keep merge queues full width at the bottom. Show runner, phase, observed elapsed,
  attached slot and waiting members. Open the batch or failure. Testing, test result,
  gate verdict and landing are separate facts. A branch never becomes a resource wait.
- Select by stable slot key. Put project, activity, duration, blocker and that slot’s
  history before technical detail. Identify a replacement holder and clear missing
  selections. Preserve applicable local copy and Finder actions. Use a sheet at
  landscape size and a side panel only if six places still fit at full size.

## History

Default to the six-hour Studio total. Switch among 1, 6 and 24 hours and between
Total and By slot without losing the selected instant. Use a yellow stepped count on
a common time axis, with subtle grid lines and a labelled count scale. Align numbered
lanes to this same axis. Pointer, touch, keyboard and spoken inspection reveal time,
observed state and coverage. Unknown time breaks the trace. Never join the ends of
a gap. Retain real interval boundaries across clock changes and restarts.

Use [D-23](decisions/D-23.md) and retained hold intervals. Clip at both ends and
split at each change. Count only spans with every retained numbered position observed.
Average is occupied slot-time divided by covered slot-time available. Peak is the
largest simultaneous occupied count with its cap. At capacity sums covered time with
every place occupied. Expose covered time and idle slot-minutes. Keep changed capacity
and partial coverage explicit. No export gives no graph, zero coverage gives no
percentage, known idle gives zero. Neither pixels nor the current count supply history.

## Machines

Show Studio first, then a dedicated track for every linked machine. Nest each physical
device once beneath its actual host. Use friendly names with stable short distinctions
for duplicates. Studio segments mirror numbered holds. A verified assignment gets
one solid activity line with work and observed duration where available. Its length
encodes neither progress nor capacity. A broken line preserves reported readiness
when use is unknown. A positive free state needs a current source for that fact.

| Evidence | What the row can say |
|---|---|
| Paired Worker assignment matched to machine, run, partition and generation | Show the observed phase and attributed project. Label assignment age separately from running time. Capacity, readiness, a past share or a receipt alone never proves current testing. |
| Current physical-device claim | Show the holder’s own label, kind and claim age where known. Keep lock, attachment, waiting and inventory age distinct. A claim alone cannot establish test progress. |
| Stale, absent or ambiguous association | Mark what is last known, omit unsupported work and duration, and explain the missing source on selection. |

Test a split job on two Macs, an independent tablet job, a ready Worker without a
job report and a disconnected Studio. None adds to local occupancy without a numbered
hold. Show setup trouble on the board. Selection opens provenance, trust detail,
events and raw local identifiers on the owner. Preserve pairing approval and recovery.

## Viewers

Use the same native sections on MacBook and iPad. Extend the existing authenticated
read-only snapshot with bounded optional summaries. Preserve the 256 KiB reply limit,
older peers, source ages, truncation and missing data. Use opaque keys. Withhold
identifiers, addresses, secrets, paths, commands and raw history records. No second
collector, agent stream, remote pairing action or local fallback. On refusal hide
cached data. A temporary loss may retain marked last-known observations.

Use touch-sized controls and ordinary native navigation on iPad. No Mac window
buttons. At narrow widths let a detail replace the board, then restore focus on return.
Share presentation where values agree. Keep native app targets and permissions separate.

## First board check

In an owned worktree run `scripts/check-board.sh history` for the chart, or
choose a row below. Append any additional Mac suite names from the brief.
Use `--plan` before the row name to print the selection without building.
Every row includes WindowLayout, SlotTile, Freshness, Motion, Fixture and
QueueProjection tests in the same scoped run.

| Row | Additional tests | Dark and light replays |
|---|---|---|
| layout | MachineTrack | Partial, full and unavailable pools |
| runners | RunnerObservation and MonitorQueue | Lockkeeper with mixed runners |
| history | HoldHistory and HistoryStrip | A day of recorded holds |
| devices | PhysicalDevice and MachineTrack | Mixed, blocked and no lease |
| selection | Selection and MenuBarMeter | Selected slot at three widths and the compact overview |

Use a dedicated arena throughout. Set `SIGNALBOX_ARENA` to its absolute path
if reusing one. The script prints a fresh evidence folder, exports failed test
attachments together on failure, and reuses the tested product for the replays
on success. Inspect the full images. The thumbnails only check decoding.
The brief's remaining demonstrations, platform checks and full gate still apply.

When measuring a moving element, find its actual parent in the same render
and check the spacing between them. For example, compare device rows against
the lowest visible tile. Retain independent assertions for required window
sizes, margins and tile widths. Attach the rendered image before the assertions.

## Review

Check idle, mixed, full, one free, long labels, blocked device, pending setup, failed
tests, stale source, unavailable observer, disconnect, recovery and selected states in
dark and light. Inspect 1024 × 768 landscape, 1100 × 760 selected, wide 1440 × 900,
640 × 600, compact 480 × 420 and narrow iPad at 375 points with accessibility3.
Check text scaling, en/es/de/fr/ja plurals, contrast, VoiceOver labels and keyboard
order. Compare admission, release and reconnect frames with stills and keep
[D-08](decisions/D-08.md). Review actual transitions separately when observed.

Each brief’s “No UI journey target” means the two shared schemes register hosted
Swift Testing suites only. Use the default test action with the brief’s classes.
For example, the header fixture compares the shipping toolbar values, native window
configuration and the independent card export. From an owned checkout on the
maintainer’s host, with an absolute evidence directory in `OUT`, examples are

```sh
~/.claude/scripts/verify-app.sh --repo "$PWD" --scheme SignalboxControl --platform macos --skip-package --only SignalboxControlTests/FixtureTests --only SignalboxControlTests/WindowLayoutTests
TEST_RUNNER_SIGNALBOX_PAD_CAPTURES="$OUT" ~/.claude/scripts/verify-app.sh --repo "$PWD" --scheme SignalboxControlPad --platform ios --skip-package --only SignalboxControlPadTests/PadDashboardTests
```

Use an iPad simulator for reference renders and the assigned physical iPad for
suitable scoped checks. Keep native gates and capture leases in [the repo instructions](../CLAUDE.md).
Use the [overview replay](../SLICES.md) with explicit snapshots. Decode and inspect
every image. Empty output can accompany a successful exit.

Keep fixture, real Mac window, iPad simulator and installed evidence distinct. A slim
export header cannot prove native chrome. Record missing evidence and link applicable
[S-91](slices/v1.1.0/S-91.md) receipts without reusing a different revision as proof.
Present one consolidated review. Greg’s visual approval of the design direction
does not certify the implementation. Construction closes by merge, with subsequent
findings recorded separately. Keep [B-15](issues/B-15.md) and parked S-17 independent.
