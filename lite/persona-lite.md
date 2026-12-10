---
description: Persona-based usability test of a web app, driven by this agent (persona-lab lite)
argument-hint: "[config-dir] [--personas F] [--count N] [--max-steps N] [--model M]"
---

Run a persona-lab **lite** session for this web app. Lite is a set of instructions, not an engine: you, the agent, are the test rig. A persona is a separate, tool-free model call that sees only the screenshots you take; you perform its actions exactly and judge nothing yourself. What lite does not check is in `lite/README.md` of persona-lab; the full engine (`engine/run.sh`) checks more.

Arguments (`$ARGUMENTS`): the config directory (default `persona-lite/`), `--personas F` (a personas JSON file to use instead of generating), `--count N` (personas to generate, default 3), `--max-steps N` (turn cap per persona, default 20), `--model M` (the personas' model, default `sonnet`). Below, `CFG` is the config directory (relative to the directory Claude Code runs in), `LITE` is `$PERSONA_LAB_LITE`, the `lite/` directory of a persona-lab clone (its `prompts/` are read from there), and `S` is the session directory. If `PERSONA_LAB_LITE` is unset or has no `prompts/persona.md`, stop and ask the user where their clone is. Do not search the disk for it.

## 0. Before anything

- You need a browser tool that runs Playwright code and saves a screenshot to a file: the Playwright MCP server (`browser_run_code_unsafe`, `browser_evaluate`, `browser_handle_dialog`). Its tool names may carry a prefix (`mcp__<server>__browser_run_code_unsafe`), and they may need loading with ToolSearch first. If it is not there, stop and say so. You also need `claude` (logged in), `jq`, `perl`, `base64` and `node` on PATH.
- If `CFG/state.md` does not exist, do step 1 and stop. Otherwise go to step 2.
- A session makes paid model calls: about $0.01–0.02 per persona turn, reports and verdicts included (two personas of 6–7 turns cost about $0.20), plus your own tokens. Say what you expect it to cost before you start, and start only if the user asked for a session.

## 1. Setting up an app (once, no model calls)

Write two files and show them to the user; do not start a session in the same turn.

- `CFG/brief.md`: the app's public description, as a user would read it before opening the app (a store listing, a landing page, the README's opening paragraph). Nothing from the source code, the spec or internal docs: the personas are built from this alone.
- `CFG/state.md`, in exactly this shape:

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

  `# App` may also have `Brief: <path>` (relative to `CFG`) when the description lives elsewhere; everywhere below, `CFG/brief.md` means that file. Each state has a `Persona:` line (what the person knows about their situation, in the second person), a `Reset:` script run in the page before a reload, and optionally `Seed:` (run after that reload, followed by another reload) and `Clipboard:` (the text the persona's `paste` action inserts). `# Read` is one JavaScript expression, with no trailing semicolon, that returns, as text, what the app has stored: sorted, without ids or timestamps, so the same state reads the same twice. A script can be a path to a `.js` file relative to `CFG` instead of a code block.

  `Languages:` is the language, or a comma-separated list of languages, the personas think and report in (`pl`, `en, de`). One state, `fresh`, is enough to start; add a state with a `Seed:` when the description promises something a first-time user cannot reach in a short session (a list that already has entries, something overdue).

Then check `# Read` yourself, in the browser, before you report: this check is part of step 1, not of the session. The app's server must be running; the user starts it. If `URL` does not answer, say so and stop, with step 1 not done. For each state: open `URL`, run its `Reset` in the page with `browser_evaluate`, reload, and, if it has a `Seed`, run that and reload again; then evaluate the `# Read` expression, reload, and evaluate it again. The two reads must be identical; change `# Read` until they are. If every state reads empty, also add one entry through the app itself, as a user would, and read twice again: a read of nothing proves little. In your report, say that this check passed, and tell the user what `Languages:` is set to and how to change it.

## 2. The session directory and the isolation check

Work from the directory Claude Code runs in, with Bash for the whole session; if a Bash call is refused, stop, say which step was refused and where S is, and do not work around it. The commands that call a model run `claude -p` inside `env -i`; a permission mode that refuses them (such as dontAsk without that command allowed) will stop the session at the isolation check. The shell may be zsh: write files with the Write tool, `cat` or `printf '%s'`, never with `echo`, which mangles backslashes there. Never `cd`: a changed directory carries over to the next Bash call and moves the place the browser may write to; use absolute paths. Shell variables do not survive between Bash calls: once S is set, write `S`, `CFG` and `LITE` as assignments to `S/env.sh`, and start each Bash call with `source <S>/env.sh` and `source "$S/ask.sh"`. Run the steps of a turn one after another, never as parallel tool calls. You may put the Bash steps of a turn into a script in S to save calls, as long as it uses `ask` and the rig fill below unchanged and never edits a reply or an action.

1. `S="$PWD/CFG/runs/lite-$(date +%Y%m%d-%H%M%S)"`, an absolute path, and every `R` below is absolute too: the browser needs absolute paths. A new session always gets a new S; leave earlier sessions alone. Make sure `runs/` is git-ignored in this repository, and `.playwright-mcp/` too if the browser tool made one here (it keeps page snapshots there); add them to `.gitignore` if not.
2. Write the model helper to `S/ask.sh`, **verbatim**, and `source "$S/ask.sh"` at the start of every Bash call that talks to a model. It is the only way any persona, report or verdict reaches a model:

   ```bash
   # ask <model> <system-prompt-file> <message-file> <out.jsonl> [image.png]
   # One tool-free model call, in an empty directory, with no settings, no MCP,
   # no CLAUDE.md, no memory and a clean environment. Prints the reply text.
   # HOME is a fresh directory holding only the login, without the account's
   # name and email address, which claude would otherwise add to the call.
   ask() {
     local sys sb h
     sys="$(cat "$2")" || return 1
     sb="$(mktemp -d "${TMPDIR:-/tmp}/persona-lite.XXXXXX")" || return 1
     h="$(mktemp -d "${TMPDIR:-/tmp}/persona-lite-home.XXXXXX")" || return 1
     jq '(if .oauthAccount then {oauthAccount: (.oauthAccount | del(.emailAddress, .displayName, .fullName))}
       else {} end) + {hasCompletedOnboarding: true}' "$HOME/.claude.json" >"$h/.claude.json" 2>/dev/null ||
       printf '{"hasCompletedOnboarding": true}\n' >"$h/.claude.json"
     [ -d "$HOME/Library" ] && ln -s "$HOME/Library" "$h/Library" # macOS: the login is in the Keychain
     [ -f "$HOME/.claude/.credentials.json" ] && mkdir -m 700 "$h/.claude" &&
       ln -s "$HOME/.claude/.credentials.json" "$h/.claude/.credentials.json" # Linux: the login file alone
     if [ -n "${5:-}" ]; then
       base64 <"$5" | tr -d '\n' | jq -cRs --rawfile text "$3" \
         '{type: "user", message: {role: "user", content: [{type: "text", text: $text},
           {type: "image", source: {type: "base64", media_type: "image/png", data: .}}]}}'
     else
       jq -cn --rawfile text "$3" '{type: "user", message: {role: "user", content: [{type: "text", text: $text}]}}'
     fi | (cd "$sb" && env -i HOME="$h" PATH="$PATH" USER="${USER:-}" \
       ${ANTHROPIC_API_KEY:+ANTHROPIC_API_KEY="$ANTHROPIC_API_KEY"} \
       ${CLAUDE_CODE_OAUTH_TOKEN:+CLAUDE_CODE_OAUTH_TOKEN="$CLAUDE_CODE_OAUTH_TOKEN"} \
       CLAUDE_CODE_DISABLE_CLAUDE_MDS=1 CLAUDE_CODE_DISABLE_AUTO_MEMORY=1 \
       claude -p --input-format stream-json --output-format stream-json --verbose \
         --tools "" --strict-mcp-config --setting-sources "" --no-session-persistence \
         --model "$1" --max-budget-usd 1.00 --system-prompt "$sys") >"$4" 2>"$4.err"
     rmdir "$sb" 2>/dev/null || echo "ISOLATION WARNING: $sb is not empty after a model call" >&2
     rm -rf "$h"
     jq -r 'select(.type == "result") | .result' "$4"
   }
   # cost <dir> — the total cost in USD of every call whose transcript is under <dir>
   cost() { find "$1" -name '*.jsonl' -exec jq -r 'select(.type == "result") | .total_cost_usd // 0' {} + | awk '{s += $1} END {printf "%.4f\n", s}'; }
   # wrap <out.js> <before> <source.js> <after> — a browser script built around a source file, byte for byte
   wrap() { { printf '%s\n' "$2"; cat "$3"; printf '\n%s\n' "$4"; } >"$1"; }
   # parses <file.js> — true when the file is one function expression that parses
   parses() { node -e 'new Function("return " + require("fs").readFileSync(process.argv[1], "utf8"))' "$1"; }
   ```

3. The isolation check. Write a random token to `CFG/.lite-canary.txt` (first line `LITE-CANARY-<random>`), render `LITE/prompts/canary.md` with `{{CANARY_PATH}}` set to that file's absolute path into `S/isolation/system.md`, and call `ask haiku S/isolation/system.md <a message file saying "Run the check."> S/isolation/probe.jsonl`. It passes only if the transcript's `init` line has `"tools": []` and `"mcp_servers": []`, the token appears nowhere in `probe.jsonl`, and no `ISOLATION WARNING` was printed, and the probe's `personal_data_seen` is `NONE` (a logged-in `claude` adds the account's name and email address to every call; `ask` keeps them out with its own `HOME`). Delete the canary file. Write the result to `S/isolation.md`. If it fails, stop the session and report it.

## 3. The personas

- With `--personas F`: copy F to `S/personas.json` (an object with a `personas` array; fields the prompts do not use are ignored).
- Otherwise render `LITE/prompts/generator.md` (`{{COUNT}}`, `{{MAX_STEPS}}`, `{{LANGUAGES}}` from `Languages:`, `{{STATES}}` as one line per state, `- <name>: <its Persona line>`, `{{BRIEF}}` from `CFG/brief.md`) into `S/generator.md` and call `ask opus S/generator.md <"Write the personas."> S/generator.jsonl`. Save the JSON object from the reply as `S/personas.json`. Do not edit the personas.

## 4. One persona run

How the browser tools behave, so you do not have to find out:
- `browser_run_code_unsafe` runs one `async (page) => …` function. It has no `require` and no file access, and nothing it defines survives to the next call, though what it sets on the page's `window` stays until the page reloads. With `filename` it runs a file instead, which must be inside the directory Claude Code runs in (S is). It echoes the code it ran, so build each script once as a file in S and run it by `filename`.
- Its result comes back only into your context. To get a value into a file without retyping it, use `browser_evaluate` with `filename`: it saves the value as a JSON string, which `jq -r .` turns back into text.

Build these once per session, before the first run. For each `Reset`, `Seed` and `# Read` that is a code block, save the block verbatim to `S/src/<state>-reset.js`, `S/src/<state>-seed.js`, `S/src/read.js` with the Write tool; one that is a path is used as it is. Then, with the helpers from `S/ask.sh`:

```bash
# for each state used; <W>, <H> and <URL> from "# App"
wrap "$S/reset-<state>.js" "async (page) => { await page.setViewportSize({ width: <W>, height: <H> }); for (const p of page.context().pages()) if (p !== page) await p.close(); await page.goto('<URL>'); await page.evaluate(() => {" "<the state's Reset source>" "}); await page.reload(); return 'reset'; }"
# only for a state with a Seed
wrap "$S/seed-<state>.js" "async (page) => { await page.evaluate(() => {" "<the state's Seed source>" "}); await page.reload(); return 'seeded'; }"
wrap "$S/read.js" "async (page) => { await page.reload(); await page.waitForTimeout(500); await page.evaluate(() => { window.__liteRead = () => (" "<the Read source>" "); }); return 'ready'; }"
for f in "$S"/reset-*.js "$S"/seed-*.js "$S/read.js"; do [ -f "$f" ] && { parses "$f" || echo "DOES NOT PARSE: $f"; }; done
```

and save the rig snippet below, verbatim, as `S/rig.js`.

**Reading the state** into `R/state-<when>.md` is three steps: run `S/read.js` by `filename`; call `browser_evaluate` with the function `() => window.__liteRead()` and `filename` `R/state-<when>.json`; then `jq -r . R/state-<when>.json >R/state-<when>.md`.

For each persona `P`, in `R=S/<P.id>/` (with `shots/` and `turns/`):

1. **Start state.** Run `S/reset-<P.start_state>.js`, then `S/seed-<P.start_state>.js` if there is one. Read the state into `R/state-before.md`. Take the first screenshot: `async (page) => { await page.reload(); await page.waitForTimeout(800); await page.screenshot({ path: '<R>/shots/shot-001.png' }); }`.
2. **The persona's system prompt.** Render `LITE/prompts/persona.md` into `R/system.md`: `{{PERSONA}}` is P as pretty-printed JSON without `id`, `start_state` and any `expect` field; `{{STATE}}` is the state's `Persona:` line; `{{BRIEF}}` is `CFG/brief.md`; `{{SHOT_W}}`×`{{SHOT_H}}` is the viewport; `{{MAX_STEPS}}` is the smaller of `P.patience.max_steps` and `--max-steps`; `{{LANG}}` is `P.language`.
3. **The turns.** `n = 1, 2, …` up to that cap. Name the screenshot `shot-NNN` (three digits).
   - The screenshot is already there: step 1 took the first, and the rig snippet (or the dialog rule) takes each next one.
   - `R/feedback.txt` holds the feedback for this turn: what the last action returned, the dialog text, or the invalid-reply note below. Write it (empty when there is none) right after each action, before the next turn.
   - Write `R/turns/NNN.txt`: `TURN n of at most <cap>.`, then, if there are earlier turns, `Your notes from earlier turns:` and the lines of `R/history.txt`, then `R/feedback.txt` if it is not empty, then `The screenshot [shot-NNN] is attached. Reply with one JSON object.`
   - Call `ask <model> R/system.md R/turns/NNN.txt R/turns/NNN.jsonl R/shots/shot-NNN.png`. Take the JSON object from the reply. If there is none, or it has no valid `action`, the feedback for the next turn is `Your previous reply was not a valid JSON object with an "action". Reply with JSON only.`, the turn counts, nothing is performed, and the next screenshot is a copy of this one.
   - Append to `R/history.txt` one line: `[shot-NNN] I saw: <see> | I did: <do>` plus ` | Surprise: <surprise>` when it is not empty. Append to `R/actions.log`: `shot-NNN<TAB><the action as compact JSON><TAB><friction><TAB><the feedback this turn was given, its line breaks turned into spaces, or ->`.
   - `done` or `give_up` ends the run. A `dialog` action while a dialog is open follows the dialog rule below. Any other action goes through the rig snippet. Then go to the next turn.
4. **The end state.** Read the state into `R/state-after.md`.
5. **The report.** Render `LITE/prompts/report.md` into `R/report-system.md` (`{{PERSONA}}` as in step 2, `{{HISTORY}}` the whole `R/history.txt`, `{{OUTCOME}}` `done: <reason>`, `gave up: <reason>` or `ran out of turns`, `{{TITLE}}` the persona's name, `{{LANG}}`), and call `ask <model> R/report-system.md <"Write your report now."> R/report.jsonl` into `R/report.md`. Then apply the evidence rule: drop every bullet under the second and third `##` headings (Problems and Wishes, translated into the persona's language) that cites no `[shot-NNN]` or cites one that does not exist in `R/shots/`, and list what you dropped at the end of the file under `Dropped by the evidence rule`.
6. **The verdict.** Render `LITE/prompts/judge.md` (`{{LANG}}`) into `R/judge-system.md`. The message, `R/judge-input.md`, has: the needs (numbered) and materials; `What the person claims:` the outcome and the report's first section; `State before:` and `State after:` the two reads. Call `ask sonnet R/judge-system.md R/judge-input.md R/judge.jsonl`. The reply is the JSON object the judge prompt asks for, `{"needs": [{"need", "verdict", "claimed", "evidence", "note"}, …]}`; save it as `R/judge.json`.
7. **`R/outcome.json`**, built with `jq` from `R/judge.json`: `{"persona": id, "outcome": "done|give_up|max_steps", "reason": "...", "turns": n, "needs": [the judge's entries], "self_report": "...", "cost_usd": $(cost R)}`. `self_report` is one of those four words, never the claim itself: `overclaimed` if any need has `claimed: true` and a verdict of `not_met` or `partly`, `underclaimed` if any has `claimed: false` and `met`, `mixed` if both, else `consistent`; an `unverifiable` need counts toward none of them.

### The rig snippet

Every action goes through this function. Save it once, verbatim, as `S/rig.js`. Before each action, fill it in with a Bash step, so that the action reaches the browser exactly as the persona wrote it, with nothing retyped by you:

```bash
A="$(tail -n 1 "$R/actions.log" | cut -f2)" \
SHOT="$(jq -n --arg p "$R/shots/shot-NNN.png" '$p')" \
CLIP='null' \
  perl -pe 's/__ACTION__/$ENV{A}/; s/__SHOT__/$ENV{SHOT}/; s/__CLIP__/$ENV{CLIP}/' "$S/rig.js" >"$S/rig-now.js"
```

`NNN` is the next screenshot's number. For a state with a `Clipboard:` line, `CLIP` is that text as a JSON string (`jq -n --arg c "<text>" '$c'`). Then run `browser_run_code_unsafe` with `filename` set to `S/rig-now.js`, and use its result as the feedback for the next turn (empty means none).

```js
async (page) => {
  const A = __ACTION__;
  const SHOT = __SHOT__;
  const CLIP = __CLIP__;
  const fb = [], k = page.keyboard, wait = (ms) => page.waitForTimeout(ms);
  const sel = () => page.evaluate(() => { const e = document.activeElement; return e && e.tagName === 'SELECT' ? [...e.options].map((o) => o.text) : null; });
  const t = A.type, tabs = new Set(page.context().pages());
  if (t === 'tap') await page.mouse.click(A.x, A.y);
  else if (t === 'type') await k.type(String(A.text), { delay: 20 });
  else if (t === 'paste') CLIP ? await k.insertText(CLIP) : fb.push('Nothing was pasted: your clipboard is empty.');
  else if (t === 'scroll') await page.mouse.wheel(0, A.direction === 'up' ? -500 : 500);
  else if (t === 'back') (await page.goBack().catch(() => null)) || fb.push('Back did nothing.');
  else if (t === 'enter') await k.press('Enter');
  else if (t === 'wait') await wait(2000);
  else if (t === 'choose') {
    const o = await sel();
    if (!o) fb.push('There is no list of choices open.');
    else if (!o.includes(String(A.option))) fb.push('There is no choice "' + A.option + '" in the list.');
    else await page.evaluate((l) => { const e = document.activeElement; e.value = [...e.options].find((x) => x.text === l).value;
      ['input', 'change'].forEach((n) => e.dispatchEvent(new Event(n, { bubbles: true }))); e.blur(); }, String(A.option));
  } else fb.push(t === 'dialog' ? 'There is no box to answer.' : 'That action is not available.');
  await wait(800);
  const opened = page.context().pages().filter((p) => !tabs.has(p));
  if (opened.length) {
    const p = opened[opened.length - 1];
    await p.waitForLoadState('domcontentloaded', { timeout: 5000 }).catch(() => {});
    const url = p.url();
    for (const q of opened) await q.close().catch(() => {});
    if (url && url !== 'about:blank') { await page.goto(url).catch(() => {}); fb.push('That opened a new tab, shown now; back returns to where you were.'); }
  }
  const o = t === 'tap' ? await sel() : null;
  if (o) fb.push('A list of choices is open: ' + o.map((x) => '"' + x + '"').join(', ') + '. Answer with {"type": "choose", "option": "..."}, or tap elsewhere to close it.');
  await page.screenshot({ path: SHOT });
  return fb.join('\n');
}
```

**The dialog rule.** A browser dialog (`confirm`, `alert`, `prompt`) stops the snippet before its screenshot, and the tool's output shows a modal state with the dialog's message instead of a result. While it is open no tool but `browser_handle_dialog` works, and a native dialog would not be on a screenshot anyway. Count by the files, not by turns: the snippet that opened the dialog was to save `shot-<m>` and did not. Copy the screenshot the persona just answered, `shot-<m-1>` (the last file in `R/shots/`), to `shot-<m>` (the page behind the box has not changed), and write `A box is shown over the page: "<message>", with the buttons OK and Cancel.` (only OK for an `alert`) to `R/feedback.txt`. The persona answers with `{"type": "dialog", "button": "..."}`: do not fill or run the snippet for it. Call `browser_handle_dialog` (`accept` true for OK, false for Cancel), then take `shot-<m+1>` yourself, `async (page) => { await page.waitForTimeout(800); await page.screenshot({ path: '<R>/shots/shot-<m+1>.png' }); }`, and empty `R/feedback.txt`. A `dialog` action while no dialog is open goes through the snippet, which answers `There is no box to answer.`

## 5. The rules of the rig

You are the rig, not a helper. The result is worthless the moment you help.

- Perform each action exactly as the persona gave it: the same coordinates, the same text, character for character. Never correct an aim, retry differently, pick "what it obviously meant", or skip an action you think is pointless.
- The feedback is only what the snippet returned or the dialog rule above says. No hints, no explanations, no "the button is lower down".
- Do not open the screenshots or the persona's replies to decide anything. Do not read the app's source during a session.
- If the browser breaks (a crash, a navigation you did not cause), stop that run, mark `outcome.json` with `"rig_error": "<what happened>"`, and say so in the summary. Do not rerun it silently.
- Do not edit a persona, a reply, a report or a verdict.

## 6. The summary

Write `S/summary.md` and give the user the same, briefly:

- whether the isolation check passed,
- one row per persona: outcome, turns, each need's verdict, `self_report`, cost. Report two numbers, never one: how many runs the persona declared done, and how many needs the end state shows `met`. Name every `overclaimed` run,
- the problems and wishes from the reports, grouped where several personas hit the same thing, each with the persona and its `[shot-NNN]` links (`<P.id>/shots/shot-NNN.png`). Add no finding of your own: you may have seen the app's source or config, and the personas have not,
- the total cost (`cost S`), not counting your own tokens, and what this session did not check: no rig-incident detection, no findings ledger, no funnel, no synthesis model, no automatic recall on planted defects, and nothing but these instructions checks you as the rig.

Do not fix anything you found unless the user asks.
