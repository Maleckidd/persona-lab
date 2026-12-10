# shellcheck shell=bash
#
# Shared plumbing for persona-lab: config loading, logging, template rendering
# and the two ways this engine calls Claude.
#
# Source it, do not run it. Written for the stock macOS bash 3.2 — no
# associative arrays, no mapfile, no ${var,,}.
#
# This file (and everything under engine/) must never name a specific app.
# Anything app-specific comes from the config directory passed to run.sh, so
# the engine can move to its own repository unchanged.

ENGINE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROMPTS_DIR="$ENGINE_DIR/prompts"

log() { printf '[persona-lab %s] %s\n' "$(date +%H:%M:%S)" "$*" >&2; }
die() {
  log "ERROR: $*"
  exit 1
}

# load_config <config-dir> — sources <config-dir>/config.sh and fills defaults.
load_config() {
  CONFIG_DIR="$(cd "$1" && pwd)" || die "no such config dir: $1"
  [ -f "$CONFIG_DIR/config.sh" ] || die "missing $CONFIG_DIR/config.sh (copy engine/templates/config.sh)"
  # PLATFORM comes from config.sh alone: an exported one must not leak in.
  unset PLATFORM
  # shellcheck source=/dev/null
  source "$CONFIG_DIR/config.sh"

  : "${APP_ID:?config.sh must set APP_ID}"
  : "${APP_REPO:?config.sh must set APP_REPO}"
  PLATFORM="${PLATFORM:-android}"
  # How a persona's text reaches an Android device: keys (adb input text, a
  # word per call, ASCII only) or ime (ADBKeyBoard, a commit per line, every
  # character). Taken from the environment too, like ANDROID_SERIAL. It means
  # nothing on web, where it is always keys.
  ANDROID_TYPING="${ANDROID_TYPING:-keys}"
  case "$ANDROID_TYPING" in keys | ime) ;; *) die "ANDROID_TYPING must be keys or ime, not '$ANDROID_TYPING'" ;; esac
  [ "$PLATFORM" = android ] || ANDROID_TYPING=keys
  [ "$PLATFORM" != android ] || : "${ANDROID_SERIAL:?config.sh must set ANDROID_SERIAL}"
  if [ "$PLATFORM" = web ]; then
    # On web APP_ID only names the app in the logs; APP_URL is where it runs.
    # The server must already be up: nothing here starts or stops it.
    : "${APP_URL:?config.sh must set APP_URL (PLATFORM=web)}"
    case "$APP_URL" in
      http://?* | https://?*) ;;
      *) die "APP_URL must be an http:// or https:// URL, not '$APP_URL'" ;;
    esac
    WEB_VIEWPORT="${WEB_VIEWPORT:-phone}"
    case "$WEB_VIEWPORT" in
      phone) ;;
      desktop) SHOT_WIDTH="${SHOT_WIDTH:-1280}" ;;
      *) die "WEB_VIEWPORT must be phone or desktop, not '$WEB_VIEWPORT'" ;;
    esac
    # Extra origins a top-level navigation may reach (a sign-in provider).
    WEB_ALLOWED_ORIGINS="${WEB_ALLOWED_ORIGINS:-}"
    WEB_HEADED="${WEB_HEADED:-0}"
    WEB_TYPE_DELAY_MS="${WEB_TYPE_DELAY_MS:-60}"
    WEB_START_TIMEOUT="${WEB_START_TIMEOUT:-60}"
    # Run in APP_REPO; the first line it prints is the app's version.
    APP_VERSION_CMD="${APP_VERSION_CMD:-}"
  fi
  APP_NAME="${APP_NAME:-$APP_ID}"
  APP_LANGUAGES="${APP_LANGUAGES:-en}"
  STATES="${STATES:-fresh}"
  PERSONA_COUNT="${PERSONA_COUNT:-5}"
  RUNS_PER_PERSONA="${RUNS_PER_PERSONA:-2}"
  MAX_STEPS="${MAX_STEPS:-40}"
  MODEL_PERSONA="${MODEL_PERSONA:-sonnet}"
  MODEL_PERSONA_LOW_TECH="${MODEL_PERSONA_LOW_TECH:-}" # for personas with tech_level "low" (persona_model)
  MODEL_GENERATOR="${MODEL_GENERATOR:-opus}"
  MODEL_SYNTHESIS="${MODEL_SYNTHESIS:-opus}"
  MAX_BUDGET_PER_CALL="${MAX_BUDGET_PER_CALL:-1.00}"
  MAX_BUDGET_SYNTHESIS="${MAX_BUDGET_SYNTHESIS:-5.00}"
  MAX_BUDGET_DESK_RESEARCH="${MAX_BUDGET_DESK_RESEARCH:-3.00}"
  EVIDENCE_SECTIONS="${EVIDENCE_SECTIONS:-Problemy|Problems|Życzenia|Wishes}"
  UI_HINTS="${UI_HINTS:-text}"
  SHOT_WIDTH="${SHOT_WIDTH:-540}"
  SETTLE_SECONDS="${SETTLE_SECONDS:-1.5}"
  # Outcome check: a model call per run that compares the persona's needs
  # with the end state read by the config's capture_state hook (verify.sh).
  JUDGE_OUTCOME="${JUDGE_OUTCOME:-1}"
  MODEL_JUDGE="${MODEL_JUDGE:-$MODEL_PERSONA}"
  MODEL_SCORER="${MODEL_SCORER:-$MODEL_SYNTHESIS}"
  # What the persona believes it achieved: a second, short tool-free call after
  # the judge that reads only the CLAIMS_SECTION part of its report (verify.sh,
  # report_claims). CLAIMS_SECTION is a regex of report headings.
  MODEL_CLAIMS="${MODEL_CLAIMS:-haiku}"
  MAX_BUDGET_CLAIMS="${MAX_BUDGET_CLAIMS:-0.25}"
  CLAIMS_SECTION="${CLAIMS_SECTION:-Jak poszło|How it went}"
  STATE_MAX_CHARS="${STATE_MAX_CHARS:-24000}"
  CAPTURE_SETTLE_SECONDS="${CAPTURE_SETTLE_SECONDS:-6}"
  # Rig incidents: a turn slower than STALL_SECONDS means the host slept or a
  # call hung; turns starting within POST_STALL_SECONDS after it are suspect.
  STALL_SECONDS="${STALL_SECONDS:-180}"
  POST_STALL_SECONDS="${POST_STALL_SECONDS:-180}"
  POST_STALL_WAIT="${POST_STALL_WAIT:-30}"
  # The setup before the first turn (reset, reading the state) may take this
  # much longer than a turn before it counts as a stall.
  RESET_ALLOW_SECONDS="${RESET_ALLOW_SECONDS:-600}"
  # The same for what follows the last turn: reading the end state, the
  # persona's report, the judge, the claims reader. Three to five minutes on a
  # healthy rig.
  CLOSE_ALLOW_SECONDS="${CLOSE_ALLOW_SECONDS:-600}"
  # Typing goes in one device call per word and per line break (keys), or per
  # line and line break (ime). A typing turn may take this long per call; with
  # TYPE_SLOW_MIN_CALLS calls or more, a slower one is an incident of its own
  # (verify.sh, slow_typing).
  TYPE_CALL_SECONDS="${TYPE_CALL_SECONDS:-5}"
  TYPE_SLOW_MIN_CALLS="${TYPE_SLOW_MIN_CALLS:-10}"
  SYNTHESIS_LANG="${SYNTHESIS_LANG:-pl}"
  SYNTHESIS_FOCUS="${SYNTHESIS_FOCUS:-}"
  # The expert pass (lib/expert.sh), off unless EXPERT=1 or --expert: one walk
  # after the synthesis by a UX expert, in one of the config's states and
  # languages (the first by default). Taken from the environment too, so a
  # session can pick a state with data in it without touching config.sh.
  EXPERT="${EXPERT:-0}"
  case "$EXPERT" in 0 | 1) ;; *) die "EXPERT must be 0 or 1, not '$EXPERT'" ;; esac
  EXPERT_STATE="${EXPERT_STATE:-${STATES%% *}}"
  case " $STATES " in *" $EXPERT_STATE "*) ;; *) die "EXPERT_STATE must be one of STATES ($STATES), not '$EXPERT_STATE'" ;; esac
  EXPERT_LANG="${EXPERT_LANG:-${APP_LANGUAGES%% *}}"
  case " $APP_LANGUAGES " in *" $EXPERT_LANG "*) ;; *) die "EXPERT_LANG must be one of APP_LANGUAGES ($APP_LANGUAGES), not '$EXPERT_LANG'" ;; esac
  EXPERT_MAX_STEPS="${EXPERT_MAX_STEPS:-80}"
  case "$EXPERT_MAX_STEPS" in '' | *[!0-9]* | 0 | 0*) die "EXPERT_MAX_STEPS must be a positive integer, not '$EXPERT_MAX_STEPS'" ;; esac
  MODEL_EXPERT="${MODEL_EXPERT:-$MODEL_PERSONA}"
  EXPERT_FOCUS="${EXPERT_FOCUS:-}"
  RUNS_DIR="${RUNS_DIR:-$CONFIG_DIR/../runs}"
  HISTORY_DIR="${HISTORY_DIR:-$CONFIG_DIR/../history}"
  mkdir -p "$RUNS_DIR"
  RUNS_DIR="$(cd "$RUNS_DIR" && pwd)"
  export ANDROID_SERIAL

  BRIEF_FILE="$CONFIG_DIR/brief.md"
  [ -s "$BRIEF_FILE" ] || die "missing $BRIEF_FILE — the public app brief is required"
  if grep -q 'PERSONA-LAB-TEMPLATE' "$BRIEF_FILE"; then
    die "$BRIEF_FILE is still the template — write the brief first"
  fi
  platform_terms
}

# platform_terms — exports the T_* words the prompts use to name the platform
# (the kind of app, where the person uses it, what they read before, the rig's
# limits), by PLATFORM and WEB_VIEWPORT (empty means phone), and on Android
# the keyboard words by ANDROID_TYPING. Exported, so every render has them, a
# driver loaded or not. The Android words are the prompts' original text, byte
# for byte (with ANDROID_TYPING=keys, the default). Empty ones are exported
# too, so that their {{KEY}} is replaced.
platform_terms() {
  if [ "${PLATFORM:-android}" = web ]; then
    T_APP_KIND="web app"
    T_LISTING="description"
    T_LISTING_WHEN="opening it"
    T_LISTING_TAG="app-description"
    T_LISTING_CAPS="APP DESCRIPTION"
    T_LISTING_HEADING="Obietnice opisu aplikacji"
    T_KEYBOARD_RULE='- Typing goes through a test keyboard that types every character as given, diacritics included. There is no on-screen keyboard on the test screen, so a field you type into is not covered by one. To put in what you have copied, use the "paste" action; to erase characters before the cursor, the "delete" action (Backspace).'
    T_SYSTEM_RULE='- Some things the browser shows outside the page are not on the screenshot: a message box (alert, confirmation, a question with a field), the lists, date pickers and file choosers some form fields open, and a file the browser has downloaded. When one is open, or a download has finished, you are told in words what it says and how to answer it. That is the test rig, NOT the app: do not report that it is missing from the screenshot.'
    T_LIMITS_RULE='- The test rig cannot switch to other apps, take photos, open a file the browser has downloaded, or open links that lead outside the app (you are told when a link does). A file chooser offers only the files already on the device. There is no address bar. If your need would require that, try what the app offers, and when you hit that wall, say so in your notes.'
    T_MATERIALS_LIMIT="Remember the test can only type and paste, not take photos or switch apps. The person has a file on the device to upload only when the chosen start_state says so."
    T_JUDGE_KEYBOARD_RULE="- The test rig types every character as given, diacritics included."
    T_RIG_WHERE="in a Chromium browser driven by Playwright"
    T_RIG_EXTRA=' A turn whose action ends with "[rig]" hit what this rig cannot show (a list, a date picker or a file chooser the browser opens outside the page, or a downloaded file it cannot open): a problem that rests only on it is an artifact; list it there too.'
    T_BACK_NOTE="(the browser's Back)"
    T_SCROLL_NOTE='(or "up"; add "x" and "y" to scroll the part of the screen under that point, such as a framed area that scrolls on its own)'
    T_EXTRA_ACTIONS='- {"type": "paste"}    (paste what you have copied into the field that has focus)
- {"type": "delete", "count": 5}    (Backspace that many times in the field that has focus: erases the characters before the cursor)'
    if [ "${WEB_VIEWPORT:-phone}" = desktop ]; then
      T_USING_ON="in the web browser on your own computer"
      T_SCREEN="your browser window"
      T_HANDS="the mouse"
      T_ON_DEVICE="on the computer"
      T_DEVICE_NOUN="computer"
    else
      T_USING_ON="in the web browser on your own phone"
      T_SCREEN="your phone screen"
      T_HANDS="your fingers"
      T_ON_DEVICE="on the phone"
      T_DEVICE_NOUN="phone"
    fi
  else
    T_APP_KIND="mobile app"
    T_USING_ON="on your own Android phone"
    T_LISTING="store listing"
    T_LISTING_WHEN="installing"
    T_LISTING_TAG="store-listing"
    T_LISTING_CAPS="STORE LISTING"
    T_LISTING_HEADING="Obietnice opisu ze sklepu"
    T_SCREEN="your phone screen"
    T_HANDS="your fingers"
    T_ON_DEVICE="on the phone"
    T_DEVICE_NOUN="phone"
    T_SYSTEM_RULE='- Banners, tips and pop-ups from the phone'"'"'s keyboard or system (e.g. "keyboard size updated", "see more features") belong to the phone, not to the app. Dismiss or ignore them; do not report them.'
    T_LIMITS_RULE='- The test rig cannot switch to other apps, take photos, or open links outside the app. If your need would require that, try what the app offers, and when you hit that wall, say so in your notes.'
    T_MATERIALS_LIMIT="Remember the test can only type, not take photos or switch apps."
    if [ "${ANDROID_TYPING:-keys}" = ime ]; then
      T_KEYBOARD_RULE='- Typing goes through a test keyboard that types every character as given, diacritics included.'
      T_JUDGE_KEYBOARD_RULE="- The test rig types every character as given, diacritics included."
    else
      T_KEYBOARD_RULE='- Typing goes through a test keyboard that cannot produce Polish diacritics (ą, ę, ł…) or other non-ASCII characters; they are typed without accents. This is a limitation of the test rig, NOT of the app. Do not report it.'
      T_JUDGE_KEYBOARD_RULE="- The test rig's keyboard cannot type diacritics. Text without accents is not a defect."
    fi
    T_RIG_WHERE="on an Android emulator"
    T_RIG_EXTRA=""
    T_BACK_NOTE="(the phone's system Back)"
    T_SCROLL_NOTE='(or "up")'
    T_EXTRA_ACTIONS=""
  fi
  export T_APP_KIND T_USING_ON T_LISTING T_LISTING_WHEN T_LISTING_TAG T_LISTING_CAPS \
    T_LISTING_HEADING T_SCREEN T_HANDS T_ON_DEVICE T_DEVICE_NOUN T_KEYBOARD_RULE \
    T_SYSTEM_RULE T_LIMITS_RULE T_MATERIALS_LIMIT T_JUDGE_KEYBOARD_RULE T_RIG_WHERE \
    T_RIG_EXTRA T_BACK_NOTE T_SCROLL_NOTE T_EXTRA_ACTIONS
}

# strip_preamble <file> — drops what a model said before the document it was
# asked for: everything above the first "# " heading. A file without such a
# heading is left alone.
strip_preamble() {
  grep -q '^# ' "$1" || return 0
  perl -ni -e 'print if $on ||= /^# /' "$1"
}

# engine_version — the commit this engine is at, with "+" when it has
# uncommitted changes; nothing when it is not a git checkout. The app's
# repository does not pin the engine, so each session records what it ran on.
engine_version() {
  local v
  v="$(git -C "$ENGINE_DIR" rev-parse --short HEAD 2>/dev/null)" || return 0
  [ -z "$(git -C "$ENGINE_DIR" status --porcelain -- "$ENGINE_DIR" 2>/dev/null)" ] || v="$v+"
  printf '%s' "$v"
}

# rel_path <target> <base-dir> — <target> as a path relative to <base-dir>.
# Both must exist. Symlinks are resolved first, so /tmp and /private/tmp on
# macOS count as the same place.
rel_path() {
  perl -MCwd=realpath -MFile::Spec -e 'print File::Spec->abs2rel(realpath($ARGV[0]), realpath($ARGV[1])), "\n"' "$1" "$2"
}

# prompt_file <name> — the config's prompts/<name> when it has one (a study of
# another kind: other instructions, other report), else the engine's.
prompt_file() {
  if [ -f "$CONFIG_DIR/prompts/$1" ]; then echo "$CONFIG_DIR/prompts/$1"; else echo "$PROMPTS_DIR/$1"; fi
}

# brief_for <lang> — brief.<lang>.md when the config has one (a persona reads
# the store listing in its own language), else brief.md.
brief_for() {
  if [ -f "$CONFIG_DIR/brief.$1.md" ]; then echo "$CONFIG_DIR/brief.$1.md"; else echo "$BRIEF_FILE"; fi
}

# Start states are declared by the config as STATES="a b" plus, per state,
# STATE_DESC_<state> (for the persona generator: what the state is) and
# STATE_PERSONA_<state> (told to the persona: their situation, in user terms).
state_desc() { eval "printf '%s' \"\${STATE_DESC_$1:-}\""; }
state_persona_text() { eval "printf '%s' \"\${STATE_PERSONA_$1:-}\""; }

# resolve_claude — sets CLAUDE_BIN and CLAUDE_AUTH_FLAGS.
#
# With ANTHROPIC_API_KEY set, persona calls run under --bare: no CLAUDE.md
# discovery, no auto-memory, no hooks, no plugins, no keychain. Without it the
# CLI's own login is used and the same isolation comes from the flags in
# isolated_claude (verified by verify-isolation.sh either way).
resolve_claude() {
  if [ -z "${CLAUDE_BIN:-}" ]; then
    CLAUDE_BIN="$(command -v claude || true)"
  fi
  # No CLI on PATH: use the one bundled with the Claude desktop app (macOS),
  # newest version — the path changes with every app update.
  if [ -z "$CLAUDE_BIN" ]; then
    CLAUDE_BIN="$(ls -d "$HOME/Library/Application Support/Claude/claude-code"/*/*/claude.app/Contents/MacOS/claude 2>/dev/null | sort -V | tail -1)"
  fi
  [ -n "$CLAUDE_BIN" ] && [ -x "$CLAUDE_BIN" ] ||
    die "claude CLI not found — install Claude Code or set CLAUDE_BIN in config.sh"
  if [ -n "${ANTHROPIC_API_KEY:-}" ]; then
    CLAUDE_AUTH_FLAGS="--bare"
  else
    CLAUDE_AUTH_FLAGS=""
  fi
}

# claude_cli <args...> — every model call the engine makes goes through here.
# It drops the markers of the Claude Code session the engine may be running in,
# and turns off two context sources outright: the auto-memory Claude Code keeps
# for the directory a call runs in, which --setting-sources "" does not stop,
# and CLAUDE.md files (the user's ~/.claude/CLAUDE.md and the repository's),
# which it does stop, here made independent of the flag. Without this, whatever
# the person running the study has in their own Claude setup can reach the
# model, and a session stops being comparable with the last one.
#
# The markers are every variable a host Claude Code session (the terminal CLI,
# the desktop app, the Agent SDK) exports to the processes it starts: its
# session and account ids, its messaging socket and host auth refresh, its
# effort and display settings (CLAUDE_HOST_ENV_RE). They are dropped whatever
# the host, so a session started from the desktop app is the same as one
# started from a terminal. Authentication and the user's own CLI settings stay:
# ANTHROPIC_*, CLAUDE_CODE_OAUTH_TOKEN, CLAUDE_CODE_USE_BEDROCK and the like.
CLAUDE_HOST_ENV_RE='^(CLAUDECODE|CLAUDE_PID|CLAUDE_EFFORT|CLAUDE_AGENT_SDK_[A-Z0-9_]*|CLAUDE_PREVIEW_[A-Z0-9_]*|CLAUDE_CODE_(ENTRYPOINT|SIMPLE|EXECPATH|USER_EMAIL|ACCOUNT_UUID|ORGANIZATION_UUID|SDK_HAS_HOST_AUTH_REFRESH|EAGER_FLUSH|REPORT_FINDINGS|STARTUP_FAILURE_RESULTS|TERMINAL_MCP_TOOLS|DISABLE_CRON|DISABLE_TERMINAL_TITLE|(SESSION|CHILD|HOST|MESSAGING|DESKTOP|EMIT|ENABLE)_[A-Z0-9_]*))$'
#
# HOME is a fresh directory from claude_home for each call: under a
# subscription login, claude adds the account's name and email address to
# every call it makes, whatever the flags, and reads them from ~/.claude.json.
claude_cli() {
  local drop=() v home rc
  for v in $(compgen -e | grep -E "$CLAUDE_HOST_ENV_RE"); do drop+=(-u "$v"); done
  home="$(claude_home)" || return 1
  env ${drop[@]+"${drop[@]}"} HOME="$home" \
    CLAUDE_CODE_DISABLE_CLAUDE_MDS=1 CLAUDE_CODE_DISABLE_AUTO_MEMORY=1 \
    "$CLAUDE_BIN" "$@"
  rc=$?
  rm -rf "$home"
  return $rc
}

# claude_home — creates and prints a directory to use as HOME for one model
# call. It holds the login and nothing else: ~/.claude.json reduced to the
# account's ids without its name and email address, and the way to the stored
# credentials (the Keychain through ~/Library on macOS, the credentials file
# on Linux), linked rather than copied so a token refresh reaches the original.
claude_home() {
  local h
  h="$(mktemp -d "${TMPDIR:-/tmp}/persona-home.XXXXXX")" || return 1
  jq '(if .oauthAccount then {oauthAccount: (.oauthAccount | del(.emailAddress, .displayName, .fullName))}
    else {} end) + {hasCompletedOnboarding: true}' "$HOME/.claude.json" >"$h/.claude.json" 2>/dev/null ||
    printf '{"hasCompletedOnboarding": true}\n' >"$h/.claude.json"
  [ -d "$HOME/Library" ] && ln -s "$HOME/Library" "$h/Library"
  if [ -f "$HOME/.claude/.credentials.json" ]; then
    mkdir -m 700 "$h/.claude" && ln -s "$HOME/.claude/.credentials.json" "$h/.claude/.credentials.json"
  fi
  printf '%s\n' "$h"
}

# render_template <file> — prints the file with every {{KEY}} replaced by the
# value of the environment variable T_KEY. Unknown keys are left in place, so a
# typo shows up in the output instead of silently becoming an empty string.
render_template() {
  perl -pe 's/\{\{(\w+)\}\}/exists $ENV{"T_$1"} ? $ENV{"T_$1"} : "{{$1}}"/ge' "$1"
}

# isolated_claude <model> <system-prompt-file> <out.jsonl>
#
# The ONLY way a persona (or the persona generator) talks to a model. Reads one
# stream-json user message on stdin, writes the stream-json transcript to
# <out.jsonl>, prints the final result text on stdout.
#
# Isolation is by construction, not by permission rules:
#   --tools ""            no built-in tools at all: no Read, no Bash, no Grep…
#   --strict-mcp-config   no MCP servers (none are passed)
#   --setting-sources ""  no user/project/local settings, hence no plugins
#   claude_cli            no CLAUDE.md, no auto-memory (see above)
#   --system-prompt       replaces the default coding-agent prompt entirely
#   cwd = fresh empty dir outside any repository; checked empty afterwards
# The device is driven by the engine, never by the model.
isolated_claude() {
  local model="$1" sysfile="$2" out="$3" sandbox rc
  sandbox="$(mktemp -d "${TMPDIR:-/tmp}/persona-sandbox.XXXXXX")"
  # shellcheck disable=SC2086
  (
    cd "$sandbox" &&
      claude_cli -p $CLAUDE_AUTH_FLAGS \
        --input-format stream-json --output-format stream-json --verbose \
        --tools "" --strict-mcp-config --setting-sources "" \
        --no-session-persistence \
        --model "$model" \
        --max-budget-usd "$MAX_BUDGET_PER_CALL" \
        --system-prompt "$(cat "$sysfile")"
  ) >"$out" 2>"$out.stderr"
  rc=$?
  if [ -n "$(ls -A "$sandbox")" ]; then
    log "WARNING: sandbox $sandbox is not empty after a persona call: $(ls -A "$sandbox" | tr '\n' ' ')"
  else
    rmdir "$sandbox"
  fi
  [ -s "$out.stderr" ] || rm -f "$out.stderr"
  result_text "$out"
  return $rc
}

# repo_claude <model> <budget> <prompt-file> <out.json> — the synthesis agent.
# Runs in the app repository with read-only tools; it is the one component
# that is supposed to see code. It sees it through those tools only: no
# settings, plugins or hooks (--setting-sources ""), and through claude_cli no
# CLAUDE.md and no auto-memory, so the developer's notes about the app and the
# person's own Claude instructions stay out of the verdict.
repo_claude() {
  local model="$1" budget="$2" prompt="$3" out="$4"
  (
    cd "$APP_REPO" &&
      claude_cli -p \
        --output-format json \
        --tools "Read,Grep,Glob" --allowedTools "Read" "Grep" "Glob" \
        --strict-mcp-config --setting-sources "" --no-session-persistence \
        --model "$model" --max-budget-usd "$budget" <"$prompt"
  ) >"$out" 2>"$out.stderr"
  local rc=$?
  [ -s "$out.stderr" ] || rm -f "$out.stderr"
  json_result "$out"
  return $rc
}

# scope_snapshot <session> — prints a new directory outside the repository with
# only what the config lists in SYNTHESIS_SCOPE plus this session, at the same
# relative paths, so that links in the report still resolve from the repo root.
# The config's scope_scrub <dir> runs before the session is copied in.
scope_snapshot() {
  local session="$1" dir rel
  dir="$(mktemp -d "${TMPDIR:-/tmp}/persona-scope.XXXXXX")" || return 1
  dir="$(cd "$dir" && pwd -P)"
  for rel in $SYNTHESIS_SCOPE; do
    mkdir -p "$dir/$(dirname "$rel")"
    cp -R "$APP_REPO/$rel" "$dir/$rel" || return 1
  done
  if declare -F scope_scrub >/dev/null; then
    scope_scrub "$dir" || return 1
  fi
  rel="${session#"$APP_REPO"/}"
  mkdir -p "$dir/$rel"
  # The expert's files stay out too: the synthesis is written from the
  # personas alone, whenever it is run again.
  rsync -a --exclude '*.mp4' --exclude '*.jsonl' --exclude 'synthesis*' --exclude 'isolation' \
    --exclude '/expert/' --exclude '/expert.*' --exclude '/seeded-score-expert*' "$session/" "$dir/$rel/" || return 1
  echo "$dir"
}

# scoped_claude <model> <budget> <prompt-file> <out.jsonl> <scope-dir> — the
# synthesis agent of a study that must not see the repository. Runs inside the
# snapshot with no settings and no pre-approved tools, so reads outside it are
# refused and no project instructions load. Prints the result text.
scoped_claude() {
  local model="$1" budget="$2" prompt="$3" out="$4" scope="$5" rc
  (
    cd "$scope" &&
      claude_cli -p \
        --output-format stream-json --verbose \
        --tools "Read,Grep,Glob" \
        --strict-mcp-config --setting-sources "" --no-session-persistence \
        --model "$model" --max-budget-usd "$budget" <"$prompt"
  ) >"$out" 2>"$out.stderr"
  rc=$?
  [ -s "$out.stderr" ] || rm -f "$out.stderr"
  result_text "$out"
  return $rc
}

# scope_escapes <transcript.jsonl> <scope-dir> — prints every absolute path the
# agent tried to reach outside the snapshot.
scope_escapes() {
  jq -r 'select(.type == "assistant") | .message.content[]? | select(.type == "tool_use") |
    .input | (.file_path // .path // empty)' "$1" 2>/dev/null |
    grep '^/' | grep -v "^$2" | sort -u
}

# scope_leaks <file> — prints each SCOPE_FORBIDDEN file whose longest line shows
# up in <file>. Compared as letters and digits only: a transcript escapes quotes.
scope_leaks() {
  local f line text
  text="$(LC_ALL=C tr -cd 'a-zA-Z0-9' <"$1")"
  for f in ${SCOPE_FORBIDDEN:-}; do
    line="$(awk 'length > n { n = length; l = $0 } END { print l }' "$APP_REPO/$f" | LC_ALL=C tr -cd 'a-zA-Z0-9')"
    case "$text" in *"$line"*) [ -z "$line" ] || echo "$f" ;; esac
  done
}

# web_claude <model> <budget> <prompt-file> <out.json> — the desk researcher.
# Web tools only, in an empty directory outside the repository: it can look at
# the world, not at the code. Its answer reaches the personas as plain text.
web_claude() {
  local model="$1" budget="$2" prompt="$3" out="$4" sandbox rc
  sandbox="$(mktemp -d "${TMPDIR:-/tmp}/persona-web.XXXXXX")"
  (
    cd "$sandbox" &&
      claude_cli -p \
        --output-format json \
        --tools "WebSearch,WebFetch" --allowedTools "WebSearch" "WebFetch" \
        --strict-mcp-config --setting-sources "" --no-session-persistence \
        --model "$model" --max-budget-usd "$budget" <"$prompt"
  ) >"$out" 2>"$out.stderr"
  rc=$?
  rmdir "$sandbox" 2>/dev/null
  [ -s "$out.stderr" ] || rm -f "$out.stderr"
  json_result "$out"
  return $rc
}

# result_text <transcript.jsonl> — the final answer of a stream-json run.
# Nothing, and a warning, when the CLI reported an error: its "result" is
# then the error message itself (a hit usage limit once became a session's
# synthesis.md, and the judge's verdict).
result_text() {
  local err
  err="$(jq -rs '[.[] | select(.type == "result")] | last | select(.is_error == true) | .result // "error"' "$1" 2>/dev/null)"
  if [ -n "$err" ]; then
    log "WARNING: a model call failed: $(printf '%s' "$err" | tr '\n' ' ' | head -c 200)"
    return 0
  fi
  jq -rs '[.[] | select(.type == "result")] | last | .result // empty' "$1" 2>/dev/null
}

# json_result <out.json> — the same for a --output-format json run.
json_result() {
  local err
  err="$(jq -r 'select(.is_error == true) | .result // "error"' "$1" 2>/dev/null)"
  if [ -n "$err" ]; then
    log "WARNING: a model call failed: $(printf '%s' "$err" | tr '\n' ' ' | head -c 200)"
    return 0
  fi
  jq -r '.result // empty' "$1" 2>/dev/null
}
# result_cost <transcript.jsonl> — its cost in USD (0 when absent). Always one
# line: jq prints its 0 for a missing file and then fails, so a `|| echo 0`
# after it gave two, and add_cost then had no number to add.
result_cost() {
  local c
  [ -s "$1" ] && c="$(jq -rs '[.[] | select(.type == "result")] | last | .total_cost_usd // 0' "$1" 2>/dev/null)" || c=0
  printf '%s\n' "${c:-0}" | tail -n 1
}

# user_message <text> [image.png] — one stream-json user message on stdout.
user_message() {
  local text="$1" img="${2:-}"
  if [ -n "$img" ]; then
    base64 -i "$img" | tr -d '\n' |
      jq -cRs --arg text "$text" '{type: "user", message: {role: "user", content: [
        {type: "text", text: $text},
        {type: "image", source: {type: "base64", media_type: "image/png", data: .}}]}}'
  else
    jq -cn --arg text "$text" '{type: "user", message: {role: "user", content: [{type: "text", text: $text}]}}'
  fi
}

# extract_json — reads model output on stdin, prints the first top-level JSON
# object in it (models wrap JSON in ``` fences more often than told not to).
extract_json() {
  perl -0777 -ne 'if (/(\{.*\})/s) { print $1 }' | jq -c . 2>/dev/null
}

# add_cost <a> <b>
add_cost() { awk -v a="$1" -v b="$2" 'BEGIN { printf "%.4f", a + b }'; }

# persona_model <persona-json> — the model of this persona's turns and report:
# its own "model" field, else MODEL_PERSONA_LOW_TECH for a persona whose
# tech_level is "low" (a more capable model plays a less capable person as
# more capable than written), else MODEL_PERSONA.
persona_model() {
  jq -r --arg base "$MODEL_PERSONA" --arg low "${MODEL_PERSONA_LOW_TECH:-}" '
    if (.model | type) == "string" and .model != "" then .model
    elif .tech_level == "low" and $low != "" then $low
    else $base end' <<<"$1"
}

# valid_model_id <id> — 0 when it can be a model alias or id (letters, digits,
# . _ : - and the brackets of a context suffix), nothing a shell or the CLI
# could read as something else.
valid_model_id() {
  case "$1" in "" | -* | *[!A-Za-z0-9._:\[\]-]*) return 1 ;; esac
}

# bad_persona_models <personas.json> — one "id: model" line per persona whose
# model (persona_model) is not a valid id; empty when all are.
bad_persona_models() {
  local p m
  while IFS= read -r p; do
    m="$(persona_model "$p")"
    valid_model_id "$m" || printf '%s: %s\n' "$(jq -r .id <<<"$p")" "$m"
  done < <(jq -c '.personas[]' "$1")
}
