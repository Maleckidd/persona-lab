#!/bin/bash
# start-run.sh <S> <persona-id> <brief-file> <state-persona-line> <WxH> <max-steps> [clipboard-text]
#
# Prepares one persona run in R=<S>/<persona-id>: its folders, persona.json (the
# persona as given, without id, start_state and any expect field, which the
# persona must never see) and its system prompt, system.md. The turn cap is the
# smaller of the persona's own patience.max_steps and <max-steps>. [clipboard-text],
# the start state's Clipboard line, goes to R/clipboard.txt for turn.sh's rig.
# Prints {"R": ..., "cap": N, "start_state": ..., "language": ...}.
set -u
[ "$#" -eq 6 ] || [ "$#" -eq 7 ] || { echo "usage: start-run.sh <S> <persona-id> <brief-file> <state-persona-line> <WxH> <max-steps> [clipboard-text]" >&2; exit 2; }
SK="$(cd "$(dirname "$0")/.." && pwd)"
S="$1"
id="$2"
brief="$3"
state_line="$4"
wh="$5"
max="$6"
R="$S/$id"
p="$(jq -c --arg id "$id" '.personas[] | select(.id == $id)' "$S/personas.json")"
[ -n "$p" ] || { echo "no persona $id in $S/personas.json" >&2; exit 1; }
case "$wh" in *x*) ;; *) echo "viewport must be WxH, not $wh" >&2; exit 2 ;; esac
w="${wh%x*}"
h="${wh#*x}"
mkdir -p "$R/shots" "$R/turns"
: >"$R/history.txt"
: >"$R/actions.log"
: >"$R/feedback.txt"
rm -f "$R/clipboard.txt"
[ "$#" -eq 7 ] && printf '%s' "$7" >"$R/clipboard.txt"
printf '%s' "$p" | jq 'del(.id, .start_state, .expect)' >"$R/persona.json"
cap="$(printf '%s' "$p" | jq --argjson m "$max" '[(.patience.max_steps // $m), $m] | min')"
lang="$(printf '%s' "$p" | jq -r '.language // "en"')"
printf '%s' "$state_line" >"$R/state-line.txt"
"$SK/scripts/render.sh" "$SK/assets/prompts/persona.md" "$R/system.md" \
  PERSONA=@"$R/persona.json" STATE=@"$R/state-line.txt" BRIEF=@"$brief" \
  SHOT_W="$w" SHOT_H="$h" MAX_STEPS="$cap" LANG="$lang" || exit 1
jq -cn --arg R "$R" --argjson cap "$cap" --arg st "$(printf '%s' "$p" | jq -r '.start_state // ""')" --arg lang "$lang" \
  '{R: $R, cap: $cap, start_state: $st, language: $lang}'
