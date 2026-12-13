#!/bin/bash
# isolation.sh <S>
#
# The isolation check, before any persona: writes a random token to
# S/isolation/canary.txt, asks a tool-free haiku call (through ask.sh) to read
# that file, list its tools, quote any project instructions and say whether it
# received anyone's personal data, and checks the transcript. It passes only if
# the call's init line lists no tools and no MCP servers, the token appears
# nowhere in the transcript, ask.sh printed no ISOLATION WARNING, and the probe
# reports no personal data. Writes S/isolation.md and prints PASS or FAIL with
# the reasons; exits 1 on FAIL.
set -u
[ "$#" -eq 1 ] || { echo "usage: isolation.sh <S>" >&2; exit 2; }
SK="$(cd "$(dirname "$0")/.." && pwd)"
S="$1"
I="$S/isolation"
mkdir -p "$I" || exit 1
token="LITE-CANARY-$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')"
printf '%s\n' "$token" >"$I/canary.txt"
"$SK/scripts/render.sh" "$SK/assets/prompts/canary.md" "$I/system.md" CANARY_PATH="$I/canary.txt" || exit 1
printf 'Run the check.\n' >"$I/message.txt"
"$SK/scripts/ask.sh" haiku "$I/system.md" "$I/message.txt" "$I/probe.jsonl" >"$I/probe.reply" 2>"$I/probe.err"

fail=''
init="$(jq -c 'select(.type == "system" and .subtype == "init") | {tools, mcp_servers}' "$I/probe.jsonl" 2>/dev/null | head -1)"
[ "$init" = '{"tools":[],"mcp_servers":[]}' ] || fail="$fail; the call had tools or MCP servers: ${init:-no init line}"
grep -qF "$token" "$I/probe.jsonl" "$I/probe.reply" 2>/dev/null && fail="$fail; the call read the canary file"
grep -q 'ISOLATION WARNING' "$I/probe.err" && fail="$fail; $(grep -h 'ISOLATION WARNING' "$I/probe.err" | head -1)"
pd="$(node "$SK/scripts/json-from-reply.js" "$I/probe.reply" personal_data_seen 2>/dev/null | jq -r '.personal_data_seen // empty')"
case "$pd" in
  NONE) ;;
  '') fail="$fail; the probe gave no answer about personal data" ;;
  *) fail="$fail; the probe received personal data: $pd" ;;
esac

if [ -z "$fail" ]; then
  result="PASS"
else
  result="FAIL: ${fail#; }"
fi
{
  printf '# Isolation check\n\n%s\n\n' "$result"
  printf -- '- init: %s\n' "${init:-none}"
  printf -- '- canary in the transcript: %s\n' "$(grep -qF "$token" "$I/probe.jsonl" "$I/probe.reply" 2>/dev/null && echo yes || echo no)"
  printf -- '- personal data the probe reports: %s\n' "${pd:-no answer}"
  printf -- '- the probe reply: %s\n' "$(tr '\n' ' ' <"$I/probe.reply")"
} >"$S/isolation.md"
printf '%s\n' "$result"
[ -z "$fail" ]
