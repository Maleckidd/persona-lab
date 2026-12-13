#!/bin/bash
# dialog.sh <R> <confirm|alert|prompt> <message>
#
# For the dialog rule: a browser dialog stopped the rig before its screenshot.
# Copies the last screenshot in R/shots (the one the persona just answered;
# the page behind the box has not changed) to the next number, the shot the
# rig was to save, and writes what the persona is told about the box to
# R/feedback.txt. Prints the path of the copied screenshot.
set -u
[ "$#" -eq 3 ] || { echo "usage: dialog.sh <R> <confirm|alert|prompt> <message>" >&2; exit 2; }
R="$1"
kind="$2"
msg="$3"
case "$kind" in
  alert) buttons='the button OK' ;;
  confirm | prompt) buttons='the buttons OK and Cancel' ;;
  *) echo "the dialog is confirm, alert or prompt, not $kind" >&2; exit 2 ;;
esac
last="$(ls "$R/shots"/shot-[0-9][0-9][0-9].png 2>/dev/null | tail -1)"
[ -n "$last" ] || { echo "no screenshot in $R/shots" >&2; exit 1; }
n="$(basename "$last" .png)"
n="${n#shot-}"
next="$R/shots/shot-$(printf '%03d' $((10#$n + 1))).png"
cp "$last" "$next" || exit 1
printf 'A box is shown over the page: "%s", with %s.\n' "$msg" "$buttons" >"$R/feedback.txt"
printf '%s\n' "$next"
