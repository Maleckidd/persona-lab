# shellcheck shell=bash
#
# Device plumbing for persona-lab: the driver contract, the helpers every
# driver shares, and the loader that picks a driver.
#
# A driver is lib/driver-<platform>.sh. It drives one kind of device (an
# Android emulator or phone over adb, or a web browser (Chromium through
# Playwright)) and defines every function named in DRIVER_FUNCTIONS below. The
# engine (run.sh, persona-loop.sh) and the config's hooks reach the device only
# through those functions.
#
# Every function is defined; none is missing. One that has no meaning on a
# platform is an explicit stub:
#   - an engine-called function is a no-op that returns 0. The engine reads 1
#     as a failure: device_profile_apply returning 1 skips the run,
#     device_profile_restore returning 1 warns after every run, and
#     video_start must never fail a run;
#   - a hook helper logs why and returns 1, so the hook that needed it fails
#     where it is called. One that is trivially satisfied (keyboard_hide with
#     no on-screen keyboard) returns 0.
#
# State: only device_check, video_start, video_stop and device_profile_apply
# run in the session's own shell. perform_action and app_version run inside
# $(…) and the hooks inside ( … ), so state that must outlive a call lives in
# the device (or the driver's own process) or in files.
#
# Coordinates: "device px" are the device's pixels on Android; on web they are
# the CSS px of the page as it is right now, and DEV_W/DEV_H are the CSS
# viewport at the default profile.
#
# PLATFORM comes from config.sh (load_config); unset or empty means android.
# Source after common.sh and load_config (the driver needs the config's
# settings, e.g. ANDROID_SERIAL or APP_URL, APP_ID, SHOT_WIDTH, UI_HINTS,
# SETTLE_SECONDS).

# Called by the engine:
#   device_check                 dies when the device is unreachable; sets DEV_W,
#                                DEV_H (device px), SCALE (device px per
#                                screenshot px, %.6f), SHOT_HEIGHT (at SHOT_WIDTH)
#   device_name                  how the logs name the device
#   device_profile_recover       restores a profile a killed session left behind
#                                (on Android also the keyboard a type action
#                                switched), or dies
#   device_profile_apply <font_scale> <dark:true|false>
#   device_profile_restore       safe at any time; no device call when nothing
#                                is kept (on Android also the keyboard a type
#                                action switched)
#   app_install                  installs the configured build, if any; dies
#                                unless the app is there afterwards
#   app_version                  prints the app's version; never dies
#   app_restart                  a cold start, waited on
#   app_wait_ready [timeout-s]   0 once the app is ready, else a log line and 1
#   shot_take <out.png>          a PNG SHOT_WIDTH wide; empty or missing on failure
#   ui_hints                     `- "text" @ [x1,y1 - x2,y2]` lines in screenshot
#                                px; nothing with UI_HINTS=none; never developer
#                                identifiers
#   perform_action <json>        prints what was done; 0 done, 1 invalid,
#                                2 done/give_up; for a type action it may write
#                                a read-back to $TYPED_CHECK_FILE when that is
#                                set: first line ok | mismatch | unknown
#                                (Android does; web does not)
#   video_start <out.webm>       never fails the run; VIDEO_RECORDING=1 while
#                                recording
#   video_stop                   clears VIDEO_RECORDING
#   device_release               stops what device_check started (a driver
#                                process); safe at any time, before
#                                device_check and more than once
#   screen_notes                 what is on the screen but not on the
#                                screenshot (a browser message box, a native
#                                picker), as English lines for the persona;
#                                nothing when there is none; never developer
#                                identifiers
DRIVER_ENGINE_FUNCTIONS="device_check device_name device_profile_recover
  device_profile_apply device_profile_restore app_install app_version
  app_restart app_wait_ready shot_take ui_hints perform_action
  video_start video_stop device_release screen_notes"

# For the config's hooks (reset_app, state_ready, capture_state):
#   app_stop, app_clear, app_set_locale <bcp47>, app_start
#   ui_nodes                     clickable, x1, y1, x2, y2, text, label
#                                (tab-separated, device px)
#   tap_dev <x> <y>, keyboard_hide, ui_collect [n]
#   clipboard_set <file>, gallery_add <file>, gallery_clear
#                                (Android: an image, for the gallery; web: any
#                                file, for the file chooser)
DRIVER_HOOK_FUNCTIONS="app_stop app_clear app_set_locale app_start
  ui_nodes tap_dev keyboard_hide ui_collect
  clipboard_set gallery_add gallery_clear"

DRIVER_FUNCTIONS="$DRIVER_ENGINE_FUNCTIONS $DRIVER_HOOK_FUNCTIONS"

DEVICE_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# driver_file <platform> — the driver's path on stdout; or a message on stderr
# and 1. Only the platform names are accepted, so nothing else becomes a path.
driver_file() {
  case "$1" in
    android | web) ;;
    *)
      printf "unknown PLATFORM '%s' in config.sh — android or web\n" "$1" >&2
      return 1
      ;;
  esac
  if [ ! -f "$DEVICE_LIB_DIR/driver-$1.sh" ]; then
    printf 'PLATFORM=%s: this engine has no driver for it yet (lib/driver-%s.sh)\n' "$1" "$1" >&2
    return 1
  fi
  printf '%s\n' "$DEVICE_LIB_DIR/driver-$1.sh"
}

# --- shared by every driver --------------------------------------------------

# device_exit_traps — from here on, any exit a shell can trap stops the video,
# puts the device's own profile back and stops what device_check started, in
# that order. INT and TERM end the session: with a handler that does not exit,
# bash would run it and carry on with the next turn. Set before device_check,
# so a driver process it starts is never left behind.
device_exit_traps() {
  trap '[ -z "${VIDEO_RECORDING:-}" ] || video_stop; device_profile_restore; device_release' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
}

# ui_texts — the texts visible on the screen, one per line, top to bottom.
ui_texts() { ui_nodes | awk -F'\t' '$6 != "" { print $6 }'; }

# to_dev <shot-coordinate> — screenshot pixels → device pixels.
to_dev() { awk -v v="$1" -v s="$SCALE" 'BEGIN { printf "%d", v * s + 0.5 }'; }

valid_xy() {
  case "$1$2" in *[!0-9]* | "") return 1 ;; esac
  [ "$1" -ge 0 ] && [ "$1" -le "$SHOT_WIDTH" ] && [ "$2" -ge 0 ] && [ "$2" -le "$SHOT_HEIGHT" ]
}

# video_compact <in.webm> <out.mp4> — the raw take is real time, which is
# mostly the screen standing still while the model thinks. This drops runs of
# identical frames (keeping one per ~second of stillness) so transitions play
# at speed and pauses shrink to a beat.
video_compact() {
  [ -s "$1" ] || return 0
  ffmpeg -v error -y -i "$1" -vf "mpdecimate=max=20,setpts=N/(15*TB),scale=540:-2" -r 15 \
    -c:v libx264 -pix_fmt yuv420p -an "$2" || log "WARNING: could not compact $1"
}

# --- the driver ----------------------------------------------------------------

if DRIVER_FILE="$(driver_file "${PLATFORM:-android}" 2>&1)"; then
  # shellcheck source=lib/driver-android.sh
  source "$DRIVER_FILE"
else
  die "$DRIVER_FILE"
fi
