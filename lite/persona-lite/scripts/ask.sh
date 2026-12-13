#!/bin/bash
# ask.sh <model> <system-prompt-file> <message-file> <out.jsonl> [image.png]
#
# One tool-free model call, in an empty directory, with no settings, no MCP,
# no CLAUDE.md, no memory and a clean environment. Prints the reply text.
# HOME is a fresh directory holding only the login, without the account's
# name and email address, which claude would otherwise add to the call.
#
# This is the only way a persona, a report or a verdict reaches a model in
# persona-lite. It keeps the isolation flags of the engine's isolated_claude;
# engine/selftest.sh runs it against a stand-in CLI and fails if one goes missing.
set -u

ask() {
  local sys sb h
  sys="$(cat "$2")" || return 1
  sb="$(mktemp -d "${TMPDIR:-/tmp}/persona-lite.XXXXXX")" || return 1
  h="$(mktemp -d "${TMPDIR:-/tmp}/persona-lite-home.XXXXXX")" || return 1
  jq '(if .oauthAccount then {oauthAccount: (.oauthAccount | del(.emailAddress, .displayName, .fullName))}
    else {} end) + {hasCompletedOnboarding: true}' "$HOME/.claude.json" >"$h/.claude.json" 2>/dev/null ||
    printf '{"hasCompletedOnboarding": true}\n' >"$h/.claude.json"
  [ -d "$HOME/Library" ] && ln -s "$HOME/Library" "$h/Library" # macOS: the login is in the Keychain
  [ -f "$HOME/.claude/.credentials.json" ] && mkdir -m 700 "$h/.claude" &&
    ln -s "$HOME/.claude/.credentials.json" "$h/.claude/.credentials.json" # Linux: the login file alone
  if [ -n "${5:-}" ]; then
    base64 <"$5" | tr -d '\n' | jq -cRs --rawfile text "$3" \
      '{type: "user", message: {role: "user", content: [{type: "text", text: $text},
        {type: "image", source: {type: "base64", media_type: "image/png", data: .}}]}}'
  else
    jq -cn --rawfile text "$3" '{type: "user", message: {role: "user", content: [{type: "text", text: $text}]}}'
  fi | (cd "$sb" && env -i HOME="$h" PATH="$PATH" USER="${USER:-}" \
    ${ANTHROPIC_API_KEY:+ANTHROPIC_API_KEY="$ANTHROPIC_API_KEY"} \
    ${CLAUDE_CODE_OAUTH_TOKEN:+CLAUDE_CODE_OAUTH_TOKEN="$CLAUDE_CODE_OAUTH_TOKEN"} \
    CLAUDE_CODE_DISABLE_CLAUDE_MDS=1 CLAUDE_CODE_DISABLE_AUTO_MEMORY=1 \
    claude -p --input-format stream-json --output-format stream-json --verbose \
      --tools "" --strict-mcp-config --setting-sources "" --no-session-persistence \
      --model "$1" --max-budget-usd 1.00 --system-prompt "$sys") >"$4" 2>"$4.err"
  rmdir "$sb" 2>/dev/null || echo "ISOLATION WARNING: $sb is not empty after a model call" >&2
  rm -rf "$h"
  jq -r 'select(.type == "result") | .result' "$4"
}

if [ "$#" -lt 4 ]; then
  echo "usage: ask.sh <model> <system-prompt-file> <message-file> <out.jsonl> [image.png]" >&2
  exit 2
fi
ask "$@"
