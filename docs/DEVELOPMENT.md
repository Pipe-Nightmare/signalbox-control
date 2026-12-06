# Developing Signalbox Control

## Working with this checkout

The supported baseline is macOS 14 or later. Core uses the Swift 6.0 package toolchain;
the native apps require Xcode and their configured signing environment.
The current launchers also depend on the maintainer’s private `~/.claude/scripts` build
and verification tools. Those tools are not bundled here, so a fresh public clone does
not yet provide a standalone build-and-test setup. Read the linked component guide
before running a command; fixture previews do not establish real-host acceptance.

[Documentation index](README.md) · [Contributing](CONTRIBUTING.md)

## Component guide

A native Mac Studio dashboard shows where verification work is running or waiting while
existing queue runners retain control of what lands.

The native fixture preview distinguishes an active job, idle and unavailable observation.
Run `test/run.sh` for the canonical native gate. See [native foundation](NATIVE-FOUNDATION.md)
for isolated headless captures. Live observation, services, remote execution and real-host
acceptance remain pending; fixture captures do not establish visual approval.

- [Specification](../SPEC.md), [roadmap](../ROADMAP.md), [slices](../SLICES.md) and [feature coverage](../ROADMAP-LINKS.md).
- [Canonical system architecture](https://github.com/Pipe-Nightmare/signalbox-core/blob/master/docs/ARCHITECTURE.md) in Signalbox Core.
- [Cross-repository integration](INTEGRATION.md), [agent instructions](../CLAUDE.md),
  [issues](../ISSUES.md), [standards backlog](../FIX-BACKLOG.md) and [direction](../DECISIONS.md).

This public development project is registered under `tool_repos`. Signalbox Core owns shared
contracts; Signalbox Worker owns each remote Mac's menu app and supervisor. Control owns
the Studio window, persistent per-user service, pairing and partition coordination.
`claude-config` retains lease, queue observation and authoritative verifier integration.
There is no App Store, Firebase, IAP, marketing or release enrollment.

## Repository hosting

GitHub under [Pipe Nightmare](https://github.com/Pipe-Nightmare) is the authoritative
source for Signalbox Core, Control and Worker. The earlier private GitLab repositories
are retained as migration recovery copies. This is a development preview; publication
does not establish live integration, real-host acceptance or release readiness.
