# shellcheck shell=bash
#
# The web driver for persona-lab — one Chromium, driven by Playwright from a
# long-lived Node process (engine/web/driver.mjs) for the whole session.
#
# Loaded by lib/device.sh for PLATFORM=web; it defines every function
# device.sh lists in DRIVER_FUNCTIONS. device_check starts the Node process and
# device_release stops it. They talk over HTTP on a Unix socket in WEB_DIR (a
# directory only this user can enter), one JSON request and one JSON reply
# per call, with curl: each call is stateless, so it works the same from
# $(…) and ( … ). Every reply is {"ok":true,…} or {"ok":false,"error":"…"}.
#
# Needs APP_URL, APP_ID, SHOT_WIDTH, UI_HINTS and the WEB_* settings
# (load_config), node 20+ with engine/web installed (npm ci, npx playwright
# install chromium) and curl. Only function definitions at the top level:
# sourcing it starts nothing.
#
# Its own helpers, for this file and the config's hooks only:
#   web_call <json> [max-time]   one request to the Node process
#   web_eval <js-expression>     evaluates it in the active page; a string is
#                                printed as it is, anything else as JSON.
#                                For capture_state: localStorage, IndexedDB,
#                                the app's own API
#   web_goto <path-or-url>       opens it in the active page, resolved against
#                                APP_URL; the allowed origins apply
#
# A file chooser the page opens offers the files in $WEB_DIR/files, by name
# (gallery_add puts them there); every download lands in $WEB_DIR/downloads,
# which a capture_state hook may read.
#
# Coordinates: what the persona gives is in screenshot px and goes to Node as
# it is; Node converts it with the page's size at that moment. tap_dev and
# ui_nodes work in the page's CSS px.

WEB_DRIVER_JS="$(cd "$DEVICE_LIB_DIR/../web" 2>/dev/null && pwd)/driver.mjs"
# A jq filter for a file name the persona is shown: on one line, at most 200
# characters, as screen_notes' msg does for a message box's text.
WEB_JQ_NAME='def web_name: tostring | gsub("[\r\n\t]+"; " ") | .[0:200];'

# web_call <json> [max-time-s] — sends one request and prints the reply. 1 when
# the driver is not running, does not answer in time, or answers ok:false (the
# reply is printed then too, for its error).
web_call() {
  local body="$1" t="${2:-30}" out rc
  [ -n "${WEB_DIR:-}" ] || return 1
  out="$(printf '%s' "$body" | curl -sS --unix-socket "$WEB_DIR/driver.sock" --max-time "$t" \
    -H 'Content-Type: application/json' --data-binary @- http://localhost/ 2>&1)"
  rc=$?
  if [ "$rc" != 0 ]; then
    log "web driver: no answer to $(jq -r '.cmd // "?"' <<<"$body" 2>/dev/null) (curl $rc: $out)"
    return 1
  fi
  printf '%s\n' "$out"
  if ! jq -e '.ok == true' <<<"$out" >/dev/null 2>&1; then
    log "web driver: $(jq -r '.cmd // "?"' <<<"$body" 2>/dev/null) failed: $(jq -r '.error // "no error given"' <<<"$out" 2>/dev/null || printf '%s' "$out" | head -c 200)"
    return 1
  fi
}

# web_cmd <cmd> [max-time-s] [jq-args...] — web_call with {"cmd": <cmd>} plus the
# keys passed to jq as --arg/--argjson name value.
web_cmd() {
  local cmd="$1" t="${2:-30}" body
  shift 2
  body="$(jq -cn --arg cmd "$cmd" "$@" '$ARGS.named + {cmd: $cmd}')" || return 1
  web_call "$body" "$t"
}

# --- the driver process ----------------------------------------------------------

# device_check — starts the driver and waits for it (WEB_START_TIMEOUT
# seconds); sets DEV_W/DEV_H (the CSS viewport at the default profile), SCALE
# and SHOT_HEIGHT. Dies with the end of the driver's log when it does not come
# up (no Playwright, no browser): the log is $RUNS_DIR/.web-driver.log, started
# afresh here, outside the session so the synthesis never reads it.
device_check() {
  local logf="$RUNS_DIR/.web-driver.log" pid r o deadline left
  for o in $(printf '%s' "${WEB_ALLOWED_ORIGINS:-}" | tr ',' ' '); do
    case "$o" in
      http://?* | https://?*) ;;
      *) log "WARNING: WEB_ALLOWED_ORIGINS: '$o' is not an origin (scheme://host[:port]) and allows nothing" ;;
    esac
  done
  command -v node >/dev/null 2>&1 || die "PLATFORM=web needs node (20 or later) on PATH"
  command -v curl >/dev/null 2>&1 || die "PLATFORM=web needs curl on PATH"
  [ -f "$WEB_DRIVER_JS" ] || die "the web driver is missing: $WEB_DRIVER_JS"
  WEB_DIR="$(mktemp -d "${TMPDIR:-/tmp}/persona-webdrv.XXXXXX")" || die "could not create the web driver's directory"
  # A Unix socket path has a length limit (104 bytes on macOS).
  if [ "${#WEB_DIR}" -gt 88 ]; then
    rmdir "$WEB_DIR"
    WEB_DIR="$(mktemp -d /tmp/persona-webdrv.XXXXXX)" || die "could not create the web driver's directory"
  fi
  chmod 700 "$WEB_DIR"
  mkdir -m 700 "$WEB_DIR/files"
  : >"$logf"
  local headed=""
  [ "${WEB_HEADED:-0}" != 1 ] || headed="--headed"
  # shellcheck disable=SC2086
  node "$WEB_DRIVER_JS" --socket "$WEB_DIR/driver.sock" --parent $$ --app-url "$APP_URL" \
    --allowed-origins "${WEB_ALLOWED_ORIGINS:-}" --viewport "${WEB_VIEWPORT:-phone}" \
    --shot-width "$SHOT_WIDTH" --type-delay "${WEB_TYPE_DELAY_MS:-60}" \
    --files-dir "$WEB_DIR/files" --downloads-dir "$WEB_DIR/downloads" $headed </dev/null >>"$logf" 2>&1 &
  pid=$!
  echo "$pid" >"$WEB_DIR/driver.pid"
  # A deadline, not a count of tries: a ping that hangs takes its whole
  # --max-time, which is never longer than the time left.
  deadline=$((SECONDS + ${WEB_START_TIMEOUT:-60}))
  while :; do
    if ! kill -0 "$pid" 2>/dev/null; then
      device_release
      die "the web driver exited at start — $RUNS_DIR/.web-driver.log ends with:
$(tail -n 20 "$logf")"
    fi
    left=$((deadline - SECONDS))
    [ "$left" -le 5 ] || left=5
    [ "$left" -ge 1 ] || left=1
    if r="$(web_cmd ping "$left" 2>/dev/null)"; then break; fi
    r=""
    [ "$SECONDS" -lt "$deadline" ] || break
    sleep 0.5
  done
  if [ -z "$r" ]; then
    device_release
    die "the web driver did not answer within ${WEB_START_TIMEOUT:-60}s — $RUNS_DIR/.web-driver.log ends with:
$(tail -n 20 "$logf")"
  fi
  WEB_BROWSER="$(jq -r '.browser // "a browser"' <<<"$r")"
  r="$(web_cmd device 60)" || {
    device_release
    die "the web driver could not measure the page — see $RUNS_DIR/.web-driver.log"
  }
  DEV_W="$(jq -r '.css_w' <<<"$r")"
  DEV_H="$(jq -r '.css_h' <<<"$r")"
  SHOT_HEIGHT="$(jq -r '.shot_h' <<<"$r")"
  WEB_DEVICE_NAME="$(jq -r '.name' <<<"$r")"
  SCALE="$(awk -v d="$DEV_W" -v s="$SHOT_WIDTH" 'BEGIN { printf "%.6f", d / s }')"
}

# web_owns_pid <pid> — the process is this session's driver: its command line
# names our socket. A driver that died long ago may have left its pid to an
# unrelated process (a session runs thousands of short ones), and that one
# must never be signalled. A zombie has no command line, so it counts as gone.
web_owns_pid() {
  [ -n "$1" ] && ps -ww -p "$1" -o command= 2>/dev/null | grep -F -- "$WEB_DIR/driver.sock" >/dev/null
}

# device_release — asks the driver to quit, then makes sure: TERM (on which
# it still finishes the video), then KILL. Removes WEB_DIR. Safe at any time:
# no WEB_DIR, no call.
device_release() {
  local pid="" i
  [ -n "${WEB_DIR:-}" ] || return 0
  [ ! -f "$WEB_DIR/driver.pid" ] || pid="$(cat "$WEB_DIR/driver.pid" 2>/dev/null)"
  if web_owns_pid "$pid"; then
    # A driver that does not take quit is not waited for.
    if web_cmd quit 10 >/dev/null 2>&1; then
      for i in $(seq 1 20); do
        web_owns_pid "$pid" || break
        sleep 0.5
      done
    fi
    if web_owns_pid "$pid"; then
      kill -TERM "$pid" 2>/dev/null
      for i in $(seq 1 20); do
        web_owns_pid "$pid" || break
        sleep 0.5
      done
      ! web_owns_pid "$pid" || kill -KILL "$pid" 2>/dev/null
    fi
  fi
  rm -rf "$WEB_DIR"
  WEB_DIR=""
}

# device_name — the browser and the device it emulates.
device_name() { printf '%s (%s)\n' "${WEB_BROWSER:-Chromium}" "${WEB_DEVICE_NAME:-$WEB_VIEWPORT}"; }

# --- app lifecycle (generic helpers; the config's reset_app hook uses them) ---
#
# The "app" is APP_URL in a browser context: app_clear is a fresh context (all
# storage gone), app_stop closes its pages and keeps the storage.

app_stop() { web_cmd pages_close 60 >/dev/null; }
app_clear() { web_cmd context_new 60 >/dev/null; }
app_set_locale() { web_cmd locale 60 --arg locale "$1" >/dev/null; }
app_start() { web_cmd start 60 >/dev/null; }
# app_restart — a cold start, waited on.
app_restart() { app_stop && app_start && app_wait_ready 90; }

# app_wait_ready [timeout-s] — the page has loaded and shows some text. The
# driver waits; curl gives it 10 s more.
app_wait_ready() {
  local timeout="${1:-60}" r
  if r="$(web_cmd ready $((timeout + 10)) --argjson timeout_s "$timeout" 2>/dev/null)" &&
    [ "$(jq -r '.ready' <<<"$r")" = true ]; then
    return 0
  fi
  log "$APP_ID did not become ready within ${timeout}s"
  return 1
}

# app_install — nothing to install: the server must already be running. Dies
# unless APP_URL answers.
app_install() {
  local r err
  r="$(web_cmd probe 60 2>/dev/null)" && return 0
  err="$(jq -r '.error // empty' <<<"$r" 2>/dev/null)"
  die "APP_URL $APP_URL is not reachable: ${err:-the web driver did not answer} — start the app's server first"
}

# app_version — the first line APP_VERSION_CMD prints, run in APP_REPO; empty
# when there is none or it fails. Never dies: it runs inside $(…).
app_version() {
  local v
  [ -n "${APP_VERSION_CMD:-}" ] || return 0
  v="$( (cd "$APP_REPO" && eval "$APP_VERSION_CMD") </dev/null 2>/dev/null)" || return 0
  printf '%s\n' "${v%%$'\n'*}"
}

# --- what the person already has ---------------------------------------------------

# clipboard_set <text-file> — puts the file's text on the browser's clipboard,
# for a persona who "has just copied" something; the paste action uses it.
clipboard_set() {
  [ -f "$1" ] || { log "clipboard_set: no such file: $1"; return 1; }
  web_call "$(jq -cn --rawfile text "$1" '{cmd: "clipboard", text: $text}')" 30 >/dev/null
}

# gallery_add <file> / gallery_clear — the files a file chooser offers, by
# name; gone with the session (device_release removes WEB_DIR). Adding a name
# again refreshes the copy, as on Android. No driver call: the driver reads
# the directory each time a chooser is open.
gallery_add() {
  local name
  [ -n "${WEB_DIR:-}" ] || { log "gallery_add: the web driver is not running"; return 1; }
  [ -f "$1" ] || { log "gallery_add: no such file: $1"; return 1; }
  name="$(basename -- "$1")"
  case "$name" in
    .*) log "gallery_add: a file whose name starts with a dot is not offered: $name"; return 1 ;;
  esac
  mkdir -p -m 700 "$WEB_DIR/files" && cp -- "$1" "$WEB_DIR/files/$name"
}
gallery_clear() {
  [ -n "${WEB_DIR:-}" ] || { log "gallery_clear: the web driver is not running"; return 1; }
  rm -rf -- "$WEB_DIR/files" && mkdir -m 700 "$WEB_DIR/files"
}

# --- per-persona profile -------------------------------------------------------------
#
# A persona's font scale is a browser zoom (the page gets font_scale times
# fewer CSS px and reflows; the screenshot stays SHOT_WIDTH wide), dark mode is
# the page's prefers-color-scheme. Both live in the driver's browser context,
# which ends with the session, so nothing outlives a session.

device_profile_recover() { return 0; }
device_profile_apply() {
  local dark=false
  [ "${2:-false}" != true ] || dark=true
  web_cmd profile 60 --argjson font_scale "${1:-1.0}" --argjson dark "$dark" >/dev/null
}
# device_profile_restore — the default profile back; never fails (with the
# driver gone there is nothing to restore).
device_profile_restore() {
  web_cmd profile 60 --argjson font_scale 1.0 --argjson dark false >/dev/null 2>&1
  return 0
}

# --- perception ----------------------------------------------------------------

# shot_take <out.png> — the viewport, SHOT_WIDTH wide; no file on failure.
shot_take() {
  local p="$1"
  case "$p" in /*) ;; *) p="$PWD/$p" ;; esac
  web_cmd shot 30 --arg path "$p" --argjson persona true >/dev/null || rm -f "$p"
}

# ui_hints — the page's visible text, in screenshot coordinates and Android's
# line format. Never ids, classes, data-* or titles; with UI_HINTS=full also
# the accessibility labels.
ui_hints() {
  local r
  [ "$UI_HINTS" = none ] && return 0
  r="$(web_cmd hints 30 --arg mode "$UI_HINTS" --argjson persona true)" || return 0
  jq -r '.lines[]?' <<<"$r"
}

# screen_notes — what the browser shows outside the page, so not on the
# screenshot: a message box (alert, confirm, prompt), a native picker or a
# file chooser (with the files it offers, by name), and each download that
# finished since the last screen. In English, for the turn prompt; nothing
# when there is none. A date-like picker's example is the driver's (today,
# from the page's clock); the fixed one below is only for a driver that does
# not give it.
screen_notes() {
  local r noun=phone
  [ -n "${WEB_DIR:-}" ] || return 0
  [ "${WEB_VIEWPORT:-phone}" != desktop ] || noun=computer
  r="$(web_cmd notes 30 --argjson persona true 2>/dev/null)" || return 0
  jq -r --arg noun "$noun" '
    def msg: (. // "") | gsub("[\r\n]+"; " ") | .[0:500];
    (.dialog // empty |
      "A browser message box is open (it is not on the screenshot): \"\(.message | msg)\". " +
      (if .type == "alert" then "Its only button is OK: answer with {\"type\": \"enter\"}."
       else "Buttons: OK and Cancel. OK = {\"type\": \"enter\"}, Cancel = {\"type\": \"back\"}." +
         (if .type == "prompt" then " The field holds \"\(.default | msg)\"; {\"type\": \"type\", \"text\": \"...\"} fills it." else "" end)
       end)),
    (.picker // empty |
      if .type == "select" then
        "A list to choose from is open (the browser shows it outside the page, so it is not on the screenshot): " +
        ([(.options // [])[0:50][] | "\"\(.label)\"" + (if .selected then " (chosen)" else "" end)] | join(", ")) +
        ". To choose: {\"type\": \"type\", \"text\": \"<an item>\"}; {\"type\": \"back\"} closes it."
      elif .type == "file" then
        "A file chooser is open (the browser shows it outside the page, so it is not on the screenshot). " +
        (if ((.files // []) | length) > 0 then
          "Files on this \($noun): " + ([(.files // [])[0:50][] | "\"\(. | msg)\""] | join(", ")) +
          ". To pick one: {\"type\": \"type\", \"text\": \"<file name>\"}; {\"type\": \"back\"} closes it without a file."
         else
          "There are no files on this \($noun) to pick [rig]. {\"type\": \"back\"} closes it."
         end)
      else
        ({date: ["A date picker", "2026-11-21"], time: ["A time picker", "14:30"],
          "datetime-local": ["A date and time picker", "2026-11-21T14:30"], month: ["A month picker", "2026-11"],
          week: ["A week picker", "2026-W47"], color: ["A colour picker", "#336699"]}[.type] // ["A picker", "the value"]) as $p |
        "\($p[0]) is open (the browser shows it outside the page, so it is not on the screenshot). To set it, type the value the way this example is written: {\"type\": \"type\", \"text\": \"\(.example // $p[1])\"}; {\"type\": \"back\"} closes it. Typing it in this form is how the test rig sets the picker, NOT something the app asks of you: on your own device you would pick it in the picker, so do not count the format against the app."
      end),
    ((.downloads // [])[] |
      "The browser has downloaded a file: \"\(.name | msg)\"" + (if .size then " (\(.size))" else "" end) +
      ". The test rig cannot open downloaded files [rig].")' <<<"$r"
}

# --- reading the end state (for a config's capture_state hook) -------------------
#
# For the study owner's hooks, never for a persona: CSS px, labels and
# clickability included.

# ui_nodes — one line per text or label on the page as it is shown now:
#   clickable(0|1) <TAB> x1 <TAB> y1 <TAB> x2 <TAB> y2 <TAB> text <TAB> label
ui_nodes() {
  local r
  r="$(web_cmd nodes 30)" || return 1
  jq -r '.tsv | select(. != "")' <<<"$r"
}

# tap_dev <x> <y> — a tap (a click on desktop) in CSS px.
tap_dev() { web_cmd tap_css 30 --argjson x "$1" --argjson y "$2" >/dev/null; }

# keyboard_hide — there is no on-screen keyboard in the browser.
keyboard_hide() { return 0; }

# ui_collect [max-scrolls] — the texts of a scrolling page: reads, scrolls
# down, reads again, until a screen adds nothing new (as on Android).
ui_collect() {
  local max="${1:-8}" i all="" page fresh
  for i in $(seq 0 "$max"); do
    page="$(ui_texts)"
    if [ -z "$all" ]; then
      fresh="$page"
    else
      fresh="$(printf '%s\n' "$page" | grep -Fxv -f <(printf '%s\n' "$all") || true)"
    fi
    [ -n "$fresh" ] || break
    all="$all${all:+
}$fresh"
    [ "$i" = "$max" ] && break
    web_cmd scroll_css 30 --arg direction down >/dev/null
    sleep 1.2
  done
  printf '%s\n' "$all"
}

web_eval() {
  local r
  r="$(web_cmd eval 30 --arg expr "$1")" || return 1
  jq -r 'if (.value | type) == "string" then .value else .value | tojson end' <<<"$r"
}
web_goto() { web_cmd goto 60 --arg url "$1" >/dev/null; }

# --- actions -------------------------------------------------------------------

# perform_action <action-json> — executes one persona action. Prints what was
# done, in the persona's words (Polish, like the Android driver's), built from
# the facts the driver reports. Returns 2 for done/give_up, 1 for an action
# that could not be performed.
perform_action() {
  local a="$1" type x y x2 y2 dir text t=30 body r desc out rc dl cnt tap_word="stuknięcie" drag_word="przesunięcie palcem"
  if [ "${WEB_VIEWPORT:-phone}" = desktop ]; then
    tap_word="kliknięcie"
    drag_word="przeciągnięcie myszą"
  fi
  type="$(jq -r '.type // ""' <<<"$a")"
  case "$type" in
    tap | long_press)
      x="$(jq -r '.x // empty' <<<"$a")"
      y="$(jq -r '.y // empty' <<<"$a")"
      valid_xy "$x" "$y" || { echo "niepoprawne współrzędne ($x, $y) — obraz ma ${SHOT_WIDTH}x${SHOT_HEIGHT} px"; return 1; }
      body="$(jq -cn --arg t "$type" --argjson x "$x" --argjson y "$y" '{cmd: "act", type: $t, x: $x, y: $y, persona: true}')"
      if [ "$type" = tap ]; then desc="$tap_word w ($x, $y)"; else desc="przytrzymanie w ($x, $y)"; fi
      ;;
    swipe)
      x="$(jq -r '.x1 // empty' <<<"$a")"
      y="$(jq -r '.y1 // empty' <<<"$a")"
      x2="$(jq -r '.x2 // empty' <<<"$a")"
      y2="$(jq -r '.y2 // empty' <<<"$a")"
      valid_xy "$x" "$y" && valid_xy "$x2" "$y2" || { echo "niepoprawne współrzędne przesunięcia"; return 1; }
      body="$(jq -cn --argjson x1 "$x" --argjson y1 "$y" --argjson x2 "$x2" --argjson y2 "$y2" \
        '{cmd: "act", type: "swipe", x1: $x1, y1: $y1, x2: $x2, y2: $y2, persona: true}')"
      desc="$drag_word z ($x, $y) do ($x2, $y2)"
      ;;
    scroll)
      dir="$(jq -r '.direction // "down"' <<<"$a")"
      [ "$dir" = up ] || dir=down
      x="$(jq -r '.x // empty' <<<"$a")"
      y="$(jq -r '.y // empty' <<<"$a")"
      if [ -n "$x$y" ]; then
        # A point: scroll what is under it (a framed preview, a panel).
        valid_xy "$x" "$y" || { echo "niepoprawne współrzędne ($x, $y) — obraz ma ${SHOT_WIDTH}x${SHOT_HEIGHT} px"; return 1; }
        body="$(jq -cn --arg d "$dir" --argjson x "$x" --argjson y "$y" '{cmd: "act", type: "scroll", direction: $d, x: $x, y: $y, persona: true}')"
        desc="przewinięcie ($dir) w punkcie ($x, $y)"
      else
        body="$(jq -cn --arg d "$dir" '{cmd: "act", type: "scroll", direction: $d, persona: true}')"
        desc="przewinięcie ($dir)"
      fi
      ;;
    type)
      text="$(jq -r '.text // ""' <<<"$a")"
      [ -n "$text" ] || { echo "pusty tekst do wpisania"; return 1; }
      body="$(jq -cn --arg t "$text" '{cmd: "act", type: "type", text: $t, persona: true}')"
      # The driver allows 15 s + (WEB_TYPE_DELAY_MS + 20 ms) a character; this
      # is twice that per character plus 30 s, so it always waits longer.
      t=$((30 + ${#text} * (${WEB_TYPE_DELAY_MS:-60} + 20) * 2 / 1000))
      desc="wpisano tekst: $(printf '%s' "${text//$'\b'/⌫}" | head -c 200)"
      ;;
    back | enter | paste)
      body="$(jq -cn --arg t "$type" '{cmd: "act", type: $t, persona: true}')"
      case "$type" in
        back) desc="Wstecz w przeglądarce" ;;
        enter) desc="Enter na klawiaturze" ;;
        paste) desc="wklejono ze schowka" ;;
      esac
      ;;
    delete)
      # Backspace, 1 to 200 times; anything else in "count" is taken as 1.
      cnt="$(jq -r '.count // 1' <<<"$a")"
      case "$cnt" in '' | *[!0-9]*) cnt=1 ;; esac
      cnt=$((10#$cnt))
      [ "$cnt" -ge 1 ] || cnt=1
      [ "$cnt" -le 200 ] || cnt=200
      body="$(jq -cn --argjson n "$cnt" '{cmd: "act", type: "delete", count: $n, persona: true}')"
      desc="skasowano znaki przed kursorem (Backspace ×$cnt)"
      ;;
    wait)
      sleep 3
      echo "odczekanie 3 s"
      return 0
      ;;
    done | give_up)
      echo "$type"
      return 2
      ;;
    *)
      echo "nieznany typ akcji: '$type'"
      return 1
      ;;
  esac
  r="$(web_call "$body" "$t")" || { echo "nie udało się wykonać akcji: sterownik przeglądarki nie odpowiada"; return 1; }
  # A download the action started is told with it, whatever web_describe
  # said and returned: a message box accepted with OK can start one too.
  out="$(web_describe "$r" "$desc" "$type" "${text:-}")"
  rc=$?
  dl="$(jq -r "$WEB_JQ_NAME"'[(.downloaded // [])[] | web_name] | if length == 1 then " — pobrano plik: \(.[0])" elif length > 1 then " — pobrano pliki: \(join(", "))" else "" end' <<<"$r" 2>/dev/null)"
  printf '%s%s\n' "$out" "$dl"
  return "$rc"
}

# web_describe <reply> <description> <type> <text> — the persona's words for
# what the driver reports about an action; the return code is perform_action's.
web_describe() {
  local r="$1" desc="$2" type="$3" text="$4" v
  if [ "$(jq -r '.refused // empty' <<<"$r")" = dialog ]; then
    echo "najpierw odpowiedz na okno przeglądarki: Enter = OK, Wstecz = Anuluj"
    return 1
  fi
  case "$(jq -r '.answered // empty' <<<"$r")" in
    accepted) echo "Enter: okno przeglądarki zatwierdzone (OK)"; return 0 ;;
    dismissed) echo "Wstecz: okno przeglądarki zamknięte (Anuluj)"; return 0 ;;
  esac
  if jq -e '.prompt_text == true' <<<"$r" >/dev/null; then
    echo "wpisano tekst w okno przeglądarki: $(printf '%s' "$text" | head -c 200)"
    return 0
  fi
  if jq -e '.options | type == "array"' <<<"$r" >/dev/null 2>&1; then
    echo "na liście nie ma pozycji „$(printf '%s' "$text" | head -c 200)” — do wyboru: $(jq -r '.options[0:50] | join(", ")' <<<"$r")"
    return 1
  fi
  v="$(jq -r '.selected // empty' <<<"$r")"
  if [ -n "$v" ]; then
    echo "wybrano z listy: $v"
    return 0
  fi
  case "$(jq -r 'if .filled == false then "bad" elif .filled == true then "ok" else "" end' <<<"$r")" in
    ok) echo "wpisano w pole wyboru: $(printf '%s' "$text" | head -c 200)"; return 0 ;;
    bad)
      echo "to pole nie przyjęło „$(printf '%s' "$text" | head -c 200)” — wpisz wartość w postaci $(jq -r '.example // "z podpowiedzi"' <<<"$r")"
      return 1
      ;;
  esac
  case "$(jq -r '.closed // empty' <<<"$r")" in
    chooser) echo "Wstecz: okno wyboru pliku zamknięte"; return 0 ;;
    picker) echo "Wstecz: okno wyboru zamknięte"; return 0 ;;
  esac
  if jq -e '.files | type == "array"' <<<"$r" >/dev/null 2>&1; then
    if jq -e '.files | length > 0' <<<"$r" >/dev/null; then
      echo "nie ma pliku „$(printf '%s' "$text" | head -c 200)” — do wyboru: $(jq -r "$WEB_JQ_NAME"'[.files[0:50][] | web_name] | join(", ")' <<<"$r")"
    else
      echo "nie ma pliku „$(printf '%s' "$text" | head -c 200)” — nie ma żadnych plików do wyboru [rig]"
    fi
    return 1
  fi
  if [ "$(jq -r '.chooser // empty' <<<"$r")" = gone ]; then
    echo "okno wyboru pliku zamknęło się, zanim wybrano plik"
    return 1
  fi
  v="$(jq -r "$WEB_JQ_NAME"'.picked // empty | web_name' <<<"$r")"
  [ -z "$v" ] || desc="wybrano plik: $v"
  # A message box that opened mid-text stopped the typing: only the first
  # characters went in.
  v="$(jq -r '.typed // empty' <<<"$r")"
  if [ "$type" = type ] && [ -n "$v" ]; then
    desc="wpisano tekst: $(jq -rn --arg t "$text" --argjson n "$v" '$t[0:$n]' | head -c 200) (przerwane po $v $([ "$v" = 1 ] && echo znaku || echo znakach))"
  fi
  if [ "$type" = delete ] && jq -e '.no_field == true' <<<"$r" >/dev/null; then
    echo "nic nie skasowano: żadne pole tekstowe nie ma fokusu"
    return 0
  fi
  if [ "$type" = paste ]; then
    if jq -e '.pasted == false' <<<"$r" >/dev/null; then
      if jq -e '.no_field == true' <<<"$r" >/dev/null; then echo "nic nie wklejono: żadne pole tekstowe nie ma fokusu"; else echo "schowek jest pusty"; fi
      return 0
    fi
  fi
  jq -e '.history == false' <<<"$r" >/dev/null && desc="$desc — nie ma dokąd wrócić"
  [ "$(jq -r '.popup // empty' <<<"$r")" != closed ] || desc="$desc (karta zamknięta, powrót do poprzedniej)"
  jq -e '.blocked == true' <<<"$r" >/dev/null && desc="$desc — link prowadzi poza aplikację; środowisko testowe go nie otwiera"
  jq -e '.dialog | type == "object"' <<<"$r" >/dev/null 2>&1 && desc="$desc — otworzyło się okno przeglądarki (opis przy następnym ekranie)"
  [ "$(jq -r '.popup // empty' <<<"$r")" != opened ] || desc="$desc — otworzyła się nowa karta"
  [ -z "$(jq -r '.picker // empty' <<<"$r")" ] ||
    desc="$desc — to pole otwiera okno wyboru przeglądarki, którego zrzut nie pokazuje [rig]; wpisz wybraną wartość akcją type"
  [ "$(jq -r '.chooser // empty' <<<"$r")" != opened ] ||
    desc="$desc — otworzyło się okno wyboru pliku, którego zrzut nie pokazuje [rig]; nazwę pliku wpisz akcją type"
  echo "$desc"
}

# --- video -----------------------------------------------------------------------
#
# The driver records the page the persona started on (Playwright's
# screencast) straight into the .webm it is given. A tab the app opens is not
# in the video: it keeps showing the page that opened it.

video_start() {
  if web_cmd video_start 30 --arg path "$1" >/dev/null; then
    VIDEO_RECORDING=1
  else
    log "WARNING: video not recording"
  fi
  return 0
}
video_stop() {
  VIDEO_RECORDING=""
  web_cmd video_stop 30 >/dev/null || log "WARNING: the video could not be finished"
  return 0
}
