#!/bin/bash
# Checks a study's config before anything is spent on it. Never calls a model.
#
#   bash engine/check-config.sh <config-dir> [--live] [--state S[,S…]] [--lang L] [--out DIR]
#
# Without --live it reads files only, with no device and no server:
#   config.sh parses and loads as a session would load it; the brief is
#   written; reset_app exists; every state has a usable name and its texts;
#   capture_state exists; funnel-stages.json and screens.json are valid; every
#   persona file in the config names known states and languages and has
#   patterns that compile; runs/ is git-ignored; isolation sentinels are set.
#
# With --live it also needs the device (Android) or the app's running server
# (web), and puts the app in every state twice in a row, as a session does
# before a persona's first turn, at the device's own profile:
#   reset_app, app_wait_ready 90, capture_state (when the config has it) and a
#   cold restart, state_ready (when the config has it), then a screenshot and
#   the screen's texts. The two reads of a state must be identical: a read
#   that differs means capture_state is not deterministic or reset_app leaves
#   something behind. It uses the build already installed or served; BUILD_CMD
#   and APK are not run.
#
# Prints one line per check: PASS, WARN (worth a look, not blocking) or FAIL.
# With --live everything goes to DIR (default: <runs-dir>/check-<time>):
# check.md, and per state start-<round>.png, screen-<round>.txt and
# state-<round>.md. Exit 0 = no FAIL.
set -uo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib/common.sh
source "$DIR/lib/common.sh"
# shellcheck source=lib/verify.sh
source "$DIR/lib/verify.sh"
# shellcheck source=lib/funnel.sh
source "$DIR/lib/funnel.sh"

usage() { die "usage: $0 <config-dir> [--live] [--state S[,S…]] [--lang L] [--out DIR]"; }
[ $# -ge 1 ] || usage
CFG="$1"
shift
LIVE=0
ONLY_STATES=""
LANG_ARG=""
OUT=""
while [ $# -gt 0 ]; do
  case "$1" in
    --live) LIVE=1; shift ;;
    --state) [ $# -ge 2 ] || usage; ONLY_STATES="$(tr ',' ' ' <<<"$2")"; shift 2 ;;
    --lang) [ $# -ge 2 ] || usage; LANG_ARG="$2"; shift 2 ;;
    --out) [ $# -ge 2 ] || usage; OUT="$2"; shift 2 ;;
    *) usage ;;
  esac
done

FAILS=0
WARNS=0
REPORT=""
say() {
  printf '%s\n' "$*"
  REPORT="$REPORT$*
"
}
pass() { say "PASS  $*"; }
warn() { WARNS=$((WARNS + 1)); say "WARN  $*"; }
fail() { FAILS=$((FAILS + 1)); say "FAIL  $*"; }
finish() {
  say ""
  say "$FAILS failed, $WARNS warnings"
  if [ -n "$OUT" ] && [ -d "$OUT" ]; then
    printf '# Config check\n\n```\n%s```\n' "$REPORT" >"$OUT/check.md"
    printf 'written to %s\n' "$OUT"
  fi
  [ "$FAILS" = 0 ]
  exit $?
}

# --- the tools ----------------------------------------------------------------------

missing=""
for t in jq perl; do command -v "$t" >/dev/null 2>&1 || missing="$missing $t"; done
[ -z "$missing" ] || { fail "not installed:$missing (the engine needs them; e.g. brew install$missing)"; finish; }
command -v ffmpeg >/dev/null 2>&1 || warn "ffmpeg is not installed: sessions run, but their videos are not compacted"

# --- the files ----------------------------------------------------------------------

[ -f "$CFG/config.sh" ] || { fail "no config.sh in $CFG (copy engine/templates/ there first)"; finish; }
if ! err="$(bash -n "$CFG/config.sh" 2>&1)"; then
  fail "config.sh has a syntax error: $(printf '%s' "$err" | head -n 1)"
  finish
fi
# load_config dies on what would stop a session; try it in a subshell first,
# to report the reason instead of dying with it.
if ! err="$( (load_config "$CFG" >/dev/null) 2>&1)"; then
  fail "config.sh does not load: $(printf '%s' "$err" | grep 'ERROR' | tail -n 1 | sed 's/.*ERROR: //')"
  finish
fi
load_config "$CFG" 2>/dev/null
pass "config.sh loads: APP_ID=$APP_ID, PLATFORM=$PLATFORM, STATES=$STATES, APP_LANGUAGES=$APP_LANGUAGES"
if [ "$PLATFORM" = web ]; then
  command -v node >/dev/null 2>&1 || fail "node is not installed: the web driver needs Node 20 or later"
else
  command -v python3 >/dev/null 2>&1 || warn "python3 is not installed: clipboard_set will not work"
fi

n="$(wc -c <"$BRIEF_FILE" | tr -d ' ')"
if [ "$n" -lt 300 ]; then
  warn "brief.md has $n bytes: the personas know only what it says, so give it the whole store listing"
else
  pass "brief.md is written ($n bytes)"
fi

if declare -F reset_app >/dev/null; then pass "reset_app is defined"; else fail "reset_app is not defined"; fi

# States a hand-written persona of this config starts in: the generator never
# picks those, so they need no STATE_DESC_.
HAND_STATES=" $(for f in "$CONFIG_DIR"/*.json; do
  [ -f "$f" ] && jq -r 'if type == "object" and (.personas | type) == "array" then .personas[].start_state // empty else empty end' "$f" 2>/dev/null
done | tr '\n' ' ') "
for s in $STATES; do
  if ! printf '%s' "$s" | grep -Eq '^[A-Za-z0-9_]+$'; then
    fail "state '$s': a state name may hold only letters, digits and _ (it is part of a variable name)"
    continue
  fi
  [ -n "$(state_persona_text "$s")" ] && pass "state $s: STATE_PERSONA_$s is set" ||
    fail "state $s: STATE_PERSONA_$s is empty: the persona would not be told its situation"
  [ -n "$(state_desc "$s")" ] || case "$HAND_STATES" in *" $s "*) ;; *) false ;; esac ||
    warn "state $s: STATE_DESC_$s is empty: the persona generator will not know when to pick it"
done

if declare -F capture_state >/dev/null; then
  pass "capture_state is defined: the outcome check can verify a persona's \"done\""
else
  warn "no capture_state: every persona's \"done\" will be taken on trust (docs/outcome-check.md)"
fi
declare -F state_ready >/dev/null && pass "state_ready is defined"

for f in "${FUNNEL_STAGES_FILE:-$CONFIG_DIR/funnel-stages.json}:stage" "${FUNNEL_SCREENS_FILE:-$CONFIG_DIR/screens.json}:screen"; do
  file="${f%:*}"
  noun="${f##*:}"
  [ -f "$file" ] || continue
  [ -n "$(tr -d '[:space:]' <"$file")" ] || continue
  if ! problem="$(funnel_list_problem "$file" "$noun")"; then
    fail "$(basename "$file") is not valid JSON"
  elif [ -n "$problem" ]; then
    fail "$(basename "$file"): $problem"
  else
    pass "$(basename "$file") is valid ($(jq length "$file") ${noun}s)"
    [ "$UI_HINTS" != none ] || warn "$(basename "$file"): UI_HINTS=none saves no screen texts, so it will hardly ever match"
  fi
done

for m in "$MODEL_PERSONA" ${MODEL_PERSONA_LOW_TECH:+"$MODEL_PERSONA_LOW_TECH"}; do
  valid_model_id "$m" || fail "MODEL_PERSONA or MODEL_PERSONA_LOW_TECH is '$m': not a model alias or id"
done
[ -z "${MODEL_PERSONA_LOW_TECH:-}" ] || pass "personas with tech_level \"low\" run on $MODEL_PERSONA_LOW_TECH, the rest on $MODEL_PERSONA"

for f in "$CONFIG_DIR"/*.json; do
  [ -f "$f" ] || continue
  jq -e 'type == "object" and (.personas | type) == "array"' "$f" >/dev/null 2>&1 || continue
  b="$(basename "$f")"
  problems="$(jq -r --arg states "$STATES" --arg langs "$APP_LANGUAGES" '
    ($states | split(" ")) as $S | ($langs | split(" ")) as $L |
    if (.personas | length) == 0 then "it has no persona" else
    .personas | to_entries[] | (.value.id // "#\(.key + 1)") as $id | .value |
      (if (.id | type) != "string" or .id == "" then "\($id): no id" else empty end),
      (if ((.needs // []) | length) == 0 then "\($id): no needs" else empty end),
      (if (.start_state | IN($S[])) then empty else "\($id): start_state \(.start_state // "missing") is not one of STATES" end),
      (if (.language | IN($L[])) then empty else "\($id): language \(.language // "missing") is not one of APP_LANGUAGES" end)
    end' "$f")"
  # A pattern that does not compile is never checked: check_expectations
  # gives it pass null.
  bad="$(jq -c '.personas[]' "$f" | while IFS= read -r p; do
    check_expectations "$p" /dev/null 2>/dev/null |
      jq -r --arg id "$(jq -r '.id // "?"' <<<"$p")" '.[] | select(.pass == null) | "\($id): the \(.kind) pattern \(.pattern) does not compile"'
  done)"
  bad="$bad
$(bad_persona_models "$f" | sed 's/: /: model /; s/$/ is not a model alias or id/')"
  problems="$(printf '%s\n%s' "$problems" "$bad" | sed '/^$/d')"
  if [ -z "$problems" ]; then
    pass "$b: $(jq '.personas | length' "$f") hand-written personas, states and languages known"
  else
    while IFS= read -r line; do fail "$b: $line"; done <<<"$problems"
  fi
done

if [ -f "$CONFIG_DIR/personas.override.md" ] && grep -qx -- '- …' "$CONFIG_DIR/personas.override.md"; then
  warn "personas.override.md is still the template: write who the personas should be, or delete it"
fi

if git -C "$APP_REPO" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  case "$RUNS_DIR/" in
    "$(cd "$APP_REPO" && pwd)"/*)
      if git -C "$APP_REPO" check-ignore -q "$RUNS_DIR/check-probe"; then
        pass "the runs directory is git-ignored"
      else
        warn "the runs directory ($RUNS_DIR) is not git-ignored: sessions write screenshots, videos and transcripts there"
      fi ;;
  esac
fi

if [ -n "${ISOLATION_SENTINELS:-}" ]; then
  pass "ISOLATION_SENTINELS is set"
  for w in $ISOLATION_SENTINELS; do
    for b in "$CONFIG_DIR"/brief*.md; do
      [ -f "$b" ] || continue
      grep -qiF -- "$w" "$b" &&
        warn "ISOLATION_SENTINELS: \"$w\" is in $(basename "$b"): a persona reads it there, so the isolation check would flag it as a leak"
    done
  done
else
  warn "ISOLATION_SENTINELS is empty: name a few phrases found only in the app's code or docs, so the isolation check can catch a leak"
fi

command -v "${CLAUDE_BIN:-claude}" >/dev/null 2>&1 ||
  warn "the claude CLI is not on PATH: a session needs it (this check does not)"

[ "$LIVE" = 1 ] || finish

# --- the app, live ------------------------------------------------------------------

for s in $ONLY_STATES; do
  case " $STATES " in *" $s "*) ;; *) fail "--state $s is not one of STATES ($STATES)"; finish ;; esac
done
STATES_LIVE="${ONLY_STATES:-$STATES}"
LANG_LIVE="${LANG_ARG:-${APP_LANGUAGES%% *}}"
case " $APP_LANGUAGES " in *" $LANG_LIVE "*) ;; *) fail "--lang $LANG_LIVE is not one of APP_LANGUAGES ($APP_LANGUAGES)"; finish ;; esac
declare -F reset_app >/dev/null || finish

if [ "$PLATFORM" = web ]; then
  code="$(curl -s -o /dev/null -m 10 -w '%{http_code}' "$APP_URL" 2>/dev/null)"
  case "$code" in
    2?? | 3??) pass "the app answers at $APP_URL ($code)" ;;
    *) fail "the app does not answer at $APP_URL (${code:-no answer}): start its server first"; finish ;;
  esac
  [ -d "$DIR/web/node_modules" ] ||
    { fail "engine/web/node_modules is missing: run npm ci && npx playwright install chromium in engine/web"; finish; }
else
  command -v adb >/dev/null || { fail "adb is not on PATH"; finish; }
  adb devices | grep "^$ANDROID_SERIAL[[:space:]]*device" >/dev/null ||
    { fail "device $ANDROID_SERIAL is not connected (adb devices)"; finish; }
fi

# shellcheck source=lib/device.sh
source "$DIR/lib/device.sh"
device_exit_traps
device_check
device_profile_recover
if [ "$PLATFORM" = android ]; then
  if adbs shell pm path "$APP_ID" </dev/null >/dev/null 2>&1; then
    pass "$APP_ID is installed on $ANDROID_SERIAL"
    dd="$(adbs shell date +%F </dev/null 2>/dev/null | tr -d '\r')"
    hd="$(date +%F)"
    [ -z "$dd" ] || [ "$dd" = "$hd" ] ||
      warn "the device's date is $dd, the host's $hd (a clock or a time zone apart): an app that counts per day needs its seed dates from the device (adbs shell date +%F)"
  else
    fail "$APP_ID is not installed on $ANDROID_SERIAL"
    finish
  fi
fi
OUT="${OUT:-$RUNS_DIR/check-$(date +%Y%m%d-%H%M%S)}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"

# one_round <state> <round> — what a session does before a persona's first
# turn, without the persona's profile. Returns non-zero at the first failure.
one_round() {
  local s="$1" r="$2" d="$OUT/$1"
  mkdir -p "$d"
  (reset_app "$s" "$LANG_LIVE") || { fail "state $s, round $r: reset_app returned non-zero"; return 1; }
  app_wait_ready 90 || { fail "state $s, round $r: the app was not ready 90 s after reset_app"; return 1; }
  if declare -F capture_state >/dev/null; then
    (capture_state before "$s" "$LANG_LIVE") >"$d/state-$r.md" 2>"$d/capture-$r.log" ||
      { fail "state $s, round $r: capture_state returned non-zero (see $d/capture-$r.log)"; return 1; }
    app_restart || { fail "state $s, round $r: the cold restart after capture_state failed"; return 1; }
  fi
  if declare -F state_ready >/dev/null; then
    (state_ready "$s" "$LANG_LIVE") || { fail "state $s, round $r: state_ready returned non-zero"; return 1; }
  fi
  shot_take "$d/start-$r.png" 2>/dev/null
  ui_texts >"$d/screen-$r.txt" 2>/dev/null
  return 0
}

for s in $STATES_LIVE; do
  one_round "$s" 1 && one_round "$s" 2 || continue
  d="$OUT/$s"
  pass "state $s: reset_app, the restarts and state_ready worked twice in a row ($LANG_LIVE)"
  [ -s "$d/start-1.png" ] || warn "state $s: no screenshot was taken"
  if declare -F capture_state >/dev/null; then
    if [ ! -s "$d/state-1.md" ]; then
      warn "state $s: capture_state printed nothing"
    elif cmp -s "$d/state-1.md" "$d/state-2.md"; then
      pass "state $s: capture_state read the same both times ($(wc -l <"$d/state-1.md" | tr -d ' ') lines)"
    else
      fail "state $s: capture_state read differently the second time: it is not deterministic, or reset_app leaves something behind ($(diff "$d/state-1.md" "$d/state-2.md" | grep -c '^[<>]') lines differ: diff $d/state-1.md $d/state-2.md)"
    fi
    n="$(wc -c <"$d/state-1.md" | tr -d ' ')"
    [ "$n" -le "$STATE_MAX_CHARS" ] ||
      warn "state $s: capture_state printed $n bytes; the judge reads only the first $STATE_MAX_CHARS (STATE_MAX_CHARS)"
  fi
  cmp -s "$d/screen-1.txt" "$d/screen-2.txt" ||
    warn "state $s: the start screen's texts differ between the rounds (a clock or a date is fine; anything else is not the same start)"
  for w in ${ISOLATION_SENTINELS:-}; do
    grep -qiF -- "$w" "$d/screen-1.txt" 2>/dev/null &&
      warn "state $s: ISOLATION_SENTINELS: \"$w\" is on the start screen: a persona sees it, so the isolation check would flag it as a leak"
  done
done

say ""
say "Look at every $OUT/<state>/start-1.png: it is exactly what the persona starts from."
for l in $APP_LANGUAGES; do
  [ "$l" = "$LANG_LIVE" ] ||
    say "Only $LANG_LIVE was checked. Check $l too: $0 $CONFIG_DIR --live --lang $l --out <another dir>"
done
finish
