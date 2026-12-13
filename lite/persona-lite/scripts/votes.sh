#!/bin/bash
# votes.sh <judge.json> <judge.json> [<judge.json> ...]
#
# Combines the verdicts of several judges ({"needs": [...]} each, in the same
# order of needs) into one {"needs": [...]}: per need, the verdict most of them
# agree on; with no such verdict, "partly" when any judge saw something for the
# need ("met" or "partly"), else "unverifiable". "claimed" is true when more
# than half say so. The entry keeps the evidence and note of a judge that gave
# the chosen verdict, and every vote, in order, as "votes".
set -u
[ "$#" -ge 2 ] || { echo "usage: votes.sh <judge.json> <judge.json> [...]" >&2; exit 2; }
jq -s '
  def pick: (group_by(.) | map({v: .[0], n: length}) | max_by(.n)) as $top
    | if $top.n >= 2 then $top.v
      elif any(.[]; . == "met" or . == "partly") then "partly"
      else "unverifiable" end;
  . as $all
  | {needs: [range(0; $all[0].needs | length) as $i
      | [$all[] | .needs[$i] | select(. != null)] as $v
      | ([$v[].verdict] | pick) as $verdict
      | ([$v[] | select(.verdict == $verdict)][0] // $v[0])
        + {verdict: $verdict,
           claimed: (([$v[] | select(.claimed == true)] | length) * 2 > ($v | length)),
           votes: [$v[].verdict]}]}' "$@"
