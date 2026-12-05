# Signalbox Control

A native Mac Studio dashboard shows where verification work is running or waiting while
existing queue runners retain control of what lands.

**Planning only.** No app, service, executable, build, installation or remote execution
exists in this repository yet. All v1.0.0 construction and acceptance is pending.

- [Specification](SPEC.md), [roadmap](ROADMAP.md), [slices](SLICES.md) and [feature coverage](ROADMAP-LINKS.md).
- [Canonical system architecture](https://gitlab.com/tools5921030/signalbox/signalbox-core/-/blob/master/docs/ARCHITECTURE.md) in Signalbox Core.
- [Cross-repository integration](docs/INTEGRATION.md), [agent instructions](CLAUDE.md),
  [issues](ISSUES.md), [standards backlog](FIX-BACKLOG.md) and [direction](DECISIONS.md).

This private internal tool is registered under `tool_repos`. Signalbox Core owns shared
contracts; Signalbox Worker owns each remote Mac's menu app and supervisor. Control owns
the Studio window, persistent per-user service, pairing and partition coordination.
`claude-config` retains lease, queue observation and authoritative verifier integration.
There is no App Store, Firebase, IAP, marketing or release enrollment.
