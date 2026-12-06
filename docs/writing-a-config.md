# Writing a config for your own app

Start by copying `engine/templates/` to `<your-repo>/persona-lab/config/`.
The engine never names an app: everything below lives in your config.

## Where things live

The engine is a clone anywhere on the machine and holds no state. The config,
`runs/` and `history/` stay in the app's repository: the synthesis runs there,
read-only, and cites the session by a path relative to it.

This repository:

| Path | What |
|---|---|
| `engine/` | the tool: `run.sh`, `check-config.sh`, `verify-isolation.sh`, `selftest.sh`, `lib/`, `prompts/`, `templates/`. It never names an app |
| `examples/keeptaste/` | the configs of the app it was built on, as a snapshot (below) |
| `examples/web-demo/` | a small web app and a ready `PLATFORM=web` config, runnable from this repository |
| `integrations/claude-code/` | the `/persona-test` command for Claude Code |

The app's repository, by the convention the defaults follow:

| Path | What |
|---|---|
| `persona-lab/config/` | the app's setup: `config.sh`, `brief*.md`, `personas.override.md`, `calibration/`. Start from `engine/templates/` |
| `persona-lab/config-<study>/` | focused studies built on `config/` (below) |
| `persona-lab/history/` | one file per session, plus the findings ledger (`findings.json`, `findings.md`); tracked |
| `persona-lab/runs/` | session output, git-ignored |

`runs/` and `history/` are the config's siblings unless `RUNS_DIR` and
`HISTORY_DIR` say otherwise. Nothing depends on the folder being called
`persona-lab`.

The app's repository does not pin a version of the engine. Each session writes
the engine commit it ran on into its `summary.json` and its history entry, with
a `+` when the engine had uncommitted changes.

An app detail goes in the app's `config/config.sh` (or a hook there), never in
the engine.

`PLATFORM` in `config.sh` picks the device driver, `engine/lib/driver-<platform>.sh`.
`android` (adb) is the default; `web` (Chromium through Playwright) is the
other, and `examples/web-demo/` is a config for it. The hook helpers
(`app_*`, `ui_nodes`/`ui_collect`, `tap_dev`, `keyboard_hide`,
`clipboard_set`, `gallery_*`) belong to every driver, and `ui_texts` is shared
by all of them; `adbs` belongs to the Android driver only.

`bash engine/selftest.sh` checks the engine's own logic (rig incidents, outcome
verdicts, the evidence rule, the ledger, the comparison, the funnel, the seeded
score, the history links, the isolation check against a stand-in CLI) in a few
seconds, with no device and no model. Run it after any change under `engine/`.

## What the app already has on the phone

[app-state.md](app-state.md) is the full guide to preparing a state: the
order of the hooks before the first turn, seeding data or signing in on
either platform, and checking the setup before a session.

What a persona already has on the phone is set up by the config, not typed:
`clipboard_set <file>` (full Unicode, through a one-button page in Chrome on
the emulator; it also turns off Chrome's first-run screens) and
`gallery_add <image>`. Photos stay in the gallery after the study that added
them, so `gallery_clear` removes them where another study's photo would steer
this one.

On web, `gallery_add <file>` puts any file into the list the browser's file
chooser offers: it is copied into the session's driver directory and offered
by its name (sorted by name). As on Android, the files stay across the runs
of a session until `gallery_clear` empties the list; they are removed with
the session. Every file the browser downloads is saved in
`"$WEB_DIR/downloads"` for the session, so `capture_state` can read it there;
`app_clear` (a fresh context) empties it.

The optional `state_ready` hook runs after the last cold restart, for
anything that restart would lose, like a share intent.

## Typing on Android (`ANDROID_TYPING`)

How a persona's text reaches the phone. It means nothing on web, where every
character is typed anyway.

- `keys` (the default): `adb shell input text`, one word per call with a
  pause, roughly at a fast human pace. It cannot type non-ASCII characters:
  Polish letters lose their accents, and the persona and the judge are told
  so, so neither reports it as the app's fault.
- `ime`: through [ADBKeyBoard](https://github.com/senzhk/ADBKeyBoard), one
  base64 commit per line and an Enter key event per line break. Every
  character arrives, accents included, and the persona and the judge are told
  that instead.

For `ime`, install ADBKeyBoard on the device yourself, once:
`adb -s <serial> install keyboardservice-debug.apk`, with the APK from the
project's GitHub releases, `v2.5-dev` or later. Not the `ADBKeyboard.apk` at
the root of its repository: that older build registers its receiver only once
its keyboard is shown on screen, which never happens on an emulator with a
hardware keyboard, so every commit is dropped without an error. Both builds
call themselves version 2.0, so the engine cannot tell them apart; with the
old one every typing turn comes out a `typing_mismatch`. The preflight stops
the session when ADBKeyBoard is missing, and enables it (enabled is not
selected: the phone keeps its own keyboard).

The engine switches the system keyboard to ADBKeyBoard only around a type
action and back right after it, so the screenshots show the phone's own
keyboard. The device's own keyboard is kept meanwhile in
`.device-ime-<serial>` in `RUNS_DIR`; it is put back on any exit a shell can
trap and, after a `kill -9`, at the start of the next session, which says so.

In both modes the engine reads the focused field back after every typing
turn. A field that does not hold the text that was sent is a rig incident,
`typing_mismatch`: the run is marked `tainted`, the persona's note on that
turn ends with `[rig]`, and a need lost around it is `rig?` in the funnel.
`steps/shot-NNN.typed.txt` holds what was sent and what the field showed.


## Funnel stages (optional)

Every session counts a funnel of the personas' needs
([how-it-works.md](how-it-works.md#the-funnel)). With
`<config>/funnel-stages.json` it also says how far each run got through the
app's own flow, and at which screenshot. The file is an ordered list of
stages, an `id`, a `label` (the `id` when left out) and a `pattern`:

```json
[
  {"id": "list",   "label": "Notes list",   "pattern": "My notes"},
  {"id": "editor", "label": "Note editor",  "pattern": "^- \"Title\""},
  {"id": "saved",  "label": "Note saved",   "pattern": "Saved|Note updated"}
]
```

`FUNNEL_STAGES_FILE` in `config.sh` points to another file. Screen names and
the app's texts belong here, never in the engine.

- A pattern is a regular expression (jq's, Oniguruma), matched without regard
  to case against each line of `steps/shot-NNN.hints.txt`, the texts the
  persona was given with that screenshot. `^` and `$` anchor a line. A visible
  text is a line like `- "Title" @ [10,80 - 200,120]`; on the web a message box
  the browser opens is a line of its own, in words.
- A stage is reached at the first screenshot with a matching line. The
  furthest stage of a run is the last one in the list that it reached, so the
  order of the list is the order of the flow.
- The screen texts are only there with `UI_HINTS` other than `none`. A screen
  without text of its own (a picture, a camera view) cannot be a stage: match
  a neighbouring screen that has some.
- The file is checked when the session starts. A stage without an id, an id
  used twice, or a pattern that is missing or does not compile stops the
  session there, naming the stage. An empty file is no stages. With
  `UI_HINTS=none` the session starts with a warning.

The stages count runs, not needs: `funnel.md` gets a table of how many
personas and runs reached each stage and where they stopped. Runs recorded
before the screen texts were saved are counted apart.

## Screen names (optional)

Every session counts the persona's friction by screen
([how-it-works.md](how-it-works.md#the-funnel)). A screen is keyed by its
title as the engine reads it from the screen texts. One screen can come out
under several titles (the app in two languages, a title that changes with
state). `<config>/screens.json` gives them one name:

```json
[
  {"id": "editor", "label": "Note editor",
   "pattern": "^(New note|Nowa notatka|Edit note)$"},
  {"id": "list", "label": "Notes list", "pattern": "^(My notes|Moje notatki)$"}
]
```

- A pattern is a regular expression matched, whatever the case, against the
  title alone (not the hint line): `^` and `$` anchor the whole title. The
  first entry that matches wins. A title no entry matches keeps its own text.
- `FUNNEL_SCREENS_FILE` in `config.sh` points to another file. The file is
  checked at the start like `funnel-stages.json`: a missing or duplicated
  id, or a missing or broken pattern, stops the session, naming the entry.
- The engine only reads this file; it belongs to the app's config, and
  adding it to an app's repository is the app owner's decision.


## The expert pass (optional)

`--expert` or `EXPERT=1` adds a UX expert's walk after the synthesis
([how-it-works.md](how-it-works.md#the-expert-pass)). Its settings, all
optional, in `config.sh` or the environment:

| Variable | Default | What |
|---|---|---|
| `EXPERT` | `0` | `1` runs the expert pass in every session; anything else but 0 or 1 stops the session |
| `EXPERT_STATE` | the first of `STATES` | the state the walk starts in; must be one of `STATES` |
| `EXPERT_LANG` | the first of `APP_LANGUAGES` | the app's language for the walk; must be one of `APP_LANGUAGES` |
| `EXPERT_MAX_STEPS` | `80` | its turns; the hypotheses come first, so a session with many losses needs more |
| `MODEL_EXPERT` | `MODEL_PERSONA` | the model of its turns and its report |
| `EXPERT_FOCUS` | empty | one more instruction, for a study aimed at one feature |

Pick for `EXPERT_STATE` a state with data in it, when the config has one. In a
fresh install most screens are empty, and an expert who has to create
everything first spends its turns on that instead of on the screens the
personas struggled with. `EXPERT_STATE=demo bash engine/run.sh … --expert-only
<session-dir>` sets it for one run without touching `config.sh`, as long as
`config.sh` does not set `EXPERT_STATE` itself or sets it as
`EXPERT_STATE="${EXPERT_STATE:-fresh}"`: a plain `EXPERT_STATE=fresh` there
wins over the environment. Its notes, the report and `expert.md` are in
`SYNTHESIS_LANG`.


## Replacing the engine's prompts

A study of another *kind* can replace the instructions too. A file in
`<config>/prompts/` wins over the engine's prompt of the same name (`persona.md`,
`report.md`, `synthesis.md`, `generator.md`, `claims.md`, and for the expert pass `expert.md`,
`expert-report.md` and `seeded-score-expert.md`), and `EVIDENCE_SECTIONS` names the
report headings whose bullets need a screenshot. `CLAIMS_SECTION` names the
report heading the claims reader reads to learn what the persona believes it
achieved (`Jak poszło|How it went` by default); a `report.md` override with
another first heading must set it.

