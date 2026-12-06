# Using persona-lab: use cases, commands and every option

This page is the practical one. It starts from what you want to find out and
gives the command for it. Then it lists every option of `run.sh`, every
setting of `config.sh`, the files a config can hold and the outputs worth
reading first. What the numbers mean, and what they do not, is in
[limitations.md](limitations.md). Read that before you act on a result.

All commands below run from the app's repository, with `PERSONA_LAB_ENGINE`
set to `engine/` in a clone of this one, and the config in
`persona-lab/config/` ([where things live](writing-a-config.md#where-things-live)):

```bash
export PERSONA_LAB_ENGINE=~/src/persona-lab/engine
E="$PERSONA_LAB_ENGINE/run.sh"
```

For a session that runs longer than a few minutes, start it as
`caffeinate -i bash "$E" …` on macOS. Keep the lid open, or see
[focused-studies.md](focused-studies.md) for an overnight session.

## Before the first session

A coding agent setting this up follows [agent-setup.md](agent-setup.md), which
walks through the same steps with the decisions and checks spelled out.

1. Copy `engine/templates/` to `persona-lab/config/`, and add
   `persona-lab/runs/` to the app's `.gitignore`: a session writes
   screenshots, videos and transcripts there. `persona-lab/history/` stays
   tracked.
2. Write `brief.md`: the app's public description, as a store listing would
   give it. The personas are generated from it and know nothing else. Take
   it from the listing, the landing page or the owner. Do not write it from
   the app's code: that gives the personas knowledge a new user lacks.
3. Fill `config.sh`: `APP_ID`, `PLATFORM`, the device or `APP_URL`, `STATES`
   with a `reset_app` hook that puts the app in each one, `APP_LANGUAGES`.
   The state is set up by scripts, never by a model clicking through the app:
   [app-state.md](app-state.md) shows how, with an account, data, a sign-in
   or a clipboard, and how to check it for about $0.07.
4. Add `capture_state` if you can. Without it the engine takes a persona's
   "done" on trust ([outcome-check.md](outcome-check.md)).
5. Run the engine's own tests once: `bash "$PERSONA_LAB_ENGINE/selftest.sh"`
   (no device, no model).
6. Prove isolation: `bash "$PERSONA_LAB_ENGINE/verify-isolation.sh" persona-lab/config --with-control`.
   Every session runs this check anyway, but the control shows that the check
   can fail. It makes three model calls: $0.06 and about 20 seconds on the
   example web app, measured once.
7. Check the setup for free, with no model:
   `bash "$PERSONA_LAB_ENGINE/check-config.sh" persona-lab/config` reads the
   files, and with `--live` it puts the app in every state twice, as a
   session would, and compares the two reads. Then check every state with
   one persona for one turn, for about $0.07 each (measured once on the
   example web app) ([app-state.md](app-state.md#checking-the-setup-before-a-real-session)).
8. Tell the app's coding agents about it, so one that has never heard of
   persona-lab finds the engine and its rules. Copy
   `integrations/claude-code/persona-test.md` to the app's
   `.claude/commands/`, and add a paragraph like this to the app's
   `CLAUDE.md` (or `AGENTS.md`):

   ```markdown
   ## Usability testing (persona-lab)

   `persona-lab/` holds a persona-lab study of this app: `config/` (the
   setup), `history/` (tracked) and `runs/` (git-ignored). The engine is a
   separate clone of https://github.com/Maleckidd/persona-lab; set
   `PERSONA_LAB_ENGINE` to its `engine/` directory. Read its `CLAUDE.md`
   and `docs/usage.md` before running or changing anything. A session costs
   money and needs a device or the app's server: ask the owner first. Run it
   with `/persona-test` or `bash "$PERSONA_LAB_ENGINE/run.sh" persona-lab/config`.
   ```

The requirements per platform (adb and an emulator, or node and Playwright's
Chromium) are in [how-it-works.md](how-it-works.md#requirements).

## Use cases

### 1. A first look at an app

Is the app usable for the people its description attracts, and where do they
get stuck?

```bash
bash "$E" persona-lab/config --count 1 --runs 1    # smoke run: one persona, one run
bash "$E" persona-lab/config                       # full session: PERSONA_COUNT × RUNS_PER_PERSONA
```

Read `synthesis.md` first, then `funnel.md` (where needs were lost, friction
by screen), then the videos of the runs it cites. A smoke run checks the setup
before you pay for a full session: one persona run took 7–12 minutes and
$0.17–0.66 on the example app. A full session there cost about $6.6.

### 2. Why do people get lost, and what is missing?

Personas report what confused them, but rarely what was not there. The expert
pass adds a UX expert who walks the same app after them. It checks one cause
hypothesis per need lost and per screen with friction, then walks the key
flows against a generic heuristic checklist
([how-it-works.md](how-it-works.md#the-expert-pass)).

```bash
bash "$E" persona-lab/config --expert                                # personas, synthesis, then the expert
EXPERT_STATE=demo bash "$E" persona-lab/config --expert-only persona-lab/runs/<session>
```

`--expert-only` walks an existing session, from its `funnel.json` files, on the
build installed now. Pick `EXPERT_STATE` with data in it, so that the expert's
turns go to the screens and not to creating content.
`EXPERT_MAX_STEPS` sets the price:

| Limit | Measured once | What it covers |
|---|---|---|
| 40 | about $2, 12 min | its own walk and most missing elements; most hypotheses stay `unclear` |
| 80 (default) | about $6, 21 min | the hypotheses too: their causes confirmed or refuted |

Read `expert.md`. It has the hypotheses with verdicts, the findings, and at
the end every note the expert made on the walk, in case its report left one
out.

### 3. One feature

A study of one feature gets its own config directory next to `config/`. It
sources the base config and overrides what differs: the state on the device,
the materials, the focus. Personas for it are written by hand, so that each
one matches what is on the device ([focused-studies.md](focused-studies.md)).

```bash
bash "$E" persona-lab/config-import --personas-file persona-lab/config-import/personas.json
```

In that config, `SYNTHESIS_FOCUS` tells the synthesis what to look at, and
`EXPERT_FOCUS` tells the expert. Each narrow starting point (a link on the
clipboard, a full library, a share from the browser) is a state of its own,
prepared by `reset_app` and `state_ready` ([app-state.md](app-state.md)).

### 4. Did a fix work?

The findings ledger keeps every finding under a stable id across sessions
([ledger.md](ledger.md)).

```bash
bash "$E" persona-lab/config --finding F-012 fixed "commit abc123"   # after the fix
bash "$E" persona-lab/config --personas-file persona-lab/runs/<before>/personas.json
bash "$E" persona-lab/config --compare persona-lab/runs/<before> persona-lab/runs/<after> > compare.md
```

The next session's synthesis moves F-012 to `verified` when a persona went
through the flow and it did not happen, or to `regressed` when it did.
`--compare` needs no model: it puts outcomes, verified outcomes, steps and rig
incidents per persona side by side, plus the ledger ids found in only one of
the two sessions. Reusing the same personas keeps the comparison fair.

The other owner verdicts are `wontfix` and `artifact` (not the app's fault);
`open` takes a verdict back.

### 5. Which store listing works better?

Two config directories that differ only in `brief.md`, the same personas, then
`--compare`:

```bash
bash "$E" persona-lab/config-listing-a --personas-file persona-lab/personas.json
bash "$E" persona-lab/config-listing-b --personas-file persona-lab/personas.json
bash "$E" persona-lab/config-listing-a --compare persona-lab/runs/<a> persona-lab/runs/<b>
```

`brief.<lang>.md` next to `brief.md` gives a persona the listing in its own
language.

### 6. How good is the tool on this app? (calibration)

Plant a handful of usability defects in a build, list them in a manifest (copy
`engine/templates/seeded.json`), install that build and run with `--seeded`.
The engine reports recall: how many of the defects the personas reported
([calibration.md](calibration.md)).

```bash
bash "$E" persona-lab/config-seeded --seeded persona-lab/config-seeded/seeded.json
bash "$E" persona-lab/config-seeded --seeded persona-lab/config-seeded/seeded.json --expert
bash "$E" persona-lab/config-seeded --score-only persona-lab/runs/<session> --seeded persona-lab/config-seeded/seeded.json
```

A seeded session stays out of the ledger. With `--expert` (or `--expert-only`
on an older seeded session) the expert gets a column of its own in
`seeded-score.md`; the personas' recall is never mixed with it. Use recall to
compare engine versions, models or persona sets on the same manifest. With six
defects it is not a percentage you can quote.

If real human testers have looked at the app, put their feedback in
`config/calibration/real-testers.md`: the synthesis then says which of their
points the personas caught.

### 7. Where could the product go? (research team)

`examples/keeptaste/config-research/` swaps the users for a simulated research
team, with desk research on the web before it, to collect ideas rather than
test tasks ([research-team.md](research-team.md)).

```bash
bash "$E" persona-lab/config-research --personas-file persona-lab/config-research/personas.json
bash "$E" persona-lab/config-research --personas-file … --dossier-file persona-lab/runs/<earlier>/desk-research.md
```

### 8. A web app

Set `PLATFORM=web` and `APP_URL`, start the app's server yourself, and run as
usual. Once per clone: `cd engine/web && npm ci && npx playwright install chromium`.

```bash
node examples/web-demo/serve.mjs &                        # the demo app of this repository
bash engine/run.sh examples/web-demo/config --count 1 --runs 1
WEB_HEADED=1 WEB_VIEWPORT=desktop bash engine/run.sh examples/web-demo/config --count 1 --runs 1
```

`examples/juiceshop/` is a config for a third-party app in Docker, with a
seeded manifest, for a desktop viewport.

### 9. Re-running one step of an existing session

| Want | Command | Cost |
|---|---|---|
| a new synthesis (after a prompt change, or to put an old session in the ledger) | `--synthesize-only <session>` | one synthesis call |
| the seeded score again | `--score-only <session> --seeded <manifest>` | one scorer call |
| the history entry again | `--archive-only <session>` | none |
| an expert pass on it | `--expert-only <session>` | the walk and its report |

### 10. From Claude Code

Copy `integrations/claude-code/persona-test.md` to the app's
`.claude/commands/`, then `/persona-test [--only <id>] [--runs N] …`. It checks
the preconditions, runs the session in the background, and reports isolation,
outcomes (declared and verified), rig incidents, the top findings and what the
ledger says changed.

## Every option of `run.sh`

`bash engine/run.sh <config-dir> [options]`

| Option | What it does |
|---|---|
| `--count N` | personas to generate (default `PERSONA_COUNT`) |
| `--runs N` | runs per persona (default `RUNS_PER_PERSONA`) |
| `--only ID[,ID]` | run only these persona ids |
| `--personas-file FILE` | reuse personas: a `personas.json` from an earlier session, or written by hand; no generation |
| `--dossier-file FILE` | reuse a `desk-research.md` from an earlier session; no web research |
| `--max-steps N` | hard cap of turns per run (default `MAX_STEPS`); when personas are generated, it also caps their patience in `personas.json`, so reusing that file later keeps the lower cap |
| `--skip-isolation` | skip the isolation check (not recommended; nothing records that it was skipped) |
| `--skip-synthesis` | stop after the runs |
| `--synthesize-only DIR` | only the synthesis, on an existing session |
| `--archive-only DIR` | only (re)write the history entry of an existing session |
| `--seeded FILE` | this build has planted defects, listed in FILE: score recall, keep the session out of the ledger |
| `--score-only DIR` | only the seeded score, on an existing session (with `--seeded`) |
| `--expert` | the expert pass after the synthesis (same as `EXPERT=1`); not with `--synthesize-only` or `--score-only` |
| `--expert-only DIR` | only the expert pass, on an existing session and the installed build; scored too with `--seeded` |
| `--finding ID STATUS [NOTE]` | set a ledger finding to `open`, `fixed`, `wontfix` or `artifact`; no session |
| `--compare DIR-A DIR-B` | two sessions side by side, as Markdown on stdout; no session, no model |

Other entry points:

| Command | What it does |
|---|---|
| `bash engine/verify-isolation.sh <config> [--out DIR] [--with-control]` | proves a persona cannot read the repository; with `SYNTHESIS_SCOPE`, also that the synthesis cannot leave its snapshot |
| `bash engine/check-config.sh <config> [--live] [--state S[,S]] [--lang L] [--out DIR]` | checks a config with no model: the files; with `--live` also every state, reset twice on the device or in the browser, with a screenshot and both reads of `capture_state` ([agent-setup.md](agent-setup.md#10-check-the-setup-live-and-free)) |
| `bash engine/selftest.sh` | the engine's own tests, no device and no model; `SELFTEST_SKIP_BROWSER=1` skips the Playwright ones |

## Every setting of `config.sh`

`config.sh` is sourced by the engine with `CONFIG_DIR` set. A setting written
as `X="${X:-default}"` there can also be given in the environment for one
session, e.g. `MAX_STEPS=20 bash "$E" …`; a plain `X=value` in `config.sh`
wins over the environment.

### The app and the device

| Setting | Default | What |
|---|---|---|
| `APP_ID` | required | the Android package; on web only a name for the logs |
| `APP_NAME` | `APP_ID` | the name in reports |
| `APP_REPO` | required | the repository the synthesis reads |
| `PLATFORM` | `android` | `android` or `web`; picks `engine/lib/driver-<platform>.sh`. From `config.sh` only, never the environment |
| `ANDROID_SERIAL` | required on Android | the adb serial, e.g. `emulator-5554` |
| `ANDROID_TYPING` | `keys` | `keys` (adb input, ASCII only) or `ime` (ADBKeyBoard, every character; [how to install](writing-a-config.md#typing-on-android-android_typing)) |
| `APK` | empty | Android: installed with `adb install -r` before the session |
| `BUILD_CMD` | empty | run in `APP_REPO` before the session (not with `--expert-only`) |
| `APP_URL` | required on web | where the app runs; `http://` or `https://`; the engine does not start the server |
| `WEB_VIEWPORT` | `phone` | `phone` (Pixel 7, touch) or `desktop` (1280×720, mouse) |
| `WEB_ALLOWED_ORIGINS` | empty | extra origins the page may navigate to, e.g. a sign-in provider; any other is refused |
| `WEB_HEADED` | `0` | `1` shows the browser window |
| `WEB_TYPE_DELAY_MS` | `60` | typing pace per character |
| `WEB_START_TIMEOUT` | `60` | seconds the browser may take to start |
| `APP_VERSION_CMD` | empty | web: run in `APP_REPO`, its first line is the app's version |
| `SHOT_WIDTH` | `540`; `1280` on desktop | width of the screenshots the persona sees |
| `SETTLE_SECONDS` | `1.5` | wait after an action before the next screenshot |
| `UI_HINTS` | `text` | `none`, `text` (the screen's visible texts with positions, next to the screenshot) or `full` (also accessibility labels); the funnel stages and screen titles need `text` or `full` |

### The study

| Setting | Default | What |
|---|---|---|
| `APP_LANGUAGES` | `en` | the personas' languages; the app's language is set per persona |
| `STATES` | `fresh` | the app states a persona can start in, each set up by `reset_app` |
| `STATE_DESC_<state>` | — | what the state is, for the persona generator |
| `STATE_PERSONA_<state>` | — | what the persona is told about it |
| `PERSONA_COUNT` | `5` | personas generated per session |
| `RUNS_PER_PERSONA` | `2` | runs per persona |
| `MAX_STEPS` | `40` | hard cap of turns per run (a persona's own patience may stop it earlier) |
| `SYNTHESIS_LANG` | `pl` (the template sets `en`) | the language of the synthesis, the funnel, the expert's report and the history |
| `SYNTHESIS_FOCUS` | empty | one more instruction for the synthesis |
| `SYNTHESIS_SCOPE` | empty | paths the synthesis may read (a scrubbed copy of them); empty means the whole repository |
| `SCOPE_FORBIDDEN` | empty | files the scoped synthesis must never reach; the isolation check proves it |
| `ISOLATION_SENTINELS` | empty | phrases found only in the repository's code or docs; the isolation check fails if a persona says one |
| `EVIDENCE_SECTIONS` | `Problemy\|Problems\|Życzenia\|Wishes` | report headings whose points need a screenshot |
| `CLAIMS_SECTION` | `Jak poszło\|How it went` | the report heading the claims reader reads |
| `RUNS_DIR`, `HISTORY_DIR` | `../runs`, `../history` | next to the config |

### Models and budgets

| Setting | Default | What |
|---|---|---|
| `MODEL_PERSONA` | `sonnet` | the persona's turns and report |
| `MODEL_PERSONA_LOW_TECH` | empty | the turns and report of a persona with `tech_level: "low"` and no `model` of its own |
| `MODEL_GENERATOR` | `opus` | the persona generator |
| `MODEL_SYNTHESIS` | `opus` | the synthesis and the desk research |
| `MODEL_JUDGE` | `MODEL_PERSONA` | the outcome judge |
| `MODEL_CLAIMS` | `haiku` | reads what the persona's report claims |
| `MODEL_SCORER` | `MODEL_SYNTHESIS` | the seeded scorer |
| `MODEL_EXPERT` | `MODEL_PERSONA` | the expert's turns and report |
| `MAX_BUDGET_PER_CALL` | `1.00` | USD cap per model call |
| `MAX_BUDGET_SYNTHESIS` | `5.00` | USD cap of the synthesis |
| `MAX_BUDGET_DESK_RESEARCH` | `3.00` | USD cap of the desk research |
| `MAX_BUDGET_CLAIMS` | `0.25` | USD cap of the claims call |

An alias (`sonnet`) resolves to whatever model it points at that day, and the
session does not record which ([limitations.md](limitations.md#a-session-records-the-model-alias-not-the-model)).
To compare sessions over time, pin full model ids (`MODEL_PERSONA=claude-sonnet-5-5`).

A persona's model is, in this order: its own `model` field in `personas.json`,
then `MODEL_PERSONA_LOW_TECH` if it has `tech_level: "low"`, then
`MODEL_PERSONA`. `summary.json` records it per run (`model`) and the log names
it at each run's start. The generator never picks a model: a generated persona
has none, so the two settings decide. The judge stays on `MODEL_JUDGE`, which
defaults to `MODEL_PERSONA`, not to the persona's own model.

Where a more capable model is worth its price: a persona whose description
rules out the quick path a skilled user takes (it ignores unlabelled icons,
cannot read small text, works from a mental model of its own). In two
comparisons Sonnet took that path anyway and Opus kept to the description;
for a persona whose traits a skilled user shares, they did not differ
([limitations.md](limitations.md#the-persona-model-was-compared-twice)). To
check one persona, read its `think-aloud.md` from a run on the cheaper model
next to its `tech_notes`.
What two comparisons of persona models showed, and what it cost, is in
[limitations.md](limitations.md#the-persona-model-was-compared-twice).

### The outcome check

| Setting | Default | What |
|---|---|---|
| `JUDGE_OUTCOME` | `1` | `0`: no judge and no claims call; personas' `expect` patterns are still checked |
| `STATE_MAX_CHARS` | `24000` | the longest state read passed to the judge |
| `CAPTURE_SETTLE_SECONDS` | `6` | wait before a state read |

### Rig checks

| Setting | Default | What |
|---|---|---|
| `STALL_SECONDS` | `180` | a turn slower than this is a rig incident (host asleep, call hung) |
| `POST_STALL_SECONDS` | `180` | turns starting this soon after a stall are suspect |
| `POST_STALL_WAIT` | `30` | seconds to wait after a stall before the next turn |
| `RESET_ALLOW_SECONDS` | `600` | extra time the setup before the first turn may take |
| `CLOSE_ALLOW_SECONDS` | `600` | extra time the work after the last turn may take |
| `TYPE_CALL_SECONDS` | `5` | a typing call slower than this counts as slow |
| `TYPE_SLOW_MIN_CALLS` | `10` | with this many typing calls or more, slow typing is an incident |

### The funnel

| Setting | Default | What |
|---|---|---|
| `FUNNEL_STAGES_FILE` | `<config>/funnel-stages.json` | the app's flow stages ([format](writing-a-config.md#funnel-stages-optional)) |
| `FUNNEL_SCREENS_FILE` | `<config>/screens.json` | one name per screen for the friction map ([format](writing-a-config.md#screen-names-optional)) |

### The expert pass

| Setting | Default | What |
|---|---|---|
| `EXPERT` | `0` | `1` runs it in every session |
| `EXPERT_STATE` | the first of `STATES` | the state its walk starts in |
| `EXPERT_LANG` | the first of `APP_LANGUAGES` | the app's language for the walk |
| `EXPERT_MAX_STEPS` | `80` | its turns (use case 2 has the trade-off) |
| `EXPERT_FOCUS` | empty | one more instruction for the expert |

### Environment only

| Variable | What |
|---|---|
| `PERSONA_LAB_ENGINE` | the engine's `engine/` directory, for the app's wrapper script and `/persona-test` |
| `ANTHROPIC_API_KEY` | when set, model calls run under `--bare` (no CLAUDE.md, memory, hooks or plugins); without it the CLI's own login is used, with the same isolation from the call's flags |
| `CLAUDE_BIN` | the `claude` CLI to use (also settable in `config.sh`); default: the one on PATH, else the one bundled with the Claude desktop app |
| `SELFTEST_SKIP_BROWSER` | `1`: the selftest skips the Playwright tests |

The variables a host Claude Code session exports to the processes it starts
(`CLAUDECODE`, `CLAUDE_CODE_SESSION_ID`, `CLAUDE_EFFORT` and the like) are
dropped from every model call, so a session started from inside Claude Code,
the desktop app included, is the same as one started from a terminal. The
user's authentication and CLI settings are kept. The list is
`CLAUDE_HOST_ENV_RE` in `engine/lib/common.sh`.

## The hooks in `config.sh`

| Hook | Required | What |
|---|---|---|
| `reset_app <state> <lang>` | yes | puts the app in a known state and launches it |
| `state_ready <state> <lang>` | no | runs after the last restart, right before the persona: a share intent, `clipboard_set`, `gallery_add` |
| `capture_state <before\|after> <state> <lang>` | no, but worth it | prints what the app has stored; the engine reads it before and after each run and a judge decides per need ([rules](outcome-check.md)) |
| `scope_scrub <dir>` | no | cleans the synthesis snapshot when `SYNTHESIS_SCOPE` is set (e.g. strips comments) |

The helpers they can call (`app_stop`, `app_clear`, `app_start`,
`app_set_locale`, `app_wait_ready`, `ui_texts`, `ui_collect`, `ui_nodes`,
`tap_dev`, `keyboard_hide`, `clipboard_set`, `gallery_add`, `gallery_clear`,
`adbs` on Android, `web_eval` and `web_goto` on web) are described in
`engine/templates/config.sh`.

## The files of a config directory

| File | Required | What |
|---|---|---|
| `config.sh` | yes | the settings and hooks above |
| `brief.md` | yes | the public description the personas are generated from and read |
| `brief.<lang>.md` | no | the same in another language; a persona reads the one in its language |
| `personas.override.md` | no | extra instructions for the persona generator (who to include, who not) |
| `personas.json` | no | hand-written personas, for `--personas-file` (format below) |
| `seeded.json` | no | the manifest of planted defects, for `--seeded` |
| `calibration/real-testers.md` | no | real testers' feedback; the synthesis scores the personas against it |
| `funnel-stages.json`, `screens.json` | no | the funnel's stages and screen names |
| `prompts/<name>.md` | no | replaces the engine's prompt of that name: `persona.md`, `report.md`, `synthesis.md`, `generator.md`, `claims.md`, `expert.md`, `expert-report.md`, `seeded-score-expert.md` ([details](writing-a-config.md#replacing-the-engines-prompts)) |
| `prompts/desk-research.md` | no | turns on desk research on the web before the personas ([research-team.md](research-team.md)) |

### A hand-written persona

`personas.json` is `{"personas": [ … ]}`, one object per persona. A persona
sees every field except `expect`, `avoids` and `model`:

```json
{
  "id": "maya-first-monstera",
  "name": "Maya, 27",
  "summary": "A designer who was just given her first real houseplant.",
  "language": "en",
  "tech_level": "medium",
  "tech_notes": "Copies and pastes without thinking; does not read help pages unless stuck.",
  "context": "Saturday morning, at home, coffee in hand.",
  "needs": [
    "You want to add the monstera your friend gave you, watered yesterday, needing water once a week."
  ],
  "materials": "The plant's full name is on your phone's clipboard.",
  "patience": {"max_steps": 18, "max_failed_attempts": 3, "style": "Tries the most obvious option."},
  "start_state": "fresh",
  "device": {"font_scale": 1.0, "dark_mode": false},
  "expect": [{"need": 1, "label": "the monstera is saved", "matches": "(?m)^- [^\\n]*monstera"}],
  "avoids": ["long_press", "swipe"]
}
```

`start_state` must be one of `STATES` and `language` one of `APP_LANGUAGES`.
An optional `"model": "opus"` runs this persona's turns and report on that
model ([Models and budgets](#models-and-budgets)); like `expect` and `avoids`,
the persona never sees it.
`expect` patterns (`matches` or `lacks`) are checked by the engine against
what the session added to the end state, with no model. `avoids` lists
gestures this person never makes, and the engine refuses them. The full
example is `examples/web-demo/config/personas.json`.

## What to read after a session

In `<runs-dir>/<session>/` ([the full tree](how-it-works.md#output)):

1. `isolation/isolation.md`: did isolation hold? If not, nothing else counts.
2. `synthesis.md`: the findings, each with its ledger id and screenshots.
3. `summary.json`: per run, `outcome` (what the persona declared), `verified`
   (what the app's state confirms), `self_report` (`overclaimed` means the
   persona believed it succeeded and the state says otherwise), and `tainted`
   (a rig incident: discount that run).
4. `funnel.md`: needs by stage, where each was lost, friction by screen.
5. The videos (`<persona>/run-<n>/video.mp4`) of the runs the findings cite.
6. `expert.md`, `seeded-score.md` when the session had them.
7. `history/findings.md`: the ledger across sessions.

Simulated personas are not users. A finding is a hypothesis about usability at
the resolution of what a model can see in a screenshot, so confirm the
important ones with real people.
