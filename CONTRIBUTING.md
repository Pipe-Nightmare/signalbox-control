# Contributing to Signalbox Control

Thanks for looking. Signalbox Control is MIT licensed (see [LICENSE](LICENSE)); anything you
contribute is offered under the same licence.

## The short version

1. Fork the repository and branch from `master`.
2. Make your change, with tests for any behaviour it adds or changes.
3. Run `./test/run.sh` until it passes.
4. Open a pull request against `master`.

GitHub Actions runs the same `./test/run.sh` on every pull request. A first-time
contributor's run waits until the maintainer approves it.

## What you need

A Mac on macOS 14 or later with Xcode 27, the version CI builds with (Xcode 26 cannot type-check one test expression in time). `test/run.sh` builds with ad-hoc signing, so no Apple developer team is needed, and puts build output in `build/dd/`. Xcode fetches [signalbox-core](https://github.com/Pipe-Nightmare/signalbox-core) itself.

## How a change lands

You never need to push to `master` or run the maintainer's tooling. Once a pull
request is green and reviewed, the maintainer runs the full gate on their own machines
and lands it. The pull request then shows as merged, or is closed with a note naming
the commit it landed as.

`test/run.sh` tests the Mac app, then the iPad app on the newest available iPad simulator.
With no iPad simulator installed it only builds the iPad app, and says so.
Green CI means the tests passed on GitHub's macOS runner, and nothing more.
Seven tests run the maintainer's private observation script, so `test/run.sh` skips them
when that script is absent and names them.
Green CI cannot prove the persistent service, real Workers or devices, or how the
interface looks to the maintainer; those are checked on the maintainer's Macs.

## If you work with an AI agent

`AGENTS.md` and `CLAUDE.md` are written for the maintainer's own agents, and parts of
them describe machines you do not have. Ignore the build lease, `~/BuildDrive`,
`~/.claude/scripts/*` (including `verify-app.sh`) and the push-to-`master` landing
steps: `./test/run.sh` already does the right thing without them. The product rules in
those files still apply, as do `SPEC.md`, `SLICES.md`, `DECISIONS.md` and `docs/`.
Point your agent at this file first.

## Measuring the hosted compiler cache

The existing **CI** workflow on `master` seeds the cache after a successful manual
run (`gh workflow run ci.yml --ref master`). Use it once after rollout, then
after a toolchain or project change or an eviction if needed. The seed is limited
to 1 GiB. There is no automatic post-merge build. Pull requests only restore.
Xcode keys its compiler entries by input content. The outer key separates runner
architecture, compiler, SDK, project, package pins and build settings. No build
products, test results or credentials are in the cache.

Check the job summary for the restored key, compiler hits and misses, and elapsed
time from before restore through the test result. Compare similar successful
pull requests on the same runner image. Include the cost of occasional seeds
and compare full job durations as well. On a source change check `SwiftCompile`
and the cache misses for the edited file in the log and confirm its tests ran.
If hits are scarce or total time barely improves, set the Actions repository
variable `SIGNALBOX_DISABLE_CACHE` to `true` to return to cold builds.
