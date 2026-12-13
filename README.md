# persona-lab

[![selftest](https://github.com/Maleckidd/persona-lab/actions/workflows/selftest.yml/badge.svg)](https://github.com/Maleckidd/persona-lab/actions/workflows/selftest.yml)

Usability testing with simulated users: personas fitted to an app's public
description use the real app, on an Android emulator or in a browser, the way
a person with their needs and temperament would, and the engine checks their
reports against what the app actually stored.

![One run: three turns and the engine's verdict](docs/one-run.png)

That run is the whole idea in one place. The persona ran out of turns unable to
tell whether the recipe had saved, and wrote that he would take the save for
broken. The engine read the app, found the recipe stored correctly, and
recorded the disagreement. A report written by the persona alone — which is
what you get from asking a model to "test this app" — stops at "the save may
not work". With the state read it becomes a different finding, and the right
one: the save works, and a freshly saved recipe is nowhere the user looks.

Two kinds of tool already answer part of this. One asks a model what a user
would think of a product and never touches the app; the other drives the app
looking for functional bugs it can assert. This one sits between them: the
persona is given a need and a screen, the engine performs its actions on a
real build, and then the engine — not the persona — reads what the app stored
and judges each need against it. It is for the flow that passes every
assertion a developer would write and still leaves the person unable to tell
whether it worked; the table below lists what checks that output, and how far
each check has itself been tested.

The engine was built against KeepTaste, a recipe manager published on Google
Play ([repository](https://github.com/Maleckidd/KeepTaste),
[Play listing](https://play.google.com/store/apps/details?id=com.damianmalecki.keeptaste));
every session in `sample/` ran on it, and
[`examples/keeptaste/`](examples/keeptaste/README.md) is a snapshot of its
configs.

## What the engine does not take on trust

A prompt can ask a model to behave; only the engine can make sure. Each row is
a way the result could be worthless, and what is done about it.

| What could make the result worthless | Control | How the control is itself checked | Where it stands |
|---|---|---|---|
| the persona reads the app's source and "finds" what it was told | every persona call is tool-free, in an empty directory outside the repo; probed with a canary before the personas run, unless `--skip-isolation` | positive control: the same probe with a Read tool allowed must leak the canary | passed in all three published sessions ([sample](sample/isolation/session.md), [seeded](sample/seeded/isolation.md), [loop](sample/loop/isolation.md)); the control leaks as it must ([deploy test](sample/isolation/isolation.md)). Not covered: [a skipped check leaves no trace](docs/limitations.md#nothing-records-whether-the-isolation-check-ran), and [under a CLI login the CLI adds its own context note](docs/limitations.md#under-a-cli-login-the-persona-also-gets-the-clis-own-context) |
| the persona believes it succeeded and it did not | the engine reads the app's stored state before and after, judges each need against it, and reads what the persona's own report says it believes: `verified`, `overclaimed` | selftest cases; every alarm checked by hand | `underclaimed` has fired on real runs (the picture above). `overclaimed` has fired once, falsely: the state read missed the recipe, and the alarm was overturned by hand — [limitations](docs/limitations.md#overclaimed-has-never-fired-on-a-real-contradiction) |
| the host slept, a call hung, the rig mangled the typing | per-turn timing; the run is marked `tainted` and the suspect turns are named | selftest; replayed on the logs of an earlier session | 3 of 10 runs flagged in the sample session; [the synthesis throws one finding out because of it](sample/) |
| the personas walk past what is wrong | recall on deliberately planted defects (`--seeded`) | the manifest is hidden from the personas and from the scoring input | one session: 3 of 4 reached defects reported, 2 never reached, every verdict checked by hand; six defects make it coarse — [the result](sample/seeded/README.md), [limitations](docs/limitations.md#recall-rests-on-one-session-and-four-defects) |
| a fix is reported as holding and is not | the findings ledger: `fixed` → `verified` / `regressed` | selftest; checked by hand on the one real loop | closed once: two P1 fixes `verified` by a later session with the same personas, the fixed behaviour on screen in each ([the loop](sample/loop/README.md)); one session's silence is weak evidence — [limitations](docs/limitations.md#the-ledger-has-closed-once) |

The last two rows are the thinnest: one measured once on four defects, the
other closed once on two fixes.
**[docs/limitations.md](docs/limitations.md)** has the rest of the gaps: what the
outcome check does badly, what the rig still gets wrong, and what a session
costs. Read it before you read a result.

## Three real sessions

**[`sample/`](sample/)** holds two runs of a real session against a published
app, with screenshots, the state reads, the per-need verdicts and the synthesis
— a clean case and a counter-example the synthesis rejects as a rig artifact.
**[`sample/seeded/`](sample/seeded/README.md)** is a second session, on a build
with six planted defects: what was written down before it ran, the recall it
came out with, and every verdict checked by hand.
**[`sample/loop/`](sample/loop/README.md)** is a third, on the build with two
of the first session's findings fixed: the ledger moving both to `verified`,
the evidence for it, and what it does not prove. A session needs a device, the
app and a model, so it cannot be reproduced from a clone; these directories
are the evidence.

The tool was built for a Polish-language study, and what the engine writes
stays in the language the study ran in: in `sample/` the synthesis, the ledger
and every heading are in Polish, and so is one of the two personas. The other
persona speaks English, the verdict fields (`verified`, `self_report`,
`tainted`) read the same in any language, `sample/README.md` works both runs
through in English, and
[`sample/synthesis.en-key.md`](sample/synthesis.en-key.md) is an English key to
the Polish synthesis.

## Running it

The engine is a clone anywhere on the machine and holds no state; the config,
`runs/` and `history/` live in the app's repository, where the synthesis runs
read-only. Nothing in `engine/` ever names an app.

```bash
# from the app's repository; PERSONA_LAB_ENGINE is engine/ in a clone of this one
bash "$PERSONA_LAB_ENGINE/run.sh" persona-lab/config                      # full session
bash "$PERSONA_LAB_ENGINE/run.sh" persona-lab/config --count 1 --runs 1   # smoke run
```

…or `/persona-test [options]` in Claude Code: copy
`integrations/claude-code/persona-test.md` to the app's `.claude/commands/`.
In an app with no config yet, the command sets one up by
[docs/agent-setup.md](docs/agent-setup.md) and stops before the first paid
call. `bash engine/check-config.sh <config> --live` checks a config for free:
every state reset twice on the device or in the browser, with no model.

For an Android app it needs macOS, `adb` with an emulator, `jq`, `perl`,
`python3`, `ffmpeg`, and the `claude` CLI authenticated for non-interactive
use; for a web app, node, curl and Playwright's Chromium instead of `adb`, the
emulator and `python3`
([requirements](docs/how-it-works.md#requirements)).
[docs/usage.md](docs/usage.md) starts from what you want to find out and gives
the command for it, then lists every option. A full session on the
example app cost $6.61, and $6.68 the second time with the personas reused;
each needed about 2 h of runs, and the wall clock was 14.5 h and 3 h
([why](docs/limitations.md#cost-time-and-platform)). A smoke run has
not been timed as a whole: one persona run in the
[seeded session](sample/seeded/summary.json) took 7–12 min and $0.17–0.66,
and the persona generator and the synthesis come on top.

To try it without an app of your own, [examples/web-demo/](examples/web-demo/README.md)
is a small web app with a ready `PLATFORM=web` config that runs in this
repository. Its seeded session with the two hand-written personas cost $1.02
and took under 5 minutes.

`bash engine/selftest.sh` checks the engine's own logic — rig incidents,
outcome verdicts, the evidence rule, the ledger, the comparison, the seeded
score, the isolation check against a stand-in CLI, and whole persona runs
against a stand-in `adb` and model — in a few seconds, with no device and no
model.

### Lite: instructions only

[`lite/`](lite/README.md) is a lighter mode for web apps: a Claude Code
skill (`lite/persona-lite/`) with its prompts and bookkeeping scripts, copied
into `.claude/skills/`, with nothing else to install from this repository. The agent drives the browser through the Playwright MCP server,
and the personas, reports and verdicts are the same kind of isolated,
tool-free calls. It keeps the isolation check, the before-and-after state
check and the evidence rule. It drops the rig checks, the ledger, the funnel
and the synthesis, and nothing checks the agent acting as the rig. One
side-by-side session on the web demo is in its README.

## Reading further

| | |
|---|---|
| [docs/usage.md](docs/usage.md) | use cases with their commands, and every option, setting and config file in one place |
| [docs/limitations.md](docs/limitations.md) | what this does badly, and what has not been measured |
| [docs/where-this-fits.md](docs/where-this-fits.md) | what this is for next to unit and end-to-end tests, and what it is not for |
| [docs/how-it-works.md](docs/how-it-works.md) | the session step by step, the turn loop, isolation, the rig checks, the output tree, requirements |
| [docs/outcome-check.md](docs/outcome-check.md) | reading the app's state instead of the persona's word |
| [docs/writing-a-config.md](docs/writing-a-config.md) | setting this up for your own app |
| [docs/agent-setup.md](docs/agent-setup.md) | a runbook for a coding agent that sets persona-lab up on a new app |
| [docs/app-state.md](docs/app-state.md) | preparing the app's state by script, so every run starts from the same data and no model clicks through setup |
| [docs/ledger.md](docs/ledger.md) | the findings ledger across sessions, and comparing two of them |
| [docs/calibration.md](docs/calibration.md) | recall on seeded defects (`--seeded`) |
| [docs/focused-studies.md](docs/focused-studies.md) | studying one feature, with hand-written personas |
| [docs/research-team.md](docs/research-team.md) | swapping the users for a simulated research team |
| [examples/keeptaste/](examples/keeptaste/README.md) | the configs of the app this was built on |
| [examples/web-demo/](examples/web-demo/README.md) | a small web app and a ready `PLATFORM=web` config that run from this repository |

Simulated personas are not users. Nothing here measures demand, and a finding
is a hypothesis about usability at the resolution of what a model can see in a
screenshot.
