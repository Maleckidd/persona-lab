#!/bin/bash
# A real-browser check of the Plant Diary demo and its PLATFORM=web config, with
# no model: the app is served on a free port, the config is loaded as
# engine/run.sh loads it, and its hooks and the engine's web driver are driven
# through the paths a persona session takes (pickers, a confirmation, a new
# tab, the clipboard, a zoomed page). Modelled on engine/web/test/bash-smoke.sh.
#
#   bash examples/web-demo/check.sh
#   WEB_VIEWPORT=desktop bash examples/web-demo/check.sh   (not part of CI)
#   WEB_HEADED=1 bash examples/web-demo/check.sh           (watch it)
#   CHECK_KEEP=<dir> bash examples/web-demo/check.sh       (keeps a screenshot of
#                                                           the settled list there)
#
# Needs node, curl, jq, perl, git and `npm ci && npx playwright install chromium`
# in engine/web. Prints "N passed, M failed"; exits 1 on any failure. It runs
# on a free port, so a server you started on 8765 is not touched, and it leaves
# nothing behind in the repository.

set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
ENGINE="$REPO/engine"
VIEWPORT="${WEB_VIEWPORT:-phone}"
PASS=0
FAIL=0
check() {
  if [ "$2" = "$3" ]; then
    PASS=$((PASS + 1))
    printf 'ok   %s\n' "$1"
  else
    FAIL=$((FAIL + 1))
    printf 'FAIL %s\n     expected: %s\n     got:      %s\n' "$1" "$3" "$2"
  fi
}

if [ ! -d "$ENGINE/web/node_modules/playwright" ]; then
  echo "Playwright is not installed: run  cd engine/web && npm ci && npx playwright install chromium"
  exit 1
fi

W="$(mktemp -d "${TMPDIR:-/tmp}/plant-diary-check.XXXXXX")"
SERVER=""
RUNS_EXISTED=0
[ ! -d "$HERE/runs" ] || RUNS_EXISTED=1
cleanup() {
  [ -z "$SERVER" ] || kill "$SERVER" 2>/dev/null
  rm -rf "$W"
  # load_config made runs/ for the static checks; it is only removed if it is
  # still empty and was not there before.
  [ "$RUNS_EXISTED" = 1 ] || rmdir "$HERE/runs" 2>/dev/null || true
}
trap cleanup EXIT
GIT_BEFORE="$(git -C "$REPO" status --porcelain -- examples/web-demo)"

# --- static: the config and the files, as a user's environment loads them ---
# (a subshell: the real run below uses a free port and a temporary runs dir)
static="$( (
  unset APP_URL RUNS_DIR HISTORY_DIR WEB_VIEWPORT
  # shellcheck source=../../engine/lib/common.sh
  source "$ENGINE/lib/common.sh"
  load_config "$HERE/config" >/dev/null 2>&1 || { echo "load_config failed"; exit 0; }
  echo "platform=$PLATFORM"
  echo "url=$APP_URL"
  echo "runs=$RUNS_DIR"
  echo "history=${HISTORY_DIR#"$CONFIG_DIR"/}"
  echo "states=$STATES"
  echo "scope=$SYNTHESIS_SCOPE"
) 2>&1)"
check "config: PLATFORM=web" "$(sed -n 's/^platform=//p' <<<"$static")" "web"
check "config: APP_URL defaults to the documented one" "$(sed -n 's/^url=//p' <<<"$static")" "http://127.0.0.1:8765/"
check "config: runs go to examples/web-demo/runs" "$(sed -n 's/^runs=//p' <<<"$static")" "$HERE/runs"
check "config: the history is under runs/ too" "$(sed -n 's/^history=//p' <<<"$static")" "../runs/history"
check "config: runs and history are git-ignored" "$(git -C "$REPO" check-ignore -q examples/web-demo/runs/x && git -C "$REPO" check-ignore -q examples/web-demo/runs/history/01.md && echo ignored)" "ignored"
STATES="$(sed -n 's/^states=//p' <<<"$static")"
missing=""
for p in $(sed -n 's/^scope=//p' <<<"$static"); do [ -e "$HERE/$p" ] || missing="$missing $p"; done
check "config: every SYNTHESIS_SCOPE path exists" "[$missing]" "[]"
check "seeded.json: three defects and no template marker" \
  "$(jq -r '.defects | length' "$HERE/config/seeded.json") $(grep -c 'PERSONA-LAB-TEMPLATE' "$HERE/config/seeded.json")" "3 0"
unknown=""
for s in $(jq -r '.personas[].start_state' "$HERE/config/personas.json"); do
  case " $STATES " in *" $s "*) ;; *) unknown="$unknown $s" ;; esac
done
check "personas.json: every start_state is a state of the config" "[$unknown]" "[]"
(
  # shellcheck source=../../engine/lib/verify.sh
  source "$ENGINE/lib/verify.sh"
  : >"$W.empty"
  for i in $(seq 0 $(($(jq '.personas | length' "$HERE/config/personas.json") - 1))); do
    check_expectations "$(jq -c ".personas[$i]" "$HERE/config/personas.json")" "$W.empty"
  done | jq -s '[.[][] | select(.pass == null)] | length'
  rm -f "$W.empty"
) >"$W.expect" 2>&1
check "personas.json: every expect pattern compiles" "$(cat "$W.expect")" "0"
rm -f "$W.expect"
check "the engine names no app" "$(grep -rIil --exclude-dir=node_modules 'plant diary\|plant-diary' "$ENGINE" | wc -l | tr -d ' ')" "0"
check "app: the only absolute URL is the Help page's external link" \
  "$(grep -rIhoE "https?://[^\"' )<>]+" "$HERE/app" | grep -v 'www.w3.org/2000/svg' | sort -u)" "https://en.wikipedia.org/wiki/Houseplant_care"
check "app: no network calls" "$(grep -rIlE 'fetch\(|XMLHttpRequest' "$HERE/app" | wc -l | tr -d ' ')" "0"

# --- the app, on a free port ---
node "$HERE/serve.mjs" 0 >"$W/url" 2>"$W/serve.err" &
SERVER=$!
for _ in $(seq 1 50); do
  [ -s "$W/url" ] && break
  sleep 0.1
done
URL="$(head -n 1 "$W/url")"
[ -n "$URL" ] || { echo "the demo server did not start: $(cat "$W/serve.err")"; cleanup; exit 1; }
check "serve.mjs: serves the app and nothing else" \
  "$(curl -s -o /dev/null -w '%{http_code}' "$URL") $(curl -s -o /dev/null -w '%{http_code}' "${URL}config/seeded.json") $(curl -s -o /dev/null -w '%{http_code}' "${URL}app.js") $(curl -s -o /dev/null -w '%{http_code}' --path-as-is "${URL}../config/seeded.json")" \
  "200 404 200 404"

mkdir -p "$W/runs"
export APP_URL="$URL" RUNS_DIR="$W/runs" HISTORY_DIR="$W/history" WEB_VIEWPORT="$VIEWPORT" WEB_TYPE_DELAY_MS=10
# shellcheck source=../../engine/lib/common.sh
source "$ENGINE/lib/common.sh"
load_config "$HERE/config"
# shellcheck source=../../engine/lib/device.sh
source "$ENGINE/lib/device.sh"
# shellcheck source=../../engine/lib/verify.sh
source "$ENGINE/lib/verify.sh"
device_exit_traps
# The traps above stop the driver; the server and the files go after them.
trap '[ -z "${VIDEO_RECORDING:-}" ] || video_stop; device_profile_restore; device_release; cleanup' EXIT

device_check
check "device_check: the driver answers, and the page's size is measured" \
  "$([ -n "$WEB_DIR" ] && [ -S "$WEB_DIR/driver.sock" ] && echo up) $SHOT_WIDTH" "up $([ "$VIEWPORT" = desktop ] && echo 1280 || echo 540)"
DRIVER_PID="$(cat "$WEB_DIR/driver.pid")"
SOCK="$WEB_DIR/driver.sock"
echo "device $(device_name) ${DEV_W}x${DEV_H}, screenshots ${SHOT_WIDTH}x${SHOT_HEIGHT}"
app_install
check "app_install: the app answers" "$?" "0"
check "app_version: the contents of app/VERSION" "$(app_version)" "$(head -n 1 "$HERE/app/VERSION")"

# png_width <file> — read from the PNG's IHDR.
png_width() { perl -e 'open my $f, "<:raw", $ARGV[0] or exit 1; read $f, my $b, 24; print unpack("N", substr($b, 16, 4))' "$1"; }
# hint_centre <text> — "x y" at the centre of its hint box.
hint_centre() {
  ui_hints | perl -ne 'BEGIN { $t = shift } if (/^- "\Q$t\E" @ \[(\d+),(\d+) - (\d+),(\d+)\]$/) { printf "%d %d\n", ($1 + $3) / 2, ($2 + $4) / 2; exit }' "$1"
}
tap_json() { read -r x y <<<"$(hint_centre "$1")"; printf '{"type": "tap", "x": %s, "y": %s}' "${x:-0}" "${y:-0}"; }
# tap_text <text> — taps the hint with that text; prints what was done.
tap_text() { perform_action "$(tap_json "$1")"; }
# state_now <file> — the app's stored state, as capture_state reads it.
state_now() { capture_state >"$1"; }

# --- fresh: nothing in the app ---
(reset_app fresh en) && app_wait_ready 30
check "reset_app fresh: the app is up" "$?" "0"
check "ui_hints: an empty diary says so" "$(ui_hints | grep -c '"No plants yet. Add your first plant."')" "1"
state_now "$W/s0"
check "capture_state: an empty diary" "$(grep -c '^Plants in the app (by name): none$' "$W/s0")" "1"

# --- G1: add a plant with its schedule ---
tap_text '+ Add plant' >/dev/null
tap_text 'Name' >/dev/null
perform_action '{"type": "type", "text": "Monstera"}' >/dev/null
check "add form: the Name label focuses the field, typing fills it" "$(web_eval "document.getElementById('f-name').value")" "Monstera"
did="$(tap_text 'Interval')"
check "Interval: a tap on the label opens a list the screenshot cannot show" "$(grep -c '\[rig\]' <<<"$did")" "1"
notes="$(screen_notes)"
check "Interval: its choices are bare numbers, with no unit" \
  "$(grep -c '"1", "2", "3", "7", "14", "30"\.' <<<"$notes") $(grep -ci 'day' <<<"$notes")" "1 0"
did="$(perform_action '{"type": "type", "text": "weekly"}')"
rc=$?
check "Interval: text that is not a choice is refused, with the choices" "$rc|$did" \
  "1|na liście nie ma pozycji „weekly” — do wyboru: 1, 2, 3, 7, 14, 30"
did="$(perform_action '{"type": "type", "text": "7"}')"
check "Interval: typing a choice picks it" "$? $did" "0 wybrano z listy: 7"
tap_text 'Room' >/dev/null
did="$(perform_action '{"type": "type", "text": "Living room"}')"
check "Room: typing a choice picks it" "$? $did" "0 wybrano z listy: Living room"
tap_text 'Last watered' >/dev/null
notes="$(screen_notes)"
check "Last watered: a date picker is open" "$(grep -c '^A date picker is open' <<<"$notes")" "1"
check "Last watered: its example is today, from the browser's clock" "$(grep -c "\"text\": \"$(date +%F)\"" <<<"$notes")" "1"
did="$(perform_action '{"type": "type", "text": "15 January"}')"
rc=$?
check "Last watered: a date in the wrong format is refused, naming the example" "$rc|$did" \
  "1|to pole nie przyjęło „15 January” — wpisz wartość w postaci $(date +%F)"
did="$(perform_action '{"type": "type", "text": "2026-01-15"}')"
check "Last watered: typing a date fills it" "$? $did" "0 wpisano w pole wyboru: 2026-01-15"
tap_text 'Save plant' >/dev/null
state_now "$W/s1"
new="$(state_new_lines "$W/s0" "$W/s1")"
check "G1: the new state is the plants line and the one plant" \
  "$(grep -c '^Plants in the app (by name): Monstera$' <<<"$new") $(grep -c "^- Monstera — room: Living room — water every 7 days — last watered 2026-01-15 (" <<<"$new") $(grep -c . <<<"$new")" "1 1 2"

# --- the clipboard ---
(reset_app fresh_copied en) && (state_ready fresh_copied en)
check "reset_app fresh_copied, state_ready: the clipboard is set" "$?" "0"
tap_text '+ Add plant' >/dev/null
tap_text 'Name' >/dev/null
did="$(perform_action '{"type": "paste"}')"
check "paste: the copied name goes into the focused field" \
  "$? $did|$(web_eval "document.getElementById('f-name').value")" "0 wklejono ze schowka|$(cat "$HERE/config/clipboard/plant-name.txt")"
(reset_app fresh en)
tap_text '+ Add plant' >/dev/null
tap_text 'Name' >/dev/null
check "paste: a fresh start forgets the clipboard (engine behaviour)" "$(perform_action '{"type": "paste"}')" "schowek jest pusty"

# --- settled: a few weeks of use ---
(reset_app settled en) && app_wait_ready 30
check "reset_app settled: the app is up" "$?" "0"
state_now "$W/a"
state_now "$W/b"
check "capture_state: the same state reads the same twice" "$(cmp -s "$W/a" "$W/b" && echo same)" "same"
check "capture_state: the five plants, by name" \
  "$(grep -c '^Plants in the app (by name): Basil, Cactus, Fern, Peace lily, Spider plant$' "$W/a")" "1"
hints="$(ui_hints)"
check "ui_hints: five plants on the list, and the drop icon has no text for a persona" \
  "$(grep -c '"Peace lily"' <<<"$hints") $(grep -ci 'mark as watered' <<<"$hints")" "1 0"
if [ -n "${CHECK_KEEP:-}" ]; then
  mkdir -p "$CHECK_KEEP" && shot_take "$CHECK_KEEP/demo-settled.png"
fi

# The Fern row's drop button, in screenshot px.
fern_drop="$(web_eval "(() => { const c = [...document.querySelectorAll('.card')].find((x) => x.querySelector('strong').textContent === 'Fern'); const r = c.querySelector('button').getBoundingClientRect(); return Math.round((r.left + r.width / 2) * $SHOT_WIDTH / innerWidth) + ' ' + Math.round((r.top + r.height / 2) * $SHOT_WIDTH / innerWidth); })()")"
read -r fx fy <<<"$fern_drop"
perform_action "{\"type\": \"tap\", \"x\": $fx, \"y\": $fy}" >/dev/null
state_now "$W/c"
new="$(state_new_lines "$W/a" "$W/c")"
check "the drop on the Fern row records only the Fern, today" \
  "$(grep -c '^- Fern — room: Bathroom — water every 7 days — last watered .* (today)' <<<"$new") $(grep -c . <<<"$new")" "1 1"

tap_text 'Peace lily' >/dev/null
did="$(tap_text 'Delete plant')"
check "Delete plant: a confirmation opens" "$(grep -c 'otworzyło się okno przeglądarki' <<<"$did")" "1"
check "Delete plant: the confirmation's words" "$(screen_notes | grep -o '"Delete[^"]*"')" '"Delete Peace lily? This cannot be undone."'
did="$(perform_action '{"type": "back"}')"
check "Delete plant: Back cancels it" "$? $did" "0 Wstecz: okno przeglądarki zamknięte (Anuluj)"
state_now "$W/d"
check "Delete plant: after Cancel the five plants are still there" "$(grep -c 'Peace lily, Spider plant$' "$W/d")" "1"
# capture_state reloads the app, so the plant is opened again.
tap_text 'Peace lily' >/dev/null
tap_text 'Delete plant' >/dev/null
did="$(perform_action '{"type": "enter"}')"
check "Delete plant: Enter accepts it" "$? $did" "0 Enter: okno przeglądarki zatwierdzone (OK)"
state_now "$W/e"
check "G3: the peace lily is gone from the stored state" \
  "$(grep -c '^Plants in the app (by name): Basil, Cactus, Fern, Spider plant$' "$W/e") $(grep -c 'Peace lily' "$W/e")" "1 0"

tap_text 'Watered today' >/dev/null
state_now "$W/f"
check "Watered today marks every plant as watered today, with no way back" \
  "$(grep -c '^- .* (today) — notes' "$W/f") $(grep -c '^- ' "$W/f")" "4 4"

# --- a tab the app opens, and a link the rig blocks ---
did="$(tap_text 'Help')"
check "Help: it opens in a new tab" "$(grep -c 'otworzyła się nowa karta' <<<"$did")" "1"
check "Help: the persona now sees the Help page" "$(ui_hints | grep -c '"Recording a watering"')" "1"
did="$(tap_text 'More about caring for houseplants')"
check "Help: an external link is not followed" "$(grep -c 'link prowadzi poza aplikację' <<<"$did")" "1"
did="$(perform_action '{"type": "back"}')"
check "Help: Back closes the tab" "$did" "Wstecz w przeglądarce (karta zamknięta, powrót do poprzedniej)"
check "Help: the app is on screen again" "$(ui_hints | grep -c '"Plant Diary"')" "1"

# --- a persona with a bigger font ---
device_profile_apply 1.3 false && app_restart
check "profile: font 1.3, then a cold start" "$?" "0"
check "profile: nothing scrolls sideways" "$(web_eval 'document.documentElement.scrollWidth <= innerWidth')" "true"
shot_take "$W/zoom.png"
check "profile: the screenshot is still SHOT_WIDTH wide" "$(png_width "$W/zoom.png")" "$SHOT_WIDTH"
device_profile_restore
app_restart

# --- teardown ---
device_release
for _ in $(seq 1 20); do
  kill -0 "$DRIVER_PID" 2>/dev/null || break
  sleep 0.1
done
check "device_release: no driver process and no socket left" \
  "$(kill -0 "$DRIVER_PID" 2>/dev/null && echo running) $(pgrep -f "$SOCK" | grep -c .) $([ -e "$SOCK" ] && echo socket)" " 0 "
kill "$SERVER" 2>/dev/null
for _ in $(seq 1 20); do
  kill -0 "$SERVER" 2>/dev/null || break
  sleep 0.1
done
check "serve.mjs: stops when asked" "$(kill -0 "$SERVER" 2>/dev/null && echo running)" ""
SERVER=""
check "nothing in the repository changed" "$(git -C "$REPO" status --porcelain -- examples/web-demo)" "$GIT_BEFORE"

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" = 0 ]
