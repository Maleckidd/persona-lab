# Setting up an app (once per app, no model calls)

Read this when the config directory has no `state.md` yet. Write two files, check one of them in the browser, show both to the user, and stop: do not start a session in the same turn. The user reads the brief and the states before any money is spent, because everything the personas will know comes from them.

## `CFG/brief.md`

The app's public description, as a user would read it before opening the app: a store listing, a landing page, the README's opening paragraph. Nothing from the source code, the spec or internal docs. The personas are built from this alone, and a brief that leaks how the app is built turns them into testers who know where the buttons are.

## `CFG/state.md`

Exactly this shape:

````markdown
# App
URL: http://127.0.0.1:3000/
Viewport: 390x844
Languages: en

# States
## fresh
Persona: You are opening the app for the first time; nothing of yours is in it yet.
Reset:
```js
localStorage.clear(); indexedDB.databases?.().then(d => d.forEach(x => indexedDB.deleteDatabase(x.name)));
```

# Read
```js
JSON.stringify(JSON.parse(localStorage.getItem('app-data') || '{}'), null, 1)
```
````

- `# App` may also have `Brief: <path>` (relative to `CFG`) when the description lives elsewhere; it then stands in for `CFG/brief.md`.
- `# App` has `Storage: memory` when the app keeps its data only in the open page, so that a reload brings it back to its first state (an in-memory test build, say). A session then reads the state without reloading. Such an app cannot have a state with a `Seed`. Find out before you write the line: add an entry through the app and reload; if it is gone, the app is `Storage: memory`.
- `Languages:` is the language, or a comma-separated list of languages, the personas think and report in (`pl`, `en, de`).
- Each state has a `Persona:` line (what the person knows about their situation, in the second person: where they stand, not what they want; their goals come from the personas, and a goal written here is handed to every persona that starts in this state), a `Reset:` script run in the page before a reload, and optionally `Seed:` (run after that reload, followed by another reload) and `Clipboard:` (the text the persona's `paste` action inserts).
- `# Read` is one JavaScript expression, with no trailing semicolon, that returns as text what the app has stored: sorted, without ids or timestamps, so the same state reads the same twice. The judge compares a read before a run with a read after it, so anything that changes on its own (a clock, a random id) shows up as something the persona did.
- Any script can be a path to a `.js` file relative to `CFG` instead of a code block.

Find where the app keeps its data before writing `# Read`: `localStorage` and `sessionStorage` keys, IndexedDB, cookies, or a server API the page can `fetch`. Reading the code is fine here; the agent is not a persona. `# Read` must see what a persona leaves behind in every start state, the way that state leaves them: an app that lets a visitor act without an account often keeps that work somewhere else than a signed-in user's (a guest cart in `sessionStorage`, a draft in `localStorage`, while the server API answers only for a signed-in user). Read every place a persona's work can land, and let the read say what each place holds, never only that nobody is signed in. One state, `fresh`, is enough to start. Add a state with a `Seed:` when the description promises something a first-time user cannot reach in a short session (a list that already has entries, something overdue).

## Check `# Read` in the browser before you report

This check is part of setup, not of the session: a session never re-checks it, and a `# Read` that reads nothing makes every verdict `not_met` or `unverifiable`.

The app's server must be running; the user starts it. If `URL` does not answer, say so and stop, with setup not done.

The browser tool must find its own browser. The Playwright MCP server pins a Playwright version and looks for that version's Chromium; started as `@playwright/mcp@latest`, a new release can want one the machine does not have, and the first browser call fails with `Executable doesn't exist at …`. Tell the user to install the matching one with that version's own CLI, `npx playwright@$(npm view @playwright/mcp@latest dependencies.playwright) install chromium`, and stop, with setup not done.

Build the check from files, the same way a session builds its scripts, so that the code you run is the code in `state.md`. Work in `CFG/runs/lite-check/` (inside the directory Claude Code runs in, where the browser may read files, and git-ignored with the rest of `runs/`), and leave it there: a repository's permission rules may ask before any `rm`. Save each code block verbatim with the Write tool (`<state>-reset.js`, `<state>-seed.js`, `read.js`); a script given as a path is used as it is. Then build:

```bash
# <wrap> is <skill>/scripts/wrap.sh and <dir> is <this directory>/CFG/runs/lite-check, both written out in full
# in every command, never as shell variables (see the session's rule on Bash calls); one command per call
# for each state; <W>, <H> and <URL> from "# App"
"<wrap>" "<dir>/reset-<state>.js" "async (page) => { await page.setViewportSize({ width: <W>, height: <H> }); await page.goto('<URL>'); await page.evaluate(() => {" "<the state's Reset source>" "}); await page.reload(); return 'reset'; }"
# only for a state with a Seed
"<wrap>" "<dir>/seed-<state>.js" "async (page) => { await page.evaluate(() => {" "<the state's Seed source>" "}); await page.reload(); return 'seeded'; }"
# once: two reads with a reload between them
"<wrap>" "<dir>/check.js" "async (page) => { const read = () => page.evaluate(() => (" "<the Read source>" ")); await page.waitForTimeout(500); const a = await read(); await page.reload(); await page.waitForTimeout(500); const b = await read(); return JSON.stringify({ same: a === b, first: a, second: b }); }"
```

For each state, run `reset-<state>.js`, then `seed-<state>.js` if there is one, then `check.js`, each with `browser_run_code_unsafe` and `filename`. `same` must be `true`; change `# Read` until it is, rebuild `check.js` and run it again. With `Storage: memory`, build `check.js` without the reload between the two reads, since a reload empties the app.

At least one check must also read a state that holds something the app itself stored. If no state has a `Seed`, add one entry through the app the way a user would: take a snapshot, click and type into the app's own form, save, then run `check.js` again without a reset. Add it from a start state as that state leaves a persona, without signing in or making an account unless the state says the person has one: the first thing a persona does is what the read has to see. If the app keeps a visitor's work and a signed-in user's in different places, check one entry of each. Do not write the entry into storage yourself. A hand-written entry only proves that `# Read` parses what you wrote, not what the app writes: field names, dates and defaults are exactly where a guessed read goes wrong, and a read that misses what the app stores turns every verdict of every session into `not_met` or `unverifiable`.

## The report to the user

Show both files. Say that the `# Read` check passed, and on what: which states, the two reads of each, and which entry the app stored for the non-empty read, and as whom (a visitor or a signed-in user). Say what `Languages:` is set to and how to change it. Say that the next step, a session, makes paid model calls (measured: about $0.011 per persona turn, $0.024 per persona for its report and $0.015 for each of its three verdicts; this agent's own tokens cost about twice as much again, $1.22–1.38 for three personas and 43–44 turns with Sonnet as the agent) and starts when they ask for it.
