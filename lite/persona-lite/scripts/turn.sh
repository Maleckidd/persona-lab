#!/bin/bash
# turn.sh <R> <n> <cap> <model> [rig-result]
#
# One persona turn, on the screenshot R/shots/shot-NNN.png that is already
# there. [rig-result] is what the rig returned for the previous action, if it
# returned anything; it is added to R/feedback.txt. Writes the turn's message
# (the turn number, the persona's notes from earlier turns, R/feedback.txt),
# asks the persona through ask.sh, and then:
#
#   a valid action  appends one line to R/history.txt and one to R/actions.log
#                   (the action copied from the reply as compact JSON, never
#                   retyped) and prints {"shot", "next_shot", "action", "end",
#                   "rig"}; "end" is true for done and give_up, which take no
#                   rig step. For any other action it fills the rig snippet
#                   with it (fill-rig.sh, with R/clipboard.txt if there is one)
#                   into R/rig.js, and "rig" is that path; else "rig" is null.
#   no valid action copies the screenshot to the next one, writes the note for
#                   the persona to R/feedback.txt and prints {"invalid": true}.
#
# R/feedback.txt is emptied once it is in the message.
set -u
[ "$#" -eq 4 ] || [ "$#" -eq 5 ] || { echo "usage: turn.sh <R> <n> <cap> <model> [rig-result]" >&2; exit 2; }
SK="$(cd "$(dirname "$0")/.." && pwd)"
R="$1"
n="$2"
cap="$3"
model="$4"
N="$(printf '%03d' "$n")"
NEXT="$(printf '%03d' $((10#$N + 1)))"
shot="$R/shots/shot-$N.png"
[ -f "$shot" ] || { echo "no screenshot $shot" >&2; exit 1; }
[ -f "$R/system.md" ] || { echo "no $R/system.md: run start-run.sh first" >&2; exit 1; }
mkdir -p "$R/turns"
touch "$R/feedback.txt" "$R/history.txt" "$R/actions.log"
if [ "$#" -eq 5 ] && [ -n "$5" ]; then printf '%s\n' "$5" >>"$R/feedback.txt"; fi
msg="$R/turns/$N.txt"
{
  printf 'TURN %s of at most %s.\n' "$n" "$cap"
  if [ -s "$R/history.txt" ]; then
    printf 'Your notes from earlier turns:\n'
    cat "$R/history.txt"
  fi
  if [ -s "$R/feedback.txt" ]; then
    cat "$R/feedback.txt"
    printf '\n'
  fi
  printf 'The screenshot [shot-%s] is attached. Reply with one JSON object.\n' "$N"
} >"$msg"
fb="$(tr '\n' ' ' <"$R/feedback.txt" | sed 's/[[:space:]]*$//')"
[ -n "$fb" ] || fb='-'
: >"$R/feedback.txt"

"$SK/scripts/ask.sh" "$model" "$R/system.md" "$msg" "$R/turns/$N.jsonl" "$shot" >"$R/turns/$N.reply" 2>"$R/turns/$N.err"
grep -h 'ISOLATION WARNING' "$R/turns/$N.err" >&2

valid=''
if node "$SK/scripts/json-from-reply.js" "$R/turns/$N.reply" action >"$R/turns/$N.json" 2>/dev/null; then
  valid="$(jq -r '
    .action as $a
    | if ($a | type) != "object" then empty
      elif $a.type == "tap" then (if ($a.x | type) == "number" and ($a.y | type) == "number" then "ok" else empty end)
      elif $a.type == "type" then (if ($a.text | type) == "string" then "ok" else empty end)
      elif $a.type == "scroll" then (if $a.direction == "up" or $a.direction == "down" then "ok" else empty end)
      elif $a.type == "choose" then (if ($a.option | type) == "string" then "ok" else empty end)
      elif $a.type == "dialog" then (if ($a.button | type) == "string" then "ok" else empty end)
      elif (["paste", "back", "enter", "wait", "done", "give_up"] | index([$a.type])) != null then "ok"
      else empty end' "$R/turns/$N.json" 2>/dev/null)"
fi

if [ "$valid" != ok ]; then
  rm -f "$R/turns/$N.json"
  cp "$shot" "$R/shots/shot-$NEXT.png"
  printf '%s\n' 'Your previous reply was not a valid JSON object with an "action". Reply with JSON only.' >"$R/feedback.txt"
  jq -cn --arg s "shot-$N" --arg ns "$R/shots/shot-$NEXT.png" '{invalid: true, shot: $s, next_shot: $ns}'
  exit 0
fi

jq -r --arg s "shot-$N" '"[\($s)] I saw: \(.see // "") | I did: \(.do // "")"
  + (if (.surprise // "") != "" then " | Surprise: \(.surprise)" else "" end)' "$R/turns/$N.json" >>"$R/history.txt"
printf 'shot-%s\t%s\t%s\t%s\n' "$N" "$(jq -c .action "$R/turns/$N.json")" \
  "$(jq -r '.friction // false' "$R/turns/$N.json")" "$fb" >>"$R/actions.log"
end="$(jq -r '.action.type == "done" or .action.type == "give_up"' "$R/turns/$N.json")"
rig=''
if [ "$end" = false ]; then
  if [ -f "$R/clipboard.txt" ]; then
    "$SK/scripts/fill-rig.sh" "$R/rig.js" "$R/actions.log" "$R/shots/shot-$NEXT.png" "$(cat "$R/clipboard.txt")" || exit 1
  else
    "$SK/scripts/fill-rig.sh" "$R/rig.js" "$R/actions.log" "$R/shots/shot-$NEXT.png" || exit 1
  fi
  rig="$R/rig.js"
fi
jq -c --arg s "shot-$N" --arg ns "$R/shots/shot-$NEXT.png" --arg rig "$rig" \
  '{shot: $s, next_shot: $ns, action: .action, end: (.action.type == "done" or .action.type == "give_up"),
    rig: (if $rig == "" then null else $rig end)}' "$R/turns/$N.json"
