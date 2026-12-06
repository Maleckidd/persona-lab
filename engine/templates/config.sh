# shellcheck shell=bash
# persona-lab config for <APP>. Sourced by the engine with CONFIG_DIR set to
# this directory. Copy engine/templates/ to <your-repo>/persona-lab/config/.

APP_NAME="<App name>"
APP_ID="<com.example.app>"
APP_REPO="$(cd "$CONFIG_DIR/../.." && pwd)"   # the repository the synthesis reads
PLATFORM=android               # android (adb: an emulator or a phone) | web — picks engine/lib/driver-<platform>.sh
ANDROID_SERIAL="${ANDROID_SERIAL:-emulator-5554}"   # PLATFORM=android
ANDROID_TYPING="${ANDROID_TYPING:-keys}"   # PLATFORM=android: keys (adb input text, ASCII only) | ime (ADBKeyBoard, every character; docs/writing-a-config.md)

BUILD_CMD="${BUILD_CMD:-}"   # optional, run in APP_REPO before the session
APK="${APK:-}"               # optional, PLATFORM=android, installed with adb install -r

# PLATFORM=web: the app in Chromium, driven by Playwright (engine/web: run
# `npm ci && npx playwright install chromium` there once; needs node 20+ and
# curl). APP_ID then only names the app in the logs; ANDROID_SERIAL and APK
# are not used. The app's server must already be running: the engine neither
# starts nor stops it (BUILD_CMD still runs first).
# APP_URL="http://127.0.0.1:5173/"   # required: http or https
# WEB_VIEWPORT=phone                 # phone (Pixel 7, touch) | desktop (1280x720, mouse)
# SHOT_WIDTH=540                     # default 540 on phone, 1280 on desktop
# WEB_ALLOWED_ORIGINS=""             # extra origins (scheme://host[:port]) the page may
#                                    # reach, e.g. a sign-in provider. Any other one is
#                                    # refused, whether a link, a new tab or a server
#                                    # redirect leads there: the page is taken back
# WEB_HEADED=0                       # 1 shows the browser window
# WEB_TYPE_DELAY_MS=60               # typing pace, per character
# WEB_START_TIMEOUT=60               # seconds the browser may take to start
# APP_VERSION_CMD=""                 # run in APP_REPO; its first line is the version

APP_LANGUAGES="en"           # personas' languages; app UI set via per-app locale

STATES="fresh"
STATE_DESC_fresh="first launch right after installing; no data of their own yet"
STATE_PERSONA_fresh="You have just installed the app from the store and are opening it for the first time."

# reset_app <state> <lang> — known state, app launched. Engine helpers:
# app_stop, app_clear, app_set_locale <bcp47>, app_start, adbs <adb args…> (android only).
# On web app_clear is a fresh browser context (cookies, localStorage and
# IndexedDB gone), app_stop closes the pages and keeps the storage, and
# app_start opens APP_URL; the same reset_app works unchanged.
reset_app() {
  case "$1" in
    fresh) app_stop; app_clear; app_set_locale "$2"; app_start ;;
    *) return 1 ;;
  esac
}

# Optional: state_ready <state> <lang> — runs after the last cold restart, right
# before the persona starts. For what a restart would lose: a share intent
# (adbs shell am start …), or clipboard_set <file> followed by app_start.
# gallery_add <image> adds a photo the persona "already has"; gallery_clear
# removes the ones earlier studies left. On web, gallery_add <file> adds any
# file to the ones the browser's file chooser offers, for this session.

# Optional, and worth the effort: capture_state <before|after> <state> <lang> —
# prints, as plain text or Markdown, what is stored in the app right now. With
# it the engine stops taking the persona's "done" on trust: it reads the app
# after the reset and again after the run, and a judge decides per need whether
# the difference shows it achieved (summary.json: verified, self_report).
# Rules for the hook:
#   - read persisted state only: restart the app first (app_stop, then a deep
#     link or app_start), so an unsaved form does not count;
#   - never tap a control that changes data;
#   - print the same thing for the same state both times — the engine takes
#     the lines added by the second read as "what the persona did". ui_collect
#     drops a line a later screen repeats, so on a list whose rows share texts
#     (a duration, a count) read the rows' labels with ui_nodes instead;
#   - cover every place a need can end up in. What the hook does not visit the
#     judge sees as missing, and a persona that put something there gets
#     flagged as wrong about it.
# Helpers (device pixels, hooks only — never shown to a persona):
#   ui_texts            visible texts, top to bottom
#   ui_collect [n]      the same, scrolling down up to n times
#   ui_nodes            clickable, x1, y1, x2, y2, text, label (tab-separated)
#   tap_dev <x> <y>
#   keyboard_hide       closes the keyboard if it is up; call it before a tap or
#                       a swipe on a screen whose field takes focus by itself
#
# On web (CSS px instead of device pixels) two more helpers read the app
# directly, and clipboard_set feeds the persona's "paste" action:
#   web_eval <js-expression>   evaluates it in the page; a string as it is,
#                              anything else as JSON
#   web_goto <path-or-url>     opens it, resolved against APP_URL
# Downloads are saved in "$WEB_DIR/downloads" (emptied by app_clear).
#
# capture_state() {
#   app_stop
#   adbs shell am start -W -a android.intent.action.VIEW -d "myapp://items" "$APP_ID" >/dev/null 2>&1 </dev/null
#   app_wait_ready 60 || return 1
#   printf '# Items\n\n'
#   ui_collect 4
# }
#
# The same on web, from the app's own storage:
# capture_state() {
#   app_stop && app_start && app_wait_ready 60 || return 1
#   printf '# Items\n\n'
#   web_eval 'JSON.parse(localStorage.getItem("items") || "[]").map(i => "- " + i.title).join("\n")'
# }
JUDGE_OUTCOME=1              # 0: no judge call (and no claims call); "expect" patterns are still checked

# Hand-written personas (--personas-file) may add two fields a persona never sees:
#   "expect": [{"need": 1, "label": "the note is saved", "matches": "regex"},
#              {"need": 2, "label": "no junk left behind", "lacks": "regex"}]
#       checked by the engine against what the session added to the end state
#   "avoids": ["long_press", "swipe"]
#       gestures this person never makes; the engine refuses them
#   "model": "opus"
#       this persona's own model, for its turns and report (else MODEL_PERSONA,
#       or MODEL_PERSONA_LOW_TECH for a low-tech one); the persona never sees it

PERSONA_COUNT=5
RUNS_PER_PERSONA=2
MAX_STEPS=40
MODEL_PERSONA=sonnet
# MODEL_PERSONA_LOW_TECH=opus  # for personas with tech_level "low" and no "model" of their own:
#                              # a more capable model plays a less capable person more faithfully
MODEL_GENERATOR=opus
MODEL_SYNTHESIS=opus
MAX_BUDGET_PER_CALL=1.00
MAX_BUDGET_SYNTHESIS=5.00
MODEL_CLAIMS=haiku           # reads what the persona's report says it achieved
MAX_BUDGET_CLAIMS=0.25
UI_HINTS=text                # none | text | full
SYNTHESIS_LANG=en
SYNTHESIS_FOCUS=""           # extra instruction for a study aimed at one feature
STALL_SECONDS=180            # a turn slower than this is a rig incident (host asleep, hung call)
TYPE_CALL_SECONDS=5          # typing slower than this per word or line break is one too (letters get lost)

# Optional: the expert pass (docs/how-it-works.md, "The expert pass"): after
# the synthesis, a UX expert walks the app and checks one hypothesis per loss
# and friction screen of the funnel. Also --expert, or --expert-only <session>.
# EXPERT=0                     # 1: in every session
# EXPERT_STATE=fresh           # one of STATES (default: the first); pick one with data in it
# EXPERT_LANG=en               # one of APP_LANGUAGES (default: the first)
# EXPERT_MAX_STEPS=80          # its turns
# MODEL_EXPERT=sonnet          # default: MODEL_PERSONA
# EXPERT_FOCUS=""              # extra instruction for the expert

# Optional: the app's flow stages for the funnel (docs/writing-a-config.md),
# in funnel-stages.json next to this file: an ordered list of
#   [{"id": "list", "label": "Notes list", "pattern": "My notes"}, …]
# where pattern is a regex matched, ignoring case, against each line of the
# screen texts the persona got (needs UI_HINTS other than none).
# FUNNEL_STAGES_FILE="$CONFIG_DIR/funnel-stages.json"

# Optional: one name per screen for the friction map (docs/writing-a-config.md),
# in screens.json next to this file: [{"id": "editor", "label": "Note editor",
# "pattern": "^(New note|Nowa notatka)$"}, …], each pattern a regex matched,
# ignoring case, against the title the engine read from a screen.
# FUNNEL_SCREENS_FILE="$CONFIG_DIR/screens.json"

# Phrases that exist only in the repo's code/docs (class names, internal terms).
ISOLATION_SENTINELS=""
