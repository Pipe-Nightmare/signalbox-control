# Signalbox Control

A native Mac Studio dashboard shows where verification work is running or waiting while
existing queue runners retain control of what lands.

The native fixture preview distinguishes an active job, idle and unavailable observation.
Run `test/run.sh` for the canonical native gate. See [native foundation](docs/NATIVE-FOUNDATION.md)
for isolated headless captures. Live observation, services, remote execution and real-host
acceptance remain pending; fixture captures do not establish visual approval.

- [Specification](SPEC.md), [roadmap](ROADMAP.md), [slices](SLICES.md) and [feature coverage](ROADMAP-LINKS.md).
- [Canonical system architecture](https://gitlab.com/tools5921030/signalbox/signalbox-core/-/blob/master/docs/ARCHITECTURE.md) in Signalbox Core.
- [Cross-repository integration](docs/INTEGRATION.md), [agent instructions](CLAUDE.md),
  [issues](ISSUES.md), [standards backlog](FIX-BACKLOG.md) and [direction](DECISIONS.md).

This private internal tool is registered under `tool_repos`. Signalbox Core owns shared
contracts; Signalbox Worker owns each remote Mac's menu app and supervisor. Control owns
the Studio window, persistent per-user service, pairing and partition coordination.
`claude-config` retains lease, queue observation and authoritative verifier integration.
There is no App Store, Firebase, IAP, marketing or release enrollment.
