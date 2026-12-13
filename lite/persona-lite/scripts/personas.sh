#!/bin/bash
# personas.sh <S> <brief-file> <languages> <states> <count> <max-steps> [personas-file]
#
# Writes S/personas.json, an object with a "personas" array. With
# [personas-file], copies it as it is. Otherwise renders the generator prompt
# (<states> is one line per start state, "- <name>: <its Persona line>") and
# asks opus through ask.sh for <count> personas, keeping the first JSON object
# of the reply that has "personas". Either way it checks that every persona has
# an id, needs and a start_state that is one of <states>, and prints one line per
# persona: {"id", "start_state", "max_steps"}. Exits 1 when there is no usable
# personas object; the personas are never edited.
set -u
[ "$#" -eq 6 ] || [ "$#" -eq 7 ] || { echo "usage: personas.sh <S> <brief-file> <languages> <states> <count> <max-steps> [personas-file]" >&2; exit 2; }
SK="$(cd "$(dirname "$0")/.." && pwd)"
S="$1"
brief="$2"
langs="$3"
states="$4"
count="$5"
max="$6"
mkdir -p "$S" || exit 1
printf '%s\n' "$states" >"$S/states.txt"
if [ "$#" -eq 7 ]; then
  [ -f "$7" ] || { echo "no personas file $7" >&2; exit 1; }
  cp "$7" "$S/personas.json" || exit 1
else
  [ -f "$brief" ] || { echo "no brief $brief" >&2; exit 1; }
  "$SK/scripts/render.sh" "$SK/assets/prompts/generator.md" "$S/generator.md" \
    COUNT="$count" MAX_STEPS="$max" LANGUAGES="$langs" STATES=@"$S/states.txt" BRIEF=@"$brief" || exit 1
  printf 'Write the personas.\n' >"$S/generator-msg.txt"
  "$SK/scripts/ask.sh" opus "$S/generator.md" "$S/generator-msg.txt" "$S/generator.jsonl" >"$S/generator.raw" 2>"$S/generator.err"
  grep -h 'ISOLATION WARNING' "$S/generator.err" >&2
  node "$SK/scripts/json-from-reply.js" "$S/generator.raw" personas >"$S/personas.json" 2>/dev/null ||
    { echo "the generator gave no {\"personas\": [...]} object; see $S/generator.raw" >&2; exit 1; }
fi
# the state names, from "- <name>: ..." lines
names="$(sed -n 's/^[[:space:]]*-[[:space:]]*\([^:]*\):.*/\1/p' "$S/states.txt" | jq -Rsc 'split("\n") | map(select(. != ""))')"
bad="$(jq -r --argjson names "$names" '
  if (.personas | type) != "array" or (.personas | length) == 0 then "no personas array"
  else .personas[] | (.start_state // "") as $st
    | select((.id | type) != "string" or (.id | length) == 0
      or (.needs | type) != "array" or (.needs | length) == 0
      or (($names | length) > 0 and ($names | index([$st])) == null))
    | "persona \(.id // "without id"): needs an id, needs and a start_state from the config"
  end' "$S/personas.json" 2>&1)"
[ -z "$bad" ] || { printf '%s\n' "$bad" >&2; exit 1; }
dups="$(jq -r '[.personas[].id] | group_by(.) | map(select(length > 1) | .[0]) | join(", ")' "$S/personas.json")"
[ -z "$dups" ] || { echo "persona ids used twice: $dups" >&2; exit 1; }
jq -c --argjson m "$max" '.personas[] | {id, start_state, max_steps: ([(.patience.max_steps // $m), $m] | min)}' "$S/personas.json"
