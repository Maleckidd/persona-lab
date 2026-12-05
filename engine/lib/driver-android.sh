# shellcheck shell=bash
#
# The Android driver for persona-lab — plain adb plus the emulator console
# recorder. No other tooling: taps, swipes, keyevents, screencap, uiautomator.
#
# Loaded by lib/device.sh for PLATFORM=android, the default; it defines every
# function device.sh lists in DRIVER_FUNCTIONS, plus a few of its own (adbs,
# is_emulator, ui_raw, type_text, ascii_for_input, device_profile_file, and for
# the IME typing and the read-back ime_state_file, ime_on, ime_restore,
# ime_text, ime_commits, type_text_ime, typed_check_xml, typed_check,
# typed_escape, typed_record) that nothing outside this file may rely on.
# Needs ANDROID_SERIAL, APP_ID, SHOT_WIDTH and UI_HINTS, APK for app_install,
# and RUNS_DIR for the files that keep the device's own settings;
# ANDROID_TYPING picks how text is typed (keys when unset). Only function
# definitions at the top level: sourcing it starts nothing.

adbs() { adb -s "$ANDROID_SERIAL" "$@"; }

# device_check — the configured device is connected; sets DEV_W/DEV_H and
# SCALE (device pixels per screenshot pixel).
device_check() {
  # Here and below a pipeline from adb ends in `grep … >/dev/null`, not
  # `grep -q`: -q quits at the first match, adb then dies of SIGPIPE on its
  # next write, and under pipefail the whole test fails although it matched.
  adb devices | grep "^$ANDROID_SERIAL[[:space:]]*device" >/dev/null ||
    die "device $ANDROID_SERIAL not connected — running: $(adb devices | sed -n '2,$p' | awk '{print $1}' | tr '\n' ' ')"
  local size
  size="$(adbs shell wm size | sed -n 's/.*: \([0-9]*x[0-9]*\).*/\1/p' | tail -1)"
  DEV_W="${size%x*}"
  DEV_H="${size#*x}"
  [ -n "$DEV_W" ] && [ -n "$DEV_H" ] || die "could not read the screen size of $ANDROID_SERIAL"
  SCALE="$(awk -v d="$DEV_W" -v s="$SHOT_WIDTH" 'BEGIN { printf "%.6f", d / s }')"
  SHOT_HEIGHT="$(awk -v h="$DEV_H" -v s="$SCALE" 'BEGIN { printf "%d", h / s + 0.5 }')"
  # ANDROID_TYPING=ime types through ADBKeyBoard, which the study owner installs
  # (docs/writing-a-config.md). It is enabled here, not selected: the keyboard
  # is switched to it only around a type action. Right after an install the
  # system may not know it yet for a second or two ("Unknown input method …
  # cannot be enabled"), so the enable is tried a few times.
  if [ "${ANDROID_TYPING:-keys}" = ime ]; then
    local adb_ime=com.android.adbkeyboard/.AdbIME i ok=1
    adbs shell pm path com.android.adbkeyboard </dev/null >/dev/null 2>&1 ||
      die "ANDROID_TYPING=ime needs ADBKeyBoard (com.android.adbkeyboard) on $ANDROID_SERIAL — install it (docs/writing-a-config.md) or set ANDROID_TYPING=keys"
    for i in 1 2 3 4 5; do
      if adbs shell ime enable "$adb_ime" </dev/null >/dev/null 2>&1; then
        ok=0
        break
      fi
      [ "$i" = 5 ] || sleep 1
    done
    [ $ok = 0 ] || die "could not enable ADBKeyBoard on $ANDROID_SERIAL"
  fi
}

# device_name — how the logs name the device: its serial.
device_name() { printf '%s\n' "$ANDROID_SERIAL"; }

# device_release — device_check starts nothing on Android, so nothing to stop.
device_release() { :; }

# screen_notes — the screenshot shows everything on an Android screen (the
# system's own dialogs and pickers included), so there is nothing to add.
screen_notes() { :; }

is_emulator() { case "$ANDROID_SERIAL" in emulator-*) return 0 ;; *) return 1 ;; esac; }

# --- app lifecycle (generic helpers; the config's reset_app hook uses them) ---

app_stop() { adbs shell am force-stop "$APP_ID"; }
app_clear() { adbs shell pm clear "$APP_ID" >/dev/null; }
app_set_locale() { adbs shell cmd locale set-app-locales "$APP_ID" --locales "$1" >/dev/null; }
app_start() { adbs shell monkey -p "$APP_ID" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1; }
# app_restart — a cold start, waited on.
app_restart() { app_stop && app_start && app_wait_ready 90; }

# app_wait_ready [timeout-s] — the app's window has focus and its UI exposes
# some text (i.e. past the launch splash). Never a fixed sleep: a cold start on
# a loaded host can take 20 s.
app_wait_ready() {
  local timeout="${1:-60}" i
  for i in $(seq 1 "$timeout"); do
    if adbs shell dumpsys window | grep "mCurrentFocus=.*$APP_ID" >/dev/null &&
      [ -n "$(ui_raw | grep -oE 'text="[^"]+"' | head -1)" ]; then
      sleep 1
      return 0
    fi
    sleep 1
  done
  log "$APP_ID did not become ready within ${timeout}s"
  return 1
}

# app_install — installs APK when the config names one; dies unless the app is
# on the device afterwards.
app_install() {
  if [ -n "${APK:-}" ]; then
    log "install: $APK"
    adbs install -r "$APK" >/dev/null || die "install failed (signature mismatch? uninstall $APP_ID first)"
  fi
  adbs shell pm path "$APP_ID" >/dev/null 2>&1 || die "$APP_ID is not installed on $ANDROID_SERIAL"
}

# app_version — the installed app's versionName; empty when there is none.
# Never dies: it runs inside $(…).
app_version() { adbs shell dumpsys package "$APP_ID" | sed -n 's/.*versionName=//p' | head -1 | tr -d '\r'; }

# --- what the person already has on their phone --------------------------------

# clipboard_set <text-file> — puts the file's text on the device clipboard, for
# a persona who "has just copied" something. Emulator only.
#
# Android has no shell command for this, and `adb reverse` has crashed the adb
# server here, so Chrome does the copy: it loads a one-button page from a
# throw-away server on the host (10.0.2.2 is the host's loopback, as seen from
# the emulator) and the engine taps the button. Full Unicode survives, which
# `input text` can't do. Leaves Chrome stopped: the caller brings its app back.
clipboard_set() {
  local file="$1" dir pid i ok=1
  is_emulator || { log "clipboard_set needs an emulator"; return 1; }
  dir="$(mktemp -d "${TMPDIR:-/tmp}/persona-clip.XXXXXX")"
  {
    printf '%s' '<!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width,initial-scale=1"><body style="margin:0"><textarea id=t style="position:absolute;opacity:0">'
    perl -pe 's/&/&amp;/g; s/</&lt;/g; s/>/&gt;/g' "$file"
    printf '%s' "</textarea><button style=\"width:100vw;height:100vh;font-size:40px\" onclick=\"t.select();document.execCommand('copy');this.textContent='COPIED'\">copy</button>"
  } >"$dir/clip.html"
  (cd "$dir" && exec python3 -m http.server 8765 --bind 127.0.0.1) >/dev/null 2>&1 &
  pid=$!
  sleep 1
  # The first-run screens and the notification prompt would swallow the tap.
  adbs shell am set-debug-app --persistent com.android.chrome </dev/null
  adbs shell 'echo "_ --disable-fre --no-first-run --no-default-browser-check" > /data/local/tmp/chrome-command-line' </dev/null
  adbs shell pm grant com.android.chrome android.permission.POST_NOTIFICATIONS </dev/null 2>/dev/null
  adbs shell am force-stop com.android.chrome </dev/null
  adbs shell am start -a android.intent.action.VIEW -d http://10.0.2.2:8765/clip.html \
    -n com.android.chrome/com.google.android.apps.chrome.Main >/dev/null 2>&1 </dev/null
  sleep 6
  # A tap can land on Chrome's own snackbar, so tap until the page says it copied.
  for i in 1 2 3 4 5 6; do
    adbs shell input tap "$((DEV_W / 2))" "$((DEV_H / 2))" </dev/null
    sleep 1.5
    if ui_raw | grep 'COPIED' >/dev/null; then
      ok=0
      break
    fi
  done
  kill "$pid" 2>/dev/null
  wait "$pid" 2>/dev/null
  rm -rf "$dir"
  adbs shell am force-stop com.android.chrome </dev/null
  [ $ok = 0 ] || log "clipboard_set: the page never confirmed the copy"
  return $ok
}

# gallery_add <image-file> — the image shows up in the phone's gallery and the
# system photo picker, newest first. Re-adding the same name refreshes it.
gallery_add() {
  local name
  name="$(basename "$1")"
  adbs push "$1" "/sdcard/Pictures/$name" >/dev/null </dev/null || return 1
  adbs shell touch "/sdcard/Pictures/$name" </dev/null
  adbs shell am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE \
    -d "file:///sdcard/Pictures/$name" >/dev/null </dev/null
}

# gallery_clear — removes what gallery_add put there, so a photo from another
# study can't steer this one. Rescanning a deleted file drops it from the picker.
gallery_clear() {
  local name
  adbs shell ls /sdcard/Pictures </dev/null | tr -d '\r' | while IFS= read -r name; do
    case "$name" in "" | .*) continue ;; esac
    adbs shell rm -f "/sdcard/Pictures/$name" </dev/null
    adbs shell am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE \
      -d "file:///sdcard/Pictures/$name" >/dev/null </dev/null
  done
}

# --- per-persona device profile ----------------------------------------------
#
# A persona may run at its own font scale and theme. The device's own values
# are written to a file next to the runs before the persona's go on, and put
# back from that file: after each run, when the session exits for any reason
# a shell can trap, and, for the ways it cannot (kill -9, a host that died),
# at the start of the next session before anything touches the app. A reset
# hook that taps coordinates depends on this: a font scale left at 1.3 by a
# killed session moves every one of them.
#
# The file lives in RUNS_DIR, so a session of another app on the same device
# does not see it.

device_profile_file() {
  printf '%s/.device-profile-%s' "$RUNS_DIR" "$(printf '%s' "$ANDROID_SERIAL" | tr -c 'A-Za-z0-9._-' '_')"
}

# device_profile_apply <font_scale> <dark:true|false>
# A file that is already there holds the device's own values from a run that
# never put them back; what the device shows now is a persona's, so the file
# is kept, not overwritten.
device_profile_apply() {
  local f font night
  f="$(device_profile_file)"
  if [ ! -s "$f" ]; then
    font="$(adbs shell settings get system font_scale </dev/null | tr -d '\r')"
    case "$font" in null | "") font=1.0 ;; esac
    night="$(adbs shell cmd uimode night </dev/null | sed -n 's/.*: //p' | tr -d '\r')"
    printf '%s\t%s\n' "$font" "$night" >"$f" || return 1
  fi
  adbs shell settings put system font_scale "${1:-1.0}" </dev/null || return 1
  if [ "${2:-false}" = true ]; then
    adbs shell cmd uimode night yes >/dev/null </dev/null
  else
    adbs shell cmd uimode night no >/dev/null </dev/null
  fi
}

# device_profile_restore — puts the device's own values back when a file holds
# them, and removes the file only once they are on the device. No file, no
# device call: it is safe to call at any time, as often as needed. The
# keyboard a type action switched (ANDROID_TYPING=ime) comes back here too.
device_profile_restore() {
  local f font night rc=0
  ime_restore || rc=1
  f="$(device_profile_file)"
  [ -s "$f" ] || return $rc
  IFS=$'\t' read -r font night <"$f"
  adbs shell settings put system font_scale "${font:-1.0}" </dev/null || return 1
  case "$night" in
    yes | no | auto) adbs shell cmd uimode night "$night" >/dev/null </dev/null || return 1 ;;
  esac
  rm -f "$f"
  return $rc
}

# device_profile_recover — a session that died without a trap (kill -9, a host
# that went down) left the device at its last persona's font scale and theme,
# or on the adb keyboard in the middle of typing: puts the device's own back
# and says so, or dies. No file, no device call.
device_profile_recover() {
  # The keyboard first: device_profile_restore would switch it back too, but
  # silently, and a failure there would be blamed on the font profile.
  if [ -s "$(ime_state_file)" ]; then
    log "WARNING: an earlier session ended while typing through ADBKeyBoard — switching the keyboard back to $(head -n 1 "$(ime_state_file)")"
    ime_restore || die "could not switch the keyboard back to the one kept in $(ime_state_file)"
  fi
  if [ -s "$(device_profile_file)" ]; then
    log "WARNING: an earlier session ended without restoring the device's font scale and theme ($(tr '\t' ' ' <"$(device_profile_file)")) — restoring them"
    device_profile_restore || die "could not restore the device profile kept in $(device_profile_file)"
  fi
}

# --- the system keyboard, for ANDROID_TYPING=ime --------------------------------
#
# Typing through ADBKeyBoard needs it as the system keyboard, which is device
# state like the font scale: the device's own keyboard is written to a file
# next to the runs before the switch, and put back from it right after the
# typing, when the session exits for any reason a shell can trap
# (device_profile_restore), and at the start of the next session for the ways
# it cannot (device_profile_recover). ADBKeyBoard stays enabled, never
# selected between type actions, so every screenshot shows the phone's own
# keyboard, as a person's phone would.

# ime_id_ok <id> — a keyboard id as Android writes it (package/class), with
# nothing the device's shell would read as syntax: `adb shell` joins its
# arguments into one command line on the device.
ime_id_ok() {
  case "$1" in
    ?*/?*) ;;
    *) return 1 ;;
  esac
  case "$1" in *[!A-Za-z0-9._/]*) return 1 ;; esac
}

ime_state_file() {
  printf '%s/.device-ime-%s' "$RUNS_DIR" "$(printf '%s' "$ANDROID_SERIAL" | tr -c 'A-Za-z0-9._-' '_')"
}

# ime_on — the device's own keyboard kept in the file (unless one is kept
# already, from a switch that never came back), ADBKeyBoard selected and bound.
# 1 when any of it fails. Bound means dumpsys input_method names it as the
# current keyboard: mCurImeId from API 37 on, mCurMethodId before. A device
# whose own keyboard is ADBKeyBoard (set by hand) keeps no file: there is
# nothing to go back to.
ime_on() {
  local adb_ime=com.android.adbkeyboard/.AdbIME f cur i d
  f="$(ime_state_file)"
  if [ ! -s "$f" ]; then
    cur="$(adbs shell settings get secure default_input_method </dev/null | tr -d '\r')"
    case "$cur" in
      "" | null)
        log "ime_on: could not read the device's keyboard"
        return 1
        ;;
    esac
    # One that could not be switched back to is not switched away from.
    ime_id_ok "$cur" || {
      log "ime_on: the device's keyboard '$cur' is not an id the engine can switch back to"
      return 1
    }
    if [ "$cur" != "$adb_ime" ]; then
      printf '%s\n' "$cur" >"$f" || return 1
    fi
  fi
  adbs shell ime set "$adb_ime" </dev/null >/dev/null || return 1
  # Selected is not yet ready: for a moment after the switch the keyboard is
  # not bound to the field (mBoundToMethod=false), and a commit sent then is
  # dropped without an error. After a few idle seconds the binding is slow
  # enough to lose whole commits, so wait for it too, where the dump reports it.
  for i in 1 2 3 4 5 6 7 8 9 10 11 12; do
    d="$(adbs shell dumpsys input_method </dev/null)"
    if grep -E 'm(CurMethodId|CurImeId)=com\.android\.adbkeyboard/\.AdbIME' >/dev/null <<<"$d" &&
      { ! grep -q 'mBoundToMethod=' <<<"$d" || grep -q 'mBoundToMethod=true' <<<"$d"; }; then
      return 0
    fi
    sleep 0.25
  done
  return 1
}

# ime_restore — switches back to the keyboard kept in the file, checks the
# device took it, and only then removes the file. No file, no device call.
ime_restore() {
  local f prev
  f="$(ime_state_file)"
  [ -s "$f" ] || return 0
  prev="$(head -n 1 "$f")"
  ime_id_ok "$prev" || {
    log "ime_restore: '$prev' in $f is not a keyboard id"
    return 1
  }
  adbs shell ime set "$prev" </dev/null >/dev/null || return 1
  [ "$(adbs shell settings get secure default_input_method </dev/null | tr -d '\r')" = "$prev" ] || return 1
  rm -f "$f"
}

# --- perception ----------------------------------------------------------------

# shot_take <out.png> — screenshot, downscaled to SHOT_WIDTH (the persona taps
# in these pixels; actions scale back by SCALE).
shot_take() {
  local raw
  raw="$(mktemp "${TMPDIR:-/tmp}/persona-shot.XXXXXX")"
  adbs exec-out screencap -p >"$raw"
  sips --resampleWidth "$SHOT_WIDTH" "$raw" --out "$1" >/dev/null
  rm -f "$raw"
}

# ui_raw — the uiautomator XML. A dump taken mid-transition fails now and then
# ("null root node"), so it gets a second try.
ui_raw() {
  local i
  for i in 1 2; do
    if adbs shell uiautomator dump /sdcard/persona-lab-ui.xml 2>&1 </dev/null | grep -q 'dumped to'; then
      adbs exec-out cat /sdcard/persona-lab-ui.xml </dev/null
      return 0
    fi
    sleep 1
  done
  return 1
}

# ui_hints — what is on screen as text, in screenshot coordinates.
#
# Developer identifiers never reach the persona: resource-id (React Native
# testID), class, package and every other attribute are dropped. Only the
# visible text survives, plus — with UI_HINTS=full — the accessibility label
# (content-desc), which is what a screen-reader user would hear. The default
# (text) leaves content-desc out on purpose: a sighted user cannot read the
# label of an icon-only button, and handing it over would hide exactly the
# "what does this icon do?" problems the test is for.
ui_hints() {
  [ "$UI_HINTS" = none ] && return 0
  ui_raw | perl -CS -Mutf8 -ne '
    BEGIN { $s = shift @ARGV; $mode = shift @ARGV }
    while (/<node\b([^>]*)>/g) {
      my $a = $1;
      my ($t) = $a =~ /\btext="([^"]*)"/;
      my ($d) = $a =~ /\bcontent-desc="([^"]*)"/;
      my ($x1, $y1, $x2, $y2) = $a =~ /\bbounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"/;
      next unless defined $x1 && $x2 > $x1 && $y2 > $y1;
      $d = "" unless $mode eq "full";
      # Icon fonts render as private-use glyphs: noise, not visible text.
      for ($t, $d) { s/&quot;/"/g; s/&apos;/\x27/g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/&/g; s/\p{Co}//g; s/\s+/ /g; s/^ | $//g }
      next if $t eq "" && $d eq "";
      my @b = map { int($_ / $s + 0.5) } ($x1, $y1, $x2, $y2);
      my $line = $t ne "" ? "\"$t\"" : "";
      $line .= ($line ne "" ? " " : "") . "(etykieta dostępności: \"$d\")" if $d ne "";
      print "- $line @ [$b[0],$b[1] - $b[2],$b[3]]\n";
    }' "$SCALE" "$UI_HINTS"
}

# --- reading the end state (for a config's capture_state hook) -------------------
#
# These are for the study owner's hooks, never for a persona: they expose
# accessibility labels and clickability, and work in device pixels.

# ui_nodes — one line per node that has a text or a label, in document order:
#   clickable(0|1) <TAB> x1 <TAB> y1 <TAB> x2 <TAB> y2 <TAB> text <TAB> label
ui_nodes() {
  ui_raw | perl -CS -Mutf8 -ne '
    while (/<node\b([^>]*)>/g) {
      my $a = $1;
      my ($t) = $a =~ /\btext="([^"]*)"/;
      my ($d) = $a =~ /\bcontent-desc="([^"]*)"/;
      my ($c) = $a =~ /\bclickable="([^"]*)"/;
      my ($x1, $y1, $x2, $y2) = $a =~ /\bbounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"/;
      next unless defined $x1 && $x2 > $x1 && $y2 > $y1;
      for ($t, $d) { $_ = "" unless defined; s/&quot;/"/g; s/&apos;/\x27/g; s/&lt;/</g; s/&gt;/>/g; s/&#10;/ /g; s/&amp;/&/g; s/\p{Co}//g; s/\s+/ /g; s/^ | $//g }
      next if $t eq "" && $d eq "";
      print join("\t", ($c // "") eq "true" ? 1 : 0, $x1, $y1, $x2, $y2, $t, $d), "\n";
    }'
}

# tap_dev <x> <y> — a tap in device pixels.
tap_dev() { adbs shell input tap "$1" "$2" </dev/null; }

# keyboard_hide — closes the on-screen keyboard if it is up. A hook that taps
# or swipes in the lower half of a screen needs it wherever a field takes focus
# by itself: the UI dump does not show the keyboard, so a tap aimed at a row
# under it types a letter, and a swipe across it glide-types a word into the
# field. Back closes only the keyboard while it is shown, hence the check.
# Returns once the keyboard is really gone: a swipe made while it slides away
# and the window resizes is dropped.
keyboard_hide() {
  local i
  adbs shell dumpsys input_method </dev/null | grep 'mInputShown=true' >/dev/null || return 0
  adbs shell input keyevent KEYCODE_BACK </dev/null
  for i in 1 2 3 4 5 6; do
    sleep 0.5
    adbs shell dumpsys input_method </dev/null | grep 'mInputShown=true' >/dev/null || break
  done
  sleep 0.5
}

# ui_collect [max-scrolls] — the texts of a scrolling screen: reads, scrolls
# down, reads again, until a screen adds nothing new. Lines keep their order
# and repeat only when the screen itself repeats them.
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
    adbs shell input swipe "$((DEV_W / 2))" "$((DEV_H * 70 / 100))" "$((DEV_W / 2))" "$((DEV_H * 30 / 100))" 500 </dev/null
    sleep 1.2
  done
  printf '%s\n' "$all"
}

# --- actions -------------------------------------------------------------------

# ascii_for_input <text> — `adb shell input text` cannot type non-ASCII. Polish
# letters lose their diacritics, typographic quotes/dashes become ASCII, the
# rest is dropped. The persona is told about this up front, so it does not
# report it as an app problem.
ascii_for_input() {
  printf '%s' "$1" | perl -CSA -Mutf8 -pe '
    tr/ąćęłńóśźżĄĆĘŁŃÓŚŹŻ/acelnoszzACELNOSZZ/;
    s/[„”“″]/"/g; s/[‘’′]/\x27/g; s/[–—]/-/g; s/…/.../g; s/\x{00A0}/ /g;
    s/[^\x0A\x20-\x7E]//g;'
}

# type_text <text> — line by line (Enter between lines), in short chunks;
# spaces as %s, the whole chunk single-quoted for the device shell.
#
# Every adb call here reads </dev/null: `adb shell` otherwise drains stdin,
# which inside this loop is the text itself — everything after the first line
# silently vanished, and a persona gave up over "the app cuts my text off".
# It also types one word per call, with a pause after each, roughly at a fast
# human pace. Injected all at once, a loaded emulator (the recorder runs
# during every persona run) drops characters inside a controlled React Native
# TextInput while the keyboard is composing — "1 kostka masła (miękkiego)"
# arrived as "1 kostka mas". A person typing never hits that race, so the
# persona must not either.
type_text() {
  local text first=1 line word q sep
  text="$(ascii_for_input "$1")"
  while IFS= read -r line || [ -n "$line" ]; do
    if [ $first = 0 ]; then
      sleep 0.5
      adbs shell input keyevent KEYCODE_ENTER </dev/null
      sleep 0.5
    fi
    first=0
    sep=""
    # Split on single spaces by hand (not `for w in $line`) so runs of
    # spaces and glob characters in the text survive untouched.
    while [ -n "$line" ]; do
      case "$line" in
        *" "*) word="${line%%" "*}"; line="${line#*" "}" ;;
        *) word="$line"; line="" ;;
      esac
      q="$(printf '%s%s' "$sep" "$word" | sed -e 's/ /%s/g' -e "s/'/'\\\\''/g")"
      [ -n "$q" ] && adbs shell "input text '$q'" </dev/null
      sep=" "
      sleep 0.3
    done
  done <<EOF
$text
EOF
}

# ime_text <text> — the text as ADBKeyBoard gets it: CR-LF and a lone CR are a
# line break, control characters (tab and backspace too) and DEL are dropped,
# as `input text` drops them. Nothing is added, not even a final newline.
ime_text() {
  printf '%s' "$1" | perl -CS -0777 -pe 's/\r\n?/\n/g; s/[\x00-\x09\x0B-\x1F\x7F]//g'
}

# ime_commits <text> — what type_text_ime sends, a line each: "B64 <base64>"
# per commit, "ENTER" per line break. A line is one commit of up to 600
# characters (split at a character, never inside one): 600 characters stay
# under adb's old 4 KB shell payload even at 4 bytes a character. An empty
# line is only its Enter. verify.sh's type_calls counts the same 600.
ime_commits() {
  ime_text "$1" | perl -CS -MMIME::Base64 -MEncode -0777 -ne '
    my @lines = split /\n/, $_, -1;
    for my $i (0 .. $#lines) {
      print "ENTER\n" if $i > 0;
      my $l = $lines[$i];
      while (length $l) {
        my $chunk = substr($l, 0, 600, "");
        print "B64 ", encode_base64(Encode::encode("UTF-8", $chunk), ""), "\n";
      }
    }'
}

# type_text_ime <text> — types through ADBKeyBoard: switches to it, sends each
# line as one base64 commit (every character arrives, accents included) and
# each line break as an Enter, then switches back. 0 typed; 1 the keyboard did
# not come up, nothing typed; 2 a device call failed half-way.
#
# The keyboard is on only for the typing, so the screenshots show the phone's
# own. Enter is a full key event, the same call as keys mode and the
# persona's "enter" action: ADBKeyBoard's ADB_INPUT_CODE sends the key down
# only (a single-line field acts on the key up), and ADB_EDITOR_CODE never
# inserts a newline into a multiline field. The pauses are those of type_text.
# Every adb call reads </dev/null: adb would drain the loop's input.
type_text_ime() {
  local kind arg rc=0
  if ! ime_on; then
    ime_restore || log "WARNING: could not switch the keyboard back to $(head -n 1 "$(ime_state_file)") — retried after the run"
    return 1
  fi
  while read -r kind arg; do
    case "$kind" in
      B64)
        adbs shell am broadcast -a ADB_INPUT_B64 --es msg "$arg" </dev/null >/dev/null || { rc=2; break; }
        sleep 0.3
        ;;
      ENTER)
        sleep 0.5
        adbs shell input keyevent KEYCODE_ENTER </dev/null >/dev/null || { rc=2; break; }
        sleep 0.5
        ;;
    esac
  done <<EOF
$(ime_commits "$1")
EOF
  ime_restore || log "WARNING: could not switch the keyboard back to $(head -n 1 "$(ime_state_file)") — retried after the run"
  return $rc
}

# --- reading back what was typed --------------------------------------------------
#
# After every type action, in both modes, the focused field is read from the
# UI dump. A field that does not hold the text that was sent is a rig incident
# (typing_mismatch in verify.sh): a loaded emulator has lost letters, and
# changed case after a line break. "Cannot tell" is never one.

# typed_check_xml <sent> < ui-dump — "<verdict><TAB><field, escaped>".
#   - The field is the last node in document order with focused="true" whose
#     class ends in EditText; none, or a password field: unknown, no field.
#   - Its text attribute is decoded (&#N; &#xH; &quot; &apos; &lt; &gt;, &amp;
#     last), in double or single quotes (uiautomator quotes with ' a value
#     holding a "). A text equal to its non-empty hint is an empty field: an
#     empty EditText reports its hint as its text.
#   - Every whitespace run counts as one space, ends trimmed, case matters.
#   - ok when the sent text is inside the field (text that was there before,
#     a cursor not at the end); nothing but spaces sent: unknown. Otherwise
#     mismatch, except for several lines whose last one is empty or in the
#     field: an Enter may have submitted the field or moved on, and the
#     earlier lines are out of sight, so unknown.
typed_check_xml() {
  perl -CSA -Mutf8 -e '
    my $sent = shift @ARGV;
    local $/;
    my $xml = <STDIN> // "";
    sub dec {
      my $s = shift;
      $s =~ s/&#(\d+);/chr($1)/ge;
      $s =~ s/&#[xX]([0-9a-fA-F]+);/chr(hex $1)/ge;
      $s =~ s/&quot;/"/g; $s =~ s/&apos;/\x27/g; $s =~ s/&lt;/</g; $s =~ s/&gt;/>/g;
      $s =~ s/&amp;/&/g;
      return $s;
    }
    sub norm { my $s = shift; $s =~ s/\s+/ /gu; $s =~ s/^ | $//g; return $s }
    sub esc { my $s = shift; $s =~ s/\\/\\\\/g; $s =~ s/\n/\\n/g; $s =~ s/\r/\\r/g; $s =~ s/\t/\\t/g; return $s }
    my $node;
    while ($xml =~ /<node\b((?:[^>"\x27]|"[^"]*"|\x27[^\x27]*\x27)*)>/g) {
      my $a = $1;
      my %at;
      while ($a =~ /([\w:.-]+)=(?:"([^"]*)"|\x27([^\x27]*)\x27)/g) { $at{$1} = defined $2 ? $2 : $3 }
      $node = \%at if ($at{focused} // "") eq "true" && ($at{class} // "") =~ /EditText$/;
    }
    if (!$node || ($node->{password} // "") eq "true") { print "unknown\t\n"; exit 0 }
    my $f = dec($node->{text} // "");
    my $hint = dec($node->{hint} // "");
    $f = "" if $hint ne "" && $f eq $hint;
    my ($s, $nf) = (norm($sent), norm($f));
    my $v;
    if ($s eq "") { $v = "unknown" }
    elsif (index($nf, $s) >= 0) { $v = "ok" }
    else {
      my @lines = split /\n/, $sent, -1;
      if (@lines > 1) {
        my $last = norm($lines[-1]);
        $v = ($last eq "" || index($nf, $last) >= 0) ? "unknown" : "mismatch";
      } else {
        $v = "mismatch";
      }
    }
    print $v, "\t", esc($f), "\n";
  ' -- "$1"
}

# typed_check <sent> — reads the focused field once the typing has settled.
# A mismatch is read again a moment later, and the second read decides: a
# field may still be rendering the last commit. A failed dump is unknown.
typed_check() {
  local xml chk
  sleep 1
  xml="$(ui_raw)" || { printf 'unknown\t\n'; return 0; }
  chk="$(printf '%s\n' "$xml" | typed_check_xml "$1")"
  if [ "${chk%%$'\t'*}" = mismatch ]; then
    sleep 1.5
    xml="$(ui_raw)" || { printf 'unknown\t\n'; return 0; }
    chk="$(printf '%s\n' "$xml" | typed_check_xml "$1")"
  fi
  printf '%s\n' "$chk"
}

# typed_escape <text> — a backslash, a newline, a CR and a tab written as \\,
# \n, \r and \t, so the text is one line.
typed_escape() {
  printf '%s' "$1" | perl -CS -0777 -pe 's/\\/\\\\/g; s/\n/\\n/g; s/\r/\\r/g; s/\t/\\t/g'
}

# typed_record <verdict> <method> <sent> <field, escaped> — the read-back of a
# type action, in TYPED_CHECK_FILE when the loop set it (steps/shot-NNN.typed.txt):
#   <ok|mismatch|unknown>
#   method<TAB><keys|ime>
#   sent<TAB><escaped>
#   field<TAB><escaped>
typed_record() {
  [ -n "${TYPED_CHECK_FILE:-}" ] || return 0
  printf '%s\nmethod\t%s\nsent\t%s\nfield\t%s\n' "$1" "$2" "$(typed_escape "$3")" "$4" >"$TYPED_CHECK_FILE"
}

# perform_action <action-json> — executes one persona action. Prints a short
# description of what was done (fed back to the persona and logged).
# Returns 2 for the terminal actions (done/give_up), 1 for an invalid action.
# A type action writes its read-back to TYPED_CHECK_FILE when that is set.
perform_action() {
  local a="$1" type x y x2 y2 dir text sent desc chk verdict trc
  type="$(jq -r '.type // ""' <<<"$a")"
  case "$type" in
    tap | long_press)
      x="$(jq -r '.x // empty' <<<"$a")"
      y="$(jq -r '.y // empty' <<<"$a")"
      valid_xy "$x" "$y" || { echo "niepoprawne współrzędne ($x, $y) — obraz ma ${SHOT_WIDTH}x${SHOT_HEIGHT} px"; return 1; }
      if [ "$type" = tap ]; then
        adbs shell input tap "$(to_dev "$x")" "$(to_dev "$y")"
        echo "stuknięcie w ($x, $y)"
      else
        adbs shell input swipe "$(to_dev "$x")" "$(to_dev "$y")" "$(to_dev "$x")" "$(to_dev "$y")" 900
        echo "przytrzymanie w ($x, $y)"
      fi
      ;;
    swipe)
      x="$(jq -r '.x1 // empty' <<<"$a")"
      y="$(jq -r '.y1 // empty' <<<"$a")"
      x2="$(jq -r '.x2 // empty' <<<"$a")"
      y2="$(jq -r '.y2 // empty' <<<"$a")"
      valid_xy "$x" "$y" && valid_xy "$x2" "$y2" || { echo "niepoprawne współrzędne przesunięcia"; return 1; }
      adbs shell input swipe "$(to_dev "$x")" "$(to_dev "$y")" "$(to_dev "$x2")" "$(to_dev "$y2")" 400
      echo "przesunięcie palcem z ($x, $y) do ($x2, $y2)"
      ;;
    scroll)
      dir="$(jq -r '.direction // "down"' <<<"$a")"
      local cx=$((DEV_W / 2)) top=$((DEV_H * 30 / 100)) bottom=$((DEV_H * 70 / 100))
      # With the keyboard open, the lower part of the screen IS the keyboard:
      # a swipe there is glide typing and inserts words ("to", "to że to")
      # into the field. Swipe above it, as a person would.
      if adbs shell dumpsys input_method </dev/null | grep 'mInputShown=true' >/dev/null; then
        top=$((DEV_H * 15 / 100))
        bottom=$((DEV_H * 50 / 100))
      fi
      if [ "$dir" = up ]; then
        adbs shell input swipe "$cx" "$top" "$cx" "$bottom" 500
      else
        adbs shell input swipe "$cx" "$bottom" "$cx" "$top" 500
      fi
      echo "przewinięcie ($dir)"
      ;;
    type)
      text="$(jq -r '.text // ""' <<<"$a")"
      [ -n "$text" ] || { echo "pusty tekst do wpisania"; return 1; }
      trc=0
      if [ "${ANDROID_TYPING:-keys}" = ime ]; then
        sent="$(ime_text "$text")"
        type_text_ime "$text"
        trc=$?
        if [ $trc = 1 ]; then
          typed_record mismatch ime "$sent" ""
          echo "nie udało się wpisać tekstu: klawiatura testowa nie włączyła się [rig]"
          return 1
        fi
        # 200 characters, not bytes: every letter arrives here, Polish ones too.
        desc="wpisano tekst: $(printf '%s' "$sent" | perl -CS -0777 -pe '$_ = substr($_, 0, 200)')"
      else
        type_text "$text"
        sent="$(ascii_for_input "$text")"
        if [ "$sent" != "$text" ]; then
          desc="wpisano tekst (klawiatura testowa: bez polskich znaków): $(printf '%s' "$sent" | head -c 200)"
        else
          desc="wpisano tekst: $(printf '%s' "$text" | head -c 200)"
        fi
      fi
      # A call that failed half-way: the text is not all there, no need to look.
      if [ $trc = 2 ]; then chk="mismatch"$'\t'; else chk="$(typed_check "$sent")"; fi
      verdict="${chk%%$'\t'*}"
      typed_record "$verdict" "${ANDROID_TYPING:-keys}" "$sent" "${chk#*$'\t'}"
      [ "$verdict" != mismatch ] ||
        desc="$desc — pole nie pokazuje dokładnie wpisanego tekstu; to mogła być usterka stanowiska testowego, nie aplikacji [rig]"
      echo "$desc"
      ;;
    back)
      adbs shell input keyevent KEYCODE_BACK
      echo "systemowe Wstecz"
      ;;
    enter)
      adbs shell input keyevent KEYCODE_ENTER
      echo "Enter na klawiaturze"
      ;;
    wait)
      sleep 3
      echo "odczekanie 3 s"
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
}

# --- video -----------------------------------------------------------------------
#
# The emulator console recorder (`adb emu screenrecord`), not `adb shell
# screenrecord`: the on-device one captures a single frame on the emulator. The
# console one writes VP9 .webm straight to the host. Start the emulator with
# `-gpu host` or the video drops to a few fps. Real devices get no video.

video_start() {
  is_emulator || { log "not an emulator — no video for this run"; return 0; }
  # 1800 s is the console recorder's maximum; a run longer than that keeps
  # going, the video just ends there.
  local r
  r="$(adbs emu screenrecord start --time-limit 1800 "$1" 2>&1)"
  case "$r" in OK*) VIDEO_RECORDING=1 ;; *) log "WARNING: video not recording: $r" ;; esac
  sleep 0.8
}
video_stop() {
  is_emulator || return 0
  VIDEO_RECORDING=""
  adbs emu screenrecord stop >/dev/null
  sleep 3 # the muxer keeps writing after the console call returns
}
