---
description: Persona-based usability test of the app, on the Android emulator or in a browser (persona-lab)
argument-hint: "[--only <id>] [--runs N] [--count N] [--personas-file F] [--max-steps N] [--expert] [--expert-only <session>] [--seeded F]"
---

Run a persona-lab session for this app. The engine is a clone of the persona-lab repository; `PERSONA_LAB_ENGINE` is its `engine/` directory. Its rules are in `CLAUDE.md` one level above, and every option is in `docs/usage.md` there. Read them if anything below is unclear.

0. Find the engine and the setup first:
   - If `PERSONA_LAB_ENGINE` is unset or `$PERSONA_LAB_ENGINE/run.sh` does not exist, stop and ask the user where their clone of persona-lab is (or to clone https://github.com/Maleckidd/persona-lab). Do not search the disk for it or guess.
   - If `persona-lab/config/config.sh` does not exist, this app has no persona-lab setup yet. Do not start a session. Set it up instead, by "Before the first session" in `docs/usage.md` of the engine, and read `docs/app-state.md` before writing `reset_app`. In short: copy `$PERSONA_LAB_ENGINE/templates/` to `persona-lab/config/`; add `persona-lab/runs/` to `.gitignore`; write `brief.md` from the app's public description (ask the user for its store listing or landing page text; never write it from the code); fill `config.sh`, with every state set up by script and never by clicking through the app; add `capture_state` if the app's data can be read; add the persona-lab paragraph to the app's `CLAUDE.md`. Run the selftest (no model, no device). Then show the user what you wrote and stop: the isolation check (`verify-isolation.sh persona-lab/config --with-control`), checking each state with one turn and a real session all make paid model calls, so they wait for the user's go-ahead.

1. Check the preconditions and report any that fail instead of working around them:
   - on Android (`PLATFORM` unset or `android` in `persona-lab/config/config.sh`): the emulator from `ANDROID_SERIAL` is listed by `adb devices`; with `ANDROID_TYPING=ime`, ADBKeyBoard is installed on it (`adb -s <serial> shell pm list packages com.android.adbkeyboard`),
   - on the web (`PLATFORM=web`): the app answers at `APP_URL` (`curl -s -o /dev/null -w "%{http_code}" "$APP_URL"`), and `$PERSONA_LAB_ENGINE/web/node_modules` exists (else `npm ci && npx playwright install chromium` there),
   - the `claude` CLI is on PATH and authenticated (`ANTHROPIC_API_KEY` set, a `claude setup-token` login, or an ordinary `claude` login of this user). The engine drops this Claude Code session's own variables from its calls, so no wrapper is needed.
2. Run it in the background under `caffeinate -i` on macOS, with its output in a log file you watch (a session takes minutes per persona run, and the expert pass 10–25 minutes more):
   `caffeinate -i bash "$PERSONA_LAB_ENGINE/run.sh" persona-lab/config $ARGUMENTS`
   A session costs money (about $0.2–0.7 per persona run, $2–6 for an expert pass). If the arguments ask for more than the user seems to expect, say what it will cost first.
3. Do NOT drive the emulator or the browser, read persona transcripts mid-run, or edit the personas while it runs. The personas must see only the screen.
4. When it finishes, read `persona-lab/runs/<session>/synthesis.md` (and `isolation/isolation.md`) and give the user:
   - whether isolation held,
   - personas × runs and their outcomes (`summary.json`), plus total cost. Report two numbers, never one: how many runs the persona declared done (`outcome`) and how many the app's end state confirms (`verified: met`). Name every run with `self_report: overclaimed`,
   - runs with `tainted: true` (a rig incident: the host slept, a call hung, typing ran too slowly to trust, or the run began right after a stall) and what was discarded because of them,
   - where needs were lost and which screens caused friction (`funnel.md`),
   - the top problems and wishes from the synthesis, with their ledger ids and links to the files,
   - what the ledger says changed: findings that came back after being marked fixed (`regressed`) and fixes that held (`verified`) — `persona-lab/history/findings.md`,
   - with an expert pass (`expert.md`): its hypotheses confirmed / refuted / unclear, its main findings, and that they are kept apart from the personas' results,
   - the calibration result, if `persona-lab/config/calibration/real-testers.md` is filled or the session ran with `--seeded` (`seeded-score.md`, with the expert's column when it ran).
   Do not fix anything found unless the user asks. When the user fixes a finding, mark it: `bash "$PERSONA_LAB_ENGINE/run.sh" persona-lab/config --finding F-012 fixed "<commit>"`.
