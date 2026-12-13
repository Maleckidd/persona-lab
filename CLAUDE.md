# CLAUDE.md

Guidance for any coding agent working in this repository (Claude Code reads
this file; `AGENTS.md` points here for the others).

## What this is

persona-lab is a bash + jq engine for usability testing with simulated users.
Personas fitted to an app's public description use the real app, on an
Android emulator (adb) or in Chromium (Playwright). The engine checks their
reports against what the app actually stored, counts a funnel of their needs,
and merges everything into a synthesis with a findings ledger across sessions.
An optional expert pass adds a UX expert's walk driven by that funnel. See
[README.md](README.md), then [docs/usage.md](docs/usage.md) for every use case
and option.

The engine holds no state. A study's config, `runs/` and `history/` live in
the tested app's repository, which calls `engine/run.sh <config-dir>`.

## Commands

```bash
bash engine/selftest.sh                          # the engine's tests: stand-in adb/CLI, no device, no model
SELFTEST_SKIP_BROWSER=1 bash engine/selftest.sh  # the same without the Playwright tests
find engine -name '*.sh' -exec bash -n {} \;     # syntax, as CI runs it
(cd engine/web && npm ci && npm test)            # the web driver's own tests (node 20+)
bash examples/web-demo/check.sh                  # the demo app and its config end to end; CI runs it too
bash engine/check-config.sh <config-dir> [--live]  # a config's files; --live also resets every state twice; no model
bash engine/verify-isolation.sh <config-dir> --with-control   # real CLI call: proves a persona cannot read the repo
bash engine/run.sh <config-dir> [options]        # a real session: costs money, see below
```

There is no linter and no shellcheck in the toolchain. CI
(`.github/workflows/selftest.yml`) runs `bash -n` and the selftest under
macOS `/bin/bash` 3.2.

## Rules for changing the engine

- **The engine never names an app.** No app names, screen titles, UI texts or
  app-specific logic under `engine/`, prompts included. Anything about one app
  goes in its config (`config.sh`, its hooks, `funnel-stages.json`,
  `screens.json`, `prompts/` overrides). `examples/` may name apps.
- **bash 3.2.** The engine runs under macOS `/bin/bash` 3.2 with `set -u`: no
  associative arrays, no `mapfile`, no `${v,,}`, no `declare -n`. Expand a
  possibly empty array as `${a[@]+"${a[@]}"}`. Do not write
  `local a="$1" b="$a/x"`: under 3.2 the second assignment does not see the
  first; split it into two `local` lines.
- **jq programs in single-quoted bash strings** (the `*_JQ_DEFS` variables and
  inline programs) must contain no apostrophe, not even in a comment.
- **Isolation is the core promise.** Every persona and expert call goes
  through `isolated_claude` (no tools, no MCP, empty working directory outside
  the repo); every model call goes through `claude_cli`, which turns off
  CLAUDE.md and auto-memory and drops a host Claude Code session's variables.
  Never add a path where a persona could read a file.
- **The evidence rule.** A finding a persona or the expert reports must cite a
  screenshot of its own run (`[shot-NNN]`); the engine rejects the rest.
- **What stays apart.** A seeded session (`--seeded`) never enters the ledger.
  The expert pass never enters the funnel, persona outcomes, the ledger or the
  personas' recall. Keep these separations when you touch scoring.
- **Prompts are generic and overridable.** A file in `<config>/prompts/`
  replaces the engine's prompt of the same name. A prompt must not hint at the
  defects a calibration plants.
- **Tests.** New logic gets a check in `engine/selftest.sh`, against the
  stand-ins it already has (stub CLIs, stub adb, fixture sessions). A test
  never calls a real model or device. The selftest and `bash -n` must be green
  before a commit. CI also runs the web driver's tests and
  `examples/web-demo/check.sh`, which fails when any file under `engine/`
  (the selftest included) spells the demo app's name: run it before pushing,
  and check CI after.
- **Docs.** Everything in this repository is in English. When behaviour or a
  measured number changes, update the doc that states it, most often
  `docs/limitations.md`, `docs/how-it-works.md` and `docs/usage.md`. State
  what was measured and how often, never more.

## Setting up a new app

When asked to use persona-lab on an app that has no `persona-lab/config/`
yet, follow [docs/agent-setup.md](docs/agent-setup.md) from its first step to
its last. It ends with `engine/check-config.sh <config> --live` passing (free,
no model) and a report to the owner. Everything about the app goes in its
config; nothing goes in `engine/`. Then stop: the isolation check, the
one-turn state check and a session all make paid model calls.

## Running real sessions

- **A session costs money and needs a device.** Measured on the example app:
  one persona run $0.17–0.66 and 7–12 minutes; a full session about $6.6; an
  expert pass about $2 at 40 turns and $6 at 80; a re-synthesis about $1.2.
  Ask the owner before starting one.
- **Start it in the background** under `caffeinate -i` (macOS), write its log
  to a file, and watch the log. Keep the laptop lid open: a closed lid pauses
  the run, and its turns come out as rig stalls (`tainted` runs).
- **From inside Claude Code** (terminal or desktop app) the engine can be run
  directly: `claude_cli` drops the host session's variables, and the CLI uses
  its own login (`ANTHROPIC_API_KEY`, a `claude setup-token` login, or an
  ordinary login). If the host set its own `ANTHROPIC_BASE_URL` (a proxy that
  is not the API), unset it for the session.
- **Android:** start the emulator with `-gpu host` (video) and, for a
  throwaway session, `-no-snapshot-save`. `ANDROID_TYPING=ime` needs
  ADBKeyBoard `v2.5-dev` or later installed and enabled on the device
  ([writing-a-config.md](docs/writing-a-config.md#typing-on-android-android_typing)).
  After a seeded session, reinstall the normal build.
- **Web:** start the app's server first; the engine neither starts nor stops it.
- **Read a result before acting on it:** isolation held, `verified` next to
  `outcome`, `tainted` runs discounted ([docs/usage.md](docs/usage.md#what-to-read-after-a-session)).
- In the app's repository, `runs/` is git-ignored and `history/` is tracked.
  Commit history only when the app's owner says so.

## Where things are documented

| Doc | What |
|---|---|
| [docs/usage.md](docs/usage.md) | use cases with commands; every option, setting, hook and config file |
| [docs/how-it-works.md](docs/how-it-works.md) | the session step by step, the turn loop, rig checks, funnel, expert pass, output tree, requirements |
| [docs/writing-a-config.md](docs/writing-a-config.md) | setting up an app: typing, funnel stages, screen names, prompt overrides |
| [docs/agent-setup.md](docs/agent-setup.md) | the runbook for an agent that sets persona-lab up on a new app, step by step with checks |
| [docs/app-state.md](docs/app-state.md) | preparing the app's state by script (data, a signed-in account, the clipboard) so no model clicks through setup |
| [docs/limitations.md](docs/limitations.md) | what the engine does badly and what has not been measured |
| [docs/calibration.md](docs/calibration.md) | recall on seeded defects |
| [docs/ledger.md](docs/ledger.md) | the findings ledger and comparing sessions |
| `engine/templates/config.sh` | the config template, with every hook helper |
| [lite/README.md](lite/README.md) | the lighter mode: the `persona-lite` Claude Code skill in `lite/persona-lite/`, what it does not check. Its `scripts/ask.sh` must keep the isolation flags of `isolated_claude`; the selftest checks it |
