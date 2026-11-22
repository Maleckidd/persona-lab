# web-demo: Plant Diary

Plant Diary is a fictional, deliberately small web app (vanilla HTML, CSS and
JS, no build, no network; the data lives in the browser's localStorage, so a
fresh browser context is a fresh install) plus a ready `PLATFORM=web` config
for it. Together they let you run a real persona session in Chromium from this
repository alone: no emulator, no other repository. Any likeness to a real app
is a coincidence.

## Needs

node 20+, `curl`, `jq`, `perl`, `ffmpeg` (for the video) and the `claude` CLI
authenticated for non-interactive use (see
[how it works](../../docs/how-it-works.md)). One-time setup, from the
repository root:

```bash
cd engine/web && npm ci && npx playwright install chromium
```

No emulator. check.sh runs on macOS and in CI (ubuntu); the one real session so far ran on macOS (see [Cost](#cost)).

## Run

Terminal 1, from the repository root. The engine neither starts nor stops the
app's server; leave this running:

```bash
node examples/web-demo/serve.mjs            # http://127.0.0.1:8765/ , open it to look first
```

Terminal 2, from the repository root:

```bash
# a smoke run: one generated persona, one run
bash engine/run.sh examples/web-demo/config --count 1 --runs 1

# the two hand-written personas (every web path below)
bash engine/run.sh examples/web-demo/config \
  --personas-file examples/web-demo/config/personas.json --runs 1 \
  --seeded examples/web-demo/config/seeded.json
```

Overrides: another port (`node examples/web-demo/serve.mjs 9000`, then
`APP_URL=http://127.0.0.1:9000/` for `run.sh`), `WEB_HEADED=1` to watch the
browser, `WEB_VIEWPORT=desktop` for a 1280x720 window with a mouse.

## Where the output goes

`examples/web-demo/runs/<session>/`, with the history and the findings ledger
in `runs/history/`. All of it is git-ignored (`runs/` in the root
`.gitignore`), so nothing tracked changes. A session that crosses midnight
changes every relative date in the app state (`state-new.md` would list every
plant): overrule its `outcome.json` by hand.

## What is in the config

- **Three states.** `fresh` (nothing in the app), `fresh_copied` (the same, with
  a plant's name on the clipboard) and `settled` (five plants, some overdue).
  `settled` is seeded with `web_eval` and `config/seed-settled.js` right after
  a clean start, then the app is restarted cold.
- **`capture_state`** reads the persisted state only: a cold reload, then the
  store itself (`config/state.js`). Plants are sorted by name and printed
  without ids or timestamps, with dates relative to today, so the same state
  reads the same twice and the engine's before/after difference is exactly what
  the persona changed.
- **The clipboard.** `state_ready` puts the name on the browser's clipboard for
  `fresh_copied`; the persona's `paste` action uses it. A fresh browser context
  (`app_clear`) also empties the clipboard.
- **`SYNTHESIS_SCOPE`.** The synthesis reads `app/` and `config/brief.md` only,
  in a snapshot, not this README or `config/seeded.json`, which list the planted
  defects. `verify-isolation.sh` proves it each session. `SYNTHESIS_SCOPE=` in the
  environment turns the scope off (the synthesis could then see the spoilers).
- **`expect` patterns** in `config/personas.json` check what the session left in
  the app, for example that the monstera is stored with "water every 7 days".

## The web paths it exercises

A native `<select>` (twice), `<input type="date">`, `confirm()` on delete, a
`target=_blank` Help page (a new tab; Back closes it), an external link the rig
blocks, `paste`, Back through the hash history, a font zoom of 1.3 and a dark
colour scheme. A tab the app opens is not in the video: it keeps showing the
page that opened it.

## Check it without a model

```bash
bash examples/web-demo/check.sh
```

Serves the app on a free port, loads the config as `run.sh` does and drives the
driver through the paths above: the pickers, the confirmation, the new tab, the
clipboard, a zoomed page, the three hooks and the planted defects. It prints
`N passed, M failed`, takes about a minute, calls no model and leaves nothing
behind. CI runs it in the `web-driver` job.

## Planted defects (spoilers)

The app has three usability defects on purpose, listed in
[`config/seeded.json`](config/seeded.json):

- **S1.** The Interval field of the add/edit form is labelled only "Interval"
  and offers bare numbers (1, 2, 3, 7, 14, 30) with no unit.
- **S2.** Recording that one plant was watered is only an unlabelled water-drop
  icon on its row; a plant's own screen has no way to do it.
- **S3.** The prominent "Watered today" button marks every plant as watered,
  with no confirmation and no undo.

Personas cannot read files, and the synthesis is scoped away from this README
and the manifest. Recall is scored on the personas' reports only. Every session
on this app is a session on a seeded build, so use `--seeded` for a full one: it
scores recall and keeps the planted defects out of the ledger. A smoke run
without it is fine, because the ledger lives in the git-ignored `runs/history`.

`config/personas.json` was written knowing the defects: recall from it is not
evidence. Use generated personas (`config/personas.override.md` gives the
generator hints without the defects) for a recall number.

## Cost

Measured once, on 2026-11-22 on macOS. That was the hand-written personas'
command above, run with `--max-steps 20`, Sonnet as the personas and Opus for
the synthesis and the scoring. It cost **$1.02** and took 4 min 44 s from
start to end.

| Part | Cost | Time |
|---|---|---|
| Isolation probes | $0.03 | 10 s |
| Maya, 15 turns | $0.25 | 96 s |
| George, 6 turns | $0.10 | 53 s |
| Synthesis | $0.57 | 111 s |
| Seeded scoring | $0.06 | 11 s |

Both runs ended `verified: met` with `self_report: consistent`, and none was
tainted. Recall was 3/3: S1 and S3 came up in the reports, and S2 as George's
wish for a "Water" label next to the drop. The synthesis also found a defect
nobody planted: Room starts preselected as "Living room", so Maya's office
cactus was saved in the wrong room. This is one session, so read it as an
example, not as a rate. With no `--max-steps`, generated personas, or more
runs, the cost grows with the number of turns.

## What it is not

Not evidence of anything. [`sample/`](../../sample) is the evidence. The
defects are deliberately simple, and a hand-written persona list that finds
them says nothing about a real study. The report headings and `actions.log`
descriptions stay in Polish because the engine writes them.
