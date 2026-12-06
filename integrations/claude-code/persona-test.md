---
description: Persona-based usability test of the app, on the Android emulator or in a browser (persona-lab)
argument-hint: "[--only <id>] [--runs N] [--count N] [--personas-file F] [--max-steps N] [--expert] [--expert-only <session>] [--seeded F]"
---

Run a persona-lab session for this app. The engine is a clone of the persona-lab repository; `PERSONA_LAB_ENGINE` is its `engine/` directory. Its rules are in `CLAUDE.md` one level above, and every option is in `docs/usage.md` there. Read them if anything below is unclear.

0. Find the engine and the setup first:
   - If `PERSONA_LAB_ENGINE` is unset or `$PERSONA_LAB_ENGINE/run.sh` does not exist, stop and ask the user where their clone of persona-lab is (or to clone https://github.com/Maleckidd/persona-lab). Do not search the disk for it or guess.
   - If `persona-lab/config/config.sh` does not exist, this app has no persona-lab setup yet. Do not start a session. Set it up instead by following `docs/agent-setup.md` of the engine (`$PERSONA_LAB_ENGINE/../docs/agent-setup.md`) step by step, from its first step to its last: it ends with `bash "$PERSONA_LAB_ENGINE/check-config.sh" persona-lab/config --live` passing (free, no model) and a report to the user. Then stop: the isolation check, a one-turn check per state and a real session all make paid model calls, so they wait for the user's go-ahead.
   - If the config exists but was never checked, or the user changed it, run `bash "$PERSONA_LAB_ENGINE/check-config.sh" persona-lab/config` first and report a FAIL instead of starting the session.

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
