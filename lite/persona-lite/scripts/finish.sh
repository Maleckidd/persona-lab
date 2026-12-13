#!/bin/bash
# finish.sh <S> <persona-id> <done|give_up|max_steps> <reason> <model>
#
# Closes one persona run, after R/state-after.md has been read:
#   1. the report: the persona writes it in character from its own notes
#      (R/report.md, the reply as given in R/report.raw);
#   2. the evidence rule: a bullet under the second or third "## " heading
#      (Problems and Wishes, in the persona's language) that cites no
#      [shot-NNN], or one that is not in R/shots/, is dropped and listed under
#      "## Dropped by the evidence rule";
#   3. the verdict: a separate judge call compares the needs with the state
#      before and after (R/judge.json); an earlier judge transcript is kept as
#      judge.<k>.jsonl, never overwritten;
#   4. R/outcome.json, with self_report worked out from the verdicts.
# Prints outcome.json as one line. The judge always runs on sonnet.
set -u
[ "$#" -eq 5 ] || { echo "usage: finish.sh <S> <persona-id> <done|give_up|max_steps> <reason> <model>" >&2; exit 2; }
SK="$(cd "$(dirname "$0")/.." && pwd)"
S="$1"
id="$2"
kind="$3"
reason="$4"
model="$5"
R="$S/$id"
for f in persona.json history.txt actions.log state-before.md state-after.md; do
  [ -f "$R/$f" ] || { echo "missing $R/$f" >&2; exit 1; }
done
case "$kind" in
  done) out="done: $reason" ;;
  give_up) out="gave up: $reason" ;;
  max_steps) out="ran out of turns" ;;
  *) echo "the outcome is done, give_up or max_steps, not $kind" >&2; exit 2 ;;
esac
p="$(jq -c --arg id "$id" '.personas[] | select(.id == $id)' "$S/personas.json")"
name="$(printf '%s' "$p" | jq -r '.name // .id')"
lang="$(printf '%s' "$p" | jq -r '.language // "en"')"

# 1. the report
"$SK/scripts/render.sh" "$SK/assets/prompts/report.md" "$R/report-system.md" \
  PERSONA=@"$R/persona.json" HISTORY=@"$R/history.txt" OUTCOME="$out" TITLE="$name" LANG="$lang" || exit 1
printf 'Write your report now.\n' >"$R/report-msg.txt"
"$SK/scripts/ask.sh" "$model" "$R/report-system.md" "$R/report-msg.txt" "$R/report.jsonl" >"$R/report.raw" 2>"$R/report.err"
grep -h 'ISOLATION WARNING' "$R/report.err" >&2
[ -s "$R/report.raw" ] || { echo "the report call returned nothing; see $R/report.err" >&2; exit 1; }

# 2. the evidence rule
SHOTS="$R/shots" perl -ne '
  BEGIN { $h = 0; $dropped = "" }
  $h++ if /^## /;
  if ($h >= 2 && $h <= 3 && /^\s*[-*] /) {
    my @cited = /\[shot-(\d{3})\]/g;
    my $ok = @cited ? 1 : 0;
    for my $c (@cited) { $ok = 0 unless -f "$ENV{SHOTS}/shot-$c.png" }
    unless ($ok) { $dropped .= $_; next }
  }
  print;
  END { print "\n## Dropped by the evidence rule\n\n$dropped" if $dropped ne "" }
' "$R/report.raw" >"$R/report.md"

# 3. the verdict
"$SK/scripts/render.sh" "$SK/assets/prompts/judge.md" "$R/judge-system.md" LANG="$lang" || exit 1
{
  printf 'The needs:\n'
  printf '%s' "$p" | jq -r '.needs | to_entries[] | "\(.key + 1). \(.value)"'
  printf '\nThe materials the person had at hand:\n%s\n' "$(printf '%s' "$p" | jq -r '.materials // "none"')"
  printf '\nWhat the person claims:\nOutcome: %s\n\n' "$out"
  # the report's first section: from its first "## " heading to the second
  awk '/^## /{n++} n == 1' "$R/report.md"
  printf '\nState before:\n'
  cat "$R/state-before.md"
  printf '\n\nState after:\n'
  cat "$R/state-after.md"
  printf '\n'
} >"$R/judge-input.md"
if [ -f "$R/judge.jsonl" ]; then
  k=1
  while [ -f "$R/judge.$k.jsonl" ]; do k=$((k + 1)); done
  mv "$R/judge.jsonl" "$R/judge.$k.jsonl"
  echo "an earlier verdict is kept as $R/judge.$k.jsonl" >&2
fi
"$SK/scripts/ask.sh" sonnet "$R/judge-system.md" "$R/judge-input.md" "$R/judge.jsonl" >"$R/judge.raw" 2>"$R/judge.err"
grep -h 'ISOLATION WARNING' "$R/judge.err" >&2
node "$SK/scripts/json-from-reply.js" "$R/judge.raw" needs >"$R/judge.json" 2>/dev/null &&
  jq -e '.needs | type == "array"' "$R/judge.json" >/dev/null ||
  { echo "the judge gave no {\"needs\": [...]} object; see $R/judge.raw" >&2; exit 1; }

# 4. the outcome
# every turn asked the persona once, a reply with no valid action included
turns="$(ls "$R/turns"/*.reply 2>/dev/null | wc -l | tr -d ' ')"
cost="$("$SK/scripts/cost.sh" "$R")"
jq -c --arg id "$id" --arg k "$kind" --arg r "$reason" --argjson t "$turns" --arg c "$cost" '
  .needs as $n
  | ([$n[] | select(.claimed == true and (.verdict == "not_met" or .verdict == "partly"))] | length > 0) as $over
  | ([$n[] | select(.claimed == false and .verdict == "met")] | length > 0) as $under
  | {persona: $id, outcome: $k, reason: $r, turns: $t, needs: $n,
     self_report: (if $over and $under then "mixed" elif $over then "overclaimed" elif $under then "underclaimed" else "consistent" end),
     cost_usd: (($c | tonumber) + 0)}' "$R/judge.json" >"$R/outcome.json"
cat "$R/outcome.json"
