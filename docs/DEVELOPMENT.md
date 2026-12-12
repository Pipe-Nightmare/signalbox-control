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

## GitHub CI

The required `test` check runs on pull requests. Documentation-only changes use a Linux
check, while code and test fixtures use the full gate. Merging to `master` no longer starts
another run.

If two pull requests touch the same code or behaviour and one lands before the other has
tested against it, update the second pull request from `master` and wait for its new
`test` result before merging it. If both have already landed, run the full gate on their
combined tree. From this repository, run:

```sh
gh workflow run ci.yml --ref master
```

Open the dispatched CI run in Actions and check that its commit contains both changes
and that `test on demand` passes.

## Repository hosting

GitHub under [Pipe Nightmare](https://github.com/Pipe-Nightmare) is the authoritative
source for Signalbox Core, Control and Worker. The earlier private GitLab repositories
are retained as migration recovery copies. This is a development preview; publication
does not establish live integration, real-host acceptance or release readiness.
