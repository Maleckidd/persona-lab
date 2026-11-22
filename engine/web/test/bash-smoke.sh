#!/bin/bash
# The web driver end to end through the shell, against a real Chromium: the
# fixture pages are served on 127.0.0.1, a temporary PLATFORM=web config is
# loaded, and lib/driver-web.sh starts and drives engine/web/driver.mjs the
# way run.sh and persona-loop.sh do. No model is called.
#
#   bash engine/web/test/bash-smoke.sh
#   WEB_VIEWPORT=desktop bash engine/web/test/bash-smoke.sh
#   WEB_HEADED=1 bash engine/web/test/bash-smoke.sh       (watch it)
#   SMOKE_KEEP=<dir> bash engine/web/test/bash-smoke.sh   (keeps the first
#                                                         screenshot there)
#   HOLD=1 bash engine/web/test/bash-smoke.sh             (starts the driver,
#     prints this shell's pid and sleeps: kill -9 it, and the driver must be
#     gone within 2 s)
#
# Needs node, curl, jq, perl and `npm ci && npx playwright install chromium`
# in engine/web. Prints "N passed, M failed"; exits 1 on any failure.

set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ENGINE="$(cd "$HERE/../.." && pwd)"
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

W="$(mktemp -d "${TMPDIR:-/tmp}/persona-web-smoke.XXXXXX")"
SERVER=""
cleanup() {
  [ -z "$SERVER" ] || kill "$SERVER" 2>/dev/null
  rm -rf "$W"
}

# --- the app: the fixture pages, on a free port ---
node "$HERE/serve.mjs" >"$W/port" 2>"$W/serve.err" &
SERVER=$!
for _ in $(seq 1 50); do
  [ -s "$W/port" ] && break
  sleep 0.1
done
PORT="$(head -n 1 "$W/port")"
[ -n "$PORT" ] || { echo "the fixture server did not start: $(cat "$W/serve.err")"; cleanup; exit 1; }

mkdir -p "$W/cfg" "$W/repo" "$W/runs"
echo 'A notes app. Write a note, find it again.' >"$W/cfg/brief.md"
echo '3.1.4' >"$W/repo/VERSION"
cat >"$W/cfg/config.sh" <<EOF
PLATFORM=web
APP_ID=fixture-notes
APP_REPO="$W/repo"
APP_URL="http://127.0.0.1:$PORT/"
WEB_VIEWPORT=$VIEWPORT
WEB_HEADED=${WEB_HEADED:-0}
WEB_TYPE_DELAY_MS=10
APP_VERSION_CMD='cat VERSION'
RUNS_DIR="$W/runs"
EOF

# shellcheck source=../../lib/common.sh
source "$ENGINE/lib/common.sh"
load_config "$W/cfg"
# shellcheck source=../../lib/device.sh
source "$ENGINE/lib/device.sh"
device_exit_traps
# The traps above stop the driver; the server and the files go after them.
trap '[ -z "${VIDEO_RECORDING:-}" ] || video_stop; device_profile_restore; device_release; cleanup' EXIT

device_check
check "device_check: the driver answers, and the page's size is measured" \
  "$([ -n "$WEB_DIR" ] && [ -S "$WEB_DIR/driver.sock" ] && echo up) $SHOT_WIDTH" "up $([ "$VIEWPORT" = desktop ] && echo 1280 || echo 540)"
DRIVER_PID="$(cat "$WEB_DIR/driver.pid")"
SOCK="$WEB_DIR/driver.sock"

if [ -n "${HOLD:-}" ]; then
  echo "holding: shell $$, driver $DRIVER_PID ($SOCK) — kill -9 $$, then: pgrep -f driver.mjs"
  sleep 300
  exit 0
fi

echo "device $(device_name) ${DEV_W}x${DEV_H}, screenshots ${SHOT_WIDTH}x${SHOT_HEIGHT}"
app_install
check "app_install: APP_URL answers" "$?" "0"
check "app_version: APP_VERSION_CMD's first line" "$(app_version)" "3.1.4"

app_clear && app_set_locale pl-PL && app_start && app_wait_ready 20
check "reset: app_clear, app_set_locale, app_start, app_wait_ready" "$?" "0"
check "reset: the locale reached the page" "$(web_eval "document.getElementById('lang').textContent")" "lang: pl-PL"

# png_width <file> — read from the PNG's IHDR.
png_width() { perl -e 'open my $f, "<:raw", $ARGV[0] or exit 1; read $f, my $b, 24; print unpack("N", substr($b, 16, 4))' "$1"; }
shot_take "$W/shot-1.png"
check "shot_take: a PNG SHOT_WIDTH wide" "$(png_width "$W/shot-1.png")" "$SHOT_WIDTH"
[ -z "${SMOKE_KEEP:-}" ] || cp "$W/shot-1.png" "$SMOKE_KEEP/shot-$VIEWPORT.png"

hints="$(ui_hints)"
check "ui_hints: the page's texts, and no developer identifiers" \
  "$(grep -c '^- "Save note" @ \[' <<<"$hints") $(grep -c 'dev-save\|dev-page' <<<"$hints")" "1 0"

# hint_centre <text> — "x y" at the centre of its hint box.
hint_centre() {
  ui_hints | perl -ne 'BEGIN { $t = shift } if (/^- "\Q$t\E" @ \[(\d+),(\d+) - (\d+),(\d+)\]$/) { printf "%d %d\n", ($1 + $3) / 2, ($2 + $4) / 2; exit }' "$1"
}
tap_json() { read -r x y <<<"$(hint_centre "$1")"; printf '{"type": "tap", "x": %s, "y": %s}' "${x:-0}" "${y:-0}"; }

did="$(perform_action "$(tap_json 'Save note')")"
check "perform_action: a tap on a hint" "$? $(web_eval "document.getElementById('status').textContent")" "0 Saved"
case "$did" in "stuknięcie w ("* | "kliknięcie w ("*) did=tap ;; esac
check "perform_action: the tap in the persona's words" "$did" "tap"

web_eval "document.getElementById('note').focus()" >/dev/null
did="$(perform_action '{"type": "type", "text": "Zażółć gęślą jaźń „cytat”"}')"
check "perform_action: typing, every character" "$? $did|$(web_eval "document.getElementById('note').value")" \
  "0 wpisano tekst: Zażółć gęślą jaźń „cytat”|Zażółć gęślą jaźń „cytat”"

did="$(perform_action "$(tap_json 'Delete note')")"
check "perform_action: a tap that opens a confirmation" \
  "$? $(grep -c 'otworzyło się okno przeglądarki' <<<"$did")" "0 1"
check "screen_notes: the confirmation, in words" "$(screen_notes)" \
  'A browser message box is open (it is not on the screenshot): "Delete this note?". Buttons: OK and Cancel. OK = {"type": "enter"}, Cancel = {"type": "back"}.'
shot_take "$W/shot-2.png"
check "shot_take: a screenshot while the box is open" "$(png_width "$W/shot-2.png")" "$SHOT_WIDTH"
check "perform_action: a gesture while it is open is refused" "$(perform_action "$(printf '{"type": "tap", "x": 5, "y": 5}')"; echo "|$?")" \
  "najpierw odpowiedz na okno przeglądarki: Enter = OK, Wstecz = Anuluj
|1"
did="$(perform_action '{"type": "enter"}')"
check "perform_action: enter answers it" "$? $did|$(web_eval "document.getElementById('answer').textContent")|$(screen_notes)" \
  "0 Enter: okno przeglądarki zatwierdzone (OK)|confirmed|"

device_profile_apply 1.3 true && app_restart
check "profile: 1.3 and dark, then app_restart" "$? $(web_eval 'innerWidth') $(web_eval "document.getElementById('theme').textContent")" \
  "0 $([ "$VIEWPORT" = desktop ] && echo 985 || echo 317) theme: dark"
shot_take "$W/shot-3.png"
check "profile: the screenshot is still SHOT_WIDTH wide" "$(png_width "$W/shot-3.png")" "$SHOT_WIDTH"
device_profile_restore && app_restart
check "profile: restored" "$(web_eval 'innerWidth') $(web_eval "document.getElementById('theme').textContent")" \
  "$DEV_W theme: light"

video_start "$W/video.webm"
check "video_start: recording" "${VIDEO_RECORDING:-}" "1"
perform_action '{"type": "scroll", "direction": "down"}' >/dev/null
sleep 1
video_stop
check "video_stop: a non-empty video.webm" "$([ -s "$W/video.webm" ] && echo yes) [${VIDEO_RECORDING:-}]" "yes []"

web_eval 'scrollTo(0, 0)' >/dev/null
ui_collect 3 >"$W/collected"
check "ui_collect: the page's texts, one per line" "$? $(grep -c '^Save note$' "$W/collected") $(grep -c '^Notes fixture$' "$W/collected")" "0 1 1"

device_release
for _ in $(seq 1 20); do
  kill -0 "$DRIVER_PID" 2>/dev/null || break
  sleep 0.1
done
check "device_release: no driver process and no socket left" \
  "$(kill -0 "$DRIVER_PID" 2>/dev/null && echo running) $(pgrep -f "$SOCK" | grep -c .) $([ -e "$SOCK" ] && echo socket)" " 0 "

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" = 0 ]
