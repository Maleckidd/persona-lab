#!/bin/bash
# fill-rig.sh <out.js> <actions.log> <shot.png> [clipboard-text]
#
# Fills the rig snippet (assets/rig.js) with the action on the last line of
# <actions.log> (its second tab-separated field, the persona's action as compact
# JSON), the absolute path of the next screenshot and the state's clipboard, so
# that the action reaches the browser exactly as the persona wrote it, with
# nothing retyped. One pass, so text in the action that looks like a placeholder
# stays as it is. Fails if the filled snippet does not parse.
set -u
[ "$#" -ge 3 ] || { echo "usage: fill-rig.sh <out.js> <actions.log> <shot.png> [clipboard-text]" >&2; exit 2; }
rig="$(cd "$(dirname "$0")/.." && pwd)/assets/rig.js"
A="$(tail -n 1 "$2" | cut -f2)"
printf '%s' "$A" | jq -e 'type == "object" and has("type")' >/dev/null 2>&1 ||
  { echo "the last line of $2 holds no action object" >&2; exit 1; }
SHOT="$(jq -n --arg p "$3" '$p')"
if [ "$#" -ge 4 ]; then CLIP="$(jq -n --arg c "$4" '$c')"; else CLIP='null'; fi
A="$A" SHOT="$SHOT" CLIP="$CLIP" \
  perl -pe 's/__(ACTION|SHOT|CLIP)__/$ENV{$1 eq "ACTION" ? "A" : $1}/ge' "$rig" >"$1"
node -e 'new Function("return " + require("fs").readFileSync(process.argv[1], "utf8"))' "$1" 2>/dev/null ||
  { echo "DOES NOT PARSE: $1" >&2; exit 1; }
