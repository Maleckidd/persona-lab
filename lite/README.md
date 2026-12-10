# persona-lab lite

The same idea as the engine, as instructions only: a Claude Code command and five prompts, no script to run and nothing to install from this repository. The agent running the command is the test rig. It drives a browser through the Playwright MCP server, and every persona turn, report and verdict is a separate, tool-free `claude -p` call in an empty directory that sees only what the command gives it.

It is for a first look at a web app in an afternoon, where setting up the engine is more than the question is worth. It checks less than the engine; what it leaves out is listed below, and one side-by-side session is at the end.

## What it keeps

- **Personas that cannot see the app's code.** Each persona call has no tools, no MCP servers, no settings, no `CLAUDE.md`, no memory and a clean environment, in a fresh empty directory: the isolation flags of the engine's `isolated_claude`, plus `env -i` (but not the engine's `--bare` under an API key). A canary probe checks it at the start of every session. `engine/selftest.sh` runs the command's `ask` helper, as written in the Markdown, against a stand-in CLI and fails if any isolation flag goes missing.
- **The state check.** The app's stored state is read before and after each run, and a separate call judges every need against it: `met`, `partly`, `not_met`, `unverifiable`, and whether the persona's own claim agrees (`overclaimed`, `underclaimed`).
- **The evidence rule.** A problem or wish in a report that cites no screenshot of its own run is dropped.
- **A rig that does not retype.** The persona's action goes from its reply into the browser by a Bash step that fills a fixed snippet; the agent never types the action itself.

## What lite does not check

- **The agent is the rig, and nothing checks the rig.** The command forbids helping the persona, and the action path above leaves little room for it, but there is no independent record that the agent kept to it. The engine's rig is code with tests.
- No rig-incident detection: a slow or broken turn is not flagged (`tainted` in the engine).
- No findings ledger across sessions, no need funnel, no expert pass.
- No automatic recall on planted defects; score them by hand.
- No synthesis model. The summary groups the personas' reports; the agent adds no findings of its own, because it has seen the source.
- No visible-text hints next to the screenshot, which the engine adds by default on the web.
- Web only, a phone-sized viewport, mouse clicks rather than touch, and the browser's own locale.
- The agent's own tokens are not counted in the session's cost.
- Under a subscription login, `claude` adds the account's name and email address to every model call, whatever the flags. `ask` keeps them out by giving each call a fresh `HOME` that holds only the login (a link to the Keychain on macOS, to the credentials file on Linux), and the canary probe fails if it sees any account details. Tried on macOS only. The persona still learns the platform, the model name and the date.

## Running it

Needs: Claude Code with the Playwright MCP server, the `claude` CLI logged in, `jq`, `perl`, `base64`, and the app running.

```bash
git clone --depth 1 --filter=blob:none --sparse https://github.com/Maleckidd/persona-lab.git
```

```bash
cd persona-lab && git sparse-checkout set lite
```

Copy `lite/persona-lite.md` to the app's `.claude/commands/`, set `PERSONA_LAB_LITE` to the clone's `lite/` directory, and run `/persona-lite` in Claude Code from the app's repository. The first run only writes `persona-lite/brief.md` and `persona-lite/state.md` for you to check. The next one runs a session. [`examples/web-demo/persona-lite/state.md`](../examples/web-demo/persona-lite/state.md) is a filled-in config.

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

The session's files are not published: its transcripts carry local paths and account details, like the ones the engine leaves out of `sample/`. Read it as one example, not as a rate. These personas were written knowing the defects, each ran once, and run-to-run variance alone can move a defect in or out. It shows that lite works end to end and costs less per session. It does not show that lite finds as much as the engine. Three things in this session came from the trial itself and are now in the command: a native dialog cannot be screenshotted while it is open, the browser tool only runs files inside the directory Claude Code runs in, and scripts echoed inline fill the agent's context.

## Setting up an app, tried

On 2026-12-10, the first step ran three times cold: a copy of the web demo's app with no config, a fresh Sonnet agent given only `/persona-lite`, about $0.20 of its own tokens and under a minute each. All three wrote a usable `brief.md` from the README and a `# Read` that matched the app's storage. The first put off the `# Read` check to the session, which never runs it; the second checked it only on an empty list. Both are now in the command, and the third checked it on a seeded state it added. Tried on one small app only.

A session then ran cold on the config the third agent wrote, with `Languages: pl`, two generated personas and `--max-steps 15`: isolation passed, $0.34 in model calls and about 7 minutes, both personas wrote in Polish. Each action ran once. The agent ran one turn too early after a confirm box, saw it, and redid it; the dialog rule now counts by screenshot files instead of turns. A Polish persona on an app in English reports the English as a problem.
