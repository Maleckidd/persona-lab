# Setting persona-lab up on a new app: a runbook for coding agents

This page is for a coding agent working in an app's repository that has been
asked to set persona-lab up there and has never used it. Follow it in order.
Every step ends with a check. Do not skip one, and stop where it says stop.
A person can follow it too.

## What you are making, and the rules

persona-lab runs simulated users ("personas") on the real app, on an Android
emulator or in Chromium. A persona sees only screenshots and the app's public
description, and decides every tap itself. The engine then checks what the
persona said it achieved against what the app actually stored, and writes a
synthesis.

You will add this to the app's repository:

```
persona-lab/
  config/
    config.sh        settings and hooks: how to reset the app, how to read it
    brief.md         the app's public description, the only thing personas know
    …                optional: funnel-stages.json, screens.json, personas.json
  history/           written by sessions, tracked in git
  runs/              written by sessions, git-ignored
```

The rules:

1. **Nothing you run while setting up may call a model.** Every command on
   this page up to the last step is free. The isolation check, a persona run
   and a session cost money. They wait for the owner's go-ahead (step 12).
2. **Nothing about this app goes into the engine.** The engine is a separate
   clone and never names an app. Everything you write goes under
   `persona-lab/config/`.
3. **You may read the app's code; the personas must not learn from it.** The
   brief comes from the app's public description, never from the code. Do
   not put internal names, unreleased features or the roadmap in it.
4. **The app's starting state is set up by script.** A model never clicks
   through the app to prepare it: not you, not a persona.
5. **Do not commit** unless the owner asks.

## 1. Find the engine

`PERSONA_LAB_ENGINE` must point to `engine/` in a clone of persona-lab:

```bash
echo "$PERSONA_LAB_ENGINE"; ls "$PERSONA_LAB_ENGINE/run.sh"
```

If it is not set, ask the owner where their clone is (or to clone
https://github.com/Maleckidd/persona-lab). Do not search the disk for it. If
the owner named the path, export it yourself. A tool that runs each command
in a new shell forgets it between calls, so start every command on this page
with `export PERSONA_LAB_ENGINE=<path>/engine;`.

Then run the engine's own tests. They need no device and no model:

```bash
SELFTEST_SKIP_BROWSER=1 bash "$PERSONA_LAB_ENGINE/selftest.sh"   # ends with "N passed, 0 failed"
```

If many checks fail at once, a tool is probably missing: the engine needs
`bash`, `jq` and `perl`, plus `node` 20+ for a web app
([requirements](how-it-works.md#requirements)). `check-config.sh` names a
missing one. It prints a line that the browser tests were skipped. That is fine: for a
web app, step 10 drives the real browser anyway.

Read `$PERSONA_LAB_ENGINE/../CLAUDE.md` once. Most of it is about changing
the engine. For setting up an app, its "Setting up a new app" and "Running
real sessions" sections are the ones that matter.

**Check:** the selftest ends with `0 failed`.

## 2. Learn the app

Answer these questions from the code and the repository. Keep the answers:
they go into `config.sh` and into your report to the owner.

| Question | Where to look |
|---|---|
| Android or web? | `build.gradle(.kts)` and `AndroidManifest.xml` mean Android; `package.json` with a dev server means web |
| Android: the installed package id | `applicationId` in `app/build.gradle(.kts)`, plus any `applicationIdSuffix` of the build type you will install (a debug build is often `….debug`). `namespace` is the code's package, not the install id. A build without Gradle: read its build script (a renamed manifest package). Confirm on the device: `adb shell pm list packages \| grep <part>` |
| Android: how to build and install | usually `./gradlew assembleDebug`, then `app/build/outputs/apk/debug/app-debug.apk` |
| Web: the URL and how the server starts | the `dev` or `start` script in `package.json` and its port; or a staging URL the owner gives you |
| The UI's languages | `res/values-<lang>/strings.xml` on Android, the i18n files on the web |
| Where the user's data lives | Android: Room or SQLite, DataStore or SharedPreferences, files, a server. Web: `localStorage` keys, IndexedDB, cookies, a server API |
| Does using it need an account? | a sign-in screen at start, an auth library, a backend |
| Ways to put data in without the UI | an import or restore feature, a debug-only seed, a server API, fixtures |
| Ways to open a screen directly | Android: deep links (`<intent-filter>` with `<data android:scheme=…>` in the manifest). Web: routes |
| Text input with non-ASCII letters? | if the app is used in a language with letters beyond ASCII (ą, é, ü), Android needs `ANDROID_TYPING=ime` |
| The public description | the store listing, the landing page, the user-facing part of the README |

**Check:** you can say, in one line each, the platform, the package id or
URL, the languages, where data lives and how you will put data in.

## 3. Create the skeleton

```bash
mkdir -p persona-lab/config
cp -R "$PERSONA_LAB_ENGINE/templates/." persona-lab/config/
printf '\npersona-lab/runs/\n' >> .gitignore   # the leading newline guards a last line with none
```

Then remove what this study does not use. Only two files may go:

- `seeded.json`, which is only for a build with planted defects;
- `personas.override.md`, hints for the persona generator: fill it or delete it.

Keep `calibration/` as it is: the `/persona-test` command reads
`calibration/real-testers.md`, which stays a template until real testers'
feedback goes in. What remains is `config.sh`, `brief.md`, `calibration/` and
whichever of the two you kept.

The template `config.sh` is set up for Android, with the web lines commented
out. For a web app, `examples/web-demo/config/config.sh` (in the engine's
repository) is a complete web config to compare with: copy its structure, not
its app details.

`runs/` is scratch and stays out of git. `history/` (the findings ledger,
created by the first session) is meant to be tracked. Leave it alone now.
An example in the engine's repository ignores it only because it is an
example.

**Check:** `bash "$PERSONA_LAB_ENGINE/check-config.sh" persona-lab/config`
runs. It will fail on the brief until step 4. That is expected.

## 4. Write the brief

`brief.md` is everything a persona knows about the app before using it.

- Take it from the store listing: the name, the short description, the full
  description. If there is no listing, use the landing page or the
  user-facing introduction in the README.
- If none of those exists, ask the owner for the text. Do not write it from
  the code: a brief that lists every feature the code has gives the personas
  knowledge a new user lacks, and the test stops measuring discoverability.
- Write it in the listing's language. For another language in
  `APP_LANGUAGES`, add `brief.<lang>.md`. A persona reads the one in its own
  language, and `brief.md` when there is none. Use the listing's own text in
  that language. If there is none, leave the file out (personas then read
  `brief.md`) or translate it yourself and tell the owner in step 12 that the
  translation is yours and needs a look. Add nothing a translation does not
  need.
- Delete the template's whole text, including the `PERSONA-LAB-TEMPLATE`
  marker. The engine refuses to start while the marker is there.

**Check:** `check-config.sh` passes the brief line. A WARN about a short
brief means it holds less than a store listing would.

## 5. Fill the settings in `config.sh`

| Setting | Value |
|---|---|
| `APP_NAME` | the app's public name |
| `APP_ID` | Android: the installed package id from step 2. Web: any short name for the logs |
| `APP_REPO` | keep the template's line: the repository two levels above the config |
| `PLATFORM` | `android` or `web` |
| `ANDROID_SERIAL` | the emulator, usually `emulator-5554` (`adb devices`) |
| `ANDROID_TYPING` | `keys` for ASCII-only text; `ime` for other letters, which needs ADBKeyBoard `v2.5-dev` or later installed and enabled on the emulator ([writing-a-config.md](writing-a-config.md#typing-on-android-android_typing)). If it cannot be installed, keep `keys`, leave languages with such letters out of `APP_LANGUAGES`, and tell the owner |
| `APK`, `BUILD_CMD` | optional: built and installed before each session. `BUILD_CMD` runs in `APP_REPO`; `APK` is read from wherever `run.sh` is started, so make it absolute (`"$APP_REPO/app/build/…apk"`). Leave both empty to test whatever is installed |
| `APP_VERSION_CMD` | optional: a command, run in `APP_REPO`, that prints the app's version for the report, e.g. `git describe --always` |
| `APP_URL` | web: where the running app answers. The engine never starts the server. If sessions reset data the server keeps, point it at a test instance (step 7) |
| `WEB_VIEWPORT` | web: `phone` (the default) or `desktop` |
| `APP_LANGUAGES` | the languages personas may speak, from the UI's languages, e.g. `"en"` or `"pl en"` |
| `SYNTHESIS_LANG` | the language the owner wants the report in. The template sets `en`; with the line removed the engine uses `pl` |
| `ISOLATION_SENTINELS` | three to five words, separated by spaces, that exist only in the code: class names, internal terms, storage keys. Words only the API returns are fine: a persona sees only the screen. Confirm by hand (grep the UI strings) that none is shown to the user. `check-config.sh` checks the briefs, and `--live` the start screens. The isolation check looks for them in a persona's output |

Leave `PERSONA_COUNT`, `RUNS_PER_PERSONA`, `MAX_STEPS` and the models as the
template has them. The owner lowers them for a first try with options.

**Check:** `check-config.sh` says `config.sh loads`.

## 6. Decide the states

A state is a situation a persona starts in. Most apps need two:

- `fresh`: first launch after installing, no data;
- one with realistic data, such as `demo`: a person who has used the app for
  a few weeks.

Add a state only when a study needs a different start: signed in or not, a
link on the clipboard, an empty or a full list. A state name holds only
letters, digits and `_`. For every state write two texts:

```bash
STATES="fresh demo"
STATE_DESC_demo="has used the app for a few weeks: three folders with a dozen notes each"
STATE_PERSONA_demo="You have been using this app for a few weeks. Your notes are already in it."
```

- `STATE_DESC_` is for the persona generator: what the state is, so it can
  choose a fitting state for each persona.
- `STATE_PERSONA_` is what the persona is told, in a user's words. Say what
  is there and what the person just did ("you copied a link"). Never say how
  it was set up, and never name a screen or a button.

**Check:** `check-config.sh` passes every `state …: STATE_PERSONA_… is set`
line.

## 7. Write `reset_app`

`reset_app <state> <lang>` must take the app from whatever the last run left
to the named state, launched, every time. It must return non-zero when it
cannot: chain its steps with `&&`. A failed reset skips that run. A reset
that reports success when it did not puts a persona in the wrong state.

`fresh` is the same on every app:

```bash
reset_app() {
  case "$1" in
    fresh) app_stop; app_clear && app_set_locale "$(locale_for "$2")" && app_start ;;
    demo) … ;;
    *) return 1 ;;
  esac
}
locale_for() { case "$1" in pl) echo pl-PL ;; *) echo en-US ;; esac; }
```

On the web `app_clear` is a fresh browser context (cookies, `localStorage`,
IndexedDB gone) and `app_start` opens `APP_URL`. The same lines work on both
platforms. On the web `app_set_locale` sets the browser's language
(`navigator.language`, `Accept-Language`). That is enough for an app that
follows the browser. An app that keeps its own language choice (in
`localStorage`, in the account) needs that choice seeded as well. Look at the
start screenshot of each language in step 10 either way.

**Never reset the owner's own data.** A reset overwrites or deletes data
every run. If the app's data lives in a server you would reset, run a
separate test instance for persona-lab: its own port, its own data file or
database, ideally under `persona-lab/runs/`. Write a small start script in
the config (`persona-lab/config/serve.sh`) that starts it that way, and point
`APP_URL` at it. Make the reset refuse to touch any other path. Pick a port
the app's own dev server does not use. A sketch for a server that keeps its
data in a file named by an environment variable:

```bash
# persona-lab/config/serve.sh: the test instance, started by hand, left running
cd "$(dirname "$0")/../.." || exit 1
mkdir -p persona-lab/runs
DATA_FILE="$PWD/persona-lab/runs/test-data.json" PORT=4390 exec node server.js
```

```bash
# in config.sh
APP_URL="http://127.0.0.1:4390/"
TEST_DATA="$APP_REPO/persona-lab/runs/test-data.json"
data_write() {   # <state>
  case "$TEST_DATA" in "$APP_REPO"/persona-lab/runs/*) ;; *) return 1 ;; esac
  case "$1" in
    fresh) printf '%s\n' '{"items":[]}' >"$TEST_DATA" ;;
    *) node "$CONFIG_DIR/seed-$1.mjs" "$TEST_DATA" ;;
  esac
}
reset_app() {
  app_stop   # not chained: it may fail when nothing is running
  data_write "$1" && app_clear && app_set_locale "$(locale_for "$2")" && app_start
}
```

The variable, the port and the empty data shape are this sketch's; take the
app's own from step 2.

For a state with data, pick the first way that fits what you found in step 2:

| The app keeps its data | Put the data in |
|---|---|
| web, in the browser (`localStorage`, IndexedDB) | after `app_start && app_wait_ready 30`, run a seed script with `web_eval "$(cat "$CONFIG_DIR/seed-demo.js")"`, then `app_stop && app_start` so the app reads it. Example: `examples/web-demo/config/` |
| on a server that reads a data file you can write (a JSON file, SQLite) | the test instance's file, written directly by `reset_app` (an empty file for `fresh`, a seed script for the rest). If the server caches the file, restart the test instance. Check that the app shows the data after `app_start`. Sketch above |
| on a server (web or Android) | reset or seed it through the server's API with `curl`, or restart its container if it rebuilds its data on start (`examples/juiceshop/`). Then sign the browser in: a token the app keeps in `localStorage` goes in with `web_eval`; a cookie the page can write goes in with `document.cookie`; an `HttpOnly` cookie needs a test-only sign-in route opened with `web_goto` |
| Android, on the device, with an import or restore feature | push a prepared file with `adbs push` and drive the app's own import by script. KeepTaste does this (`examples/keeptaste/`): slow and sometimes flaky, so check the result and retry once |
| Android, on the device, debuggable build (a debug build is) | write the app's files directly with `run-as`, no change in the app: after `app_stop && app_clear`, and before `app_start`, run `adbs shell "run-as $APP_ID sh -c 'mkdir -p shared_prefs && cat > shared_prefs/<name>.xml'" < "$CONFIG_DIR/seed-demo.xml"` (the same for `databases/` or `files/`). The folder does not exist after a clear. `capture_state` reads them back with `run-as $APP_ID cat …`; a missing file there means no data yet, not a failure |
| Android, on the device, with nothing of the above | ask the owner. A debug-only way to load fixtures (an intent, a deep link) is the fastest and most reliable reset, but it changes the app's code, so it is the owner's decision |

When a script has to tap in the app, tap by text, not by coordinates. A
persona's larger font moves everything, and the engine resets at the
device's own profile only to give coordinate taps a chance. This helper finds
a control by its text or label (`ui_nodes` prints clickable, x1, y1, x2, y2,
text, label) and returns non-zero when it is not on screen:

```bash
tap_text() {   # <exact text or label>
  local n
  n="$(ui_nodes | awk -F'\t' -v t="$1" '$6 == t || $7 == t { print; exit }')"
  [ -n "$n" ] || return 1
  # shellcheck disable=SC2046 # four numbers, split on purpose
  set -- $(printf '%s\n' "$n" | cut -f2-5 | tr '\t' ' ')
  tap_dev $((($1 + $3) / 2)) $((($2 + $4) / 2))
}
```

Things that break resets, all seen in practice:

- **A first screen with no text.** `app_wait_ready` waits until the app's
  screen shows some text. An image-only splash that never ends, or a screen
  of icons, never counts as ready.
- **First-run screens.** An onboarding carousel or a permission prompt
  belongs in `fresh` if the study is about first use. In a data state, get
  past it by script, or the persona spends its turns there.
- **Leftovers.** Anything outside the app's own data (a file in Downloads, a
  photo in the gallery, an account on a server) survives `app_clear`. Reset
  it too, or `gallery_clear` it.
- **Sign-in on another origin** (web): list it in `WEB_ALLOWED_ORIGINS`, or
  the engine takes the page back when it navigates there.
- **The device's clock is not the host's.** An emulator's date can be days
  off. If the app shows "today" or counts per day, build seed dates from the
  device (`adbs shell date +%F </dev/null`), not from the host, and read them
  the same way. The two reads in step 10 agree either way; only the
  screenshot shows a state that looks empty.
- **`adbs shell` reads standard input.** Inside a pipe or a loop it swallows
  the input meant for the next command. Give it `</dev/null` unless you are
  feeding it a file on purpose.
- **Real accounts and real secrets.** Use a test account. Pass its secret
  through the environment (`TEST_PASSWORD="${TEST_PASSWORD:?}"`), never in a
  committed file.

The full guide, with every helper, is [app-state.md](app-state.md).

**Check:** wait for step 10, which runs it.

## 8. `state_ready`, only if a state needs it

Some things do not survive the cold restarts the engine makes after
`reset_app`. Put them in `state_ready <state> <lang>`, which runs right before
the persona's first screenshot:

- text the person "just copied": `clipboard_set "$CONFIG_DIR/clipboard/link.txt"`
  (on Android, emulator only; follow it with `app_start && app_wait_ready 30`);
- a photo the person "already has": `gallery_add "$CONFIG_DIR/photos/card.jpg"`;
- Android, an app opened from a share: `adbs shell am start -a android.intent.action.SEND …`.

Return 0 for states that need nothing.

## 9. Write `capture_state`

Without it the engine takes every persona's "done" on trust. With it the
engine reads the app before and after each run, and a judge decides from the
difference whether each need was met. It is the most valuable hook after
`reset_app`.

`capture_state <before|after> <state> <lang>` prints, as plain text, what the
app has stored now:

- **Read only what is saved.** Restart the app first (`app_stop`, then
  `app_start` or a deep link), so an unsaved form does not count.
- **Change nothing.** Never tap a control that changes data.
- **Print the same for the same state.** Sort lists. Leave out what changes
  by itself (a clock, a random id). The engine takes the lines that are new
  in the second read as what the persona did.
- **Cover every place a need can end up in.** What the hook does not read,
  the judge sees as missing.

On the web, read the storage or the app's API with `web_eval`. It is exact
and fast. `web_eval` waits for a promise, so a script may `fetch` the app's
API inside `(async () => { … })()` and return a string
(`examples/web-demo/config/state.js`, `examples/juiceshop/config/state.js`).
A server's data file that the engine's machine can read may also be read
directly (with `jq`), but the app's API is what a user's work went through:

```bash
capture_state() {
  app_stop && app_start && app_wait_ready 30 || return 1
  web_eval "$(cat "$CONFIG_DIR/state.js")"
}
```

On Android, open each screen that shows saved data (deep links are best) and
read its texts with `ui_collect` (scrolls) or `ui_nodes` (rows whose texts
repeat). `examples/keeptaste/config/config.sh` reads a library this way.

**Check:** step 10 runs it twice and compares.

## 10. Check the setup, live and free

Start the device or the server:

- Android: `emulator -list-avds`, then
  `emulator -avd <name> -gpu host -no-snapshot-save &`. Install the build
  (`adb install -r <apk>`). With `ANDROID_TYPING=ime`, install and enable
  ADBKeyBoard.
- Web: start the app's server (or the test instance from step 7) and leave it
  running. As an agent, start it in the background and keep its process id,
  since the next command may run in a new shell:
  `bash persona-lab/config/serve.sh >persona-lab/runs/serve.log 2>&1 & echo $! >persona-lab/runs/serve.pid`
  (with `exec` in the script, that id is the server's). Stop it when you are
  done (step 12): `kill "$(cat persona-lab/runs/serve.pid)"`. The browser driver needs a one-time install
  in the engine clone: if `ls "$PERSONA_LAB_ENGINE/web/node_modules/playwright"`
  fails, run `(cd "$PERSONA_LAB_ENGINE/web" && npm ci && npx playwright install chromium)`.
  It writes only git-ignored files in the clone. If the owner said not to
  touch the clone, ask them to run it.

Then:

```bash
bash "$PERSONA_LAB_ENGINE/check-config.sh" persona-lab/config          # files only
bash "$PERSONA_LAB_ENGINE/check-config.sh" persona-lab/config --live   # the app, every state twice
```

`--live` checks one language: the first of `APP_LANGUAGES`, or the one given
with `--lang`. With more than one language, run it once per language, each
into its own folder:

```bash
bash "$PERSONA_LAB_ENGINE/check-config.sh" persona-lab/config --live --lang pl --out persona-lab/runs/check-pl
```

`--state fresh,demo` limits it to some states. Without `--out` each run
writes a new `persona-lab/runs/check-<time>/`. They are git-ignored scratch.
Delete old ones whenever you like.

`--live` does, for every state and twice in a row, what a session does before
a persona's first turn: `reset_app`, the wait, `capture_state` and a cold
restart, `state_ready`, then a screenshot. It calls no model. The second
round starts from what the first left, so a reset that does not clean up
shows as two reads that differ.

Then look at the results yourself:

- open every `<state>/start-1.png`: it is exactly what a persona will start
  from. Is it the screen the state's `STATE_PERSONA_` text describes, with
  the data it promises?
- read every `<state>/state-1.md`: is everything a persona could create or
  change in it?

Fix and repeat until `--live` ends with `0 failed` and the screenshots look
right. A WARN is worth reading. It does not block.

**Check:** `0 failed` with `--live`, and you have looked at every start
screenshot.

## 11. Tell the app's agents

So the next agent finds all this without you:

- copy `$PERSONA_LAB_ENGINE/../integrations/claude-code/persona-test.md` to
  `.claude/commands/persona-test.md` (Claude Code's `/persona-test`);
- add the paragraph from [usage.md, step 8 of "Before the first
  session"](usage.md#before-the-first-session) to the app's `CLAUDE.md` or
  `AGENTS.md`. If the app has neither, create `CLAUDE.md` with just that
  paragraph, plus how to start the server or test instance if step 7 added
  one, and tell the owner you created it.

Optional, and worth it once the first session has run: `funnel-stages.json`
and `screens.json`, which name the app's flow stages and screens for the
funnel ([writing-a-config.md](writing-a-config.md#funnel-stages-optional)).
Take their patterns from the UI's strings, in every language.

## 12. Stop and report to the owner

Do not run anything that costs money. Stop any server or other background
process you started. Report:

- what the app is, as you found it: the platform, the package id or URL, the
  languages, where the data lives;
- the states, each with the path of its `start-1.png`, and how each one is
  reset;
- what `capture_state` reads, and what it cannot read;
- the warnings `check-config.sh` still gives, and anything you could not do
  (a seed that needs a change in the app, a missing test account);
- every choice you made that the owner may want otherwise (a translated
  brief, a test port, the viewport), and every question you would have asked;
- the files you created or changed;
- the next steps, which all need the owner's go-ahead, with their cost:

| Step | Command | Cost |
|---|---|---|
| the isolation check | `bash "$PERSONA_LAB_ENGINE/verify-isolation.sh" persona-lab/config --with-control` | $0.06 and about 20 s on the example web app (three calls with the persona model), measured once |
| one persona, one turn, per state | [app-state.md](app-state.md#checking-the-setup-before-a-real-session) | about $0.07 and 40 s each on the example web app (the session's own isolation probes $0.03, the turn, report and outcome check $0.04), measured once |
| a smoke run | `bash "$PERSONA_LAB_ENGINE/run.sh" persona-lab/config --count 1 --runs 1` | one persona run was $0.17–0.66 on the example app, plus the generator and the synthesis |
| a full session | `bash "$PERSONA_LAB_ENGINE/run.sh" persona-lab/config` | about $6.6 on the example app |

Then wait. When the owner says go, run them in that order, each in the
background under `caffeinate -i` on macOS, and read the results as
[usage.md](usage.md#what-to-read-after-a-session) describes.

## When something fails

| You see | It means |
|---|---|
| `missing …/config.sh (copy engine/templates/config.sh)` | step 3 was skipped, or the path is wrong |
| `… is still the template — write the brief first` | the `PERSONA-LAB-TEMPLATE` marker is still in `brief.md` |
| `config.sh must set APP_ID` / `… ANDROID_SERIAL` / `… APP_URL (PLATFORM=web)` | that setting is missing for the platform |
| `device emulator-5554 not connected` | the emulator is not running, or `ANDROID_SERIAL` names another one |
| `ANDROID_TYPING=ime needs ADBKeyBoard` | install ADBKeyBoard, or set `ANDROID_TYPING=keys` |
| `the app does not answer at …` | the web app's server is not running at `APP_URL` |
| `… is not installed on …` | install the build, or `APP_ID` is not the installed package id (check the build type's suffix) |
| `reset_app returned non-zero` | a step in the reset failed; run its lines by hand to find which |
| `the app was not ready 90 s after reset_app` | the app did not start, crashed, or shows no text on its first screen |
| `capture_state read differently the second time` | the read prints something that changes by itself, or the reset leaves data behind; `diff` the two files |
| a run `skipped` with `reset failed` in a session's `summary.json` | the same as the three lines above, during a session |
