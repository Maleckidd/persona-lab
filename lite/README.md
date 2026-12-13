# persona-lab lite

The same idea as the engine, as a Claude Code skill: [`persona-lite/`](persona-lite/SKILL.md) holds the instructions, five prompts, the rig snippet and the scripts that do the bookkeeping, and nothing else from this repository is needed. The agent running the skill is the test rig. It drives a browser through the Playwright MCP server, and every persona turn, report and verdict is a separate, tool-free `claude -p` call in an empty directory that sees only what the skill gives it.

It is for a first look at a web app in an afternoon, where setting up the engine is more than the question is worth. It checks less than the engine; what it leaves out is listed below, and one side-by-side session is at the end.

## What it keeps

- **Personas that cannot see the app's code.** Each persona call has no tools, no MCP servers, no settings, no `CLAUDE.md`, no memory and a clean environment, in a fresh empty directory: the isolation flags of the engine's `isolated_claude`, plus `env -i` (but not the engine's `--bare` under an API key). A canary probe checks it at the start of every session. `engine/selftest.sh` runs the skill's `scripts/ask.sh`, as shipped, against a stand-in CLI and fails if any isolation flag goes missing.
- **The state check.** The app's stored state is read before and after each run, and three separate calls judge every need against it at once: `met`, `partly`, `not_met`, `unverifiable`, and whether the persona's own claim agrees (`overclaimed`, `underclaimed`). Per need, the verdict two of the three agree on counts, and the votes are kept.
- **The evidence rule.** A problem or wish in a report that cites no screenshot of its own run is dropped.
- **A rig that does not retype.** The persona's action goes from its reply into the browser through `scripts/fill-rig.sh`, which `turn.sh` calls as soon as it has logged the reply: it copies the action from the log into a fixed snippet (`assets/rig.js`), and the agent only runs the file. The agent never types the action itself. Both are files with selftest checks, not code the agent copies out of the instructions. So is the rest of a session's bookkeeping: `new-session.sh` makes the session directory, `isolation.sh` runs and checks the canary probe, `personas.sh` writes and checks the personas, `turn.sh` writes each turn's message and logs the reply, `dialog.sh` handles a browser dialog, `finish.sh` asks for the report, applies the evidence rule, asks the judges and writes `outcome.json`. In two trial sessions before these scripts existed, the agent wrote its own versions of them each time, and once built the judge's input wrong.

## What lite does not check

- **The agent is the rig, and nothing checks the rig.** The skill forbids helping the persona, and the scripts above leave the agent only the browser steps and the feedback it copies from the rig, but there is no independent record that it kept to that. The engine's rig is code with tests throughout.
- **Anything on a timer is gone before the persona acts.** Between a screenshot and the tap the persona decides on, a model call takes several seconds. On an Expo web build tried on 2026-12-11, a snackbar with a "Show" action was on the screenshot but had closed by the time of the tap, which then landed on the button that moved into its place, and the persona reported both "it disappears too fast" and a wrong screen. Read a finding about a toast, a snackbar or a timed banner against the screenshots before acting on it.
- No rig-incident detection: a slow or broken turn is not flagged (`tainted` in the engine).
- No findings ledger across sessions, no need funnel, no expert pass.
- No automatic recall on planted defects; score them by hand.
- No synthesis model. The summary groups the personas' reports; the agent adds no findings of its own, because it has seen the source.
- No visible-text hints next to the screenshot, which the engine adds by default on the web.
- A `Reset` script runs in the page: it can clear what the page keeps, but not a server's database. On an app with a server, run the session against a test instance; the personas' orders, accounts and posts stay on that server, and a need's verdict compares the state before and after each run, so what earlier runs left behind is not counted for the next persona.
- Web only, a phone-sized viewport, mouse clicks rather than touch, and the browser's own locale.
- The agent's own tokens are not counted in the session's cost.
- The skill's pre-approval of its scripts (`allowed-tools`) lasts the turn that started it. Claude Code's documentation says it ends when you send a message after that turn, so a message to the agent in the middle of a session makes the scripts ask again under the repository's rules.
- Three judges reduce, but do not remove, the verdict's variance on a borderline need; a need whose `votes` differ is borderline.
- Under a subscription login, `claude` adds the account's name and email address to every model call, whatever the flags. `ask` keeps them out by giving each call a fresh `HOME` that holds only the login (a link to the Keychain on macOS, to the credentials file on Linux), and the canary probe fails if it sees any account details. Tried on macOS only. The persona still learns the platform, the model name and the date.

## Running it

Needs: Claude Code with the Playwright MCP server and the Chromium build its Playwright version wants (`npx playwright@$(npm view @playwright/mcp@latest dependencies.playwright) install chromium` for `@playwright/mcp@latest`; a new release of the server can want a new one), the `claude` CLI logged in, `jq`, `perl`, `base64`, `node`, and the app running.

```bash
git clone --depth 1 --filter=blob:none --sparse https://github.com/Maleckidd/persona-lab.git
```

```bash
cd persona-lab && git sparse-checkout set lite
```

Copy the `lite/persona-lite/` folder to the app's `.claude/skills/` (for one app) or to `~/.claude/skills/` (for every project). In Claude Code, from the app's repository, run `/persona-lite`, or ask in your own words for a usability test with simulated users: the skill also starts on its own when a request fits its description. The first run only writes `persona-lite/brief.md` and `persona-lite/state.md` for you to check, with no model calls. A session, which makes paid calls, starts only when you ask for one. Arguments: `[config-dir] [--personas F] [--count N] [--max-steps N] [--model M]`, the same as the command's. [`examples/web-demo/persona-lite/state.md`](../examples/web-demo/persona-lite/state.md) is a filled-in config.

## One session side by side

The web demo, 2026-12-09, with the same two hand-written personas the engine's measured session used (`examples/web-demo/config/personas.json`, one run each, `--max-steps 20`, Sonnet). The engine's numbers are from its README, measured on 2026-11-22.

| | Engine | Lite |
|---|---|---|
| Model calls | $1.02, of which the synthesis $0.57 and the recall scoring $0.06 | $0.26 (no synthesis, no scoring); the agent's own tokens come on top and were not measured |
| Maya | 15 turns, $0.25, both needs `met`, `consistent` | 15 turns, $0.18, need 2 `partly` (the cactus stored in "Living room"), `overclaimed` |
| George | 6 turns, $0.10, both `met`, `consistent` | 6 turns, $0.08, both `met`, `consistent` |
| Wall clock | 4 min 44 s | about 6 min from the probe to the last verdict |
| S1, Interval with no unit | reported | reported by Maya |
| S2, unlabelled water-drop icon | as George's wish for a "Water" label | not reported: George used the icon without trouble |
| S3, "Watered today" marks every plant | reported | only as "I could not tell what it does": George never pressed it, so its effect went unseen |
| "Room" preselected (not planted) | found by the synthesis | reported by Maya, and the judge counted it against her need |

The session's files are not published: its transcripts carry local paths and account details, like the ones the engine leaves out of `sample/`. Read it as one example, not as a rate. These personas were written knowing the defects, each ran once, and run-to-run variance alone can move a defect in or out. It shows that lite works end to end and costs less per session. It does not show that lite finds as much as the engine. Three things in this session came from the trial itself and went into the instructions: a native dialog cannot be screenshotted while it is open, the browser tool only runs files inside the directory Claude Code runs in, and scripts echoed inline fill the agent's context.

## Setting up an app, tried

On 2026-12-10, the first step ran three times cold: a copy of the web demo's app with no config, a fresh Sonnet agent given only `/persona-lite`, about $0.20 of its own tokens and under a minute each. All three wrote a usable `brief.md` from the README and a `# Read` that matched the app's storage. The first put off the `# Read` check to the session, which never runs it; the second checked it only on an empty list. Both went into the instructions, and the third checked it on a seeded state it added. Tried on one small app only.

A session then ran cold on the config the third agent wrote, with `Languages: pl`, two generated personas and `--max-steps 15`: isolation passed, $0.34 in model calls and about 7 minutes, both personas wrote in Polish. Each action ran once. The agent ran one turn too early after a confirm box, saw it, and redid it; the dialog rule now counts by screenshot files instead of turns. These trials ran the command the skill replaced, with the same instructions. A Polish persona on an app in English reports the English as a problem.

## An in-memory web build, tried

On 2026-12-11 lite ran on the web test build of an Android app (Expo, its database in memory, reset by every reload), with three personas generated from the store listing in Polish. The first session read the state the usual way, after a reload, and every read after a run came back as the empty first state: all seven verdicts were wrong, though the reports and their screenshots were sound. The setup check that would have caught it, a reload after an entry made through the app, had been left out. With `Storage: memory` (no reload before a read) a second session with the same personas gave verdicts that the screenshots bear out: two of eight needs met, one overclaimed and one underclaimed self-report. The agent cost $1.21 and $0.91, the personas, reports and verdicts $0.62 and $0.48.

The app's own history holds 17 engine sessions on an Android emulator (October–December 2026, 2–16 runs each). Lite's two sessions reported nine distinct problems, rig artefacts left out. Seven are in that history already:
- text import puts a one-line message whole into the method field;
- import clears the title the user typed;
- a recipe saved without a cookbook is not visible afterwards;
- the to-try switch sits at the bottom of the form;
- the import sheet opens on the link tab;
- the long way to pasting a shopping list;
- example text that reads as content.

Two are not in that history:
- the paste preview, where a ticked item means "add" and not "have";
- the English "URL" in the Polish import sheet.

The engine's sessions had also recorded the snackbar action that expires before a persona's turn, and the "+" button tapped in its place. The engine found much that lite did not reach or cannot reach:
- a freeze after saving (Android only);
- the keyboard covering a field (Android only);
- timer chips;
- search with several ingredients;
- sharing;
- cookbook export.

The two tools ran different personas with different needs, so their outcome counts are not compared.

A full session with default settings was then run from the app's own repository (`/persona-lite <config>`, Sonnet as the agent, three generated personas, 44 persona turns in all, 12 minutes). Model calls through `ask.sh` cost $0.68:
- the persona turns, $0.49 ($0.011 a turn);
- the reports and verdicts, $0.12;
- the persona generator, $0.06.

The agent's own tokens cost $2.12 over 189 tool calls, three quarters of the total. Almost all of it is the context read again from the cache at each call, 12.9 million tokens. A persona turn takes the agent three to four calls. Since then `turn.sh` fills the rig itself and takes the rig's result as an argument, so a turn takes two calls. The same three personas were run again (`--personas`, 43 turns). The agent's cost fell from $2.12 to $1.28: 135 calls instead of 189, 7.2 million cached tokens instead of 12.9, 9 minutes instead of 12. The session's total, generator left out, fell from $2.74 to $1.90. In that session no rig returned anything, so passing a result on to the persona was checked only by the selftest. Of the nine needs, the state bears out one met and one partly met. One of the three personas gave up on a defect of the web build itself: the browser blocks the app from fetching another site, so import from a link cannot work there.

The first attempt stopped at the isolation check. The repository's settings ask before any `rm`, and `claude -p` turns a question into a refusal. With such a rule in place, a command that uses a shell variable gets the same question. The skill now keeps the canary in the session directory, and tells the agent to write every path out in full, one command per call. These sessions ran with every Bash command allowed (`--allowedTools Bash`), so they did not test the skill's own `allowed-tools`; the next section does.

## Repeats, a third app and strict permissions, tried

On 2026-12-13 the same three personas ran twice more on the in-memory build (`--personas`, Sonnet as the agent), four sessions in all. The personas walked almost the same paths: one persona went through the same screens to the same end state in three of the four sessions. Six reported problems came up in all four sessions, three in three, one in two, and eight in one, half of them from the first session, where one persona took another path. A session cost $1.76 and $2.00, the agent's own tokens $1.22 and $1.38 of it, about 9 minutes each. No rig returned anything in any of the four; in the strict-permission trial below one did.

The judge was the part that varied. On one end state that was the same in three sessions it said `met` twice and `partly` once, and in one session it counted a need as claimed although the persona's report said the need was only started. Judged again three times on the saved inputs with the prompt then in use, the same need came out `met` once and `partly` twice. The judge now quotes the persona's own words about each need before it says whether the need is claimed, may not call a defect it names minor, and runs three times at once, the verdict two agree on counting. With the quote the claim was right in all three repeats. A session pays about $0.03 a persona more for the extra two verdicts.

A third app, OWASP Juice Shop (a shop with a server-side API, run locally), was set up and tested by a cold agent from the shop's repository with no help: setup $0.30, a session with three generated personas $2.26 ($0.80 of it in model calls through `ask.sh`, 43 persona turns), 10 minutes, no tool errors. The findings checked in the shop's code were real (search runs only on Enter, a T-shirt with no sizes, a chat that needs a model key the deployment did not have). One verdict was wrong because of setup: the `# Read` the agent wrote asked the shop's API for a signed-in user's basket, while the persona shopped as a guest, whose basket the shop keeps in the page's `sessionStorage`. The judge saw only "not logged in" and counted the persona's claim as overclaimed. Setup now asks for a `# Read` that sees a visitor's work as well as a signed-in user's, checked from the start state as it leaves the persona, and the judge calls a need `unverifiable` when the state read holds only a message. Judged again on the saved inputs, three times, the need came out `unverifiable` each time. The shop's repository allows a short list of commands and asks about none, so this trial did not test stricter permission rules either.

That was tested last, in a scratch repository whose settings ask before `rm`, `jq`, `mkdir`, `date`, `pwd`, `cp`, `printf` and `echo`, with a cold agent allowed no Bash command of its own (`claude -p`, `--permission-mode acceptEdits`, only the skill's `allowed-tools`). The first try stopped at its first script: the agent wrote the script's path without the quotes the `allowed-tools` rule has, and the call was refused. The rules now list every script both quoted and unquoted, and the agent is told to quote. Until then a session also ran about nine commands of its own that such settings ask about (making directories, writing the canary, saving the personas and the state reads with `jq`); four new scripts and `finish.sh` do those now. The second try ran a whole session on the web demo with two generated personas and no refusal: isolation passed, 12 persona turns, $0.18 in model calls and $0.51 for the agent, under 4 minutes. The only commands it ran besides the scripts were `cat` and `ls`, which Claude Code allows without asking. Both paths that had run only in the selftest ran here: a rig opened a drop-down and returned its options, which reached the persona in its next turn, and the persona chose one of them; a confirm box went through `dialog.sh`, and the persona answered OK. One trial; a repository that asks about `cat` too was not tried.

## The skill's own tests

`persona-lite/evals/` holds three test cases in the layout `claude plugin eval` reads, each with its input project (a copy of the web demo, or a stub Android app) and its graders: setting up a new app, a session with the two hand-written personas, and an Android app the skill must turn away. Packaging the skill leaves them out.

On 2026-12-11 each case ran cold through `claude -p` (Sonnet as the agent, a headless Playwright MCP server, the project outside any repository), once with the skill in `.claude/skills/` and once without it, over three iterations of the skill. One run per configuration per iteration: no variance is measured.

| | Iteration 1 | Iteration 2 | Iteration 3 | Without the skill |
|---|---|---|---|---|
| Setting up a new app (6 checks) | 4 | 6 | 6 | 2 |
| A session, two personas (9 checks) | 9 | 9 | 9 | 1 |
| An Android app (3 checks) | 2 | 2 | 3 | 1 |

What changed between them. Iteration 1 skipped the `# Read` check in substance (one read per state, no reload, a hand-written storage entry); the setup guide now builds a script that reads twice across a reload and asks for an entry made through the app's own form. Iteration 2 still could not say where the engine is, because the agent answered an Android question from the skill's description without loading it; the description now names the repository. In iterations 1 and 2 the session agent wrote its own turn and finish scripts each time, and once built the judge's input wrong; those scripts are now part of the skill, with selftest checks, and in iteration 3 the agent used them throughout.

Without the skill, the agent ran the personas as subagents with every tool, told in their prompt not to read the code, judged the stored state itself and read the personas' `expect` field. A session with the skill cost $0.22–0.24 in persona, report and judge calls and $0.73–0.81 of the agent's own tokens, about 5.5 minutes.
