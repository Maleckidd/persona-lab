# shellcheck shell=bash
# persona-lab config for Plant Diary, the small web app in ../app. PLATFORM=web:
# the app runs in Chromium, so no emulator and no other repository is needed.
#
#   1. node examples/web-demo/serve.mjs          (leave it running: the engine
#                                                 neither starts nor stops it)
#   2. bash engine/run.sh examples/web-demo/config --count 1 --runs 1
#      bash engine/run.sh examples/web-demo/config \
#        --personas-file examples/web-demo/config/personas.json --runs 1 \
#        --seeded examples/web-demo/config/seeded.json
#
# Output goes to examples/web-demo/runs/ (sessions, and history/ with the
# ledger), all git-ignored. See ../README.md.

APP_NAME="Plant Diary"
APP_ID=plant-diary                        # on web it only names the app in the logs
APP_REPO="$(cd "$CONFIG_DIR/.." && pwd)"  # examples/web-demo
PLATFORM=web
APP_URL="${APP_URL:-http://127.0.0.1:8765/}"
WEB_VIEWPORT="${WEB_VIEWPORT:-phone}"
APP_VERSION_CMD='cat app/VERSION'
BUILD_CMD=""                              # nothing to build; the server is started by hand
HISTORY_DIR="${HISTORY_DIR:-$CONFIG_DIR/../runs/history}"   # under the git-ignored runs/

APP_LANGUAGES="en"
SYNTHESIS_LANG=en

# fresh: nothing in the app. fresh_copied: the same, with a plant's name on the
# clipboard. settled: five plants a few weeks into using it.
STATES="fresh fresh_copied settled"
STATE_DESC_fresh="first visit to the app; nothing of the person's in it yet"
STATE_PERSONA_fresh="You are opening the app for the first time; nothing of yours is in it yet."
STATE_DESC_fresh_copied="first visit to the app, nothing in it yet, and the person has just copied the full name of a plant, Monstera deliciosa 'Thai Constellation', from a friend's message"
STATE_PERSONA_fresh_copied="You are opening the app for the first time; nothing of yours is in it yet. A friend has just sent you the full name of a plant, Monstera deliciosa 'Thai Constellation', and you have copied it: it is on your clipboard."
STATE_DESC_settled="a few weeks of use: five plants are in the app (a fern, basil, a cactus, a spider plant, a peace lily), some of them overdue for water"
STATE_PERSONA_settled="You have been using this app for a few weeks. Your plants are already in it: a fern, a basil, a cactus, a spider plant and a peace lily."

# Hooks run in subshells and must not depend on shell state.
reset_app() {   # <state> <lang>
  case "$1" in
    fresh | fresh_copied)
      app_stop; app_clear && app_set_locale en-US && app_start
      ;;
    settled)
      app_stop; app_clear && app_set_locale en-US && app_start && app_wait_ready 30 &&
        web_eval "$(cat "$CONFIG_DIR/seed-settled.js")" >/dev/null && app_stop && app_start
      ;;
    *) return 1 ;;
  esac
}

# After the last cold restart: the clipboard is only the browser's, so it
# survives app_start.
state_ready() {   # <state> <lang>
  [ "$1" = fresh_copied ] || return 0
  clipboard_set "$CONFIG_DIR/clipboard/plant-name.txt"
}

# The persisted state only: a cold reload, then the store itself.
capture_state() {
  app_stop && app_start && app_wait_ready 30 || return 1
  web_eval "$(cat "$CONFIG_DIR/state.js")"
}

JUDGE_OUTCOME=1
PERSONA_COUNT=3
RUNS_PER_PERSONA=1
MAX_STEPS=25
MODEL_PERSONA=sonnet
MODEL_GENERATOR=opus
MODEL_SYNTHESIS=opus
MAX_BUDGET_PER_CALL=1.00
MAX_BUDGET_SYNTHESIS=3.00
UI_HINTS=text
CAPTURE_SETTLE_SECONDS=1                  # the app writes nothing later than the tap

# The synthesis reads the app's code and the brief, not the README (which lists
# the planted defects) or the manifest. personas.json is deliberately not
# forbidden: run.sh copies it into the session. The no-colon form lets an empty
# SYNTHESIS_SCOPE= in the environment turn the scope off.
SYNTHESIS_SCOPE="${SYNTHESIS_SCOPE-app config/brief.md}"
SCOPE_FORBIDDEN="README.md config/seeded.json"
ISOLATION_SENTINELS="plant-diary.v1 daysUntilNext"
