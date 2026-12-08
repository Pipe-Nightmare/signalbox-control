# Signalbox Control documentation

A native macOS dashboard for your verification fleet.

## Start here

| Guide | What it covers |
| --- | --- |
| [Brand artwork](brand/README.md) | Approved light and dark logo masters. |
| [Development guide](DEVELOPMENT.md) | Setup requirements, commands and current implementation. |
| [Native foundation](NATIVE-FOUNDATION.md) | Fixture previews, test seams and headless captures. |
| [Integration map](INTEGRATION.md) | Component ownership and dependencies. |
| [Acceptance](ACCEPTANCE.md) | Real-host checks still pending, and the revisions they must be run against. |
| [Contributing](CONTRIBUTING.md) | Reports, focused changes and verification evidence. |
| [Security](SECURITY.md) | Private vulnerability reporting. |

The complete system design lives in [Signalbox Core’s architecture](https://github.com/Pipe-Nightmare/signalbox-core/blob/master/docs/ARCHITECTURE.md).

## Plans and project records

[Specification](../SPEC.md) · [Roadmap](../ROADMAP.md) · [Slices](../SLICES.md) ·
[Feature coverage](../ROADMAP-LINKS.md) · [Lane ownership](../LANES.md) ·
[Decisions](../DECISIONS.md) · [Known issues](../ISSUES.md) ·
[Standards backlog](../FIX-BACKLOG.md) · [Agent instructions](../CLAUDE.md)

Implementation, automated checks, real-host evidence and human acceptance are recorded
separately. The current development preview is not a released, accepted two-Mac system.

## The Signalbox family

- [Core](https://github.com/Pipe-Nightmare/signalbox-core) — shared contracts and pure state.
- [Control](https://github.com/Pipe-Nightmare/signalbox-control) — the native controller and dashboard.
- [Worker](https://github.com/Pipe-Nightmare/signalbox-worker) — the native worker menu and background service.
