#!/bin/bash
# new-session.sh <config-dir>
#
# Makes a new session directory S = <this directory>/<config-dir>/runs/lite-<YYYYmmdd-HHMMSS>
# (with a -2, -3 … suffix if that one exists), with S/isolation and S/src, and
# prints {"S": ..., "runs_ignored": true|false|null}: whether git ignores S
# (null outside a git repository). One script instead of pwd, date and mkdir,
# so that a repository's permission rules have nothing to ask about.
set -u
[ "$#" -eq 1 ] || { echo "usage: new-session.sh <config-dir>" >&2; exit 2; }
cfg="${1%/}"
case "$cfg" in /*) base="$cfg" ;; *) base="$PWD/$cfg" ;; esac
[ -d "$base" ] || { echo "no config directory $base" >&2; exit 1; }
stem="$base/runs/lite-$(date +%Y%m%d-%H%M%S)"
S="$stem"
k=2
while [ -e "$S" ]; do
  S="$stem-$k"
  k=$((k + 1))
done
mkdir -p "$S/isolation" "$S/src" || exit 1
ignored=null
if git -C "$base" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  if git -C "$base" check-ignore -q "$S"; then ignored=true; else ignored=false; fi
fi
jq -cn --arg S "$S" --argjson i "$ignored" '{S: $S, runs_ignored: $i}'
