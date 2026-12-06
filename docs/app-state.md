# Setting up the app's state

A persona starts every run in a state the config prepared: a fresh install,
an account with weeks of data in it, a signed-in user, a link on the
clipboard. The state is set up by scripts in `config.sh`, before the persona
sees anything. No model clicks through the app to get there, and no persona
explores on its way to the screen its task starts from. This page is about
writing those scripts well.

Why it matters:

- **Comparable runs.** Every run of a state starts from the same data, so two
  sessions (before and after a fix) differ only in the build.
- **Turns go to the task.** A persona that has to create an account and
  enter ten items first spends its turns, and the study's money, on setup,
  and reports setup friction instead of what you wanted to study.
- **A known start for the outcome check.** The judge compares the app's
  state after the run with the state before it. A scripted start makes the
  difference the persona's work and nothing else.

## What happens before the first turn

For every run, in this order (`engine/lib/persona-loop.sh`):

1. `reset_app <state> <lang>`, at the device's own font size and theme (a
   reset that taps by coordinates would miss under a larger font).
2. `app_wait_ready 90`: the app must be up within 90 seconds.
3. The persona's device profile (`font_scale`, `dark_mode`), then a cold
   restart so the app comes up in it.
4. With a `capture_state` hook: the state before the run is read, then
   another cold restart.
5. `state_ready <state> <lang>`, when the config has it: anything a cold
   restart would lose (a share intent) or that goes stale (the clipboard).
6. The video starts, and the persona gets its first screenshot.

The persona never sees steps 1–5: they are not in its prompt, its screenshots
or the video. If any step fails, that run is recorded as `skipped` with
`reset failed` in `summary.json`, and the session goes on with the next run.

The expert pass uses the same `reset_app` with `EXPERT_STATE` and
`EXPERT_LANG`, at the device's own profile, without `capture_state`. It is
told the state's `STATE_DESC_` text.

## Defining the states

```bash
STATES="fresh demo"
STATE_DESC_demo="has used the app for a few weeks: several lists with a dozen items each"
STATE_PERSONA_demo="You have been using this app for a few weeks. Your lists are already in it."
```

- `STATES` lists every state; each one is a case of `reset_app`.
- `STATE_DESC_<state>` tells the persona generator what the state is, so it
  can pick a fitting state for each persona it writes.
- `STATE_PERSONA_<state>` is what the persona is told about its situation,
  in user terms. Say what is there and what the person did a moment ago
  ("you copied a link"), never how it was set up.
- A hand-written persona names its state in `start_state`. Its `materials`
  field says what the person has with them, for example the text on the
  clipboard or the newest photo in the gallery.

A focused study often has many narrow states. `examples/keeptaste/config-import/`
has eight: link, pasted text or photo, each on an empty or a full library.

## `reset_app`: from anything to a known state

`reset_app` must get from whatever the last run left to the named state,
every time, and return non-zero when it cannot. It runs in a subshell, so a
variable it sets does not survive it.

The engine's helpers do the common part on both platforms:

| Helper | Android | Web |
|---|---|---|
| `app_stop` | force-stop | close the pages, keep the storage |
| `app_clear` | `pm clear`: all app data gone | a fresh browser context: cookies, localStorage, IndexedDB and downloads gone |
| `app_set_locale <bcp47>` | the per-app locale | the browser's locale |
| `app_start` | launch | open `APP_URL` |
| `app_wait_ready <s>` | wait until the app is up | the same |
| `app_restart` | stop, start, wait | the same |

The fresh state is the same on every app:

```bash
fresh) app_stop; app_clear; app_set_locale "$2"; app_start ;;
```

A state with data needs a way to put the data in. In order of preference:

1. **Write the app's storage directly** when the platform lets you. On the
   web, after `app_clear` and `app_start`, `web_eval` runs JavaScript in the
   page. `examples/web-demo/` seeds five plants into `localStorage` from
   `seed-settled.js`, then restarts the app so it reads them:

   ```bash
   settled)
     app_stop; app_clear && app_set_locale en-US && app_start && app_wait_ready 30 &&
       web_eval "$(cat "$CONFIG_DIR/seed-settled.js")" >/dev/null && app_stop && app_start ;;
   ```

   On Android a debuggable build (a debug build is) lets `run-as` write the
   app's own files, with no change in the app. After the clear, while the app
   is stopped, write `shared_prefs/`, `databases/` or `files/`, then start it
   (a cold trial on a small app, 2026-12-06, did this):

   ```bash
   demo)
     app_stop && app_clear && app_set_locale "$(locale_for "$2")" &&
       adbs shell "run-as $APP_ID sh -c 'mkdir -p shared_prefs && cat > shared_prefs/store.xml'" \
         <"$CONFIG_DIR/seed-demo.xml" && app_start ;;
   ```

   The folder does not exist after a clear, hence the `mkdir -p`. A seed with
   dates should take them from the device (`adbs shell date +%F </dev/null`):
   an emulator's clock can be days off the host's.

2. **Use the app's own server or API.** A shell hook can call it with `curl`:
   create a test user, load fixtures, reset a database. Then put the session
   into the browser. A token the app keeps in `localStorage` goes in with
   `web_eval`. A cookie the page can write (not `HttpOnly`) goes in with
   `document.cookie`, as `examples/juiceshop/` does for its consent and
   language cookies. An `HttpOnly` session cookie has to come from the
   server. A test-only route that signs the test user in and redirects
   (`web_goto /test/sign-in?...`) does that through the browser itself.

3. **Restore a prepared snapshot through a script.** KeepTaste's `demo`
   state restores a curated backup with the app's own Restore flow, from a
   script in the app's repository (`scripts/reset-demo-library.sh`). The
   script drives the system file picker by fixed taps. It is slow (about 15
   seconds, plus the restore) and a tap sometimes misses, so the script
   checks the result and `reset_app` retries it once.

4. **Restart a server-side app.** `examples/juiceshop/` restarts its Docker
   container in every reset: the shop keeps its data on the server and builds
   its database anew when it starts, so a restart is its reset. Clearing the
   browser alone would leave the last persona's account and orders there.

A script that taps through the UI is still a script: deterministic, checked,
and invisible to the persona. Keep it as short as you can, check that it
landed, and run it at the device's own profile (the engine already does).

Things to avoid in a reset:

- relying on what the last run left behind;
- an `adbs shell` inside a pipe or a loop without `</dev/null`: it reads
  standard input and swallows what was meant for the next command;
- a reset that "usually" works and reports success when it did not: return
  non-zero, so the run is skipped instead of tested in the wrong state;
- real accounts or real credentials. Use a test account, and pass its secret
  through the environment (`TEST_PASSWORD="${TEST_PASSWORD:?}"` in
  `config.sh`) rather than a committed file;
- anything that leaves the app on a screen the persona's task does not start
  from. End on the app's normal start screen, or wherever the state's
  `STATE_PERSONA_` text says the person is.

On the web, a sign-in provider on another origin must be listed in
`WEB_ALLOWED_ORIGINS`, or the engine takes the page back when it navigates
there.

## `state_ready`: the last moment before the persona

Some things do not survive the cold restarts the engine makes after
`reset_app`: a share intent opens the app once, and a clipboard set too early
can be overwritten. `state_ready` runs after the last restart:

| Helper | What |
|---|---|
| `clipboard_set <file>` | the file's text on the clipboard, full Unicode (Android: emulator only, through a one-button page in Chrome served from the host on port 8765; it also turns off Chrome's first-run screens) |
| `gallery_add <file>` | a photo the person "already has" (Android: the gallery; web: a file the browser's file chooser offers, for this session) |
| `gallery_clear` | removes what earlier studies added; on Android they stay otherwise |
| `adbs <args>` | Android only: any adb command, e.g. a share intent with `am start -a android.intent.action.SEND …` |

After `clipboard_set` on Android, start the app again (`app_start`,
`app_wait_ready 30`): the helper went through Chrome and closed it.
`examples/keeptaste/config-import/` has a `state_ready` for every kind of
material.

## Reading the state: `capture_state`

`capture_state <before|after> <state> <lang>` prints what the app has stored,
as text. The engine runs it before and after each run, and the judge decides
per need whether the difference shows the need was met. Its rules are in the
comments of `engine/templates/config.sh` and in
[outcome-check.md](outcome-check.md). The ones that matter most:

- read only what is persisted: restart the app first, so an unsaved form
  does not count;
- never tap a control that changes data;
- print the same for the same state both times;
- cover every place a need can end up in.

On the web, read the app's storage with `web_eval` instead of the screen. It
is faster and exact. `examples/juiceshop/config/state.js` reads the signed-in
user, the basket, the addresses, the cards and the orders from the shop's own
API.

## Keeping the persona on its task

The setup puts the persona where its task starts. What keeps it on the task
is the persona itself:

- **Hand-written personas** (`--personas-file`) for a focused study. Each one
  has a `start_state` that matches its `materials`, and `needs` written as
  the person would say them ("You want to send this list to Piotr as plain
  text"). [focused-studies.md](focused-studies.md) has the setup.
- **Generated personas** for a first look, when you want to know what people
  attracted by the store listing try on their own. The generator picks their
  states from `STATE_DESC_*`.
- `patience.max_steps` and `MAX_STEPS` cap a run; `--max-steps` lowers the
  cap for one session. Generation writes that cap into each persona's
  patience, so generate with the `--max-steps` you will run with.
- `SYNTHESIS_FOCUS` and `EXPERT_FOCUS` aim the synthesis and the expert at
  one feature.

Inside its task a persona still decides every tap itself. That is the point
of the test: the engine never tells it where the button is.

## Checking the setup before a real session

First for free. `check-config.sh` calls no model:

```bash
bash "$PERSONA_LAB_ENGINE/check-config.sh" persona-lab/config --live
```

For every state, twice in a row, it runs `reset_app`, the wait,
`capture_state` with the cold restart after it, and `state_ready`, then takes
a screenshot. It fails a state whose reset or hooks fail, and one whose two
reads differ: a read that prints something changing by itself, or a reset
that leaves the first round's data behind. Open every
`<state>/start-1.png` it writes: that is what the persona starts from.
`--state` limits it to some states.

Then with the model, once the free check passes. Run one hand-written persona for one turn, without the synthesis. Here
`check-persona.json` is a `personas.json` with a single persona whose
`start_state` is the state you want to check:

```bash
bash "$PERSONA_LAB_ENGINE/run.sh" persona-lab/config \
  --personas-file persona-lab/config/check-persona.json --runs 1 --max-steps 1 --skip-synthesis
```

It costs the isolation check, one turn, the persona's report and the outcome
check: about $0.07 and 40 seconds on the example web app, measured once
(2026-12-06).
Then look at `<persona>/run-1/shots/shot-001.png`, which is exactly what the
persona would start from, and at `state-before.md`, which is what the judge
will compare against. A `skipped` run with `reset failed` in `summary.json`
means `reset_app`, `state_ready` or the restarts failed. The session log names
the state and the language. Repeat it for every state you changed, and run it
twice in a row: the second run shows whether the reset cleans up after the
first.
