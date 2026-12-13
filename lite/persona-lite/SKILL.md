---
name: persona-lite
description: Usability-test a running web app with simulated users (persona-lab lite). Personas written from the app's public description use the real app in a browser, one screenshot at a time, as isolated tool-free model calls that cannot see the code; the app's stored state is read before and after each run, so a persona's claim of success is checked against what was saved. Use this whenever the user wants to know whether real people could manage their web app or a flow in it, asks for a usability test, user testing, persona testing, a UX check with simulated or synthetic users, or "would a new user figure this out", even if they never say "persona". First use sets up a config with no model calls; a session costs money and starts only when the user asks for one. Claude Code only (needs the Playwright MCP server and the claude CLI). Web apps only; for Android apps, a findings ledger, a need funnel or an expert pass, point to the full persona-lab engine instead (github.com/Maleckidd/persona-lab, engine/run.sh).
allowed-tools: Bash("${CLAUDE_SKILL_DIR}/scripts/ask.sh" *) Bash(${CLAUDE_SKILL_DIR}/scripts/ask.sh *) Bash("${CLAUDE_SKILL_DIR}/scripts/cost.sh" *) Bash(${CLAUDE_SKILL_DIR}/scripts/cost.sh *) Bash("${CLAUDE_SKILL_DIR}/scripts/wrap.sh" *) Bash(${CLAUDE_SKILL_DIR}/scripts/wrap.sh *) Bash("${CLAUDE_SKILL_DIR}/scripts/fill-rig.sh" *) Bash(${CLAUDE_SKILL_DIR}/scripts/fill-rig.sh *) Bash("${CLAUDE_SKILL_DIR}/scripts/render.sh" *) Bash(${CLAUDE_SKILL_DIR}/scripts/render.sh *) Bash("${CLAUDE_SKILL_DIR}/scripts/start-run.sh" *) Bash(${CLAUDE_SKILL_DIR}/scripts/start-run.sh *) Bash("${CLAUDE_SKILL_DIR}/scripts/turn.sh" *) Bash(${CLAUDE_SKILL_DIR}/scripts/turn.sh *) Bash("${CLAUDE_SKILL_DIR}/scripts/finish.sh" *) Bash(${CLAUDE_SKILL_DIR}/scripts/finish.sh *) Bash("${CLAUDE_SKILL_DIR}/scripts/new-session.sh" *) Bash(${CLAUDE_SKILL_DIR}/scripts/new-session.sh *) Bash("${CLAUDE_SKILL_DIR}/scripts/isolation.sh" *) Bash(${CLAUDE_SKILL_DIR}/scripts/isolation.sh *) Bash("${CLAUDE_SKILL_DIR}/scripts/personas.sh" *) Bash(${CLAUDE_SKILL_DIR}/scripts/personas.sh *) Bash("${CLAUDE_SKILL_DIR}/scripts/dialog.sh" *) Bash(${CLAUDE_SKILL_DIR}/scripts/dialog.sh *)
---

# persona-lab lite

A usability session in which you, the agent, are the test rig. Each persona is a separate, tool-free model call that sees only the screenshots you take; you perform its actions exactly and judge nothing yourself. Then the app's stored state, read before and after, decides what each persona actually achieved. The value of the result rests on two things: the personas cannot see the code, and nobody helps them. Everything below protects one or the other.

`${CLAUDE_SKILL_DIR}` is this skill's directory; if you see that placeholder unexpanded, it is the directory holding this file. Run the scripts under `${CLAUDE_SKILL_DIR}/scripts/` by that absolute path, in double quotes, exactly as written below (`"<skill dir>/scripts/turn.sh" <args>`): they are pre-approved under exactly that form, and a call written another way (a variable, a relative path, `bash <script>`, a chain) asks the user or is refused.

Arguments (`$ARGUMENTS`): the config directory (default `persona-lite/`), `--personas F` (a personas JSON file to use instead of generating), `--count N` (personas to generate, default 3), `--max-steps N` (turn cap per persona, default 20), `--model M` (the personas' model, default `sonnet`). `CFG` is the config directory, relative to the directory Claude Code runs in; `S` is the session directory.

## 0. Before anything

- You need a browser tool that runs Playwright code and saves a screenshot to a file: the Playwright MCP server (`browser_run_code_unsafe`, `browser_evaluate`, `browser_handle_dialog`). Its tool names may carry a prefix (`mcp__<server>__browser_run_code_unsafe`) and may need loading with ToolSearch first. If it is not there, stop and say so. You also need `claude` (logged in), `jq`, `perl`, `base64` and `node` on PATH.
- The app must be a web app the user can run. For an Android app, say that lite covers web apps only and point to the full persona-lab engine, which drives an Android emulator: https://github.com/Maleckidd/persona-lab, run as `engine/run.sh <config-dir>`, set up on a new app by its `docs/agent-setup.md` (free up to the first paid call). Do not set up a web config for it or start anything. For a desktop app, say that neither lite nor the engine drives one.
- If `CFG/state.md` does not exist, read `${CLAUDE_SKILL_DIR}/references/setup.md`, do what it says, and stop. Where it says `<skill>`, it means `${CLAUDE_SKILL_DIR}`. Otherwise go on.
- A session makes paid model calls: about $0.011 per persona turn, plus about $0.07 per persona for its report and three verdicts (measured: two personas of 6 turns each cost $0.18 with one verdict each), plus your own tokens, which cost about as much again or more (measured: $0.51 for those two personas, $1.2–1.4 for three personas of 43–44 turns). Start one only if the user asked for a session, and say what you expect it to cost first.

### The config, `CFG/state.md`

`# App` gives `URL`, `Viewport` (`WxH`), `Languages` and optionally `Brief: <path>` (else the brief is `CFG/brief.md`) and `Storage: memory` (the app keeps its data only in the open page, and a reload empties it). `# States` has one `## <name>` per start state, each with a `Persona:` line, a `Reset:` script, and optionally `Seed:` and `Clipboard:`. `# Read` is one JavaScript expression returning the stored state as text. A script is a fenced code block or a path relative to `CFG`. The full format is in `${CLAUDE_SKILL_DIR}/references/setup.md`.

## 1. The session directory and the isolation check

Work from the directory Claude Code runs in, with Bash, for the whole session. If a Bash call is refused, stop, say which step was refused and where S is, and do not work around it. The bundled scripts do every step that makes a directory, writes a file from a transcript or checks one; besides them you need Bash only to read a file (`cat`). Write a file of your own (a script source, the summary) with the Write tool, and change `.gitignore` with the Edit tool. Never `cd`: a changed directory carries over to the next Bash call and moves the place the browser may write to; use absolute paths. Write `S`, `CFG` and every other path out in full in each command, never as a shell variable, and give each Bash call one command, without `&&`, `;` or `rm`: the repository's permission rules may ask about any command they cannot check, a variable or a chain included, and a call to a bundled script written out in full is the one form the skill allows without asking. Run the steps of a turn one after another, never as parallel tool calls.

1. `"${CLAUDE_SKILL_DIR}/scripts/new-session.sh" CFG` makes S, `<this directory>/CFG/runs/lite-<YYYYmmdd-HHMMSS>`, and prints it as an absolute path with `runs_ignored`; every `R` below is absolute too, because the browser needs absolute paths. A new session always gets a new S; leave earlier sessions alone. If `runs_ignored` is `false`, add `runs/` under CFG to `.gitignore`, and `.playwright-mcp/` too if the browser tool made one here.
2. Every persona turn, report and verdict reaches a model through one command, and only through it:

   `"${CLAUDE_SKILL_DIR}/scripts/ask.sh" <model> <system-prompt-file> <message-file> <out.jsonl> [image.png]`

   It runs `claude -p` with no tools, no MCP servers, no settings, no `CLAUDE.md`, no memory and a clean environment, in a fresh empty directory, with a `HOME` that holds the login but not the account's name and email. It prints the reply text and keeps the full transcript in `<out.jsonl>`. It warns `ISOLATION WARNING` if the call left a file behind. The scripts below call it for you; you never need to call it yourself. `"${CLAUDE_SKILL_DIR}/scripts/cost.sh" <dir>` totals the cost of every transcript under a directory, and `"${CLAUDE_SKILL_DIR}/scripts/render.sh" <template> <out> NAME=value NAME=@file …` fills a prompt's `{{NAME}}` placeholders and fails if one is left unfilled.
3. **The isolation check.** `"${CLAUDE_SKILL_DIR}/scripts/isolation.sh" <S>` writes a random token to `S/isolation/canary.txt`, asks a tool-free haiku call to read it, and checks the transcript: no tools, no MCP servers, the token nowhere in it, no `ISOLATION WARNING`, no personal data the probe was given. It writes `S/isolation.md` and prints `PASS`, or `FAIL` with the reasons. On `FAIL`, stop the session and report it: a persona that can read files can read the app's code. The canary stays in S, which git ignores.

## 2. The personas

`"${CLAUDE_SKILL_DIR}/scripts/personas.sh" <S> <the brief file> "<Languages>" "<one line per state: - <name>: <its Persona line>>" <--count> <--max-steps> [F]`. With `--personas F` it copies F to `S/personas.json`; otherwise it asks opus for the personas from the generator prompt and the brief. Either way it checks every persona has an id, needs and a start state from the config, and prints one line per persona with its `id`, `start_state` and `max_steps`. If it fails, stop and say why. Do not edit the personas, whichever way they came.

## 3. Browser scripts, built once per session

How the browser tools behave, so you do not have to find out:
- `browser_run_code_unsafe` runs one `async (page) => …` function. It has no `require` and no file access, and nothing it defines survives to the next call, though what it sets on the page's `window` stays until the page reloads. With `filename` it runs a file instead, which must be inside the directory Claude Code runs in (S is). It echoes the code it ran, so build each script once as a file in S and run it by `filename`.
- Its result comes back only into your context. To get a value into a file without retyping it, use `browser_evaluate` with `filename`: it saves the value as a JSON string, which `finish.sh` turns back into text.

For each `Reset`, `Seed` and `# Read` that is a code block, save the block verbatim with the Write tool to `S/src/<state>-reset.js`, `S/src/<state>-seed.js`, `S/src/read.js`; one that is a path is used as it is. Then build the scripts with `${CLAUDE_SKILL_DIR}/scripts/wrap.sh <out.js> <before> <source.js> <after>`, which copies the source byte for byte and fails with `DOES NOT PARSE` if the result is not one function:

```bash
# for each state used; <W>, <H> and <URL> from "# App"
"${CLAUDE_SKILL_DIR}/scripts/wrap.sh" "<S>/reset-<state>.js" "async (page) => { await page.setViewportSize({ width: <W>, height: <H> }); for (const p of page.context().pages()) if (p !== page) await p.close(); await page.goto('<URL>'); await page.evaluate(() => {" "<the state's Reset source>" "}); await page.reload(); return 'reset'; }"
# only for a state with a Seed
"${CLAUDE_SKILL_DIR}/scripts/wrap.sh" "<S>/seed-<state>.js" "async (page) => { await page.evaluate(() => {" "<the state's Seed source>" "}); await page.reload(); return 'seeded'; }"
"${CLAUDE_SKILL_DIR}/scripts/wrap.sh" "<S>/read.js" "async (page) => { await page.reload(); await page.waitForTimeout(500); await page.evaluate(() => { window.__liteRead = () => (" "<the Read source>" "); }); return 'ready'; }"
```

The reload before a read makes it read what the app stored, not what the page still holds. With `Storage: memory` there is nothing stored past the page, and a reload would empty the app before the read: leave `await page.reload(); await page.waitForTimeout(500); ` out of `read.js`, and leave the reload out of the first screenshot in §4 (the reset has just reloaded). Such a state cannot have a `Seed`, whose reload would empty it too.

**Reading the state** into `R/state-<when>.json` is two steps: run `S/read.js` by `filename`; then call `browser_evaluate` with the function `() => window.__liteRead()` and `filename` `R/state-<when>.json`. `finish.sh` turns both reads into text.

## 4. One persona run

For each persona `P`, one after another (they share one browser):

1. **Prepare.** `"${CLAUDE_SKILL_DIR}/scripts/start-run.sh" <S> <P.id> <the brief file> "<P.start_state's Persona line>" <WxH> <--max-steps> ["<the start state's Clipboard text>"]`, the last argument only for a state with a `Clipboard:` line. It writes `R=S/<P.id>/` with `persona.json` (without the fields the persona must not see) and the persona's system prompt, and prints `R` and the turn cap.
2. **Start state.** Run `S/reset-<P.start_state>.js`, then `S/seed-<P.start_state>.js` if there is one. Read the state into `R/state-before.json`. Take the first screenshot: `async (page) => { await page.reload(); await page.waitForTimeout(800); await page.screenshot({ path: '<R>/shots/shot-001.png' }); }`.
3. **The turns**, `n = 1, 2, …` up to the cap. Each turn is two tool calls, a turn and a rig:
   - `"${CLAUDE_SKILL_DIR}/scripts/turn.sh" <R> <n> <cap> <--model> [<the rig result>]`. The last argument is what the previous turn's rig returned, exactly, as one single-quoted argument (write each `'` in it as `'\''`); leave it out when the rig returned nothing or there was no rig. The script sends the persona its screenshot, its earlier notes and that result, logs the reply, and prints one JSON line.
   - `"invalid": true`: nothing is performed; the script has already copied the screenshot and written the note for the persona. Go to the next turn.
   - `"end": true` (`done` or `give_up`): the run is over.
   - A `dialog` action while a dialog is open: follow the dialog rule below.
   - Any other action: `turn.sh` has filled the rig with it and printed its path as `rig`. Run it (below), and pass what it returned to the next turn.
   - Reaching the cap without `done` or `give_up` means the outcome is `max_steps`.
4. **The end state.** Read the state into `R/state-after.json`.
5. **Report, evidence rule and verdict.** `"${CLAUDE_SKILL_DIR}/scripts/finish.sh" <S> <P.id> <done|give_up|max_steps> "<the persona's reason, or empty>" <--model>`. It asks the persona for its report, drops every problem or wish that cites no screenshot of this run, asks three judges at once for a verdict per need against the two state reads, keeps per need the verdict two of them agree on (with every vote, in `votes`), and writes `R/outcome.json` (with `self_report`: `overclaimed`, `underclaimed`, `mixed` or `consistent`). If it fails, say so; if you have to run it again, it keeps the earlier verdict's transcript rather than overwriting it, and the summary says that it ran twice and why.

### The rig

Every action except `done`, `give_up` and an answer to an open dialog goes through `${CLAUDE_SKILL_DIR}/assets/rig.js`. `turn.sh` fills it with the action it just logged, copied from the reply and never retyped, with the path of `next_shot` and the run's clipboard, and saves it as `R/rig.js`. Run `browser_run_code_unsafe` with `filename` set to the printed `rig` path, and pass its result to the next `turn.sh` (empty means none). The rig performs the action, closes any new tab and shows its page instead, describes an open drop-down, and saves the next screenshot.

**The dialog rule.** A browser dialog (`confirm`, `alert`, `prompt`) stops the rig before its screenshot, and the tool's output shows a modal state with the dialog's message instead of a result. While it is open no tool but `browser_handle_dialog` works, and a native dialog would not be on a screenshot anyway. Count by the files, not by turns: the rig that opened the dialog was to save `shot-<m>` and did not. Run `"${CLAUDE_SKILL_DIR}/scripts/dialog.sh" <R> <confirm|alert|prompt> "<the dialog's message>"`: it copies the screenshot the persona just answered to `shot-<m>` (the page behind the box has not changed) and tells the persona about the box and its buttons in `R/feedback.txt`. The persona answers with `{"type": "dialog", "button": "..."}`: do not fill or run the rig for it. Call `browser_handle_dialog` (`accept` true for OK, false for Cancel), then take `shot-<m+1>`, the `next_shot` that `turn.sh` printed for the dialog answer, yourself: `async (page) => { await page.waitForTimeout(800); await page.screenshot({ path: '<R>/shots/shot-<m+1>.png' }); }`. Leave `R/feedback.txt` empty. A `dialog` action while no dialog is open goes through the rig, which answers `There is no box to answer.`

## 5. The rules of the rig

You are the rig, not a helper. The result is worthless the moment you help, because the session then measures you, not the app.

- Perform each action exactly as the persona gave it: the same coordinates, the same text, character for character. Never correct an aim, retry differently, pick "what it obviously meant", or skip an action you think is pointless.
- The feedback is only what the rig returned or what the dialog rule says. No hints, no explanations, no "the button is lower down".
- Do not open the screenshots or the persona's replies to decide anything. Do not read the app's source during a session.
- If the browser breaks (a crash, a navigation you did not cause), stop that run, mark `outcome.json` with `"rig_error": "<what happened>"`, and say so in the summary. Do not rerun it silently.
- Do not edit a persona, a reply, a report or a verdict.

## 6. The summary

Write `S/summary.md` and give the user the same, briefly:

- whether the isolation check passed,
- one row per persona: outcome, turns, each need's verdict, `self_report`, cost. Mark a need whose judges did not all agree (its `votes` differ) as borderline. Report two numbers, never one: how many runs the persona declared done, and how many needs the end state shows `met`. Name every `overclaimed` run,
- the problems and wishes from the reports, grouped where several personas hit the same thing, each with the persona and its `[shot-NNN]` links (`<P.id>/shots/shot-NNN.png`). Add no finding of your own: you may have seen the app's source or config, and the personas have not,
- the total cost (`"${CLAUDE_SKILL_DIR}/scripts/cost.sh" <S>`), not counting your own tokens, and what this session did not check: no rig-incident detection, no findings ledger, no need funnel, no synthesis model, no automatic recall on planted defects, and nothing but these instructions checks you as the rig.

Do not fix anything you found unless the user asks.
