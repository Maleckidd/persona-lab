# shellcheck shell=bash
# persona-lab config for OWASP Juice Shop (github.com/juice-shop/juice-shop), a
# public open-source web shop, used here as a calibration target: a copy with
# planted usability defects (../seed, listed in seeded.json) runs in Docker and
# the score says how many of them a session finds. See ../README.md.
#
#   1. start the seeded shop (the engine restarts it, it does not create it):
#        bash examples/juiceshop/start.sh
#   2. bash engine/run.sh examples/juiceshop/config --count 6 --runs 1 \
#        --seeded examples/juiceshop/config/seeded.json
#
# Output goes to examples/juiceshop/runs/, git-ignored.

APP_NAME="Juice Shop"
APP_ID=juice-shop                         # on web it only names the app in the logs
APP_REPO="$(cd "$CONFIG_DIR/.." && pwd)"  # examples/juiceshop
PLATFORM=web
JUICE_PORT="${JUICE_PORT:-3100}"
JUICE_CONTAINER="${JUICE_CONTAINER:-pl-juice-seeded}"
APP_URL="${APP_URL:-http://127.0.0.1:$JUICE_PORT/}"
WEB_VIEWPORT="${WEB_VIEWPORT:-desktop}"   # the shop is laid out for a computer first
# The shop hides its version from the API here (showVersionNumber: false).
APP_VERSION_CMD='printf "juice-shop %s, seeded\n" "$(docker cp "$JUICE_CONTAINER:/juice-shop/package.json" - | tar -xO | jq -r .version)"'
BUILD_CMD=""
HISTORY_DIR="${HISTORY_DIR:-$CONFIG_DIR/../runs/history}"

APP_LANGUAGES="en"                        # the planted defects are in the English texts only
SYNTHESIS_LANG=en

STATES="fresh"
STATE_DESC_fresh="first visit to the shop: not signed in, no account yet, the basket is empty"
STATE_PERSONA_fresh="You are opening this online shop for the first time. You have no account with it yet."

# The shop keeps everything in its own database, which it builds anew at every
# start: a container restart is the reset. Then a new browser context with the
# cookie banner already answered, so no run starts on it.
juice_up() {   # waits until the catalogue answers
  local i
  for i in $(seq 1 60); do
    [ "$(curl -s "${APP_URL}api/Products" 2>/dev/null | jq -r '.data | length' 2>/dev/null)" -gt 0 ] 2>/dev/null && return 0
    sleep 1
  done
  return 1
}

reset_app() {   # <state> <lang>
  [ "$1" = fresh ] || return 1
  app_stop
  docker restart "$JUICE_CONTAINER" >/dev/null && juice_up || return 1
  app_clear && app_set_locale en-US && app_start && app_wait_ready 60 &&
    web_eval 'document.cookie = "cookieconsent_status=dismiss; path=/"; document.cookie = "language=en; path=/"; true' >/dev/null &&
    app_stop && app_start && app_wait_ready 60
}

# What the shop holds for the person, read live from the page: everything but
# the guest basket is in the shop's database, and the guest basket lives in the
# tab's sessionStorage, which a cold restart would drop. No form is submitted
# by reading, so an unsaved form still does not count.
capture_state() {
  app_wait_ready 30 || return 1
  web_eval "$(cat "$CONFIG_DIR/state.js")"
}

JUDGE_OUTCOME=1
PERSONA_COUNT=6
RUNS_PER_PERSONA=1
MAX_STEPS=60                               # a whole checkout (sign-up, address, card) takes ~40 turns
MODEL_PERSONA=sonnet
MODEL_GENERATOR=opus
MODEL_SYNTHESIS=opus
MAX_BUDGET_PER_CALL=1.00
MAX_BUDGET_SYNTHESIS=5.00
UI_HINTS=text
CAPTURE_SETTLE_SECONDS=1

FUNNEL_STAGES_FILE="$CONFIG_DIR/funnel-stages.json"

# The synthesis reads the brief only: the shop's code is not in this
# repository, and ../seed and the README name the planted defects.
SYNTHESIS_SCOPE="${SYNTHESIS_SCOPE-config/brief.md}"
SCOPE_FORBIDDEN="README.md start.sh seed config/seeded.json"
ISOLATION_SENTINELS="NO_CUSTOMER EMPTY_SEARCH_RESULT btn-basket guestBasket"
