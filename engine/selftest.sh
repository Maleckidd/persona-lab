#!/bin/bash
# Self-test of the engine's own logic. No device, no model, no app: only the
# parts that decide something by themselves — rig incidents, the outcome
# verdict, expectation patterns, the evidence rule, the findings ledger, the
# session comparison, the need funnel and the seeded-defect score (with a
# stand-in for the CLI), the device profile's save and restore and the Android
# preflight (with a stand-in for adb), the driver contract (every lib/driver-*.sh defines every
# function lib/device.sh lists, PLATFORM picks one, and nothing outside the
# Android driver talks to adb), the prompts' platform words (the Android
# prompts byte for byte as they were), the web driver against a stand-in
# Node driver and curl, and whole persona runs end to end against a stand-in
# device (Android and web) and model. When node is on PATH it also runs the
# web driver's Node unit tests, and with engine/web/node_modules/playwright
# installed its real-browser tests (SELFTEST_SKIP_BROWSER=1 skips those).
#
#   bash engine/selftest.sh
#
# Exit 0 = every check passed. Run it after any change to engine/lib.
set -uo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib/common.sh
source "$DIR/lib/common.sh"

T="$(mktemp -d "${TMPDIR:-/tmp}/persona-selftest.XXXXXX")"
# A stand-in web driver a failed check left running is stopped on the way out.
trap '[ ! -f "$T/web/node-pids" ] || while read -r p; do kill "$p" 2>/dev/null; done <"$T/web/node-pids"
  [ -n "$T" ] && [ -d "$T" ] && rm -rf "$T"' EXIT

# What load_config would have set.
CONFIG_DIR="$T"
HISTORY_DIR="$T/history"
RUNS_DIR="$T/runs"
APP_NAME="Selftest"
PLATFORM=android
SYNTHESIS_LANG=en
STALL_SECONDS=180
POST_STALL_SECONDS=180
RESET_ALLOW_SECONDS=600
CLOSE_ALLOW_SECONDS=600
TYPE_CALL_SECONDS=5
TYPE_SLOW_MIN_CALLS=10
JUDGE_OUTCOME=1
MODEL_SCORER=stub
MAX_BUDGET_SYNTHESIS=1
MAX_BUDGET_PER_CALL=1
EVIDENCE_SECTIONS="Problemy|Problems|Życzenia|Wishes"
CLAUDE_AUTH_FLAGS=""
mkdir -p "$HISTORY_DIR" "$RUNS_DIR"
# The platform's words in the prompts (T_APP_KIND, T_BACK_NOTE, …), which
# load_config exports last.
WEB_VIEWPORT=""
! declare -F platform_terms >/dev/null || platform_terms

# shellcheck source=lib/report.sh
source "$DIR/lib/report.sh"
# shellcheck source=lib/verify.sh
source "$DIR/lib/verify.sh"
# shellcheck source=lib/funnel.sh
source "$DIR/lib/funnel.sh"
# shellcheck source=lib/ledger.sh
source "$DIR/lib/ledger.sh"
# shellcheck source=lib/calibration.sh
source "$DIR/lib/calibration.sh"
# shellcheck source=lib/compare.sh
source "$DIR/lib/compare.sh"
# shellcheck source=lib/persona-loop.sh
source "$DIR/lib/persona-loop.sh"

PASS=0
FAIL=0
# check <name> <actual> <expected>
check() {
  if [ "$2" = "$3" ]; then
    PASS=$((PASS + 1))
  else
    FAIL=$((FAIL + 1))
    printf 'FAIL  %s\n      expected: %s\n      actual:   %s\n' "$1" "$3" "$2"
  fi
}
TAB="$(printf '\t')"
row() {
  local IFS="$TAB"
  printf '%s\n' "$*"
}

# --- a model call's answer -----------------------------------------------------------
#
# A hit usage limit comes back from the CLI as a "success" result with
# is_error true and the message as its text; it once became a synthesis.md.
printf '%s\n' '{"type":"system"}' '{"type":"result","is_error":false,"result":"the answer"}' >"$T/ok.jsonl"
printf '%s\n' '{"type":"system"}' '{"type":"result","subtype":"success","is_error":true,"api_error_status":429,"result":"You have hit your limit"}' >"$T/err.jsonl"
printf '%s\n' '{"type":"result","is_error":false,"result":"the answer"}' >"$T/ok.json"
printf '%s\n' '{"type":"result","is_error":true,"result":"You have hit your limit"}' >"$T/err.json"
check "model answer: a stream-json result is its text, an error result is nothing and a warning" \
  "$(result_text "$T/ok.jsonl" 2>/dev/null)|$(result_text "$T/err.jsonl" 2>/dev/null)|$(result_text "$T/err.jsonl" 2>&1 >/dev/null | grep -c 'a model call failed: You have hit your limit')" \
  "the answer||1"
check "model answer: the same for a json result" \
  "$(json_result "$T/ok.json" 2>/dev/null)|$(json_result "$T/err.json" 2>/dev/null)|$(json_result "$T/err.json" 2>&1 >/dev/null | grep -c 'a model call failed')" \
  "the answer||1"

# --- rig incidents ---------------------------------------------------------------

mkdir -p "$T/run/steps"
{
  row reset 1000 0 120 600      # a normal setup
  row shot-001 1120 9 1 0
  row shot-002 1130 400 2 0     # the host slept while the model was thinking
  row shot-003 1540 8 1 0       # starts right after: suspect
  row shot-004 1800 8 250 200   # 100 words typed: slow, and allowed to be
  row shot-005 2060 8 250 0     # the same time with nothing to type: a stall
  row shot-006 2500 8 1 0
} >"$T/run/steps/timing.tsv"
check "taint: a slow turn and a hung action, typing excused" \
  "$(run_taint "$T/run" | jq -c '[.[] | [.at, .seconds, (.suspect_steps | join(" "))]]')" \
  '[["shot-002",400,"shot-002 shot-003"],["shot-005",258,"shot-005 shot-006"]]'

{
  row reset 1000 0 4000 600     # the host slept through the reset
  row shot-001 5000 9 1 0
  row shot-002 5100 9 1 0
  row shot-003 5400 9 1 0
} >"$T/run/steps/timing.tsv"
check "taint: a stall during the setup makes the first turns suspect" \
  "$(run_taint "$T/run" | jq -c '.[0] | [.at, (.suspect_steps | join(" "))]')" \
  '["reset","reset shot-001 shot-002"]'

mkdir -p "$T/legacy"
{
  row shot-001 23:50:00 '{}' x
  row shot-002 23:50:10 '{}' x
  row shot-003 00:40:10 '{}' x   # across midnight, 50 minutes later
  row shot-004 00:40:20 '{}' x
} >"$T/legacy/actions.log"
check "taint: runs recorded before timing.tsv, across midnight" \
  "$(run_taint "$T/legacy" | jq -c '.[0] | [.at, .seconds, (.suspect_steps | join(" "))]')" \
  '["shot-003",3000,"shot-003 shot-004"]'

mkdir -p "$T/clean/steps"
row shot-001 1000 9 1 0 >"$T/clean/steps/timing.tsv"
check "taint: a clean run has none" "$(run_taint "$T/clean")" '[]'

# Typing: one device call per word and one per line break, as type_text makes
# them. Counted on spaces alone, "starter\n- 50" was one word and a recipe of
# eleven lines got the allowance of a sentence.
check "typing: device calls are words plus line breaks" \
  "$(type_calls "one two") $(type_calls "$(printf '# Dough\n- 400 g flour\n\n- 10 g salt')") $(type_calls "")" "2 13 0"

{
  row reset 1000 0 120 600
  row shot-001 1120 9 283 305 61   # 51 words on 11 lines at 4.6 s a call: slow, and whole
  row shot-002 1420 7 233 200 40   # 5.8 s a call: this is where letters went missing
  row shot-003 1660 6 30 15 3      # three words in 30 s: too few calls to judge a rate
  row shot-004 1700 8 500 200 40   # typing that hung: a stall, not slow typing
  row shot-005 2210 8 1 0 0
  row close 2220 0 250 600
} >"$T/run/steps/timing.tsv"
check "taint: typing slower than the rate the rig can keep is its own incident" \
  "$(run_taint "$T/run" | jq -c '[.[] | [.kind, .at, .seconds, (.suspect_steps | join(" "))]]')" \
  '[["slow_typing","shot-002",233,"shot-002"],["stall","shot-004",508,"shot-004 shot-005"]]'

# The report, the end state and the judge come after the last turn. A host
# that sleeps there used to leave no trace: two hours, and a clean run.
{
  row reset 1000 0 120 600
  row shot-001 1120 9 1 0 0
  row close 1130 0 7644 600
} >"$T/run/steps/timing.tsv"
check "taint: a stall after the last turn is recorded" \
  "$(run_taint "$T/run" | jq -c '[.[] | [.kind, .at, .seconds, (.suspect_steps | join(" "))]]')" \
  '[["stall","close",7644,"close"]]'
check "taint: where and when the last stall of a run ended" "$(run_last_stall "$T/run")" "8774${TAB}7644"
check "taint: a run without a stall has no last one" "$(run_last_stall "$T/clean")" ""

# The next run starts on a rig that has just stalled. Its setup takes minutes,
# so no turn falls into the three minutes after the stall, and the run used to
# come out clean.
{
  row after 8774 7644
  row reset 8778 0 256 600
  row shot-001 9034 9 1 0 0
  row shot-002 9500 9 1 0 0
  row close 9600 0 250 600
} >"$T/run/steps/timing.tsv"
check "taint: a run that starts right after a stall is suspect as a whole" \
  "$(run_taint "$T/run" | jq -c '[.[] | [.kind, .at, .seconds, (.suspect_steps | join(" "))]]')" \
  '[["after_stall","reset",7644,"shot-001 shot-002"]]'
check "taint: the carried stall is not this run's own last stall" "$(run_last_stall "$T/run")" ""
check "taint: carried over within the window, not after it" \
  "$(carried_stall "8774${TAB}7644" 8778 | cut -f1) [$(carried_stall "8774${TAB}7644" 9000)] [$(carried_stall "" 9000)]" "after [] []"

# The synthesis is a model's reply, and a model sometimes says a sentence
# before it starts. That sentence went into the report and into the history.
printf 'I have everything I need. Writing the synthesis.\n\n# Synthesis\n\n## Summary\n# not a heading we cut at\n' >"$T/pre.md"
strip_preamble "$T/pre.md"
check "synthesis: the report starts at its first heading" "$(head -1 "$T/pre.md") $(wc -l <"$T/pre.md" | tr -d ' ')" "# Synthesis 4"
printf 'No heading at all.\nSecond line.\n' >"$T/pre.md"
strip_preamble "$T/pre.md"
check "synthesis: a reply without a heading is kept whole" "$(wc -l <"$T/pre.md" | tr -d ' ')" "2"

# --- the end state -----------------------------------------------------------------

printf '%s\n' '- Old cake' '' '## Item: Old cake' '    INGREDIENTS' '    1 egg' >"$T/before.md"
printf '%s\n' '- Hi Ann this is the cake' '- Old cake' '' '## Item: Hi Ann this is the cake' '    1 egg' '    kisses, mum' '' \
  '## Item: Old cake' '    INGREDIENTS' '    1 egg' >"$T/after.md"
state_new_lines "$T/before.md" "$T/after.md" >"$T/new.md"
check "state: only what the session added counts" "$(grep -c 'Old cake' "$T/new.md")" "0"
check "state: no first read means everything counts" "$(state_new_lines "$T/missing.md" "$T/after.md" | grep -c 'Old cake')" "2"

P='{"expect":[{"need":1,"label":"saved","matches":"cake"},{"need":2,"label":"own section","matches":"(?m)^\\s*INGREDIENTS\\s*$"},
  {"need":3,"label":"no private notes","lacks":"kisses"},{"need":1,"label":"both","matches":"egg","lacks":"advert"},{"need":1,"label":"broken","matches":"(("}]}'
check "expect: matches / lacks against the added lines, a broken pattern is null" \
  "$(check_expectations "$P" "$T/new.md" | jq -c '[.[] | .pass]')" \
  '[true,false,false,true,true,null]'

verdict() { outcome_verdict "$1" "$2" "$3" | jq -r '"\(.verified) \(.self_report)"'; }
check "verdict: done, but a pattern fails" "$(verdict '[{"pass":true},{"pass":false}]' '{"needs":[{"verdict":"met"}]}' done)" "partly overclaimed"
check "verdict: gave up although everything is there" "$(verdict '[]' '{"needs":[{"verdict":"met"},{"verdict":"met"}]}' give_up)" "met underclaimed"
check "verdict: done and nothing is there" "$(verdict '[]' '{"needs":[{"verdict":"not_met"}]}' done)" "not_met overclaimed"
check "verdict: done and confirmed" "$(verdict '[{"pass":true}]' '{"needs":[{"verdict":"met"},{"verdict":"unverifiable"}]}' done)" "met consistent"
check "verdict: done, incomplete, but nothing the person believes is missing" "$(verdict '[]' '{"needs":[{"verdict":"partly","claimed":true},{"verdict":"met","claimed":true}]}' done)" "partly consistent"
check "verdict: done, and the person says themselves that a need failed" "$(verdict '[]' '{"needs":[{"verdict":"not_met","claimed":false},{"verdict":"partly","claimed":true}]}' done)" "partly consistent"
check "verdict: done, and a need the person believes in is not there" "$(verdict '[]' '{"needs":[{"verdict":"not_met","claimed":true},{"verdict":"met","claimed":true}]}' done)" "partly overclaimed"
check "verdict: a failed pattern on a need the person disclaims" "$(verdict '[{"need":1,"pass":false}]' '{"needs":[{"verdict":"not_met","claimed":false}]}' done)" "not_met consistent"
check "verdict: a failed pattern on a need the person believes in" "$(verdict '[{"need":2,"pass":false}]' '{"needs":[{"verdict":"met","claimed":true},{"verdict":"partly","claimed":true}]}' done)" "partly overclaimed"
check "verdict: nothing was checked" "$(verdict '[]' 'null' done)" "none unknown"
check "verdict: nothing could be checked" "$(verdict '[]' '{"needs":[{"verdict":"unverifiable"}]}' done)" "unverifiable unknown"

# --- gestures ------------------------------------------------------------------------

LOW='{"avoids":["long_press"]}'
check "gestures: an avoided one is not offered" "$(persona_actions "$LOW" | grep -c long_press)" "0"
check "gestures: the rest still is" "$(persona_actions "$LOW" | grep -c '"swipe"')" "1"
check "gestures: nothing avoided, everything offered" "$(persona_actions '{}' | grep -c 'long_press\|"swipe"')" "2"
check "gestures: refused by the engine" "$(persona_avoids "$LOW" long_press && echo refused)" "refused"
check "gestures: tap can never be ruled out" "$(persona_avoids '{"avoids":["tap"]}' tap || echo allowed)" "allowed"

# --- the evidence rule ------------------------------------------------------------------

mkdir -p "$T/shots"
: >"$T/shots/shot-001.png"
printf '%s\n' '# R' '## Problemy' '- with proof [shot-001]' '- no proof' '- wrong proof [shot-009]' '## Uwagi końcowe' '- free text' >"$T/report.raw.md"
check_citations "$T/report.raw.md" "$T/shots" 1 >"$T/report.md"
check "evidence: uncited bullets are rejected, cited ones linked" \
  "$(sed -n '/^## Odrzucone/,$p' "$T/report.md" | grep -c '^- ') $(grep -c 'shots/shot-001.png' "$T/report.md")" "2 1"

# --- small plumbing ---------------------------------------------------------------------

check "extract_json: fenced output" "$(printf 'Sure:\n```json\n{"a": 1}\n```\n' | extract_json)" '{"a":1}'
printf 'x {{KNOWN}} {{UNKNOWN}}\n' >"$T/tpl.md"
check "render_template: unknown keys stay visible" "$(T_KNOWN=ok render_template "$T/tpl.md")" 'x ok {{UNKNOWN}}'

# --- the ledger ----------------------------------------------------------------------------

OLD="$T/runs/20000101-000000"   # before any verdict the owner gives below
NEW="$T/runs/29990101-000000"   # after it
mkdir -p "$OLD" "$NEW"
echo '{"version":"1.0","runs":[]}' >"$OLD/summary.json"
echo '{"version":"1.1","runs":[]}' >"$NEW/summary.json"
ledger() { jq -c '[.findings[] | [.id, .status, (.sightings | length)]]' "$HISTORY_DIR/findings.json"; }

cat >"$OLD/synthesis.md" <<'EOF'
### [NEW-1] No confirmation after saving — P2
### [NEW-12] Another one — P3
### [NEW-2] Bigger text
<!-- persona-lab-findings
[{"id": "NEW-1", "status": "reproduced", "kind": "problem", "title": "No confirmation after saving", "priority": "P2", "personas": ["a", "b"], "runs": 3, "where": ["x.tsx:1"]},
 {"id": "NEW-12", "status": "reproduced", "kind": "problem", "title": "Another | one", "priority": "P3"},
 {"id": "NEW-2", "status": "reproduced", "kind": "wish", "title": "Bigger text"}]
-->
EOF
found="$(extract_findings "$OLD/synthesis.md")"
check "ledger: the block is read and removed from the report" "$(jq length <<<"$found") $(grep -c 'persona-lab-findings' "$OLD/synthesis.md")" "3 0"
ledger_merge "$OLD" "$found" 2>/dev/null
check "ledger: new findings get ids" "$(ledger)" '[["F-001","open",1],["F-002","open",1],["F-003","open",1]]'
check "ledger: the report shows the ids, NEW-1 does not eat NEW-12" "$(tr '\n' ' ' <"$OLD/synthesis.md" | grep -o '\[[A-Z0-9-]*\]' | tr -d '\n')" "[F-001][F-002][F-003]"

printf 'garbage\n<!-- persona-lab-findings\n{not json}\n-->\n' >"$T/bad.md"
check "ledger: an unreadable block yields nothing" "$(extract_findings "$T/bad.md")" ""

(ledger_set F-001 fixed "commit abc") 2>/dev/null
(ledger_set F-002 fixed) 2>/dev/null
check "ledger: an unknown id is refused" "$( (ledger_set F-404 fixed) 2>/dev/null; echo $?)" "1"
check "ledger: an unknown status is refused" "$( (ledger_set F-001 done) 2>/dev/null; echo $?)" "1"

# The old session is synthesized again and calls its findings new again.
ledger_merge "$OLD" '[{"id":"NEW-1","status":"reproduced","kind":"problem","title":"no  confirmation after SAVING"},{"id":"NEW-2","status":"reproduced","kind":"wish","title":"Bigger text"}]' 2>/dev/null
check "ledger: a re-synthesis keeps ids and the owner's verdict, and drops what it no longer reports" \
  "$(ledger)" '[["F-001","fixed",1],["F-003","open",1]]'

# A later session: F-001 is back, F-003 was exercised and did not happen.
(ledger_set F-003 fixed) 2>/dev/null
ledger_merge "$NEW" '[{"id":"F-001","status":"reproduced"},{"id":"F-003","status":"not_reproduced"},{"id":"F-777","status":"not_reproduced"},{"id":"NEW-1","status":"reproduced","kind":"problem","title":"Fresh"}]' 2>/dev/null
check "ledger: fixed + reproduced = regressed, fixed + not reproduced = verified" \
  "$(ledger)" '[["F-001","regressed",2],["F-003","verified",2],["F-004","open",1]]'
ledger_merge "$NEW" '[{"id":"F-001","status":"not_exercised"}]' 2>/dev/null
check "ledger: merging that session again takes its verdicts back" "$(ledger)" '[["F-001","fixed",1],["F-003","fixed",1]]'
check "ledger: rendered for people" "$(grep -c '^| F-' "$HISTORY_DIR/findings.md")" "2"
check "ledger: listed for the synthesis" "$(ledger_for_prompt | head -1)" "- F-001 [fixed, problem, P2] No confirmation after saving — x.tsx:1"

# --- comparing sessions ----------------------------------------------------------------------

mkdir -p "$OLD/p1/run-1" "$NEW/p1/run-1"
echo '{"id":"p1","run":1,"steps":12,"outcome":"done","verified":"partly","self_report":"overclaimed","taint":[],"tainted":false}' >"$OLD/p1/run-1/summary.json"
echo '{"id":"p1","run":1,"steps":9,"outcome":"done","verified":"met","self_report":"consistent","taint":[{"kind":"stall"}],"tainted":true}' >"$NEW/p1/run-1/summary.json"
echo '[{"id":"F-001","status":"reproduced"},{"id":"F-003","status":"reproduced"}]' >"$OLD/findings.json"
echo '[{"id":"F-001","status":"not_reproduced"},{"id":"F-003","status":"reproduced"}]' >"$NEW/findings.json"
cmp_out="$(compare_sessions "$OLD" "$NEW")"
check "compare: per persona, with the end-state verdict and the rig flag" \
  "$(printf '%s\n' "$cmp_out" | grep '^| `p1`')" '| `p1` | done/partly (12) | done/met (9) ⚠ |'
check "compare: what is gone, and whether the flow was exercised" \
  "$(printf '%s\n' "$cmp_out" | grep -c '^- F-001 .*B: `not_reproduced`')" "1"

# --- the funnel ------------------------------------------------------------------------------
#
# lib/funnel.sh on hand-made runs: where each need of each run got to (its
# stage) and where it was lost, counted from the step files' need_no, the
# judge's outcome.json, summary.json and the saved screen texts, with no model.
# FUNNEL_STAGES is '[]' (no flow stages configured) unless a check sets it.
F="$T/funnel"
FUNNEL_STAGES='[]'
FN1="Write a note"
FN2="Find the note again"
FN3="Share the note with a friend by e-mail and check that it arrives in one piece"
FNEEDS3="$(jq -cn --arg a "$FN1" --arg b "$FN2" --arg c "$FN3" '[$a, $b, $c]')"
FNEEDS2="$(jq -cn --arg a "$FN1" --arg b "$FN2" '[$a, $b]')"
FNEEDS1="$(jq -cn --arg a "$FN1" '[$a]')"
FSTAGES='[{"id":"list","label":"List","pattern":"My notes"},{"id":"editor","label":"Editor","pattern":"Title"},{"id":"saved","label":"Saved","pattern":"Saved"}]'
# frun <run-dir> <persona-id> <run> <outcome> <needs-json> [taint-json|-] — the
# run's persona.json and summary.json; '-' leaves taint out of summary.json.
frun() {
  mkdir -p "$1/steps" "$1/shots"
  jq -n --arg id "$2" --argjson needs "$5" \
    '{id: $id, name: "Test person", language: "en", start_state: "fresh", needs: $needs}' >"$1/persona.json"
  jq -n --arg id "$2" --argjson run "$3" --arg o "$4" --arg taint "${6:-[]}" \
    '{id: $id, name: "Test person", run: $run, start_state: "fresh", language: "en", steps: 0, outcome: $o,
      outcome_reason: "", cost_usd: 0, seconds: 0, rejected_findings: 0, verified: "none", self_report: "unknown"} +
     (if $taint == "-" then {} else ($taint | fromjson) as $t | {tainted: (($t | length) > 0 or $o == "error"), taint: $t} end)' \
    >"$1/summary.json"
}
# fstep <run-dir> <n> <need_no-json|-> [performed_ok: true|false] [surprise] —
# steps/shot-<n>.json as the loop writes it, and its screenshot; '-' leaves
# need_no out (a run recorded before the funnel).
fstep() {
  local sid
  sid="$(printf 'shot-%03d' "$2")"
  mkdir -p "$1/steps" "$1/shots"
  : >"$1/shots/$sid.png"
  jq -cn --arg no "$3" --argjson ok "${4:-true}" --arg s "${5:-}" \
    '{see: "a screen", expect: "something", do: "acting", surprise: $s, need: "a need"} +
     (if $no == "-" then {} else {need_no: ($no | fromjson)} end) +
     {action: {type: "tap", x: 1, y: 1}, performed: "tapped", performed_ok: $ok}' >"$1/steps/$sid.json"
}
# fsteps <run-dir> <need_no-json|->... — fstep for shot-001, shot-002, … in turn.
fsteps() {
  local d="$1" n=0 no
  shift
  for no in "$@"; do
    n=$((n + 1))
    fstep "$d" "$n" "$no"
  done
}
# fjudge <run-dir> <outcome> <verdict:claimed>... — outcome.json with the judge's
# needs in the persona's order, as outcome_verdict writes it.
fjudge() {
  local d="$1" o="$2"
  shift 2
  outcome_verdict '[]' "$(printf '%s\n' "$@" | jq -Rn '{needs: [inputs | split(":") |
    {need: "a need", verdict: .[0], claimed: (.[1] == "true"), evidence: "", note: ""}]}')" "$o" >"$d/outcome.json"
}
# fhints <run-dir> <n> [line]... — steps/shot-<n>.hints.txt; no lines is an empty file.
fhints() {
  local d="$1" n="$2"
  shift 2
  mkdir -p "$d/steps"
  if [ $# -gt 0 ]; then printf '%s\n' "$@"; fi >"$d/steps/$(printf 'shot-%03d' "$n").hints.txt"
}
# fneed <funnel-json> <need-no> <jq-filter> — one need of a run's funnel.json.
fneed() { jq -c --argjson k "$2" ".needs[\$k - 1] | $3" <<<"$1" 2>/dev/null; }
LOSS='[.at, .how, .rig, .rig_reason]'

# 1. The persona's need_no, as the loop stores it: an integer 0..N, or a
#    string of digits a model quoted; anything else is null, and the key is
#    always there. Nothing else in the step changes.
nn() { printf '%s\n' "$2" | normalize_need_no "$1" 2>/dev/null | jq -c '[has("need_no"), .need_no]' 2>/dev/null | tr '\n' ' '; }
check "funnel need_no: 1..N and 0 are kept, a quoted number becomes a number" \
  "$(nn 2 '{"need_no":1}')$(nn 2 '{"need_no":2}')$(nn 2 '{"need_no":0}')$(nn 2 '{"need_no":"2"}')$(nn 2 '{"need_no":"0"}')" \
  "[true,1] [true,2] [true,0] [true,2] [true,0] "
check "funnel need_no: out of range, negative, fractional, boolean, text and null are null" \
  "$(for v in 3 -1 1.5 '"x"' true false null '""' '"3"' '"-1"' '"1.5"' '" 1"' '[1]' '{"n":1}'; do nn 2 "{\"need_no\":$v}"; done)" \
  "$(for v in 1 2 3 4 5 6 7 8 9 10 11 12 13 14; do printf '[true,null] '; done)"
check "funnel need_no: a reply without it gets it, as null" "$(nn 2 '{"see":"x","action":{"type":"wait"}}')" "[true,null] "
check "funnel need_no: with no needs only 0 is a need number" "$(nn 0 '{"need_no":1}')$(nn 0 '{"need_no":0}')" "[true,null] [true,0] "
check "funnel need_no: every other field of the step is left as it was" \
  "$(printf '%s\n' '{"see":"a list","expect":"x","do":"y","surprise":"","need":"the first one","need_no":"1","action":{"type":"tap","x":3,"y":4}}' |
    normalize_need_no 2 2>/dev/null | jq -cS . 2>/dev/null)" \
  '{"action":{"type":"tap","x":3,"y":4},"do":"y","expect":"x","need":"the first one","need_no":1,"see":"a list","surprise":""}'

# The session most of the checks below read, and its runs:
#   p1/run-1  three needs, two segments of need 1, gives up inside the second
#   p1/run-2  done, no judge
#   p2/run-1  done; the judge confirms need 1 although the person disbelieves it
#   p3/run-1  hits the step limit on a stalled turn
#   p4/run-1  recorded before the funnel: no need_no, no screen texts
#   p5/run-1  skipped
S="$F/20260101-000000"

# 2. Two segments of one need, a switch and a need never started. The run
#    ended inside need 1's second segment, by giving up.
A="$S/p1/run-1"
frun "$A" p1 1 give_up "$FNEEDS3"
fstep "$A" 1 1
fstep "$A" 2 1 false
fstep "$A" 3 1 true "huh"
fstep "$A" 4 2
fstep "$A" 5 2
fstep "$A" 6 1
fstep "$A" 7 1
fjudge "$A" give_up not_met:false not_met:false not_met:true
fa="$(run_funnel "$A" 2>/dev/null)"
check "funnel run: the run's fields" \
  "$(jq -c '[.funnel, .id, .run, .outcome, .tracked, .judged, .unknown_steps, .browsing_steps, .flow, (.needs | map(.no))]' <<<"$fa" 2>/dev/null)" \
  '[1,"p1",1,"give_up",true,true,[],[],null,[1,2,3]]'
check "funnel run: a need's text, verdict and claim come from the persona and the judge" \
  "$(fneed "$fa" 1 '[.need, .verdict, .claimed, .flags]')" "[\"$FN1\",\"not_met\",false,[]]"
check "funnel run: a need worked on twice has two segments, its steps, failed actions and surprises" \
  "$(fneed "$fa" 1 '[.segments, .steps, .failed_actions, .surprises]')" \
  '[[{"from":"shot-001","to":"shot-003"},{"from":"shot-006","to":"shot-007"}],5,["shot-002"],["shot-003"]]'
check "funnel run: given up inside its last segment: started, lost there by giving up" \
  "$(fneed "$fa" 1 ".stage, (.loss | $LOSS)" | tr '\n' ' ')" '"started" ["shot-007","gave_up",false,null] '
check "funnel run: a need left for another one is lost where it was left, by a switch" \
  "$(fneed "$fa" 2 "[.segments, .steps, .stage], (.loss | $LOSS)" | tr '\n' ' ')" \
  '[[{"from":"shot-004","to":"shot-005"}],2,"started"] ["shot-005","switched",false,null] '
check "funnel run: a need never worked on is not_started, even when the judge calls it claimed" \
  "$(fneed "$fa" 3 "[.verdict, .claimed, .stage, .segments, .steps, .failed_actions, .surprises], (.loss | $LOSS)" | tr '\n' ' ')" \
  '["not_met",true,"not_started",[],0,[],[]] [null,"never_started",false,null] '

# 3. A need the person believes done but the app does not have, and one the
#    app has but the person disbelieves. A step with need_no 0 is browsing.
B="$S/p2/run-1"
frun "$B" p2 1 done "$FNEEDS2"
fsteps "$B" 0 1 1 2 2
fjudge "$B" done met:false not_met:true
fb="$(run_funnel "$B" 2>/dev/null)"
check "funnel run: need_no 0 is browsing, part of no need" \
  "$(jq -c '[.browsing_steps, .unknown_steps]' <<<"$fb" 2>/dev/null)|$(fneed "$fb" 1 '.segments')" \
  '[["shot-001"],[]]|[{"from":"shot-002","to":"shot-003"}]'
check "funnel run: met but not believed: confirmed, flagged underclaimed, nothing lost" \
  "$(fneed "$fb" 1 '[.stage, .verdict, .claimed, .flags, .loss]')" '["confirmed","met",false,["underclaimed"],null]'
check "funnel run: believed done but not_met: claimed, lost at its last step as believed_done" \
  "$(fneed "$fb" 2 "[.stage, .verdict, .claimed, .flags], (.loss | $LOSS)" | tr '\n' ' ')" \
  '["claimed","not_met",true,[]] ["shot-005","believed_done",false,null] '
fjudge "$B" done met:true unverifiable:true
fb="$(run_funnel "$B" 2>/dev/null)"
check "funnel run: met and believed: confirmed, no flag; believed but unverifiable: claimed, lost how unknown" \
  "$(fneed "$fb" 1 '[.stage, .flags, .loss]') $(fneed "$fb" 2 "[.stage, .verdict], (.loss | $LOSS)" | tr '\n' ' ')" \
  '["confirmed",[],null] ["claimed","unverifiable"] ["shot-005","unknown",false,null] '
fjudge "$B" done met:false partly:true
fb="$(run_funnel "$B" 2>/dev/null)"
check "funnel run: believed done but only partly there: claimed, believed_done, the verdict kept" \
  "$(fneed "$fb" 2 "[.stage, .verdict], (.loss | $LOSS)" | tr '\n' ' ')" '["claimed","partly"] ["shot-005","believed_done",false,null] '
: >"$B/video.webm"
: >"$B/video.mp4"

# Browsing at the very end (the final reply labelled 0) does not take the run
# out of the need it was working on.
X="$F/solo/browse-end/run-1"
frun "$X" x1 1 give_up "$FNEEDS1"
fsteps "$X" 1 1 1 0
fjudge "$X" give_up not_met:false
check "funnel run: a browsing step at the very end leaves the run inside the need's segment" \
  "$(fneed "$(run_funnel "$X" 2>/dev/null)" 1 "[.stage, .segments], (.loss | $LOSS)" | tr '\n' ' ')" \
  '["started",[{"from":"shot-001","to":"shot-003"}]] ["shot-003","gave_up",false,null] '

# 4. Rig incidents. A loss on a screenshot a stall made suspect, after a stall
#    the run started in, or by a technical error, is marked rig?.
RG="$S/p3/run-1"
frun "$RG" p3 1 limit "$FNEEDS1" '[{"kind":"stall","at":"shot-003","seconds":400,"suspect_steps":["shot-003"]}]'
fsteps "$RG" 1 1 1
fjudge "$RG" limit not_met:false
check "funnel rig: the step limit hit on a suspect screenshot is a rig incident" \
  "$(fneed "$(run_funnel "$RG" 2>/dev/null)" 1 "[.stage], (.loss | $LOSS)" | tr '\n' ' ')" '["started"] ["shot-003","limit",true,"stall"] '
FS="$F/solo"
for c in rig-early rig-typing rig-after rig-error rig-fallback; do
  frun "$FS/$c/run-1" r1 1 limit "$FNEEDS1"
  fsteps "$FS/$c/run-1" 1 1 1
  fjudge "$FS/$c/run-1" limit not_met:false
done
frun "$FS/rig-early/run-1" r1 1 limit "$FNEEDS1" '[{"kind":"stall","at":"shot-001","seconds":400,"suspect_steps":["shot-001"]}]'
check "funnel rig: a stall on another screenshot does not touch the loss" \
  "$(fneed "$(run_funnel "$FS/rig-early/run-1" 2>/dev/null)" 1 ".loss | $LOSS")" '["shot-003","limit",false,null]'
frun "$FS/rig-typing/run-1" r1 1 limit "$FNEEDS1" '[{"kind":"slow_typing","at":"shot-003","seconds":233,"suspect_steps":["shot-003"]}]'
check "funnel rig: the incident's kind is the reason, slow typing too" \
  "$(fneed "$(run_funnel "$FS/rig-typing/run-1" 2>/dev/null)" 1 ".loss | $LOSS")" '["shot-003","limit",true,"slow_typing"]'
frun "$FS/rig-after/run-1" r1 1 limit "$FNEEDS2" '[{"kind":"after_stall","at":"reset","seconds":7644,"suspect_steps":["shot-001","shot-002","shot-003"]}]'
fjudge "$FS/rig-after/run-1" limit not_met:false not_met:false
fr="$(run_funnel "$FS/rig-after/run-1" 2>/dev/null)"
check "funnel rig: a run that started right after a stall makes every loss rig?, a need never started too" \
  "$(fneed "$fr" 1 ".loss | $LOSS") $(fneed "$fr" 2 ".loss | $LOSS")" \
  '["shot-003","limit",true,"after_stall"] [null,"never_started",true,"after_stall"]'
frun "$FS/rig-error/run-1" r1 1 error "$FNEEDS1"
fjudge "$FS/rig-error/run-1" error not_met:false
check "funnel rig: a run that ended in a technical error inside the need's segment: lost by error, rig?" \
  "$(fneed "$(run_funnel "$FS/rig-error/run-1" 2>/dev/null)" 1 "[.stage], (.loss | $LOSS)" | tr '\n' ' ')" '["started"] ["shot-003","error",true,"error"] '
X="$FS/rig-error-all/run-1"
frun "$X" r1 1 error "$FNEEDS3"
fsteps "$X" 1 1 2
fjudge "$X" error not_met:false not_met:false not_met:false
fx="$(run_funnel "$X" 2>/dev/null)"
check "funnel rig: in a run a technical error ended, every loss is rig? by error, not only the one it broke into" \
  "$(fneed "$fx" 1 ".loss | $LOSS") $(fneed "$fx" 2 ".loss | $LOSS") $(fneed "$fx" 3 ".loss | $LOSS")" \
  '["shot-002","switched",true,"error"] ["shot-003","error",true,"error"] [null,"never_started",true,"error"]'
# An older summary.json without taint: recomputed from timing.tsv, as compare.sh does.
frun "$FS/rig-fallback/run-1" r1 1 limit "$FNEEDS1" -
{
  row reset 1000 0 120 600
  row shot-001 1120 9 1 0 0
  row shot-002 1130 9 1 0 0
  row shot-003 1140 400 1 0 0
} >"$FS/rig-fallback/run-1/steps/timing.tsv"
check "funnel rig: with no taint in summary.json it is recomputed from the run's timing" \
  "$(fneed "$(run_funnel "$FS/rig-fallback/run-1" 2>/dev/null)" 1 ".loss | $LOSS")" '["shot-003","limit",true,"stall"]'
# Slow typing inside a need's segment may have lost letters the judge then read:
# that need's loss is rig?, wherever it lies. A stall there does not count.
X="$FS/rig-typing-segment/run-1"
frun "$X" r1 1 give_up "$FNEEDS2" '[{"kind":"slow_typing","at":"shot-005","seconds":90,"suspect_steps":["shot-005"]}]'
fsteps "$X" 1 1 1 1 1 1 1 1 1 2 2 2 2 2 1 1 1 1 1 1 1 1 1 1
fjudge "$X" give_up not_met:false not_met:false
fx="$(run_funnel "$X" 2>/dev/null)"
check "funnel rig: slow typing inside a need's segment makes its loss rig?, not another need's" \
  "$(fneed "$fx" 1 "[.segments], (.loss | $LOSS)" | tr '\n' ' ')$(fneed "$fx" 2 "[.segments], (.loss | $LOSS)" | tr '\n' ' ')" \
  '[[{"from":"shot-001","to":"shot-009"},{"from":"shot-015","to":"shot-024"}]] ["shot-024","gave_up",true,"slow_typing"] [[{"from":"shot-010","to":"shot-014"}]] ["shot-014","switched",false,null] '
frun "$X" r1 1 give_up "$FNEEDS2" '[{"kind":"stall","at":"shot-005","seconds":400,"suspect_steps":["shot-005","shot-006"]}]'
check "funnel rig: a stall inside a need's segment counts only at the loss" \
  "$(fneed "$(run_funnel "$X" 2>/dev/null)" 1 ".loss | $LOSS")" '["shot-024","gave_up",false,null]'

# 5. A need_no that is missing or wrong is an unknown step: listed, part of no
#    need, and it does not split a segment. run_funnel validates the raw value
#    again (7 is out of range for two needs, "2" is a quoted 2).
X="$FS/bad-no/run-1"
frun "$X" x1 1 give_up "$FNEEDS2"
fsteps "$X" 1 null 1 7 1
fjudge "$X" give_up not_met:false not_met:false
fx="$(run_funnel "$X" 2>/dev/null)"
check "funnel unknown steps: listed, not counted, and they do not split a segment" \
  "$(jq -c '[.tracked, .unknown_steps]' <<<"$fx" 2>/dev/null) $(fneed "$fx" 1 '[.segments, .steps, .stage]') $(fneed "$fx" 1 '.loss.how')" \
  '[true,["shot-002","shot-004"]] [[{"from":"shot-001","to":"shot-005"}],3,"started"] "gave_up"'
X="$FS/mixed-no/run-1"
frun "$X" x1 1 give_up "$FNEEDS2"
fsteps "$X" - '"2"' 1
fjudge "$X" give_up not_met:false not_met:false
fx="$(run_funnel "$X" 2>/dev/null)"
check "funnel unknown steps: a step without the key in a tracked run is unknown, a quoted number counts" \
  "$(jq -c '[.tracked, .unknown_steps]' <<<"$fx" 2>/dev/null) $(fneed "$fx" 2 '[.segments, .stage, .loss.how]') $(fneed "$fx" 1 '[.segments, .loss.how]')" \
  '[true,["shot-001"]] [[{"from":"shot-002","to":"shot-002"}],"started","switched"] [[{"from":"shot-003","to":"shot-003"}],"gave_up"]'
X="$FS/all-null/run-1"
frun "$X" x1 1 give_up "$FNEEDS2"
fsteps "$X" null null
fjudge "$X" give_up not_met:true partly:true
fx="$(run_funnel "$X" 2>/dev/null)"
check "funnel unknown steps: a run where every need_no is null is still tracked, and every need not_started" \
  "$(jq -c '[.tracked, .unknown_steps, [.needs[] | .stage, .loss.how, .loss.at]]' <<<"$fx" 2>/dev/null)" \
  '[true,["shot-001","shot-002"],["not_started","never_started",null,"not_started","never_started",null]]'

# 6. A run recorded before the funnel: no need_no anywhere, no screen texts.
#    Its segments are unknown, so only the judge says anything; a need the
#    judge did not cover is unknown.
L4="$S/p4/run-1"
frun "$L4" p4 1 done "$FNEEDS3" -
fsteps "$L4" - - - -
fjudge "$L4" done met:true not_met:true
printf 'shot-%03d\t10:00:%02d\t{}\tx\n' 1 0 2 10 3 20 4 30 >"$L4/actions.log"
fl="$(run_funnel "$L4" 2>/dev/null)"
check "funnel legacy: not tracked, but judged" "$(jq -c '[.tracked, .judged]' <<<"$fl" 2>/dev/null)" '[false,true]'
check "funnel legacy: met is confirmed, believed but not_met is claimed and lost at an unknown screenshot" \
  "$(fneed "$fl" 1 '[.stage, .loss]') $(fneed "$fl" 2 "[.stage], (.loss | $LOSS)" | tr '\n' ' ')" \
  '["confirmed",null] ["claimed"] [null,"believed_done",false,null] '
check "funnel legacy: a need the judge left out is unknown, lost how unknown" \
  "$(fneed "$fl" 3 "[.verdict, .claimed, .stage], (.loss | $LOSS)" | tr '\n' ' ')" '[null,null,"unknown"] [null,"unknown",false,null] '
check "funnel legacy: segments, steps, failed actions and surprises are unknown (null), not empty" \
  "$(jq -c '[.needs[] | [.segments, .steps, .failed_actions, .surprises]] | unique' <<<"$fl" 2>/dev/null)" '[[null,null,null,null]]'
check "funnel legacy: the flow is unknown when stages are configured, null when not" \
  "$( (FUNNEL_STAGES="$FSTAGES"; run_funnel "$L4" 2>/dev/null) | jq -c .flow 2>/dev/null) $(jq -c .flow <<<"$fl" 2>/dev/null)" '"unknown" null'

# 7. Done, still inside the need's segment, and nobody judged it: whether the
#    person believed it is not known. With the judge saying they did not: gave up.
D="$S/p1/run-2"
frun "$D" p1 2 done "$FNEEDS3"
fsteps "$D" 1 1
: >"$D/video.webm"
fd="$(run_funnel "$D" 2>/dev/null)"
check "funnel done: no judge, ended in the segment: not judged, started, lost how unknown" \
  "$(jq -c .judged <<<"$fd" 2>/dev/null) $(fneed "$fd" 1 "[.verdict, .claimed, .stage], (.loss | $LOSS)" | tr '\n' ' ')" \
  'false [null,null,"started"] ["shot-002","unknown",false,null] '
X="$FS/done-judged/run-1"
frun "$X" x1 1 done "$FNEEDS1"
fsteps "$X" 1 1
fjudge "$X" done not_met:false
check "funnel done: the judge says the person did not believe it: gave up" \
  "$(fneed "$(run_funnel "$X" 2>/dev/null)" 1 '[.stage, .loss.how]')" '["started","gave_up"]'
X="$FS/done-empty/run-1"
frun "$X" x1 1 done "$FNEEDS1"
fsteps "$X" 1 1
outcome_verdict '[]' null done >"$X/outcome.json"
check "funnel done: an outcome.json without the judge's needs is not judged" \
  "$(run_funnel "$X" 2>/dev/null | jq -c '[.judged, .needs[0].loss.how]' 2>/dev/null)" '[false,"unknown"]'

# Where the needs' texts come from when the run has no persona.json: the
# session's personas.json, else the judge's needs, else none.
X="$F/20260103-000000"
frun "$X/q1/run-1" q1 1 give_up "$FNEEDS1"
rm -f "$X/q1/run-1/persona.json"
fsteps "$X/q1/run-1" 1
jq -n --argjson n "$FNEEDS2" '{personas: [{id: "q0", needs: ["no"]}, {id: "q1", needs: $n}]}' >"$X/personas.json"
check "funnel needs: from the session's personas.json, by the run's persona id" \
  "$(run_funnel "$X/q1/run-1" 2>/dev/null | jq -c '[.needs[].need]' 2>/dev/null)" "$FNEEDS2"
rm -f "$X/personas.json"
jq -n --arg a "$FN2" '{verified: "not_met", self_report: "consistent", needs: [{need: $a, verdict: "not_met", claimed: false}]}' >"$X/q1/run-1/outcome.json"
check "funnel needs: else from the judge's needs" \
  "$(run_funnel "$X/q1/run-1" 2>/dev/null | jq -c '[.needs[].need]' 2>/dev/null)" "[\"$FN2\"]"
rm -f "$X/q1/run-1/outcome.json"
check "funnel needs: else none, and still a funnel.json" \
  "$(run_funnel "$X/q1/run-1" 2>/dev/null | jq -c '[.funnel, .needs]' 2>/dev/null)" '[1,[]]'

# 8. Flow stages from the app's config: a stage is reached at the first
#    screenshot with a screen-text line its pattern matches, case-insensitive,
#    line by line. The furthest stage is the last one in the list that was reached.
X="$FS/flow/run-1"
frun "$X" x1 1 give_up "$FNEEDS1"
fsteps "$X" 1 1 1
fhints "$X" 1 '- "My notes" @ [10,20 - 200,60]'
fhints "$X" 2 'A browser message box is open (it is not on the screenshot): "Discard?".' '- "Title" @ [10,80 - 200,120]'
fhints "$X" 3 '- "Other" @ [10,80 - 200,120]' '- "Title" @ [10,80 - 200,120]'
ff() { (FUNNEL_STAGES="$1"; run_funnel "$2" 2>/dev/null) | jq -c '[(.flow.stages // [])[] | [.id, .label, .at]], .flow.furthest' 2>/dev/null | tr '\n' ' '; }
check "funnel flow: each stage at its first matching screenshot, the furthest reached" \
  "$(ff "$FSTAGES" "$X")" '[["list","List","shot-001"],["editor","Editor","shot-002"],["saved","Saved",null]] "editor" '
fhints "$X" 1 '- "my NOTES" @ [10,20 - 200,60]'
check "funnel flow: patterns match whatever the case" "$(ff "$FSTAGES" "$X")" \
  '[["list","List","shot-001"],["editor","Editor","shot-002"],["saved","Saved",null]] "editor" '
check "funnel flow: a pattern is matched against each line, so ^ anchors a line" \
  "$(ff '[{"id":"editor","label":"Editor","pattern":"^- \"Title\""},{"id":"box","label":"Box","pattern":"^- .*Discard"}]' "$X")" \
  '[["editor","Editor","shot-002"],["box","Box",null]] "editor" '
X="$FS/flow-skip/run-1"
frun "$X" x1 1 give_up "$FNEEDS1"
fsteps "$X" 1
fhints "$X" 1 '- "Other" @ [1,1 - 2,2]'
fhints "$X" 2 '- "Saved" @ [1,1 - 2,2]'
check "funnel flow: the screen texts of a turn with no valid reply count, and a later stage is the furthest on its own" \
  "$(ff "$FSTAGES" "$X")" '[["list","List",null],["editor","Editor",null],["saved","Saved","shot-002"]] "saved" '
X="$FS/flow-empty/run-1"
frun "$X" x1 1 give_up "$FNEEDS1"
fsteps "$X" 1 1
fhints "$X" 1
fhints "$X" 2
check "funnel flow: empty screen-text files are a run that reached no stage, not an unknown one" \
  "$(ff "$FSTAGES" "$X")" '[["list","List",null],["editor","Editor",null],["saved","Saved",null]] null '
check "funnel flow: no stages configured, or FUNNEL_STAGES unset, is no flow" \
  "$( (FUNNEL_STAGES='[]'; run_funnel "$X" 2>/dev/null) | jq -c .flow 2>/dev/null) $( (unset FUNNEL_STAGES; run_funnel "$X" 2>/dev/null) | jq -c .flow 2>/dev/null)" "null null"
# A long run's screen texts can run to megabytes: far more than one command
# argument may hold (128 KiB on Linux, 1 MiB for all of them on macOS).
X="$FS/flow-big/run-1"
frun "$X" x1 1 give_up "$FNEEDS1"
for n in $(seq 1 40); do
  fstep "$X" "$n" 1
  perl -e 'printf qq(- "%s" @ [1,1 - 2,2]\n), "x" x 240 for 1 .. 120' >"$X/steps/$(printf 'shot-%03d' "$n").hints.txt"
done
printf '%s\n' '- "Saved" @ [1,1 - 2,2]' >>"$X/steps/shot-030.hints.txt"
check "funnel flow: screen texts over 1 MiB still give a funnel.json, with its flow" \
  "$([ "$(cat "$X"/steps/shot-*.hints.txt | wc -c)" -gt 1048576 ] && echo big) $( (FUNNEL_STAGES="$FSTAGES"; write_run_funnel "$X") 2>&1 | grep -c WARNING) $(jq -c '[.flow.furthest, .flow.stages[2].at, .needs[0].segments]' "$X/funnel.json" 2>/dev/null)" \
  'big 0 ["saved","shot-030",[{"from":"shot-001","to":"shot-040"}]]'

# 9. funnel_stages_load: the stages file in the config (or FUNNEL_STAGES_FILE).
#    A bad file ends the session before it starts, naming the bad entry.
mkdir -p "$F/cfg"
# fsl <stages-file-content|-> [snippet] — funnel_stages_load in a subshell with
# CONFIG_DIR=$F/cfg ('-': no file), then the snippet; stderr in $F/cfg-err.
fsl() {
  rm -f "$F/cfg/funnel-stages.json"
  [ "$1" = - ] || printf '%s\n' "$1" >"$F/cfg/funnel-stages.json"
  (
    CONFIG_DIR="$F/cfg"
    unset FUNNEL_STAGES FUNNEL_STAGES_FILE
    funnel_stages_load
    eval "${2:-echo survived}"
  ) 2>"$F/cfg-err"
}
check "funnel stages: no file is no stages" "$(fsl - 'echo "$? $FUNNEL_STAGES"')" "0 []"
check "funnel stages: a file is loaded in order, a missing label is the id" \
  "$(fsl '[{"id":"list","label":"List","pattern":"My notes"},{"id":"editor","pattern":"^- \"Title\""}]' 'jq -c "[.[] | [.id, .label, .pattern]]" <<<"$FUNNEL_STAGES"')" \
  '[["list","List","My notes"],["editor","editor","^- \"Title\""]]'
printf '%s\n' '[{"id":"other","pattern":"x"}]' >"$F/other-stages.json"
check "funnel stages: FUNNEL_STAGES_FILE points elsewhere" \
  "$( (CONFIG_DIR="$F/cfg"; FUNNEL_STAGES_FILE="$F/other-stages.json"; rm -f "$F/cfg/funnel-stages.json"; funnel_stages_load; jq -c '[.[].id]' <<<"$FUNNEL_STAGES") 2>/dev/null)" '["other"]'
check "funnel stages: a pattern that is not a valid regex dies, naming the stage" \
  "[$(fsl '[{"id":"list","pattern":"My notes"},{"id":"broken","pattern":"(("}]')] $(grep -q 'broken' "$F/cfg-err" && echo named)" "[] named"
check "funnel stages: a duplicated id dies, naming it" \
  "[$(fsl '[{"id":"list","pattern":"a"},{"id":"list","pattern":"b"}]')] $(grep -q 'list' "$F/cfg-err" && echo named)" "[] named"
check "funnel stages: a stage without an id, or with an empty one, dies" \
  "[$(fsl '[{"label":"No id","pattern":"a"}]')$(fsl '[{"id":"","pattern":"a"}]')]" "[]"
check "funnel stages: a pattern that is not a string dies, naming the stage" \
  "[$(fsl '[{"id":"numeric","pattern":3}]')] $(grep -q 'numeric' "$F/cfg-err" && echo named)" "[] named"
check "funnel stages: a file that is not an array of objects dies" \
  "[$(fsl '{"id":"list","pattern":"a"}')$(fsl '["list"]')$(fsl 'not json')]" "[]"
check "funnel stages: an empty file, or one of only blanks, is no stages, and says so" \
  "$(fsl '' 'echo "$? $FUNNEL_STAGES"') $(grep -c 'is empty' "$F/cfg-err") $(fsl ' ' 'echo "$? $FUNNEL_STAGES"')" "0 [] 1 0 []"
check "funnel stages: with UI_HINTS=none a warning that no screen texts are saved for them" \
  "$( (UI_HINTS=none; fsl '[{"id":"list","pattern":"a"}]' 'jq length <<<"$FUNNEL_STAGES"')) $(grep -c 'WARNING.*UI_HINTS=none' "$F/cfg-err") $( (UI_HINTS=text; fsl '[{"id":"list","pattern":"a"}]' 'jq length <<<"$FUNNEL_STAGES"')) $(grep -c WARNING "$F/cfg-err")" \
  "1 1 1 0"

# 10. The session's funnel.md: every run's funnel.json rewritten, then counted.
frun "$S/p5/run-1" p5 1 skipped "$FNEEDS2"
echo '{"stale": true}' >"$L4/funnel.json"
# Screen texts on two runs, for the flow stages further down; with no stages
# configured they change nothing.
fhints "$A" 1 '- "My notes" @ [1,1 - 2,2]'
fhints "$A" 2 '- "Title" @ [1,1 - 2,2]'
for n in 3 4 5 6 7; do fhints "$A" "$n" '- "Other" @ [1,1 - 2,2]'; done
for n in 1 2 3; do fhints "$RG" "$n" '- "Other" @ [1,1 - 2,2]'; done
write_funnel "$S" 2>"$F/wf-err"
check "funnel session: write_funnel succeeds and logs nothing" "$? $(wc -c <"$F/wf-err" | tr -d ' ')" "0 0"
check "funnel session: every run but the skipped one has its funnel.json, an old one rewritten" \
  "$(ls "$S"/*/run-*/funnel.json 2>/dev/null | sed "s|^$S/||" | tr '\n' ' ')$(jq -c .funnel "$L4/funnel.json" 2>/dev/null)" \
  "p1/run-1/funnel.json p1/run-2/funnel.json p2/run-1/funnel.json p3/run-1/funnel.json p4/run-1/funnel.json 1"
check "funnel session: a run's funnel.json is what run_funnel prints" \
  "$([ -s "$A/funnel.json" ] && [ "$(jq -cS . "$A/funnel.json" 2>/dev/null)" = "$(run_funnel "$A" 2>/dev/null | jq -cS . 2>/dev/null)" ] && echo same)" "same"
FM="$S/funnel.md"
fmd="$(session_funnel "$S" 2>/dev/null)"
check "funnel session: session_funnel succeeds and is what write_funnel wrote" "$? $([ -s "$FM" ] && [ "$fmd" = "$(cat "$FM")" ] && echo same)" "0 same"
# fsec <file> <heading> — the lines under "## <heading>", up to the next one.
fsec() { awk -v h="## $2" '$0 == h { on = 1; next } /^## / { on = 0 } on' "$1" 2>/dev/null; }
# fstage <stage> — that stage's row in funnel.md, cells 2 to 4 without spaces: "1|2|3".
fstage() { grep -F "| \`$1\` |" "$FM" 2>/dev/null | head -n 1 | cut -d'|' -f3-5 | tr -d ' '; }
check "funnel.md: the title names the session" "$(head -n 1 "$FM" 2>/dev/null)" "# Funnel — 20260101-000000"
check "funnel.md: the sections, in order" \
  "$(grep '^## ' "$FM" 2>/dev/null | tr '\n' '|')" "## Needs by stage|## Losses|## Rig incidents (rig?)|## Underclaimed needs|"
check "funnel.md: the stage table, all six stages in order" \
  "$(fsec "$FM" 'Needs by stage' | grep '^| ' | sed -n 1p)|$(fsec "$FM" 'Needs by stage' | grep -o '^| `[a-z_]*`' | tr -d '|` ' | tr '\n' ' ')" \
  "| Stage | Personas | Runs | Needs | Verdicts at this stage ||not_started started claimed confirmed unknown skipped "
check "funnel.md: each need of each run once, personas first, then runs, then needs" \
  "$(for s in not_started started claimed confirmed unknown skipped; do printf '%s=%s ' "$s" "$(fstage "$s")"; done)" \
  "not_started=1|2|3 started=2|3|4 claimed=2|2|2 confirmed=2|2|2 unknown=1|1|1 skipped=1|1|— "
check "funnel.md: the verdicts at a stage are counted" \
  "$(grep -F '| `claimed` |' "$FM" 2>/dev/null | grep -c 'partly: 1') $(grep -F '| `claimed` |' "$FM" 2>/dev/null | grep -c 'not_met: 1') $(grep -F '| `confirmed` |' "$FM" 2>/dev/null | grep -c 'met: 2')" "1 1 1"
check "funnel.md: the app's losses, rig incidents apart" \
  "$(fsec "$FM" Losses | grep -c '^Losses of the app: 9 (2 of them `unknown`; rig incidents are counted separately below)\.$')" "1"
check "funnel.md: losses by how, only those that happened, in their order" \
  "$(fsec "$FM" Losses | grep -E '^\| `?[a-z_]+`? \| [0-9]+ \| [0-9]+ \| [0-9]+ \|$' | tr -d '`' | tr '\n' ' ')" \
  "| never_started | 1 | 2 | 3 | | switched | 1 | 1 | 1 | | gave_up | 1 | 1 | 1 | | believed_done | 2 | 2 | 2 | | unknown | 2 | 2 | 2 | "
check "funnel.md: the loss table's header" \
  "$(fsec "$FM" Losses | grep -c '^| Persona | Run | Need | How | At | Clip |$')" "1"
check "funnel.md: one row per loss, by run, in need order" \
  "$(fsec "$FM" Losses | sed -n 's/^| `\(p[0-9]\)` | \([0-9]*\) | \([0-9]*\)\. .*/\1 \2 \3/p' | tr '\n' ',')" \
  "p1 1 1,p1 1 2,p1 1 3,p1 2 1,p1 2 2,p1 2 3,p2 1 2,p4 1 2,p4 1 3,"
check "funnel.md: a loss row links its screenshot, and has no clip without a video" \
  "$(fsec "$FM" Losses | grep -cxF "| \`p1\` | 1 | 1. $FN1 | \`gave_up\` | [shot-007](p1/run-1/shots/shot-007.png) | — |")" "1"
check "funnel.md: a long need is cut at 60 characters; no screenshot is a dash" \
  "$(fsec "$FM" Losses | grep -cxF '| `p1` | 1 | 3. Share the note with a friend by e-mail and check that it arr… | `never_started` | — | — |')" "1"
check "funnel.md: the clip is the run's video.mp4, else its video.webm" \
  "$(fsec "$FM" Losses | grep -cxF "| \`p2\` | 1 | 2. $FN2 | \`believed_done\` | [shot-005](p2/run-1/shots/shot-005.png) | [video](p2/run-1/video.mp4) |") $(fsec "$FM" Losses | grep -cxF "| \`p1\` | 2 | 1. $FN1 | \`unknown\` | [shot-002](p1/run-2/shots/shot-002.png) | [video](p1/run-2/video.webm) |")" "1 1"
check "funnel.md: a rig incident is listed under its own heading, not as the app's loss" \
  "$(fsec "$FM" 'Rig incidents (rig?)' | grep -F "| \`p3\` | 1 | 1. $FN1 | \`limit\` | [shot-003](p3/run-1/shots/shot-003.png) | " | grep -c 'stall') $(fsec "$FM" 'Rig incidents (rig?)' | grep -c '^| Persona | Run | Need | How | At | Incident |$') $(fsec "$FM" Losses | grep -c 'p3')" "1 1 0"
check "funnel.md: the underclaimed need is listed, and only it" \
  "$(fsec "$FM" 'Underclaimed needs' | grep -c '^- ') $(fsec "$FM" 'Underclaimed needs' | grep '^- ' | grep 'p2' | grep -c "$FN1")" "1 1"
check "funnel.md: no flow stages section with none configured" "$([ -s "$FM" ] && grep -c '^## Flow stages' "$FM")" "0"

(FUNNEL_STAGES="$FSTAGES"; write_funnel "$S") 2>/dev/null
check "funnel.md: with stages configured, a flow table after the rest" \
  "$(grep '^## ' "$FM" 2>/dev/null | tail -n 1) $(fsec "$FM" 'Flow stages' | grep -c '^| Stage | Reached: personas | Reached: runs | Stopped here: personas | Stopped here: runs |$')" "## Flow stages 1"
check "funnel.md: the flow table counts the runs that recorded screen texts, the rest apart" \
  "$(fsec "$FM" 'Flow stages' | grep '^| ' | grep -v '^| Stage |' | grep -v '^|[-: |]*$' | tr '\n' '#')$(fsec "$FM" 'Flow stages' | grep -cE '^Runs without recorded screen texts: 3\.?$')" \
  "| (before the first stage) | — | — | 1 | 1 |#| List (\`list\`) | 1 | 1 | 0 | 0 |#| Editor (\`editor\`) | 1 | 1 | 1 | 1 |#| Saved (\`saved\`) | 0 | 0 | 0 | 0 |#1"
(SYNTHESIS_LANG=pl; session_funnel "$S") >"$F/funnel-pl.md" 2>/dev/null
check "funnel.md: in Polish, the headings translated and the stage names kept" \
  "$(grep '^#' "$F/funnel-pl.md" | tr '\n' '|') $(grep -c '^| `not_started` |' "$F/funnel-pl.md")" \
  "# Lejek — 20260101-000000|## Potrzeby według etapu|## Straty|## Incydenty stanowiska (rig?)|## Potrzeby niedoszacowane (underclaimed)|## Etapy przepływu| 1"
X="$F/20260102-000000"
frun "$X/q1/run-1" q1 1 done "$FNEEDS1"
fsteps "$X/q1/run-1" 1 1
fjudge "$X/q1/run-1" done met:true
write_funnel "$X" 2>/dev/null
check "funnel.md: no losses and nothing underclaimed say so" \
  "$(fsec "$X/funnel.md" Losses | grep -cx 'None\.') $(fsec "$X/funnel.md" 'Underclaimed needs' | grep -cx 'None\.')" "1 1"
X="$F/20260104-000000"
frun "$X/q1/run-1" q1 1 done "$FNEEDS1"
fsteps "$X/q1/run-1" 1 1
fjudge "$X/q1/run-1" done met:true
fsteps "$X/q1/run-2" 1
write_funnel "$X" 2>/dev/null
check "funnel.md: a run cut short (no summary.json) is named, not counted" \
  "$(grep -cxF 'Not counted (no summary.json, the run did not finish): `q1/run-2`.' "$X/funnel.md" 2>/dev/null) $(grep -F '| `confirmed` |' "$X/funnel.md" 2>/dev/null | cut -d'|' -f3-5 | tr -d ' ') $([ -e "$X/q1/run-2/funnel.json" ] && echo yes || echo no)" \
  "1 1|1|1 no"

# A run that ran out of turns (or broke off) declared nothing, and the judge
# then calls every need claimed by default. That is not the person's belief:
# the funnel takes claimed as null there, so no need of it is claimed or lost
# believed_done.
X="$F/20260105-000000"
frun "$X/p1/run-1" p1 1 limit "$FNEEDS3"
fsteps "$X/p1/run-1" 1 1 1 1 1 1 1 1 1 1 1 1 2 2 2 2 2 2
fjudge "$X/p1/run-1" limit not_met:true not_met:true unverifiable:true
fx="$(run_funnel "$X/p1/run-1" 2>/dev/null)"
check "funnel limit: the judge's default claims are ignored: started and switched, started and limit, never started" \
  "$(for k in 1 2 3; do fneed "$fx" "$k" "[.stage, .verdict, .claimed, .flags], (.loss | $LOSS)"; done | tr '\n' ' ')" \
  '["started","not_met",null,[]] ["shot-012","switched",false,null] ["started","not_met",null,[]] ["shot-018","limit",false,null] ["not_started","unverifiable",null,[]] [null,"never_started",false,null] '
write_funnel "$X" 2>/dev/null
check "funnel limit: funnel.md has no believed_done loss for it" \
  "$(fsec "$X/funnel.md" Losses | grep -c 'believed_done') $(fsec "$X/funnel.md" Losses | grep -cE '^\| `(switched|limit|never_started)` \| 1 \| 1 \| 1 \|$')" "0 3"
X="$FS/limit-met/run-1"
frun "$X" x1 1 limit "$FNEEDS1"
fsteps "$X" 1 1
fjudge "$X" limit met:false
check "funnel limit: met is confirmed, with no claim and so no underclaimed flag" \
  "$(run_funnel "$X" 2>/dev/null | jq -c '.needs[0] | [.stage, .claimed, .flags, .loss]' 2>/dev/null)" '["confirmed",null,[],null]'
X="$FS/error-claims/run-1"
frun "$X" x1 1 error "$FNEEDS2"
fsteps "$X" 1 1
fjudge "$X" error not_met:true partly:true
fx="$(run_funnel "$X" 2>/dev/null)"
X="$FS/limit-legacy/run-1"
frun "$X" x1 1 limit "$FNEEDS2" -
fsteps "$X" - -
fjudge "$X" limit not_met:true met:true
check "funnel error and limit: no need is claimed; a run before the funnel falls to unknown unless met" \
  "$(jq -c '[.needs[] | [.stage, .claimed, .loss.how, .loss.rig_reason]]' <<<"$fx" 2>/dev/null) $(run_funnel "$X" 2>/dev/null | jq -c '[.needs[] | [.stage, .claimed, .loss.how]]' 2>/dev/null)" \
  '[["started",null,"error","error"],["not_started",null,"never_started","error"]] [["unknown",null,"unknown"],["confirmed",null,null]]'

# write_run_funnel never fails the run: a run it cannot read (here its
# summary.json) is a warning, and no funnel.json is left behind half written.
X="$FS/broken/run-1"
frun "$X" x1 1 give_up "$FNEEDS1"
fsteps "$X" 1
printf '{not json' >"$X/summary.json"
write_run_funnel "$X" 2>"$F/wrf-err"
check "funnel: write_run_funnel on a run it cannot read warns and still succeeds" \
  "$? $(grep -c 'WARNING' "$F/wrf-err") $(ls "$X" | grep -c funnel)" "0 1 0"
X="$FS/flow/run-1"
write_run_funnel "$X" 2>/dev/null
check "funnel: write_run_funnel writes funnel.json" "$(jq -c '[.funnel, .id]' "$X/funnel.json" 2>/dev/null)" '[1,"x1"]'

# 11. Sessions recorded before the funnel still compare, and get a funnel.md.
X="$F/20250101-000000"
mkdir -p "$X/p4"
cp -R "$L4" "$X/p4/run-1"
rm -f "$X/p4/run-1/funnel.json"
jq 'del(.verified, .self_report)' "$L4/summary.json" >"$X/p4/run-1/summary.json"
compare_sessions "$X" "$S" >/dev/null 2>&1
rc1=$?
compare_sessions "$X" "$X" >/dev/null 2>&1
check "funnel legacy: an old session still compares, with a new one and with itself" "$rc1 $?" "0 0"
write_funnel "$X" 2>/dev/null
check "funnel legacy: write_funnel on an old session writes funnel.md, the unknown stage counted" \
  "$? $(grep -c '`unknown`' "$X/funnel.md" 2>/dev/null | awk '{print ($1 > 0) ? "yes" : "no"}') $(jq -c .tracked "$X/p4/run-1/funnel.json" 2>/dev/null)" "0 yes false"

# 12. Where run.sh calls it: the funnel of every run before the synthesis
#     reads it (also for --synthesize-only), and the stages loaded once the
#     options are read, before anything runs.
check "run.sh: funnel.sh is sourced after verify.sh" \
  "$(awk '/^source "\$DIR\/lib\/verify\.sh"/ && !v { v = NR } /^source "\$DIR\/lib\/funnel\.sh"/ && !f { f = NR } END { print (v && f && v < f) ? "after" : "not after" }' "$DIR/run.sh")" "after"
check "run.sh: the stages are loaded after resolve_claude, before --synthesize-only runs" \
  "$(awk '/^resolve_claude$/ && !r { r = NR } /^funnel_stages_load/ && !l { l = NR } /^if \[ -n "\$SYNTH_ONLY" \]/ && !s { s = NR } END { print (r && l && s && r < l && l < s) ? "between" : "not between" }' "$DIR/run.sh")" "between"
check "run.sh: synthesize() writes the funnel before it renders the synthesis prompt" \
  "$(awk '/^synthesize\(\) \{/ { s = NR } s && !e && /^}/ { e = NR } s && !e && /write_funnel "\$session"/ && !w { w = NR } s && !e && /render_template "\$\(prompt_file synthesis\.md\)"/ && !p { p = NR } END { print (s && w && p && w < p) ? "before" : "not before" }' "$DIR/run.sh")" "before"
check "run.sh: step 5 writes the funnel after the session's summary.json, before the synthesis" \
  "$(awk '/"\$SESSION"\/\*\/run-\*\/summary\.json >"\$SESSION\/summary\.json"/ && !j { j = NR } /^[[:space:]]*write_funnel "\$SESSION"/ && !w { w = NR } /^  synthesize "\$SESSION"/ && !y { y = NR } END { print (j && w && y && j < w && w < y) ? "after" : "not after" }' "$DIR/run.sh")" "after"
unset FUNNEL_STAGES

# --- the seeded-defect score -------------------------------------------------------------------

cat >"$T/stub-claude" <<'EOF'
#!/bin/bash
cat >/dev/null
jq -cn '{type: "result", total_cost_usd: 0, result: "{\"defects\":[{\"id\":\"S1\",\"verdict\":\"reported\",\"runs\":[\"p1/run-1\"],\"quote\":\"q\"},{\"id\":\"S2\",\"verdict\":\"noticed\"},{\"id\":\"S4\",\"verdict\":\"not_exercised\"},{\"id\":\"S5\",\"verdict\":\"made up\"}]}"}'
EOF
chmod +x "$T/stub-claude"
CLAUDE_BIN="$T/stub-claude"
printf '# R\n## Problemy\n- nothing told me it saved [shot-001]\n' >"$NEW/p1/run-1/report.md"
echo '{"defects":[{"id":"S1","defect":"a"},{"id":"S2","defect":"b"},{"id":"S3","defect":"c"},{"id":"S4","defect":"d"},{"id":"S5","defect":"e"}]}' >"$T/seeded.json"
score_seeded "$NEW" "$T/seeded.json" 2>/dev/null
check "seeded: recall over the defects somebody reached; skipped and unknown verdicts count as missed" \
  "$(jq -c '[.reported, .noticed, .missed, .not_exercised, .reachable, .recall]' "$NEW/seeded-score.json")" '[1,1,2,1,4,0.25]'
check "seeded: one table row per planted defect" "$(grep -c '^| S' "$NEW/seeded-score.md")" "5"

# --- what every model call starts with, against a stand-in CLI -------------------------------

# The stand-in writes down its environment and arguments. The synthesis is the call
# that runs inside the app repository, so it is the one that would pick up the
# repository's CLAUDE.md, the developer's auto-memory and the person's own Claude
# setup if a call path skipped claude_cli or --setting-sources "".
cat >"$T/stub-env-claude" <<'EOF2'
#!/bin/bash
cat >/dev/null
{
  printf 'env mds=%s mem=%s cc=%s\n' "${CLAUDE_CODE_DISABLE_CLAUDE_MDS:-}" "${CLAUDE_CODE_DISABLE_AUTO_MEMORY:-}" "${CLAUDECODE:-}"
  printf 'args'; printf ' [%s]' "$@"; printf '\n'
} >>"$STUB_ENV_LOG"
jq -cn '{type: "result", total_cost_usd: 0, result: "ok"}'
EOF2
chmod +x "$T/stub-env-claude"
(
  export STUB_ENV_LOG="$T/env-calls" CLAUDECODE=1
  CLAUDE_BIN="$T/stub-env-claude"
  APP_REPO="$T/env-app"
  mkdir -p "$APP_REPO" "$T/env-scope"
  echo 'x' >"$T/env-prompt.md"
  repo_claude stub 1 "$T/env-prompt.md" "$T/env-repo.json"
  echo '{}' | isolated_claude stub "$T/env-prompt.md" "$T/env-iso.jsonl"
  web_claude stub 1 "$T/env-prompt.md" "$T/env-web.json"
  scoped_claude stub 1 "$T/env-prompt.md" "$T/env-scope.jsonl" "$T/env-scope"
) >/dev/null 2>&1
check "model calls: all four paths turn off CLAUDE.md and auto-memory and drop the session marker" \
  "$(grep -c '^env mds=1 mem=1 cc=$' "$T/env-calls" 2>/dev/null)" "4"
check "model calls: all four paths, the synthesis included, load no settings" \
  "$(grep -c '^args.* \[--setting-sources\] \[\] ' "$T/env-calls" 2>/dev/null)" "4"

# --- the history: links do not depend on what the folders are called -------------------------

# shellcheck source=lib/history.sh
source "$DIR/lib/history.sh"
(
  APP_REPO="$T/app"
  RUNS_DIR="$APP_REPO/qa/sessions"
  HISTORY_DIR="$APP_REPO/qa/log/history"
  S="$RUNS_DIR/20260102-030405"
  mkdir -p "$S"
  echo '{"version":"1.0","engine":"abc1234","runs":[{"id":"p1","run":1,"steps":3,"outcome":"done","cost_usd":0.1}]}' >"$S/summary.json"
  echo '{"personas":[{"id":"p1","name":"P, 30","language":"en","start_state":"fresh","tech_level":"low","summary":"s"}]}' >"$S/personas.json"
  printf '# Synthesis\n\nSee [the shot](qa/sessions/20260102-030405/p1/run-1/shots/shot-001.png).\n' >"$S/synthesis.md"
  archive_session "$S" 2>/dev/null
  cat "$HISTORY_DIR/01-2026-01-02.md"
) >"$T/history-out.md" 2>/dev/null
check "history: screenshot links are rewritten relative to the history file" \
  "$(grep -c '](../../sessions/20260102-030405/p1/run-1/shots/shot-001.png)' "$T/history-out.md")" "1"
check "history: the entry names the engine commit the session ran on" \
  "$(grep -c '^- \*\*Engine (persona-lab commit):\*\* `abc1234`$' "$T/history-out.md")" "1"
check "history: the raw-data link follows RUNS_DIR" \
  "$(grep -c '](../../sessions/20260102-030405/)' "$T/history-out.md")" "1"

# --- the device profile, against a stand-in adb --------------------------------------------------

# The fake device keeps font_scale and night mode in two files and logs every
# call; ADB_FAIL=font or ADB_FAIL=night makes that one "put" fail. The rest of
# what it answers is for the run-loop test below: a screenshot, a UI dump with
# one button (and a developer id that must never reach the persona), a focused
# window, a hidden keyboard; input and app commands are only logged. For the
# preflight checks it lists one connected device (FAKE_SERIAL, emulator-5554
# by default), a 1080x2400 screen, the app as installed (ADB_FAIL=pm: not
# installed) and its versionName; an install is only logged.
# shellcheck source=lib/device.sh
source "$DIR/lib/device.sh"
mkdir -p "$T/bin" "$T/dev"
cat >"$T/bin/adb" <<'EOF'
#!/bin/bash
D="${FAKE_DEVICE:?}"
[ "$1" = devices ] && { printf 'List of devices attached\n%s\tdevice\n\n' "${FAKE_SERIAL:-emulator-5554}"; exit 0; }
shift 2 # -s <serial>
echo "$*" >>"$D/calls"
case "$*" in
  "shell wm size") echo "Physical size: 1080x2400" ;;
  "install -r "*) ;;
  "shell pm path "*) [ "${ADB_FAIL:-}" != pm ] || exit 1; echo "package:/x/base.apk" ;;
  "shell dumpsys package "*) printf '    versionName=1.3.1\r\n    versionName=0.9\n' ;;
  "shell settings get system font_scale") cat "$D/font" ;;
  "shell settings put system font_scale "*) [ "${ADB_FAIL:-}" != font ] || exit 1; echo "${!#}" >"$D/font" ;;
  "shell cmd uimode night") echo "Night mode: $(cat "$D/night")" ;;
  "shell cmd uimode night "*) [ "${ADB_FAIL:-}" != night ] || exit 1; echo "${!#}" >"$D/night" ;;
  "exec-out screencap -p") printf 'not-really-a-png' ;;
  "shell uiautomator dump "*) echo "UI hierchary dumped to: ${!#}" ;;
  "exec-out cat "*) echo '<hierarchy><node text="Save" resource-id="com.example:id/secret_save" bounds="[100,200][300,260]" /></hierarchy>' ;;
  "shell dumpsys window") echo "  mCurrentFocus=Window{1 u0 com.example.fake/.Main}" ;;
  "shell dumpsys input_method") echo "  mInputShown=false" ;;
  "shell input "* | "shell am force-stop "* | "shell monkey "*) ;;
  *) echo "UNKNOWN $*" >>"$D/calls"; exit 1 ;;
esac
EOF
chmod +x "$T/bin/adb"
ANDROID_SERIAL=emulator-5554
export FAKE_DEVICE="$T/dev"
on_device() { printf '%s %s %s' "$(cat "$T/dev/font")" "$(cat "$T/dev/night")" "$(cat "$(device_profile_file)" 2>/dev/null | tr '\t' '/')"; }
dev_set() { echo "$1" >"$T/dev/font"; echo "$2" >"$T/dev/night"; : >"$T/dev/calls"; }

dev_set 1.0 no
PATH="$T/bin:$PATH" device_profile_apply 1.3 true
check "profile: a persona's profile goes on, the device's own is kept in a file" "$(on_device)" "1.3 yes 1.0/no"
PATH="$T/bin:$PATH" device_profile_restore
check "profile: the device's own comes back and the file is gone" "$(on_device)" "1.0 no "

# A session killed with -9 in the middle of a run: the device is at the
# persona's 1.3, the file still holds 1.0. The next run must not take 1.3 for
# the device's own.
dev_set 1.3 yes
printf '1.0\tno\n' >"$(device_profile_file)"
PATH="$T/bin:$PATH" device_profile_apply 1.15 false
check "profile: a leftover file is not overwritten by the next persona's apply" "$(on_device)" "1.15 no 1.0/no"
PATH="$T/bin:$PATH" device_profile_restore
check "profile: after a killed session, the restore goes back to the device's own" "$(on_device)" "1.0 no "

dev_set 1.3 yes
printf '1.0\tno\n' >"$(device_profile_file)"
PATH="$T/bin:$PATH" ADB_FAIL=font device_profile_restore
check "profile: a restore whose font call fails keeps the file" "$? $(on_device)" "1 1.3 yes 1.0/no"
PATH="$T/bin:$PATH" ADB_FAIL=night device_profile_restore
check "profile: a restore whose theme call fails keeps the file" "$? $(on_device)" "1 1.0 yes 1.0/no"
rm -f "$(device_profile_file)"

dev_set 1.0 no
PATH="$T/bin:$PATH" device_profile_restore
check "profile: with no file, a restore makes no device call" "$? $(wc -l <"$T/dev/calls" | tr -d ' ')" "0 0"

# The traps run.sh sets, in a shell that is then sent TERM in the middle of a
# run: it must stop there (exit 143), not carry on, and restore on the way out.
# A process of its own, so that $$ is the shell being killed (bash 3.2 has no
# BASHPID for a subshell).
dev_set 1.0 no
PATH="$T/bin:$PATH" RUNS_DIR="$RUNS_DIR" ANDROID_SERIAL="$ANDROID_SERIAL" "$BASH" -c '
  source "$1/lib/common.sh"
  source "$1/lib/device.sh"
  device_exit_traps
  device_profile_apply 1.3 true
  kill -TERM $$
  echo carried-on >"$FAKE_DEVICE/after-term"' _ "$DIR" 2>/dev/null
check "profile: TERM in the middle of a run ends the session and restores on exit" \
  "$? $(on_device)|$(cat "$T/dev/after-term" 2>/dev/null)" "143 1.0 no |"

# --- the driver contract ----------------------------------------------------------------------------
#
# device.sh lists the functions every driver must define (DRIVER_FUNCTIONS) and
# loads lib/driver-<PLATFORM>.sh. A driver is checked in a process of its own
# that sources nothing else, so a function the selftest or device.sh defines
# cannot stand in for one the driver lacks.

check "driver contract: DRIVER_FUNCTIONS names 27 distinct functions" \
  "$(printf '%s\n' ${DRIVER_FUNCTIONS:-} | sort -u | grep -c .)" "27"
# device_release stops what device_check started; screen_notes says what is on
# the screen but not on the screenshot. Both are the engine's to call.
check "driver contract: the engine calls 16 of them, device_release and screen_notes among them" \
  "$(printf '%s\n' ${DRIVER_ENGINE_FUNCTIONS:-} | sort -u | grep -c .) $(printf '%s\n' ${DRIVER_ENGINE_FUNCTIONS:-} | grep -cx 'device_release\|screen_notes')" "16 2"
check "driver contract: there is an Android driver" \
  "$([ -f "$DIR/lib/driver-android.sh" ] && echo yes)" "yes"
check "driver contract: there is a web driver" \
  "$([ -f "$DIR/lib/driver-web.sh" ] && echo yes)" "yes"
for drv in "$DIR"/lib/driver-*.sh; do
  [ -f "$drv" ] || continue
  check "driver contract: $(basename "$drv") defines every contract function" \
    "$(env -i PATH="$PATH" "$BASH" -c '
      source "$1" >/dev/null 2>&1
      for f in $2; do declare -F "$f" >/dev/null || printf "%s " "$f"; done' _ "$drv" "${DRIVER_FUNCTIONS:-}")" ""
done

# driver_file <platform> — the driver's path on stdout, or a message on stderr
# and 1. Only android and web are names, so nothing else becomes a path.
drv_out="$(driver_file android 2>/dev/null)"
check "driver_file: android is lib/driver-android.sh" "$? $drv_out" "0 $DIR/lib/driver-android.sh"
drv_out="$(driver_file ios 2>&1 >/dev/null)"
check "driver_file: an unknown platform is refused and named" \
  "$? $(printf '%s\n' "$drv_out" | grep -c "unknown PLATFORM 'ios'")" "1 1"
drv_out="$(driver_file "" 2>/dev/null)"
check "driver_file: an empty platform is refused" "$? [$drv_out]" "1 []"
drv_out="$(driver_file ../lib/driver-android 2>/dev/null)"
check "driver_file: a path is not a platform" "$? [$drv_out]" "1 []"
drv_out="$(driver_file web 2>/dev/null)"
check "driver_file: web is lib/driver-web.sh" "$? $drv_out" "0 $DIR/lib/driver-web.sh"

# The loader, in a shell of its own as run.sh uses it: an unknown PLATFORM ends
# the run before anything else happens; none at all means Android.
drv_out="$(PLATFORM=ios "$BASH" -c '
  source "$1/lib/common.sh"
  source "$1/lib/device.sh"
  echo loaded' _ "$DIR" 2>"$T/loader-err")"
check "loader: an unknown PLATFORM dies with its name, and nothing after it runs" \
  "$? [$drv_out] $(grep -c "ERROR: unknown PLATFORM 'ios'" "$T/loader-err")" "1 [] 1"
loaded_android() { declare -F adbs >/dev/null && declare -F keyboard_hide >/dev/null && echo android; }
check "loader: an empty PLATFORM loads the Android driver" \
  "$(PLATFORM= "$BASH" -c 'source "$1/lib/common.sh"; source "$1/lib/device.sh"; '"$(declare -f loaded_android)"'; loaded_android' _ "$DIR" 2>/dev/null)" "android"
check "loader: no PLATFORM at all loads the Android driver" \
  "$(env -u PLATFORM "$BASH" -c 'source "$1/lib/common.sh"; source "$1/lib/device.sh"; '"$(declare -f loaded_android)"'; loaded_android' _ "$DIR" 2>/dev/null)" "android"
check "loader: PLATFORM=web loads the web driver" \
  "$(PLATFORM=web "$BASH" -c 'source "$1/lib/common.sh"; source "$1/lib/device.sh"; declare -F web_call >/dev/null && ! declare -F adbs >/dev/null && echo web' _ "$DIR" 2>/dev/null)" "web"
# A script outside the engine that sources device.sh alone, by a relative path,
# with no common.sh and no PLATFORM, still gets the Android helpers.
check "loader: device.sh sourced on its own still works" \
  "$(cd "$DIR/.." && env -u PLATFORM "$BASH" -c 'source engine/lib/device.sh && declare -F keyboard_hide >/dev/null && echo ok' 2>/dev/null)" "ok"

# load_config: PLATFORM comes from config.sh alone, android when it is not
# there, and only Android needs ANDROID_SERIAL.
mkdir -p "$T/lc/android" "$T/lc/web"
for c in android web; do
  echo 'A notes app.' >"$T/lc/$c/brief.md"
  printf '%s\n' 'APP_ID=com.example.fake' "APP_REPO=\"$T/lc\"" >"$T/lc/$c/config.sh"
done
printf '%s\n' 'PLATFORM=web' 'APP_URL=http://127.0.0.1:8123/' >>"$T/lc/web/config.sh"
check "load_config: no PLATFORM in config.sh is android, whatever the environment says" \
  "$( (export PLATFORM=x86 ANDROID_SERIAL=emulator-5554; load_config "$T/lc/android"; echo "$PLATFORM") 2>/dev/null)" "android"
drv_out="$( (unset ANDROID_SERIAL PLATFORM; load_config "$T/lc/android"; echo survived) 2>"$T/lc/err")"
check "load_config: Android without ANDROID_SERIAL dies" \
  "[$drv_out] $(grep -c 'config.sh must set ANDROID_SERIAL' "$T/lc/err")" "[] 1"
check "load_config: web needs no ANDROID_SERIAL" \
  "$( (unset ANDROID_SERIAL PLATFORM; load_config "$T/lc/web"; echo "survived $PLATFORM") 2>/dev/null)" "survived web"

# The web keys. APP_URL is required on web, http or https only; WEB_VIEWPORT
# is phone (the default) or desktop; SHOT_WIDTH defaults to 1280 on a desktop
# viewport and to 540 everywhere else, and a value in config.sh wins.
# lc_web <name> [config-line]... — a web config with APP_URL, plus the lines given.
lc_web() {
  local d="$T/lc/$1"
  shift
  mkdir -p "$d"
  echo 'A notes app.' >"$d/brief.md"
  printf '%s\n' 'APP_ID=com.example.fake' "APP_REPO=\"$T/lc\"" 'PLATFORM=web' 'APP_URL=http://127.0.0.1:8123/' "$@" >"$d/config.sh"
}
# lc_load <name> <snippet> — load_config in a subshell with none of the web keys
# set, then runs the snippet; stderr goes to $T/lc/err.
lc_load() {
  (
    unset PLATFORM APP_NAME APP_URL SHOT_WIDTH WEB_VIEWPORT WEB_ALLOWED_ORIGINS WEB_HEADED \
      WEB_TYPE_DELAY_MS WEB_START_TIMEOUT APP_VERSION_CMD
    load_config "$T/lc/$1"
    eval "$2"
  ) 2>"$T/lc/err"
}
lc_web web-nourl 'unset APP_URL'
check "load_config: web without APP_URL dies" \
  "[$(lc_load web-nourl 'echo survived')] $(grep -c 'config.sh must set APP_URL' "$T/lc/err")" "[] 1"
lc_web web-ftp 'APP_URL=ftp://127.0.0.1/'
check "load_config: an APP_URL that is not http or https dies" \
  "[$(lc_load web-ftp 'echo survived')] $(grep -c 'APP_URL' "$T/lc/err")" "[] 1"
lc_web web-https 'APP_URL=https://staging.example.org/app/'
check "load_config: an https APP_URL is fine" "$(lc_load web-https 'printf %s "$APP_URL"')" "https://staging.example.org/app/"
check "load_config: the web defaults" \
  "$(lc_load web 'printf "%s|" "${WEB_VIEWPORT-unset}" "${WEB_ALLOWED_ORIGINS-unset}" "${WEB_HEADED-unset}" "${WEB_TYPE_DELAY_MS-unset}" "${WEB_START_TIMEOUT-unset}" "${APP_VERSION_CMD-unset}" "$SHOT_WIDTH" "$APP_NAME"')" \
  "phone||0|60|60||540|com.example.fake|"
lc_web web-desktop 'WEB_VIEWPORT=desktop'
check "load_config: a desktop viewport takes 1280 px wide screenshots" "$(lc_load web-desktop 'printf %s "$SHOT_WIDTH"')" "1280"
lc_web web-desktop-900 'WEB_VIEWPORT=desktop' 'SHOT_WIDTH=900'
lc_web web-phone-600 'WEB_VIEWPORT=phone' 'SHOT_WIDTH=600'
check "load_config: SHOT_WIDTH in config.sh wins, on desktop and on phone" \
  "$(lc_load web-desktop-900 'printf %s "$SHOT_WIDTH"') $(lc_load web-phone-600 'printf %s "$SHOT_WIDTH"')" "900 600"
check "load_config: Android still takes 540 px wide screenshots" \
  "$(lc_load android 'printf %s "$SHOT_WIDTH"')" "540"
lc_web web-tablet 'WEB_VIEWPORT=tablet'
check "load_config: a WEB_VIEWPORT that is neither phone nor desktop dies, and says which" \
  "[$(lc_load web-tablet 'echo survived')] $(grep 'WEB_VIEWPORT' "$T/lc/err" | grep -c tablet)" "[] 1"

# platform_terms, called last in load_config, exports the platform's words, so
# every render (and verify-isolation.sh, and --synthesize-only) has them.
# Read by a child process, so only exported words count.
words='"$BASH" -c '"'"'printf "%s|%s" "$T_APP_KIND" "$T_BACK_NOTE"'"'"
check "load_config: the platform's words are exported, for Android and for web" \
  "$(lc_load android "$words") / $(lc_load web "$words")" \
  "mobile app|(the phone's system Back) / web app|(the browser's Back)"

# --- the prompts' platform words ---------------------------------------------------------------------
#
# The prompts name the platform through T_* words (platform_terms). Rendered
# for Android with these fixed content values, they are byte for byte what the
# templates gave before the web driver came: the cksums below are those of
# generator.md, judge.md and persona_actions '{}' at commit 64d608b. persona.md
# and synthesis.md changed on purpose with the funnel (need_no in the answer
# format; funnel.md and step 10 in the synthesis), and nothing else in them.
prompt_dummies() {
  export T_PERSONA='- **name**: Ola, 30' T_BRIEF='A notes app. Write a note, find it again.' \
    T_STATE='You have just installed the app.' T_DOSSIER='(dossier)' T_ACTIONS='- {"type": "done", "reason": "..."}' \
    T_LANG=en T_MAX_STEPS=12 T_SHOT_W=540 T_SHOT_H=1200 \
    T_COUNT=3 T_LANGUAGES='en, pl' T_STATES='- fresh: a fresh install' T_OVERRIDES='(no overrides)' \
    T_RUN_DIR='qa/sessions/20260101-000000' T_RUN_LIST='p1/run-1' T_RUN_ID='20260101-000000' \
    T_CALIBRATION='(calibration)' T_CALIBRATION_SECTION='(calibration section)' T_FOCUS='(focus)' \
    T_LEDGER='(the ledger is empty)' T_BRIEF_PATH='qa/brief.md'
}
# rendered <config-name> <prompt-name> | rendered <config-name> actions <persona-json>
rendered() {
  (
    unset PLATFORM SHOT_WIDTH WEB_VIEWPORT
    ANDROID_SERIAL=emulator-5554
    load_config "$T/lc/$1" >/dev/null 2>&1 || exit 1
    prompt_dummies
    if [ "$2" = actions ]; then persona_actions "$3"; else render_template "$PROMPTS_DIR/$2.md"; fi
  )
}
sum_of() { cksum | awk '{ print $1, $2 }'; }
for p in "persona 2740843327 3595" "generator 1036968619 3304" "judge 1691676542 2949" "synthesis 2729064412 8732"; do
  read -r pname psum psize <<<"$p"
  check "prompts: $pname.md rendered for Android is byte for byte what it was" "$(rendered android "$pname" | sum_of)" "$psum $psize"
done
check "prompts: the Android action list is byte for byte what it was" "$(rendered android actions '{}' | sum_of)" "3046185557 627"

for pname in persona generator judge synthesis; do
  rendered web "$pname" >"$T/lc/phone-$pname.md"
  rendered web-desktop "$pname" >"$T/lc/desktop-$pname.md"
done
check "prompts: rendered for web, no Android wording, no store listing, no ASCII-keyboard rule and no key left" \
  "$(cat "$T"/lc/phone-*.md "$T"/lc/desktop-*.md | grep -ciE 'android|store.listing|ze sklepu|diacritics \(ą|\{\{') $(for f in "$T"/lc/phone-*.md "$T"/lc/desktop-*.md; do [ -s "$f" ] && printf x; done)" \
  "0 xxxxxxxx"
check "prompts: persona.md on a web phone, the opening line" "$(sed -n 1p "$T/lc/phone-persona.md")" \
  "You are taking part in a usability study of a web app. You are NOT an assistant and NOT a tester: you are the person described below, using the app in the web browser on your own phone, for your own reasons. Stay in character the whole time."
check "prompts: persona.md on web, what the person read" "$(sed -n '9p;11p;13p' "$T/lc/phone-persona.md" | tr '\n' '|')" \
  "Only what was in the description you read before opening it:|<app-description>|</app-description>|"
check "prompts: persona.md on a web phone, how the session works" "$(sed -n 23p "$T/lc/phone-persona.md")" \
  "You see your phone screen one screenshot at a time. Each turn you look at the screen and decide on ONE thing to do with your fingers or the keyboard. Someone else performs it on the phone exactly as you describe and shows you the next screen."
check "prompts: persona.md on web, the keyboard, the browser's own boxes and the rig's limits" \
  "$(sed -n '27,29p' "$T/lc/phone-persona.md")" \
  '- Typing goes through a test keyboard that types every character as given, diacritics included. There is no on-screen keyboard on the test screen, so a field you type into is not covered by one. To put in what you have copied, use the "paste" action; to erase characters before the cursor, the "delete" action (Backspace).
- Some things the browser shows outside the page are not on the screenshot: a message box (alert, confirmation, a question with a field), the lists, date pickers and file choosers some form fields open, and a file the browser has downloaded. When one is open, or a download has finished, you are told in words what it says and how to answer it. That is the test rig, NOT the app: do not report that it is missing from the screenshot.
- The test rig cannot switch to other apps, take photos, open a file the browser has downloaded, or open links that lead outside the app (you are told when a link does). A file chooser offers only the files already on the device. There is no address bar. If your need would require that, try what the app offers, and when you hit that wall, say so in your notes.'
check "prompts: persona.md on a desktop viewport, the computer's words" \
  "$(sed -n 1p "$T/lc/desktop-persona.md" | grep -c 'using the app in the web browser on your own computer, for') $(sed -n 23p "$T/lc/desktop-persona.md")" \
  "1 You see your browser window one screenshot at a time. Each turn you look at the screen and decide on ONE thing to do with the mouse or the keyboard. Someone else performs it on the computer exactly as you describe and shows you the next screen."
check "prompts: generator.md on web" \
  "$(sed -n 1p "$T/lc/phone-generator.md")|$(sed -n 7p "$T/lc/phone-generator.md" | grep -c 'Remember the test can only type and paste, not take photos or switch apps. The person has a file on the device to upload only when the chosen start_state says so.$')|$(sed -n '26p;28p;30p' "$T/lc/phone-generator.md" | tr '\n' ' ')" \
  "You design personas for a usability study of a web app. You only know the app's public description — exactly what a user knows before opening it. You do not know, and must not guess, how the app is built or what its screens look like.|1|The description: <app-description> </app-description> "
check "prompts: generator.md, the device the person uses" \
  "$(grep -c 'where and how they use the phone (' "$T/lc/phone-generator.md") $(grep -c 'where and how they use the computer (' "$T/lc/desktop-generator.md")" "1 1"
check "prompts: judge.md on web" \
  "$(sed -n 1p "$T/lc/phone-judge.md" | grep -c '^You check the result of one session of a usability study of a web app\. ')|$(sed -n 14p "$T/lc/phone-judge.md")" \
  "1|- The test rig types every character as given, diacritics included."
check "prompts: synthesis.md on web, where the personas ran" "$(sed -n 1p "$T/lc/phone-synthesis.md")" \
  "You are the synthesis step of a persona-based usability study of the app in this repository. Simulated users (personas) used the real app in a Chromium browser driven by Playwright, seeing only the screen and the public description — they had no access to this code. You DO have the repository (read-only: Read, Grep, Glob) and should use it."
ends_with() { case "$1" in *"$2") echo yes ;; *) echo no ;; esac; }
check "prompts: synthesis.md on web, a [rig] turn is an artifact" \
  "$(ends_with "$(sed -n 21p "$T/lc/phone-synthesis.md")" ' under "Obserwacje o przebiegach". A turn whose action ends with "[rig]" hit what this rig cannot show (a list, a date picker or a file chooser the browser opens outside the page, or a downloaded file it cannot open): a problem that rests only on it is an artifact; list it there too.')" "yes"
check "prompts: synthesis.md on web, the description's promises" \
  "$(sed -n 22p "$T/lc/phone-synthesis.md" | grep -c '^8\. APP DESCRIPTION\. qa/brief\.md is the text the personas read before opening it\. For each concrete promise')|$(sed -n 47p "$T/lc/phone-synthesis.md")" \
  "1|## Obietnice opisu aplikacji"
check "prompts: on web the persona is offered paste, delete, and the browser's Back" \
  "$(rendered web actions '{}')" \
  '- {"type": "tap", "x": 120, "y": 560}
- {"type": "long_press", "x": 120, "y": 560}
- {"type": "swipe", "x1": 270, "y1": 900, "x2": 270, "y2": 300}
- {"type": "scroll", "direction": "down"}   (or "up"; add "x" and "y" to scroll the part of the screen under that point, such as a framed area that scrolls on its own)
- {"type": "type", "text": "text to type into the field that has focus"}
- {"type": "paste"}    (paste what you have copied into the field that has focus)
- {"type": "delete", "count": 5}    (Backspace that many times in the field that has focus: erases the characters before the cursor)
- {"type": "back"}     (the browser'"'"'s Back)
- {"type": "enter"}    (Enter on the keyboard)
- {"type": "wait"}     (wait for the screen to change)
- {"type": "done", "reason": "..."}     (you have dealt with all your needs, successfully or not, and stop using the app)
- {"type": "give_up", "reason": "..."}  (you have had enough and close the app)'
check "prompts: on web, avoided gestures are still not offered" \
  "$(rendered web actions '{"avoids":["long_press","swipe"]}' | grep -c 'long_press\|"swipe"') $(rendered web actions '{"avoids":["long_press","swipe"]}' | grep -c '"paste"')" "0 1"

# --- the Android preflight, against the stand-in adb --------------------------------------------------
#
# What run.sh does before the first persona, through the driver: the device is
# there and how big, its name for the log, a profile a killed session left
# behind, the install, the version. Each in a subshell, since die exits.

# on_fake — the settings the preflight reads, pointed at the stand-in.
on_fake() {
  export PATH="$T/bin:$PATH"
  APP_ID=com.example.fake SHOT_WIDTH=540 ANDROID_SERIAL=emulator-5554
  unset APK ADB_FAIL FAKE_SERIAL
}
check "preflight: device_check reads the screen size and the screenshot scale" \
  "$( (on_fake; device_check; echo "$DEV_W $DEV_H $SCALE $SHOT_HEIGHT") 2>/dev/null)" "1080 2400 2.000000 1200"
drv_out="$( (on_fake; export FAKE_SERIAL=other; device_check; echo carried-on) 2>"$T/pre-err")"
check "preflight: device_check dies when the configured device is not connected" \
  "$? [$drv_out] $(grep -c 'not connected' "$T/pre-err")" "1 [] 1"
check "preflight: device_name is the serial" "$( (on_fake; device_name) 2>/dev/null)" "emulator-5554"

dev_set 1.0 no
(on_fake; app_install) >/dev/null 2>&1
check "preflight: app_install with no APK only checks the app is there" \
  "$? $(tr '\n' '|' <"$T/dev/calls")" "0 shell pm path com.example.fake|"
dev_set 1.0 no
(on_fake; APK=/x.apk; app_install) >/dev/null 2>"$T/pre-err"
check "preflight: app_install with an APK installs it, then checks the app is there" \
  "$? $(tr '\n' '|' <"$T/dev/calls") $(grep -c 'install: /x.apk' "$T/pre-err")" \
  "0 install -r /x.apk|shell pm path com.example.fake| 1"
dev_set 1.0 no
drv_out="$( (on_fake; export ADB_FAIL=pm; app_install; echo carried-on) 2>"$T/pre-err")"
check "preflight: app_install dies when the app is not on the device" \
  "$? [$drv_out] $(grep -c 'com.example.fake is not installed on emulator-5554' "$T/pre-err")" "1 [] 1"
check "preflight: app_version is the first versionName, without the carriage return" \
  "$( (on_fake; app_version) 2>/dev/null)" "1.3.1"

# A session killed with -9 left the device at a persona's profile and the
# device's own in the file: the next preflight puts it back and says so.
dev_set 1.3 yes
printf '1.0\tno\n' >"$(device_profile_file)"
(on_fake; device_profile_recover) 2>"$T/pre-err"
check "preflight: a profile left behind is restored, and the file is gone" "$? $(on_device)" "0 1.0 no "
check "preflight: the restore of a left-behind profile is announced" \
  "$(sed 's/^\[persona-lab [0-9:]*\] //' "$T/pre-err")" \
  "WARNING: an earlier session ended without restoring the device's font scale and theme (1.0 no) — restoring them"
rm -f "$(device_profile_file)"
dev_set 1.0 no
(on_fake; device_profile_recover) 2>/dev/null
check "preflight: with nothing left behind, the recovery makes no device call" \
  "$? $(wc -l <"$T/dev/calls" | tr -d ' ')" "0 0"

# What the web driver needs and Android does not: nothing to stop, and nothing
# on the screen that the screenshot lacks. Neither makes a device call.
dev_set 1.0 no
drv_out="$( (on_fake; device_release; r1=$?; n="$(screen_notes)"; echo "$r1 $? [$n]") 2>&1)"
check "driver contract: on Android, device_release and screen_notes do nothing and touch no device" \
  "$drv_out $(wc -l <"$T/dev/calls" | tr -d ' ')" "0 0 [] 0"

# run.sh sets the exit traps before device_check: from then on a driver
# process exists that the session must stop on any exit (device_release).
check "run.sh: the exit traps are set before the driver starts" \
  "$(awk '/^device_exit_traps/ && !t { t = NR } /^device_check/ && !c { c = NR } END { print (t && c && t < c) ? "before" : "after" }' "$DIR/run.sh")" "before"

# Only the web driver talks to its Node process.
check "driver contract: no curl and no web_call outside the web driver" \
  "$(cd "$DIR" && grep -nE '(^|[^A-Za-z_])(curl|web_call)([^A-Za-z_]|$)' run.sh verify-isolation.sh lib/*.sh |
    grep -v '^lib/driver-web\.sh:' |
    grep -vE '^[^:]+:[0-9]+:[[:space:]]*#')" ""

# Nothing outside the Android driver talks to adb or reads ANDROID_SERIAL;
# load_config's check and export of it are the one exception.
check "driver contract: no adb and no ANDROID_SERIAL outside the Android driver" \
  "$(cd "$DIR" && grep -nE '(^|[^A-Za-z_])adbs? |ANDROID_SERIAL' run.sh verify-isolation.sh lib/*.sh |
    grep -v '^lib/driver-android\.sh:' |
    grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' |
    grep -vE '^lib/common\.sh:[0-9]+:.*ANDROID_SERIAL')" ""

# --- the run loop, end to end, with no device and no model -----------------------------------------
#
# run_persona as run.sh calls it, with every external replaced at a seam that
# already exists: adb and sips on PATH (above), the CLI as CLAUDE_BIN, the
# config's hooks as shell functions, and sleep as a no-op so it takes seconds.
# The stand-in CLI answers a turn from a queue of scripted replies, the report
# and the judge from a file each, and logs which kind of call it got.

cat >"$T/bin/sips" <<'EOF'
#!/bin/bash
# sips --resampleWidth W <in> --out <out>
cp "$3" "$5"
EOF
chmod +x "$T/bin/sips"
cat >"$T/stub-loop-claude" <<'EOF'
#!/bin/bash
D="${FAKE_DEVICE:?}"
msg="$(cat)"
text="$(printf '%s' "$msg" | jq -r '.message.content[0].text')"
case "$text" in
  "# The person's needs"*) kind=judge; reply="$(cat "$D/judge")" ;;
  "TURN "*)
    kind=turn
    printf '%s' "$text" >"$D/turn-$(grep -c '^turn$' "$D/model-calls" 2>/dev/null | tr -d ' ').txt"
    reply="$(head -n 1 "$D/turns")"
    tail -n +2 "$D/turns" >"$D/turns.tmp" && mv "$D/turns.tmp" "$D/turns"
    ;;
  *) kind=report; reply="$(cat "$D/report")" ;;
esac
echo "$kind" >>"$D/model-calls"
jq -cn --arg r "$reply" '{type: "result", total_cost_usd: 0.01, result: $r}'
EOF
chmod +x "$T/stub-loop-claude"
mkdir -p "$T/loop"
printf '# Notes\\n\\nA notes app. Write a note, find it again.\\n' >"$T/loop/brief.md"

# loop_run <persona-json> <run-dir> <run-number> — prints run_persona's exit code.
loop_run() {
  (
    sleep() { :; }
    export PATH="$T/bin:$PATH"
    ANDROID_SERIAL=fake-device APP_ID=com.example.fake CLAUDE_BIN="$T/stub-loop-claude"
    BRIEF_FILE="$T/loop/brief.md" STATE_PERSONA_fresh="You have just installed the app."
    MAX_STEPS=10 SETTLE_SECONDS=0 POST_STALL_WAIT=0 CAPTURE_SETTLE_SECONDS=0 STATE_MAX_CHARS=24000
    SHOT_WIDTH=540 SHOT_HEIGHT=1200 DEV_W=1080 DEV_H=2400 SCALE=2.000000 UI_HINTS=text
    MODEL_PERSONA=stub MODEL_JUDGE=stub
    reset_app() { [ -z "${RESET_FAIL:-}" ]; }
    # The end state, plus the font scale each read was taken at.
    capture_state() {
      echo "$1 $(cat "$FAKE_DEVICE/font")" >>"$FAKE_DEVICE/reads"
      echo "- an old note"
      [ "$1" = before ] || printf '%s\n' "${STORED_AFTER:-}"
    }
    run_persona "$1" "$2" "$3"
    echo "$?"
  ) 2>>"$T/loop/log"
}
# loop_reset <turn-reply>... — a fresh device and model queue for the next run.
loop_reset() {
  dev_set 1.0 no
  : >"$T/dev/reads"
  : >"$T/dev/model-calls"
  rm -f "$T/dev"/turn-*.txt
  printf '%s\n' "$@" >"$T/dev/turns"
}
turn() { # turn <action-json> — one persona reply
  jq -cn --argjson a "$1" '{see: "a screen", expect: "something", do: "acting", surprise: "", need: "1", need_no: 1, action: $a}'
}
calls_matching() { grep -c -- "$1" "$T/dev/calls" | tr -d ' '; }

# 1. A normal run: three turns, the persona declares done, the judge agrees.
printf '%s\n' '# Raport' '' '## Problems' '- The Save button is small [shot-001]' '- Nothing to show for this one' >"$T/dev/report"
echo '{"needs": [{"need": "Write a note saying hello world", "verdict": "met", "claimed": true, "evidence": "hello world", "note": "it is there"}]}' >"$T/dev/judge"
loop_reset "$(turn '{"type": "tap", "x": 100, "y": 200}')" \
  "$(turn '{"type": "type", "text": "hello world"}')" \
  "$(turn '{"type": "done", "reason": "saved it"}')"
P1='{"id": "p1", "name": "Ola, 30", "language": "en", "start_state": "fresh", "needs": ["Write a note saying hello world"], "patience": {"max_steps": 6}, "device": {"font_scale": 1.3, "dark_mode": true}}'
R="$T/loop/p1/run-1"
rc="$(STORED_AFTER="- hello world" loop_run "$P1" "$R" 1)"
check "loop: a normal run returns 0" "$rc" "0"
check "loop: a tap is sent to the device in device pixels (x2)" "$(calls_matching '^shell input tap 200 400$')" "1"
check "loop: typing goes one word per device call" \
  "$(calls_matching "^shell input text 'hello'$") $(calls_matching "^shell input text '%sworld'$")" "1 1"
check "loop: the model calls are three turns, the report, the judge" "$(tr '\n' ' ' <"$T/dev/model-calls")" "turn turn turn report judge "
check "loop: the persona sees the visible text in screenshot pixels" \
  "$(grep -c '^- "Save" @ \[50,100 - 150,130\]$' "$T/dev/turn-0.txt")" "1"
check "loop: a developer id never reaches the persona" "$(grep -c 'secret_save' "$T/dev/turn-0.txt" "$R/steps/system-prompt.md" | awk -F: '{s += $2} END {print s}')" "0"
check "loop: actions.log has one line per turn" "$(wc -l <"$R/actions.log" | tr -d ' ')" "3"
check "loop: timing.tsv has the setup, three turns and the close" "$(cut -f1 "$R/steps/timing.tsv" | tr '\n' ' ')" "reset shot-001 shot-002 shot-003 close "
check "loop: think-aloud.md has a section per turn" "$(grep -c '^## shot-' "$R/think-aloud.md")" "3"
check "loop: a report bullet without a screenshot is set aside" \
  "$(grep -c '^- The Save button is small \[shot-001\](shots/shot-001.png)$' "$R/report.md") $(sed -n '/^## Odrzucone/,$p' "$R/report.md" | grep -c '^- Nothing to show')" "1 1"
check "loop: state-new.md holds what was added, not what was there" "$(tr '\n' '|' <"$R/state-new.md")" "- hello world|"
check "loop: both state reads are taken under the persona's font scale" "$(tr '\n' '|' <"$T/dev/reads")" "before 1.3|after 1.3|"
check "loop: the device's own profile is back after the run" "$(on_device)" "1.0 no "
check "loop: summary.json" \
  "$(jq -c '[.outcome, .outcome_reason, .steps, .verified, .self_report, .tainted, .rejected_findings, .cost_usd]' "$R/summary.json")" \
  '["done","saved it",3,"met","consistent",false,1,0.0500]'
# The Android run's prompts, byte for byte as they were at commit 64d608b: the
# web driver's words (T_SCREEN, screen_notes) must not change a thing here.
# The system prompt changed on purpose with the funnel (the needs numbered,
# need_no in the answer format); the turn prompts did not.
check "loop: on Android the turn prompt still says the phone screen, and nothing follows it but the texts" \
  "$(grep -A1 '^Below is ' "$T/dev/turn-0.txt")" \
  "Below is your phone screen now (shot-001, 540x1200 px).
Texts visible on the screen with their positions [x1,y1 - x2,y2] (aiming aid only):"
check "loop: on Android the system prompt has no key left" "$(grep -c '{{' "$R/steps/system-prompt.md")" "0"
check "loop: on Android the system prompt and the turn prompts are byte for byte what they were" \
  "$(for f in "$R/steps/system-prompt.md" "$T/dev/turn-0.txt" "$T/dev/turn-1.txt" "$T/dev/turn-2.txt"; do sum_of <"$f"; done | tr '\n' '|')" \
  "63373578 4299|1997987686 225|3765573516 416|1491356043 510|"
# The funnel's raw material: the need each step was for, the screen texts each
# screenshot came with, and the run's funnel.json.
check "loop: the persona's needs are numbered in the system prompt" \
  "$(grep -cx -- '- \*\*needs\*\*:' "$R/steps/system-prompt.md") $(grep -cx '  1\. Write a note saying hello world' "$R/steps/system-prompt.md")" "1 1"
check "loop: every step file has the need number" \
  "$(jq -cs '[.[].need_no]' "$R"/steps/shot-[0-9][0-9][0-9].json 2>/dev/null)" "[1,1,1]"
check "loop: every screenshot has its screen texts saved, exactly as the persona got them" \
  "$(cat "$R/steps/shot-001.hints.txt" 2>/dev/null)|$(ls "$R"/steps/shot-[0-9][0-9][0-9].hints.txt 2>/dev/null | wc -l | tr -d ' ')" \
  '- "Save" @ [50,100 - 150,130]|3'
check "loop: funnel.json: the need confirmed, nothing lost" \
  "$(jq -c '[.funnel, .id, .run, .outcome, .tracked, .judged, .needs[0].stage, .needs[0].segments, .needs[0].loss]' "$R/funnel.json" 2>/dev/null)" \
  '[1,"p1",1,"done",true,true,"confirmed",[{"from":"shot-001","to":"shot-003"}],null]'

# 2. A gesture the persona avoids, a reply that is not JSON, coordinates off
#    the screen, and the patience cap.
printf '%s\n' '# Raport' '' '## Problems' >"$T/dev/report"
loop_reset "$(turn '{"type": "long_press", "x": 100, "y": 200}')" \
  "this is not JSON at all" \
  "$(turn '{"type": "tap", "x": 900, "y": 10}')" \
  "$(turn '{"type": "tap", "x": 10, "y": 10}')" \
  "$(turn '{"type": "tap", "x": 20, "y": 20}')"
P2='{"id": "p2", "name": "Jan, 70", "language": "en", "start_state": "fresh", "needs": [], "avoids": ["long_press"], "patience": {"max_steps": 4}}'
R="$T/loop/p2/run-1"
rc="$(loop_run "$P2" "$R" 1)"
check "loop: an avoided gesture is not offered to the persona" "$(grep -c 'long_press' "$R/steps/system-prompt.md")" "0"
check "loop: an avoided gesture is refused and never reaches the device" \
  "$(calls_matching '^shell input swipe') $(sed -n 1p "$R/actions.log" | grep -c 'tego gestu nie używasz')" "0 1"
check "loop: a reply that is not JSON is logged as INVALID and the run goes on" "$(sed -n 2p "$R/actions.log" | cut -f3)" "INVALID"
check "loop: a tap off the screenshot is refused, not sent" \
  "$(sed -n 3p "$R/actions.log" | grep -c 'niepoprawne współrzędne') $(calls_matching '^shell input tap ')" "1 1"
check "loop: the persona's patience ends the run at 4 turns, not MAX_STEPS" \
  "$(jq -c '[.outcome, .steps]' "$R/summary.json") $(grep -c '^turn$' "$T/dev/model-calls")" '["limit",4] 4'
check "loop: with no needs there is no judge call" "$(grep -c '^judge$' "$T/dev/model-calls")" "0"
check "loop: with no needs, a need number the persona gives is null" \
  "$(jq -cs '[.[] | [has("need_no"), .need_no]]' "$R"/steps/shot-[0-9][0-9][0-9].json 2>/dev/null)" "[[true,null],[true,null],[true,null]]"
check "loop: a turn with no valid reply has no step file, but its screen texts are saved" \
  "$(ls "$R"/steps/shot-[0-9][0-9][0-9].json | wc -l | tr -d ' ') $(ls "$R"/steps/shot-[0-9][0-9][0-9].hints.txt 2>/dev/null | wc -l | tr -d ' ') $([ -f "$R/steps/shot-002.hints.txt" ] && echo shot-002)" \
  "3 4 shot-002"
check "loop: funnel.json of a run with no needs" "$(jq -c '[.outcome, .needs]' "$R/funnel.json" 2>/dev/null)" '["limit",[]]'

# 3. Three invalid replies in a row end the run as an error, and taint it.
loop_reset "nope" "still nope" "no JSON here"
R="$T/loop/p2/run-2"
rc="$(loop_run "$P2" "$R" 2)"
check "loop: three invalid replies end the run as a tainted error" \
  "$(jq -c '[.outcome, .steps, .tainted]' "$R/summary.json")" '["error",3,true]'
check "loop: funnel.json of a run that ended in an error, with no step file" \
  "$(jq -c '[.outcome, .tracked, .needs]' "$R/funnel.json" 2>/dev/null)" '["error",false,[]]'

# 4. A reset that fails loses the run, not the session.
loop_reset
R="$T/loop/p1/run-2"
rc="$(RESET_FAIL=1 loop_run "$P1" "$R" 2)"
check "loop: a failed reset is a skipped run, with no model call" \
  "$rc $(jq -r .outcome "$R/summary.json") $(wc -l <"$T/dev/model-calls" | tr -d ' ')" "1 skipped 0"
check "loop: a failed reset leaves the device's profile alone" "$(on_device) $(calls_matching 'font_scale 1.3')" "1.0 no  0"
check "loop: a skipped run has no funnel.json" "$([ -e "$R/funnel.json" ] && echo yes || echo no)" "no"

# --- the web driver, against a stand-in Node driver and curl ---------------------------------------
#
# lib/driver-web.sh talks to one long-lived Node process (engine/web/driver.mjs)
# over a Unix socket, one JSON request and one JSON reply per call, with curl.
# Both are replaced on PATH:
#   node  logs its arguments and its pid (node-args, node-pids), creates the
#         --socket path and execs sleep 300. FAKE_NODE_DIE=<msg> prints msg
#         to stderr and exits 1 instead. `node --version` says v26.0.0.
#   curl  logs each request body, keys sorted (calls), and "<cmd> <max-time>"
#         (times). It answers only when the --unix-socket path exists and
#         FAKE_WEB_DOWN is empty; otherwise it exits 7 as curl does when
#         nothing listens. A reply comes from the first line of reply-<cmd>
#         when that file has one ("EXIT <n>" makes curl exit n), else from the
#         defaults below: shot writes the file it is given, quit kills the
#         stand-in node and removes the socket.
# The web checks run in subshells, so the Android driver loaded above stays.

mkdir -p "$T/webbin" "$T/web"
cat >"$T/webbin/node" <<'EOF'
#!/bin/bash
W="${FAKE_WEB:?}"
[ "${1:-}" = --version ] && { echo v26.0.0; exit 0; }
{ printf 'args'; printf ' [%s]' "$@"; printf '\n'; } >>"$W/node-args"
echo $$ >>"$W/node-pids"
if [ -n "${FAKE_NODE_DIE:-}" ]; then
  printf '%s\n' "$FAKE_NODE_DIE" >&2
  exit 1
fi
sock=""
while [ $# -gt 0 ]; do
  [ "$1" = --socket ] && sock="${2:-}"
  shift
done
[ -z "$sock" ] || : >"$sock"
# Like the real driver, its command line names the socket (device_release
# signals only a process that does).
exec -a "node-standin --socket $sock" sleep 300
EOF
cat >"$T/webbin/curl" <<'EOF'
#!/bin/bash
W="${FAKE_WEB:?}"
[ "${1:-}" = --version ] && { echo 'curl 8.7.1 (stand-in)'; exit 0; }
sock="" maxt="" data="" outf=""
while [ $# -gt 0 ]; do
  case "$1" in
    --unix-socket) sock="$2"; shift ;;
    --max-time | -m) maxt="$2"; shift ;;
    --data-binary | --data | --data-raw | -d) data="$2"; shift ;;
    -o | --output) outf="$2"; shift ;;
    -H | --header | -X | --request | --connect-timeout | -w | --write-out) shift ;;
  esac
  shift
done
case "$data" in
  @-) body="$(cat)" ;;
  @*) body="$(cat "${data#@}")" ;;
  *) body="$data" ;;
esac
printf '%s\n' "$body" | jq -cS . >>"$W/calls" 2>/dev/null || printf 'NOT-JSON %s\n' "$body" >>"$W/calls"
cmd="$(printf '%s' "$body" | jq -r '.cmd // ""' 2>/dev/null)"
echo "$cmd $maxt" >>"$W/times"
if [ -n "${FAKE_WEB_DOWN:-}" ] || [ -z "$sock" ] || [ ! -e "$sock" ]; then
  echo "curl: (7) Failed to connect to localhost port 80 after 0 ms: Couldn't connect to server" >&2
  exit 7
fi
q="$W/reply-$cmd"
reply=""
if [ -s "$q" ]; then
  reply="$(head -n 1 "$q")"
  tail -n +2 "$q" >"$q.tmp" && mv "$q.tmp" "$q"
fi
case "$reply" in
  "EXIT "*) exit "${reply#EXIT }" ;;
  SLEEP)
    sleep "${maxt:-30}"
    echo "curl: (28) Operation timed out after ${maxt:-30}000 milliseconds with 0 bytes received" >&2
    exit 28
    ;;
esac
if [ -z "$reply" ]; then
  case "$cmd" in
    ping) reply='{"ok":true,"playwright":"1.65.1","browser":"Chromium 141.0"}' ;;
    device) reply='{"ok":true,"css_w":412,"css_h":839,"shot_w":540,"shot_h":1100,"name":"Pixel 7"}' ;;
    shot)
      printf 'fake-png' >"$(printf '%s' "$body" | jq -r .path)"
      reply='{"ok":true,"w":540,"h":1100,"reused":false}'
      ;;
    hints) reply='{"ok":true,"lines":[]}' ;;
    notes) reply='{"ok":true,"dialog":null,"picker":null}' ;;
    nodes) reply='{"ok":true,"tsv":""}' ;;
    ready) reply='{"ok":true,"ready":true}' ;;
    eval) reply='{"ok":true,"value":null}' ;;
    quit)
      while read -r p; do kill "$p" 2>/dev/null; done <"$W/node-pids"
      rm -f "$sock"
      reply='{"ok":true}'
      ;;
    *) reply='{"ok":true}' ;;
  esac
fi
if [ -n "$outf" ]; then printf '%s\n' "$reply" >"$outf"; else printf '%s\n' "$reply"; fi
EOF
chmod +x "$T/webbin/node" "$T/webbin/curl"

# web_env — in a subshell: the web driver instead of the Android one, the
# stand-ins on PATH, the settings load_config and device_check would have set,
# and a driver that is up (WEB_DIR with a socket in it).
web_env() {
  export PATH="$T/webbin:$PATH" FAKE_WEB="$T/web"
  export FAKE_WEB_DOWN="${FAKE_WEB_DOWN:-}" FAKE_NODE_DIE="${FAKE_NODE_DIE:-}"
  unset -f $DRIVER_FUNCTIONS adbs is_emulator ui_raw type_text ascii_for_input device_profile_file 2>/dev/null
  # shellcheck source=lib/driver-web.sh
  source "$DIR/lib/driver-web.sh"
  PLATFORM=web APP_ID=com.example.fake APP_NAME=Selftest APP_URL=http://127.0.0.1:8123/ APP_REPO="$T/web/repo"
  WEB_VIEWPORT="${WEB_VP:-phone}" WEB_ALLOWED_ORIGINS="" WEB_HEADED=0 WEB_TYPE_DELAY_MS=60 WEB_START_TIMEOUT=10
  APP_VERSION_CMD="" SHOT_WIDTH=540 SHOT_HEIGHT=1100 DEV_W=412 DEV_H=839 SCALE=0.762963 UI_HINTS=text
  mkdir -p "$T/web/up" && : >"$T/web/up/driver.sock"
  WEB_DIR="$T/web/up"
}
# web_reset — no calls logged, no replies queued, no stand-in node left.
web_reset() {
  [ ! -f "$T/web/node-pids" ] || while read -r p; do kill "$p" 2>/dev/null; done <"$T/web/node-pids"
  rm -f "$T/web"/reply-* "$T/web/node-args" "$T/web/node-pids"
  : >"$T/web/calls"
  : >"$T/web/times"
  : >"$T/web/err"
}
web_queue() { # web_queue <cmd> <reply>... — the next replies to <cmd>, in order
  local c="$1"
  shift
  printf '%s\n' "$@" >>"$T/web/reply-$c"
}
web_cmds() { jq -r .cmd "$T/web/calls" 2>/dev/null | tr '\n' ' '; }
web_ncalls() { grep -c . "$T/web/calls" | tr -d ' '; }
web_last() { tail -n 1 "$T/web/calls"; }
sorted() { jq -cS . <<<"$1"; }
# web_alive — how many stand-in nodes are still running (after up to 2 s).
web_alive() {
  local i p n
  for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    n=0
    [ ! -f "$T/web/node-pids" ] || while read -r p; do kill -0 "$p" 2>/dev/null && n=$((n + 1)); done <"$T/web/node-pids"
    [ "$n" = 0 ] && break
    sleep 0.1
  done
  echo "$n"
}
# node_arg <flag> — the value the last stand-in node start got for <flag>.
node_arg() { tail -n 1 "$T/web/node-args" 2>/dev/null | perl -ne 'BEGIN { $f = shift } print "$1\n" if /\[\Q$f\E\] \[([^\]]*)\]/' -- "$1"; }
mode_of() { perl -e 'printf "%o", (stat $ARGV[0])[2] & 0777' "$1" 2>/dev/null; }
mkdir -p "$T/web/repo"

# Engine-called functions with no driver to talk to are no-ops that succeed;
# hook helpers with no meaning on web fail where they are called, and say why.
web_reset
drv_out="$( (web_env; unset WEB_DIR; device_profile_recover; r1=$?; device_release; echo "$r1 $?") 2>/dev/null)"
check "web: device_profile_recover and device_release with no driver succeed and make no call" "$drv_out $(web_ncalls)" "0 0 0"
web_reset
drv_out="$( (web_env; export FAKE_WEB_DOWN=1; video_start "$T/web/v.webm"; echo "$? [${VIDEO_RECORDING:-}]") 2>/dev/null)"
check "web: video_start with the driver down still succeeds, and records nothing" "$drv_out" "0 []"
web_reset
drv_out="$( (web_env; video_start "$T/web/v.webm"; echo "$? [${VIDEO_RECORDING:-}] $(jq -r .path <<<"$(web_last)")") 2>/dev/null)"
check "web: video_start asks the driver to record into the file" "$drv_out" "0 [1] $T/web/v.webm"
# The files a file chooser offers: gallery_add copies a file into
# WEB_DIR/files (only this user can enter it), by its name; no driver call.
mkdir -p "$T/web/src"
printf 'one' >"$T/web/src/x.png"
printf 'ksiazka' >"$T/web/src/moja książka.pdf"
printf 'secret' >"$T/web/src/.secret"
web_reset
drv_out="$( (web_env; rm -rf "$T/web/up/files"; gallery_add "$T/web/src/x.png"; echo "$? $(cmp -s "$T/web/src/x.png" "$T/web/up/files/x.png" && echo same) $(mode_of "$T/web/up/files")") 2>/dev/null)"
check "web: gallery_add copies the file into WEB_DIR/files, a directory only this user can enter, and makes no call" \
  "$drv_out $(web_ncalls)" "0 same 700 0"
web_reset
drv_out="$( (web_env; rm -rf "$T/web/up/files"; gallery_add "$T/web/src/x.png"; cp "$T/web/src/x.png" "$T/web/src/keep.png"; printf 'two' >"$T/web/src/x.png"; gallery_add "$T/web/src/x.png"; r=$?; mv "$T/web/src/keep.png" "$T/web/src/x.png"; echo "$r $(cat "$T/web/up/files/x.png") $(ls -A "$T/web/up/files" | wc -l | tr -d ' ')") 2>/dev/null)"
check "web: gallery_add of the same name again refreshes the copy" "$drv_out" "0 two 1"
web_reset
drv_out="$( (web_env; rm -rf "$T/web/up/files"; gallery_add "$T/web/src/moja książka.pdf"; echo "$? $(cmp -s "$T/web/src/moja książka.pdf" "$T/web/up/files/moja książka.pdf" && echo same)") 2>/dev/null)"
check "web: gallery_add keeps a name with a space and Polish letters" "$drv_out" "0 same"
web_reset
drv_out="$( (web_env; rm -rf "$T/web/up/files"; gallery_add "$T/web/src/none.png"; echo "$? $(ls -A "$T/web/up/files" 2>/dev/null | wc -l | tr -d ' ')") 2>"$T/web/err")"
check "web: gallery_add of a missing file fails and says so" \
  "$drv_out $(grep -c 'gallery_add: no such file' "$T/web/err") $(web_ncalls)" "1 0 1 0"
web_reset
drv_out="$( (web_env; rm -rf "$T/web/up/files"; unset WEB_DIR; gallery_add "$T/web/src/x.png"; r1=$?; gallery_clear; echo "$r1 $? $([ -e "$T/web/up/files" ] || echo none)") 2>"$T/web/err")"
check "web: gallery_add and gallery_clear with no driver running fail, and say so" \
  "$drv_out $(grep -c 'gallery_add: the web driver is not running' "$T/web/err") $(web_ncalls)" "1 1 none 1 0"
web_reset
drv_out="$( (web_env; rm -rf "$T/web/up/files"; gallery_add "$T/web/src/.secret"; echo "$? $([ -e "$T/web/up/files/.secret" ] || echo not-copied)") 2>"$T/web/err")"
check "web: gallery_add refuses a file whose name starts with a dot" \
  "$drv_out $(grep -c 'gallery_add: a file whose name starts with a dot is not offered: .secret' "$T/web/err")" "1 not-copied 1"
web_reset
drv_out="$( (web_env; rm -rf "$T/web/up/files"; gallery_add "$T/web/src/x.png" && gallery_add "$T/web/src/moja książka.pdf" && gallery_clear; echo "$? $([ -d "$T/web/up/files" ] && echo dir) $(ls -A "$T/web/up/files" 2>/dev/null | wc -l | tr -d ' ') $(mode_of "$T/web/up/files")") 2>/dev/null)"
check "web: gallery_clear empties WEB_DIR/files and keeps it, only for this user, with no call" \
  "$drv_out $(web_ncalls)" "0 dir 0 700 0"
web_reset
drv_out="$( (web_env; keyboard_hide; echo $?) 2>/dev/null)"
check "web: keyboard_hide has no keyboard to hide" "$drv_out $(web_ncalls)" "0 0"

# The profile: the persona's goes on through the driver; the default comes back
# even when the driver is gone.
web_reset
drv_out="$( (web_env; device_profile_apply 1.3 true; echo $?) 2>/dev/null)"
check "web: device_profile_apply sends the font scale and the theme" \
  "$drv_out $(jq -c '[.cmd, (.font_scale * 10 | round), .dark]' <<<"$(web_last)")" '0 ["profile",13,true]'
web_reset
drv_out="$( (web_env; export FAKE_WEB_DOWN=1; device_profile_apply 1.3 true; r1=$?; device_profile_restore; echo "$r1 $?") 2>/dev/null)"
check "web: with the driver down, the apply fails and the restore does not" "$drv_out" "1 0"
web_reset
drv_out="$( (web_env; device_profile_restore; echo $?) 2>/dev/null)"
check "web: device_profile_restore puts back 1.0 and the light theme" \
  "$drv_out $(jq -c '[.cmd, (.font_scale * 10 | round), .dark]' <<<"$(web_last)")" '0 ["profile",10,false]'

# --- web preflight: the driver process ---

web_reset
: >"$RUNS_DIR/.web-driver.log"
(
  web_env
  unset WEB_DIR
  R="$T/web/pre"
  : >"$R"
  device_check || exit 1
  sock="$(node_arg --socket)"
  {
    echo "size=$DEV_W $DEV_H $SCALE $SHOT_HEIGHT"
    echo "name=$(device_name)"
    echo "sock=$(basename "$sock") $([ "$(dirname "$sock")" = "$WEB_DIR" ] && echo in-WEB_DIR) $(mode_of "$WEB_DIR")"
    echo "pid=$([ "$(cat "$WEB_DIR/driver.pid" 2>/dev/null)" = "$(tail -n 1 "$T/web/node-pids")" ] && kill -0 "$(cat "$WEB_DIR/driver.pid")" && echo alive)"
    echo "dir=$WEB_DIR"
    echo "files=$(node_arg --files-dir) $(mode_of "$WEB_DIR/files")"
    echo "dl=$(node_arg --downloads-dir)"
  } >>"$R"
  : >"$T/web/calls"
  device_release
  echo "release=$? $(web_cmds)" >>"$R"
  : >"$T/web/calls"
  device_release
  echo "again=$? $(web_ncalls)" >>"$R"
) 2>"$T/web/err"
pre() { sed -n "s/^$1=//p" "$T/web/pre"; }
check "web preflight: device_check sets the CSS size, the scale and the screenshot height" "$(pre size)" "412 839 0.762963 1100"
check "web preflight: device_name is the browser and the device it emulates" "$(pre name)" "Chromium 141.0 (Pixel 7)"
check "web preflight: the socket is driver.sock in WEB_DIR, a directory only this user can enter" "$(pre sock)" "driver.sock in-WEB_DIR 700"
check "web preflight: driver.pid holds the running driver's pid" "$(pre pid)" "alive"
check "web preflight: the file chooser's files are WEB_DIR/files, made by device_check for this user only" \
  "$(pre files)" "$(pre dir)/files 700"
check "web preflight: downloads go to WEB_DIR/downloads" "$(pre dl)" "$(pre dir)/downloads"
check "web preflight: the driver is started on driver.mjs, for this shell, the app and the viewport" \
  "$(tail -n 1 "$T/web/node-args" 2>/dev/null | perl -ne 'print "driver.mjs" if m{^args \[[^\]]*/web/driver\.mjs\] }')|$(node_arg --parent)|$(node_arg --app-url)|$(node_arg --viewport)|$(node_arg --shot-width)|$(node_arg --type-delay)|$(grep -c '\[--headed\]' "$T/web/node-args" 2>/dev/null)" \
  "driver.mjs|$$|http://127.0.0.1:8123/|phone|540|60|0"
check "web preflight: device_release sends quit and leaves no driver and no directory" \
  "$(pre release) $(web_alive) $([ -n "$(pre dir)" ] && [ ! -e "$(pre dir)" ] && echo gone)" "0 quit  0 gone"
check "web preflight: a second device_release succeeds and makes no call" "$(pre again)" "0 0"

# A driver that dies at start (no Playwright, no browser): device_check stops,
# with the end of the driver's log, which each device_check starts afresh.
web_reset
msg="Executable doesn't exist at /x/chrome-headless-shell — run: npx playwright install chromium"
for i in 1 2; do
  drv_out="$( (web_env; unset WEB_DIR; export FAKE_NODE_DIE="$msg"; device_check; echo carried-on) 2>"$T/web/err")"
done
sock="$(node_arg --socket)"
check "web preflight: a driver that dies at start ends device_check with its log, and nothing is left" \
  "[$drv_out] $(grep -qF "$msg" "$T/web/err" && echo told) $(web_alive) $([ -n "$sock" ] && [ ! -e "$(dirname "$sock")" ] && echo gone)" \
  "[] told 0 gone"
check "web preflight: the driver's log is in RUNS_DIR, started afresh by each device_check" \
  "$(grep -cF "$msg" "$RUNS_DIR/.web-driver.log" 2>/dev/null)" "1"
# A driver that never answers ping: device_check gives up after
# WEB_START_TIMEOUT seconds and kills it.
web_reset
drv_out="$( (web_env; unset WEB_DIR; export FAKE_WEB_DOWN=1; WEB_START_TIMEOUT=1; device_check; echo carried-on) 2>"$T/web/err")"
sock="$(node_arg --socket)"
check "web preflight: a driver that never answers is killed, and device_check dies" \
  "[$drv_out] $(grep -q 'ERROR' "$T/web/err" && echo died) $(web_alive) $([ -n "$sock" ] && [ ! -e "$(dirname "$sock")" ] && echo gone)" \
  "[] died 0 gone"
# A socket that is there but never answers: each ping hangs until its
# --max-time. device_check keeps a deadline, so it still gives up after about
# WEB_START_TIMEOUT seconds, not after that many tries of 5 s each.
web_reset
web_queue ping SLEEP SLEEP SLEEP SLEEP SLEEP SLEEP SLEEP SLEEP SLEEP SLEEP
t0="$(date +%s)"
drv_out="$( (web_env; unset WEB_DIR; WEB_START_TIMEOUT=2; device_check; echo carried-on) 2>"$T/web/err")"
elapsed=$(($(date +%s) - t0))
check "web preflight: a ping that hangs ends device_check within WEB_START_TIMEOUT + 5 s" \
  "[$drv_out] $(grep -c 'did not answer within 2s' "$T/web/err") $([ "$elapsed" -le 7 ] && echo in-time || echo "took ${elapsed}s") $(web_alive)" \
  "[] 1 in-time 0"
# A driver that died long ago left its pid in driver.pid, and an unrelated
# process has it now: device_release must not signal it, nor wait for it.
web_reset
sleep 30 &
other=$!
drv_out="$( (web_env; echo "$other" >"$WEB_DIR/driver.pid"; device_release; echo "$? $([ -e "$T/web/up" ] || echo gone)") 2>/dev/null)"
check "web: device_release leaves a process that only reuses the driver's old pid alone" \
  "$drv_out $(kill -0 "$other" 2>/dev/null && echo alive) $(web_ncalls)" "0 gone alive 0"
kill "$other" 2>/dev/null
wait "$other" 2>/dev/null
# ps cuts a command line at the terminal's width when COLUMNS says so (procps
# does, on Linux): the driver's must still be recognised by its socket.
web_reset
drv_out="$( (web_env; unset WEB_DIR; export COLUMNS=40; device_check && : >"$T/web/calls" && device_release; echo "$? $(web_cmds)") 2>/dev/null)"
check "web: device_release recognises its driver however narrow ps thinks the screen is" \
  "$drv_out$(web_alive)" "0 quit 0"
# An allowed origin without its scheme allows nothing: device_check says so.
web_reset
drv_out="$( (web_env; unset WEB_DIR; WEB_ALLOWED_ORIGINS='https://login.example.org accounts.example.com'; device_check; device_release) 2>&1 >/dev/null)"
check "web preflight: a WEB_ALLOWED_ORIGINS entry that is not an origin is warned about" \
  "$(grep -c "WARNING: WEB_ALLOWED_ORIGINS: 'accounts.example.com'" <<<"$drv_out") $(grep -c 'login.example.org' <<<"$drv_out")" "1 0"

# The traps run.sh sets, now before device_check, in a shell sent TERM while
# a video records: it ends there, stops the video, puts the profile back and
# stops the driver, in that order.
web_reset
rm -f "$T/web/after-term"
PATH="$T/webbin:$PATH" FAKE_WEB="$T/web" RUNS_DIR="$RUNS_DIR" "$BASH" -c '
  source "$1/lib/common.sh"
  PLATFORM=web APP_ID=com.example.fake APP_NAME=Selftest APP_URL=http://127.0.0.1:8123/ APP_REPO="$2/repo"
  WEB_VIEWPORT=phone WEB_ALLOWED_ORIGINS="" WEB_HEADED=0 WEB_TYPE_DELAY_MS=60 WEB_START_TIMEOUT=10
  APP_VERSION_CMD="" SHOT_WIDTH=540 UI_HINTS=text
  source "$1/lib/device.sh"
  device_exit_traps
  device_check
  video_start "$2/v.webm"
  kill -TERM $$
  echo carried-on >"$2/after-term"' _ "$DIR" "$T/web" 2>/dev/null
check "web: TERM in the middle of a run ends the session, stops the video, restores, then stops the driver" \
  "$? $(web_cmds | tr ' ' '\n' | grep -xE 'video_stop|profile|quit' | tr '\n' ' ')$(web_alive)|$(cat "$T/web/after-term" 2>/dev/null)" \
  "143 video_stop profile quit 0|"

# app_install checks that APP_URL answers; app_version comes from APP_VERSION_CMD.
web_reset
drv_out="$( (web_env; app_install; echo $?) 2>/dev/null)"
check "web preflight: app_install checks that APP_URL is reachable" "$drv_out $(web_cmds)" "0 probe "
web_reset
web_queue probe '{"ok":false,"error":"connect ECONNREFUSED 127.0.0.1:8123"}'
drv_out="$( (web_env; app_install; echo carried-on) 2>"$T/web/err")"
check "web preflight: app_install dies when APP_URL is not reachable" \
  "$? [$drv_out] $(grep 'is not reachable' "$T/web/err" | grep -c 'http://127.0.0.1:8123/')" "1 [] 1"
printf '2.4.0\nbuild 7\n' >"$T/web/repo/VERSION"
check "web preflight: app_version is the first line APP_VERSION_CMD prints, run in APP_REPO" \
  "$( (web_env; APP_VERSION_CMD='cat VERSION'; app_version) 2>/dev/null)" "2.4.0"
check "web preflight: no APP_VERSION_CMD, no version" "$( (web_env; v="$(app_version)"; echo "$? [$v]") 2>/dev/null)" "0 []"
check "web preflight: a failing APP_VERSION_CMD gives no version and does not fail" \
  "$( (web_env; APP_VERSION_CMD='echo half; exit 3'; v="$(app_version)"; echo "$? [$v]") 2>/dev/null)" "0 []"

# --- web: what the persona does, through the stand-in ---
#
# web_act <action-json> — perform_action on web; prints "<description>|<rc>".
web_act() {
  (
    web_env
    sleep() { :; }
    out="$(perform_action "$1")"
    printf '%s|%s' "$out" "$?"
  ) 2>>"$T/web/err"
}
web_reset
check "web action: tap" "$(web_act '{"type": "tap", "x": 100, "y": 200}')" "stuknięcie w (100, 200)|0"
check "web action: a tap goes to the driver in screenshot pixels" "$(web_last)" "$(sorted '{"cmd":"act","type":"tap","x":100,"y":200,"persona":true}')"
web_reset
check "web action: a tap off the screenshot is refused, not sent" \
  "$(web_act '{"type": "tap", "x": 900, "y": 10}') $(web_ncalls)" "niepoprawne współrzędne (900, 10) — obraz ma 540x1100 px|1 0"
web_reset
check "web action: long_press" "$(web_act '{"type": "long_press", "x": 100, "y": 200}')" "przytrzymanie w (100, 200)|0"
check "web action: long_press is sent as one" "$(web_last)" "$(sorted '{"cmd":"act","type":"long_press","x":100,"y":200,"persona":true}')"
web_reset
check "web action: swipe" "$(web_act '{"type": "swipe", "x1": 270, "y1": 900, "x2": 270, "y2": 300}')" "przesunięcie palcem z (270, 900) do (270, 300)|0"
check "web action: swipe is sent with both ends" "$(web_last)" "$(sorted '{"cmd":"act","type":"swipe","x1":270,"y1":900,"x2":270,"y2":300,"persona":true}')"
web_reset
check "web action: a swipe that ends off the screenshot is refused, not sent" \
  "$(web_act '{"type": "swipe", "x1": 270, "y1": 900, "x2": 270, "y2": 5000}') $(web_ncalls)" "niepoprawne współrzędne przesunięcia|1 0"
web_reset
check "web action: scroll up, and down by default" \
  "$(web_act '{"type": "scroll", "direction": "up"}') $(web_act '{"type": "scroll"}')" "przewinięcie (up)|0 przewinięcie (down)|0"
check "web action: scroll is sent with its direction" "$(jq -c '[.cmd, .type, .direction, .persona]' "$T/web/calls" | tr '\n' ' ')" \
  '["act","scroll","up",true] ["act","scroll","down",true] '
web_reset
check "web action: typing keeps every character, and says so without an ASCII note" \
  "$(web_act '{"type": "type", "text": "Zażółć gęślą jaźń"}')" "wpisano tekst: Zażółć gęślą jaźń|0"
check "web action: the text reaches the driver byte for byte" \
  "$(jq -r '[.cmd, .type, .text, .persona] | map(tostring) | join("|")' <<<"$(web_last)")" "act|type|Zażółć gęślą jaźń|true"
web_reset
long="$(printf 'abcdefghij%.0s' $(seq 1 100))"
web_act "$(jq -cn --arg t "$long" '{type: "type", text: $t}')" >/dev/null
web_act '{"type": "type", "text": "short"}' >/dev/null
# The driver allows 15 s + (delay + 20 ms) a character; curl gets 30 s + twice
# the per-character part, so it always outlasts the driver: 1000 characters at
# 60 ms are 30 + 1000 x 80 x 2 / 1000 = 190 s, "short" stays at 30 s.
check "web action: typing gets a --max-time of 30 s + 2 x (delay + 20 ms) a character" \
  "$(awk '$1 == "act" { printf "%s ", $2 }' "$T/web/times")" "190 30 "
web_reset
check "web action: an empty text is refused, not sent" "$(web_act '{"type": "type", "text": ""}') $(web_ncalls)" "pusty tekst do wpisania|1 0"
web_reset
check "web action: back" "$(web_act '{"type": "back"}')" "Wstecz w przeglądarce|0"
check "web action: back is sent" "$(web_last)" "$(sorted '{"cmd":"act","type":"back","persona":true}')"
web_queue act '{"ok":true,"history":false}' '{"ok":true,"popup":"closed"}'
check "web action: back with nowhere to go, and back that closes a tab" \
  "$(web_act '{"type": "back"}') / $(web_act '{"type": "back"}')" \
  "Wstecz w przeglądarce — nie ma dokąd wrócić|0 / Wstecz w przeglądarce (karta zamknięta, powrót do poprzedniej)|0"
web_reset
check "web action: enter" "$(web_act '{"type": "enter"}') $(web_last)" "Enter na klawiaturze|0 $(sorted '{"cmd":"act","type":"enter","persona":true}')"
web_reset
check "web action: wait makes no call" "$(web_act '{"type": "wait"}') $(web_ncalls)" "odczekanie 3 s|0 0"
check "web action: done and give_up end the run and make no call" \
  "$(web_act '{"type": "done", "reason": "x"}') $(web_act '{"type": "give_up", "reason": "x"}') $(web_ncalls)" "done|2 give_up|2 0"
web_reset
check "web action: paste" "$(web_act '{"type": "paste"}') $(web_last)" "wklejono ze schowka|0 $(sorted '{"cmd":"act","type":"paste","persona":true}')"
web_queue act '{"ok":true,"pasted":false}'
check "web action: paste with nothing on the clipboard" "$(web_act '{"type": "paste"}')" "schowek jest pusty|0"
web_reset
check "web action: scroll at a point names the point and sends it" \
  "$(web_act '{"type": "scroll", "direction": "down", "x": 400, "y": 300}') $(web_last)" \
  "przewinięcie (down) w punkcie (400, 300)|0 $(sorted '{"cmd":"act","type":"scroll","direction":"down","x":400,"y":300,"persona":true}')"
web_reset
check "web action: scroll at a point off the screenshot is refused, not sent" \
  "$(web_act '{"type": "scroll", "direction": "up", "x": 99999, "y": 5}' | cut -d' ' -f1-2) $(web_ncalls)" "niepoprawne współrzędne 0"
web_reset
check "web action: delete presses Backspace the number of times asked" \
  "$(web_act '{"type": "delete", "count": 7}') $(web_last)" \
  "skasowano znaki przed kursorem (Backspace ×7)|0 $(sorted '{"cmd":"act","type":"delete","count":7,"persona":true}')"
web_reset
check "web action: delete with no count, a junk count, 0, and too many" \
  "$(web_act '{"type": "delete"}') $(web_act '{"type": "delete", "count": "lots"}') $(web_act '{"type": "delete", "count": 0}') $(web_act '{"type": "delete", "count": 5000}')" \
  "skasowano znaki przed kursorem (Backspace ×1)|0 skasowano znaki przed kursorem (Backspace ×1)|0 skasowano znaki przed kursorem (Backspace ×1)|0 skasowano znaki przed kursorem (Backspace ×200)|0"
web_queue act '{"ok":true,"deleted":0,"no_field":true}'
check "web action: delete with no field in focus says nothing was erased" \
  "$(web_act '{"type": "delete", "count": 3}')" "nic nie skasowano: żadne pole tekstowe nie ma fokusu|0"
web_reset
# A persona once tried to erase by typing "\b": the log shows each as ⌫.
check "web action: a Backspace typed as \\b shows as ⌫ in the description" \
  "$(web_act '{"type": "type", "text": "ab\bc"}')" "wpisano tekst: ab⌫c|0"
web_reset
check "web action: an unknown type is refused, not sent" "$(web_act '{"type": "fly"}') $(web_ncalls)" "nieznany typ akcji: 'fly'|1 0"

# What the driver reports about an action becomes the persona's words.
tap='{"type": "tap", "x": 100, "y": 200}'
web_reset
web_queue act '{"ok":true,"blocked":true}' \
  '{"ok":true,"dialog":{"type":"confirm","message":"Delete this note?","default":""}}' \
  '{"ok":true,"popup":"opened"}' \
  '{"ok":true,"picker":"select"}'
check "web action: a link that leaves the app" "$(web_act "$tap")" \
  "stuknięcie w (100, 200) — link prowadzi poza aplikację; środowisko testowe go nie otwiera|0"
check "web action: a tap that opens a browser message box" "$(web_act "$tap")" \
  "stuknięcie w (100, 200) — otworzyło się okno przeglądarki (opis przy następnym ekranie)|0"
check "web action: a tap that opens a tab" "$(web_act "$tap")" "stuknięcie w (100, 200) — otworzyła się nowa karta|0"
check "web action: a tap on a field whose picker the screenshot cannot show" "$(web_act "$tap")" \
  "stuknięcie w (100, 200) — to pole otwiera okno wyboru przeglądarki, którego zrzut nie pokazuje [rig]; wpisz wybraną wartość akcją type|0"
# A file chooser: the files on the device, picked by name with type.
web_reset
web_queue act '{"ok":true,"chooser":"opened"}' \
  '{"ok":true,"picked":"a.zip"}' \
  '{"ok":true,"files":["a.zip","b.jpg"]}' \
  '{"ok":true,"files":[]}' \
  '{"ok":true,"closed":"chooser"}' \
  '{"ok":true,"chooser":"gone"}' \
  '{"ok":true,"picked":"a.zip","dialog":{"type":"alert","message":"Uploaded!","default":""}}'
check "web action: a tap that opens a file chooser" "$(web_act "$tap")" \
  "stuknięcie w (100, 200) — otworzyło się okno wyboru pliku, którego zrzut nie pokazuje [rig]; nazwę pliku wpisz akcją type|0"
check "web action: typing into a file chooser picks the file the driver names" "$(web_act '{"type": "type", "text": "a"}')" \
  "wybrano plik: a.zip|0"
check "web action: typing a name the chooser does not have lists the files it has" "$(web_act '{"type": "type", "text": "kiwi"}')" \
  "nie ma pliku „kiwi” — do wyboru: a.zip, b.jpg|1"
check "web action: typing into a file chooser with no files says there are none" "$(web_act '{"type": "type", "text": "kiwi"}')" \
  "nie ma pliku „kiwi” — nie ma żadnych plików do wyboru [rig]|1"
check "web action: back closes a file chooser" "$(web_act '{"type": "back"}')" "Wstecz: okno wyboru pliku zamknięte|0"
check "web action: a file chooser that went away before the pick" "$(web_act '{"type": "type", "text": "a.zip"}')" \
  "okno wyboru pliku zamknęło się, zanim wybrano plik|1"
check "web action: a pick that opens a message box says so" "$(web_act '{"type": "type", "text": "a.zip"}')" \
  "wybrano plik: a.zip — otworzyło się okno przeglądarki (opis przy następnym ekranie)|0"
web_reset
web_queue act "$(jq -cn '{ok: true, files: [range(1; 61) | "f\(.).txt"]}')"
check "web action: a file chooser's no-match names at most 50 files, the first ones" \
  "$(web_act '{"type": "type", "text": "kiwi"}' | grep -o 'f[0-9]*\.txt' | sed -n '$=;$p' | tr '\n' ' ')" "50 f50.txt "
# A download the action started is told with it, whatever the action said.
web_reset
web_queue act '{"ok":true,"downloaded":["ksiazka.pdf"]}' \
  '{"ok":true,"downloaded":["a.pdf","b.pdf"]}' \
  '{"ok":true,"answered":"accepted","downloaded":["a.pdf"]}' \
  '{"ok":true,"chooser":"gone","downloaded":["a.pdf"]}'
check "web action: a tap that downloads a file" "$(web_act "$tap")" "stuknięcie w (100, 200) — pobrano plik: ksiazka.pdf|0"
check "web action: a tap that downloads two files" "$(web_act "$tap")" "stuknięcie w (100, 200) — pobrano pliki: a.pdf, b.pdf|0"
check "web action: a message box accepted with OK that starts a download" "$(web_act '{"type": "enter"}')" \
  "Enter: okno przeglądarki zatwierdzone (OK) — pobrano plik: a.pdf|0"
check "web action: a download keeps a failed action's return code" "$(web_act '{"type": "type", "text": "a.zip"}')" \
  "okno wyboru pliku zamknęło się, zanim wybrano plik — pobrano plik: a.pdf|1"
# A file name with a line break would break the action log's one line.
web_reset
web_queue act '{"ok":true,"picked":"a\nb.zip"}' '{"ok":true,"files":["a\nb.zip","c.jpg"]}' '{"ok":true,"downloaded":["x\r\ny.pdf"]}'
check "web action: a picked file's name with a line break stays on one line" "$(web_act '{"type": "type", "text": "a"}')" \
  "wybrano plik: a b.zip|0"
check "web action: a no-match's file names with a line break stay on one line" "$(web_act '{"type": "type", "text": "kiwi"}')" \
  "nie ma pliku „kiwi” — do wyboru: a b.zip, c.jpg|1"
check "web action: a downloaded file's name with a line break stays on one line" "$(web_act "$tap")" \
  "stuknięcie w (100, 200) — pobrano plik: x y.pdf|0"
web_reset
web_queue act '{"ok":true,"selected":"Banana"}' '{"ok":true,"options":["Apple","Banana","Cherry"]}'
check "web action: typing into an open list picks from it" "$(web_act '{"type": "type", "text": "Banana"}')" "wybrano z listy: Banana|0"
check "web action: typing what the list does not have names what it does" "$(web_act '{"type": "type", "text": "Kiwi"}')" \
  "na liście nie ma pozycji „Kiwi” — do wyboru: Apple, Banana, Cherry|1"
web_reset
web_queue act '{"ok":true,"refused":"dialog"}' '{"ok":true,"answered":"accepted"}' '{"ok":true,"answered":"dismissed"}'
check "web action: a gesture while a message box is open is refused" "$(web_act "$tap")" \
  "najpierw odpowiedz na okno przeglądarki: Enter = OK, Wstecz = Anuluj|1"
check "web action: enter and back answer a message box" \
  "$(web_act '{"type": "enter"}') / $(web_act '{"type": "back"}')" \
  "Enter: okno przeglądarki zatwierdzone (OK)|0 / Wstecz: okno przeglądarki zamknięte (Anuluj)|0"
# A message box the typing itself opened stops it: the persona hears how much
# went in (the driver counts characters, so Polish letters count as one).
web_reset
web_queue act '{"ok":true,"dialog":{"type":"alert","message":"Three!","default":""},"typed":4}' \
  '{"ok":true,"dialog":{"type":"alert","message":"One!","default":""},"typed":1}'
check "web action: typing cut short by a message box says how much went in" \
  "$(web_act '{"type": "type", "text": "Zażółć gęślą"}') / $(web_act '{"type": "type", "text": "xyz"}')" \
  "wpisano tekst: Zażó (przerwane po 4 znakach) — otworzyło się okno przeglądarki (opis przy następnym ekranie)|0 / wpisano tekst: x (przerwane po 1 znaku) — otworzyło się okno przeglądarki (opis przy następnym ekranie)|0"
web_reset
check "web action: with the driver down, an action fails and says so" \
  "$(FAKE_WEB_DOWN=1 web_act "$tap")" "nie udało się wykonać akcji: sterownik przeglądarki nie odpowiada|1"
web_reset
check "web action: on a desktop viewport a tap is a click and a swipe is a mouse drag" \
  "$(WEB_VP=desktop web_act "$tap") / $(WEB_VP=desktop web_act '{"type": "swipe", "x1": 270, "y1": 900, "x2": 270, "y2": 300}')" \
  "kliknięcie w (100, 200)|0 / przeciągnięcie myszą z (270, 900) do (270, 300)|0"

# --- web: what is on the screen but not on the screenshot ---
#
# web_notes <notes-reply> — screen_notes with the driver answering that.
web_notes() {
  web_reset
  web_queue notes "$1"
  (web_env; screen_notes) 2>>"$T/web/err"
}
check "web notes: nothing open, nothing said" "[$(web_notes '{"ok":true,"dialog":null,"picker":null}')] $(web_cmds)" "[] notes "
check "web notes: with the driver down, nothing said, and no failure" \
  "$(web_reset; (web_env; export FAKE_WEB_DOWN=1; n="$(screen_notes)"; echo "$? [$n]") 2>/dev/null)" "0 []"
check "web notes: an alert" "$(web_notes '{"ok":true,"dialog":{"type":"alert","message":"Saved!","default":""},"picker":null}')" \
  'A browser message box is open (it is not on the screenshot): "Saved!". Its only button is OK: answer with {"type": "enter"}.'
check "web notes: a confirmation" "$(web_notes '{"ok":true,"dialog":{"type":"confirm","message":"Delete this note?","default":""},"picker":null}')" \
  'A browser message box is open (it is not on the screenshot): "Delete this note?". Buttons: OK and Cancel. OK = {"type": "enter"}, Cancel = {"type": "back"}.'
check "web notes: a question with a field" "$(web_notes '{"ok":true,"dialog":{"type":"prompt","message":"Your name?","default":"Ala"},"picker":null}')" \
  'A browser message box is open (it is not on the screenshot): "Your name?". Buttons: OK and Cancel. OK = {"type": "enter"}, Cancel = {"type": "back"}. The field holds "Ala"; {"type": "type", "text": "..."} fills it.'
check "web notes: a message's line breaks are flattened" \
  "$(web_notes '{"ok":true,"dialog":{"type":"alert","message":"First line\nsecond line","default":""},"picker":null}')" \
  'A browser message box is open (it is not on the screenshot): "First line second line". Its only button is OK: answer with {"type": "enter"}.'
check "web notes: a message is cut at 500 characters" \
  "$(web_notes "$(jq -cn --arg m "$(printf 'x%.0s' $(seq 1 600))" '{ok: true, dialog: {type: "alert", message: $m, default: ""}, picker: null}')" |
    perl -ne 'print length($1) if /screenshot\): "(x+)"/')" "500"
check "web notes: an open list, with the chosen item" \
  "$(web_notes '{"ok":true,"dialog":null,"picker":{"type":"select","options":[{"label":"Apple","selected":false},{"label":"Banana","selected":true},{"label":"Cherry","selected":false}]}}')" \
  'A list to choose from is open (the browser shows it outside the page, so it is not on the screenshot): "Apple", "Banana" (chosen), "Cherry". To choose: {"type": "type", "text": "<an item>"}; {"type": "back"} closes it.'
check "web notes: a list names at most 50 items" \
  "$(web_notes "$(jq -cn '{ok: true, dialog: null, picker: {type: "select", options: [range(1; 61) | {label: "Item \(.)", selected: false}]}}')" |
    grep -o '"Item [0-9]*"' | wc -l | tr -d ' ')" "50"
check "web notes: a file chooser names the files on the phone and how to pick one" \
  "$(web_notes '{"ok":true,"dialog":null,"picker":{"type":"file","files":["a.zip","b.jpg"],"multiple":false},"downloads":[]}')" \
  'A file chooser is open (the browser shows it outside the page, so it is not on the screenshot). Files on this phone: "a.zip", "b.jpg". To pick one: {"type": "type", "text": "<file name>"}; {"type": "back"} closes it without a file.'
check "web notes: a file chooser on a desktop viewport, the files on this computer" \
  "$(WEB_VP=desktop web_notes '{"ok":true,"dialog":null,"picker":{"type":"file","files":["a.zip","b.jpg"],"multiple":true},"downloads":[]}')" \
  'A file chooser is open (the browser shows it outside the page, so it is not on the screenshot). Files on this computer: "a.zip", "b.jpg". To pick one: {"type": "type", "text": "<file name>"}; {"type": "back"} closes it without a file.'
check "web notes: a file chooser's file name with a line break stays on one line" \
  "$(web_notes '{"ok":true,"dialog":null,"picker":{"type":"file","files":["a\nb.zip"],"multiple":false},"downloads":[]}')" \
  'A file chooser is open (the browser shows it outside the page, so it is not on the screenshot). Files on this phone: "a b.zip". To pick one: {"type": "type", "text": "<file name>"}; {"type": "back"} closes it without a file.'
check "web notes: a file chooser with no files to pick" \
  "$(web_notes '{"ok":true,"dialog":null,"picker":{"type":"file","files":[],"multiple":false},"downloads":[]}')" \
  'A file chooser is open (the browser shows it outside the page, so it is not on the screenshot). There are no files on this phone to pick [rig]. {"type": "back"} closes it.'
check "web notes: a file chooser names at most 50 files, the first ones" \
  "$(web_notes "$(jq -cn '{ok: true, dialog: null, picker: {type: "file", files: [range(1; 61) | "f\(.).txt"], multiple: false}, downloads: []}')" |
    grep -o '"f[0-9]*\.txt"' | sed -n '$=;$p' | tr '\n' ' ')" '50 "f50.txt" '
check "web notes: a download, with its size" \
  "$(web_notes '{"ok":true,"dialog":null,"picker":null,"downloads":[{"name":"ksiazka.pdf","bytes":1258291,"size":"1.2 MB"}]}')" \
  'The browser has downloaded a file: "ksiazka.pdf" (1.2 MB). The test rig cannot open downloaded files [rig].'
check "web notes: a download with no size given has no parenthesis" \
  "$(web_notes '{"ok":true,"dialog":null,"picker":null,"downloads":[{"name":"a.pdf","bytes":12}]}')" \
  'The browser has downloaded a file: "a.pdf". The test rig cannot open downloaded files [rig].'
check "web notes: two downloads are two lines" \
  "$(web_notes '{"ok":true,"dialog":null,"picker":null,"downloads":[{"name":"a.pdf","bytes":12,"size":"12 B"},{"name":"b.pdf","bytes":2048,"size":"2 kB"}]}')" \
  'The browser has downloaded a file: "a.pdf" (12 B). The test rig cannot open downloaded files [rig].
The browser has downloaded a file: "b.pdf" (2 kB). The test rig cannot open downloaded files [rig].'
check "web notes: a message box and a download, the box first" \
  "$(web_notes '{"ok":true,"dialog":{"type":"alert","message":"Saved!","default":""},"picker":null,"downloads":[{"name":"a.pdf","bytes":12,"size":"12 B"}]}')" \
  'A browser message box is open (it is not on the screenshot): "Saved!". Its only button is OK: answer with {"type": "enter"}.
The browser has downloaded a file: "a.pdf" (12 B). The test rig cannot open downloaded files [rig].'
check "web notes: a download's name has its line breaks flattened" \
  "$(web_notes '{"ok":true,"dialog":null,"picker":null,"downloads":[{"name":"a\nb.pdf","bytes":12}]}')" \
  'The browser has downloaded a file: "a b.pdf". The test rig cannot open downloaded files [rig].'
check "web notes: no downloads, nothing said" "[$(web_notes '{"ok":true,"dialog":null,"picker":null,"downloads":[]}')]" "[]"
check "web notes: a date picker says how to type the date" \
  "$(web_notes '{"ok":true,"dialog":null,"picker":{"type":"date"}}' | grep -c '{"type": "type"')" "1"
# A real session: told to type "2026-11-21", the persona reported the date
# format as fiddly, an artifact the synthesis then had to throw out.
check "web notes: a date picker says the typed form is the rig's, not the app's" \
  "$(web_notes '{"ok":true,"dialog":null,"picker":{"type":"date"}}' | grep -c 'is how the test rig sets the picker, NOT something the app asks of you')" "1"
check "web notes: a date picker's example is the driver's, the fixed one only without it" \
  "$(web_notes '{"ok":true,"dialog":null,"picker":{"type":"date","example":"2031-04-09"}}' | grep -c '"text": "2031-04-09"') $(web_notes '{"ok":true,"dialog":null,"picker":{"type":"time","example":"08:05"}}' | grep -c '"text": "08:05"') $(web_notes '{"ok":true,"dialog":null,"picker":{"type":"date"}}' | grep -c '"text": "2026-11-21"')" "1 1 1"

# --- web: what the persona and the hooks read ---

web_reset
web_queue hints '{"ok":true,"lines":["- \"Save note\" @ [131,262 - 393,341]","- \"Cancel\" @ [10,20 - 30,40]"]}'
check "web: ui_hints passes the driver's lines through" \
  "$( (web_env; ui_hints) 2>/dev/null)|$(jq -c '[.cmd, .mode, .persona]' <<<"$(web_last)")" \
  '- "Save note" @ [131,262 - 393,341]
- "Cancel" @ [10,20 - 30,40]|["hints","text",true]'
web_reset
check "web: ui_hints asks for labels too with UI_HINTS=full" \
  "$( (web_env; UI_HINTS=full; ui_hints) >/dev/null 2>&1; jq -r .mode <<<"$(web_last)")" "full"
web_reset
check "web: ui_hints makes no call with UI_HINTS=none" "$( (web_env; UI_HINTS=none; h="$(ui_hints)"; echo "$? [$h]") 2>/dev/null) $(web_ncalls)" "0 [] 0"
web_reset
web_queue nodes '{"ok":true,"tsv":"1\t100\t200\t300\t260\tSave\t\n0\t0\t0\t24\t24\t\tClose"}'
check "web: ui_nodes is the driver's TSV" "$( (web_env; ui_nodes) 2>/dev/null)" "$(printf '1\t100\t200\t300\t260\tSave\t\n0\t0\t0\t24\t24\t\tClose')"
web_reset
web_queue nodes '{"ok":true,"tsv":"1\t0\t0\t10\t10\tA\t\n1\t0\t20\t10\t30\tB\t"}' \
  '{"ok":true,"tsv":"1\t0\t0\t10\t10\tB\t\n1\t0\t20\t10\t30\tC\t"}' \
  '{"ok":true,"tsv":"1\t0\t0\t10\t10\tC\t"}'
check "web: ui_collect reads, scrolls and reads until nothing is new" \
  "$( (web_env; sleep() { :; }; ui_collect) 2>/dev/null | tr '\n' ' ')$(grep -c "$(sorted '{"cmd":"scroll_css","direction":"down"}')" "$T/web/calls")" "A B C 2"

# The hooks' helpers, each one driver command.
web_reset
drv_out="$( (web_env; app_stop && app_clear && app_set_locale pl-PL && app_start && tap_dev 10 20 && echo ok) 2>/dev/null)"
check "web hooks: app_stop, app_clear, app_set_locale, app_start and tap_dev" "$drv_out $(web_cmds)" "ok pages_close context_new locale start tap_css "
check "web hooks: the locale and the tap's CSS pixels" "$(jq -c 'select(.cmd == "locale" or .cmd == "tap_css")' "$T/web/calls" | tr '\n' ' ')" \
  "$(sorted '{"cmd":"locale","locale":"pl-PL"}') $(sorted '{"cmd":"tap_css","x":10,"y":20}') "
web_reset
drv_out="$( (web_env; app_wait_ready 5; echo $?) 2>/dev/null)"
check "web hooks: app_wait_ready waits in the driver, and curl gives it 10 s more" \
  "$drv_out $(web_last) $(awk '$1 == "ready" { print $2 + 0 }' "$T/web/times")" "0 $(sorted '{"cmd":"ready","timeout_s":5}') 15"
web_reset
web_queue ready '{"ok":true,"ready":false}'
drv_out="$( (web_env; app_wait_ready 5; echo $?) 2>"$T/web/err")"
check "web hooks: an app that never gets ready is a log line and 1" \
  "$drv_out $(grep -c 'com.example.fake did not become ready within 5s' "$T/web/err")" "1 1"
web_reset
drv_out="$( (web_env; app_restart; echo $?) 2>/dev/null)"
check "web hooks: app_restart closes the pages, starts the app and waits for it" \
  "$drv_out $(web_cmds)$(jq -r 'select(.cmd == "ready") | .timeout_s' "$T/web/calls")" "0 pages_close start ready 90"
web_reset
printf 'Kopiuj ąę „cytat”\ndruga linia' >"$T/web/clip.txt"
drv_out="$( (web_env; clipboard_set "$T/web/clip.txt"; echo $?) 2>/dev/null)"
check "web hooks: clipboard_set hands the file's text to the driver, byte for byte" \
  "$drv_out $(jq -r .cmd <<<"$(web_last)") $([ "$(jq -r .text <<<"$(web_last)")" = "$(cat "$T/web/clip.txt")" ] && echo same)" "0 clipboard same"
web_reset
web_queue eval '{"ok":true,"value":"3"}' '{"ok":true,"value":{"notes":2}}'
check "web hooks: web_eval prints a string as it is and anything else as JSON" \
  "$( (web_env; web_eval 'localStorage.getItem("n")'; web_eval '({notes: 2})') 2>/dev/null | tr '\n' ' ')$(jq -r .expr "$T/web/calls" | head -1)" \
  '3 {"notes":2} localStorage.getItem("n")'

# --- web: a whole persona run, with no browser and no model ---
#
# The stand-in model and its queue are the Android run's (loop_reset, turn).
# web_loop_run <persona-json> <run-dir> <run-number> — prints run_persona's exit code.
web_loop_run() {
  (
    web_env
    sleep() { :; }
    WEB_VIEWPORT=phone
    platform_terms
    CLAUDE_BIN="$T/stub-loop-claude"
    BRIEF_FILE="$T/loop/brief.md" STATE_PERSONA_fresh="You have just opened the app."
    MAX_STEPS=10 SETTLE_SECONDS=0 POST_STALL_WAIT=0 CAPTURE_SETTLE_SECONDS=0 STATE_MAX_CHARS=24000
    MODEL_PERSONA=stub MODEL_JUDGE=stub
    reset_app() { app_clear && app_start; }
    run_persona "$1" "$2" "$3"
    echo "$?"
  ) 2>>"$T/web/loop-log"
}
web_reset
printf '%s\n' '# Raport' '' '## Problems' >"$T/dev/report"
loop_reset "$(turn '{"type": "tap", "x": 100, "y": 200}')" \
  "$(turn '{"type": "enter"}')" \
  "$(turn '{"type": "done", "reason": "all set"}')"
web_queue hints '{"ok":true,"lines":["- \"Delete\" @ [50,100 - 150,130]"]}' \
  '{"ok":true,"lines":["- \"Delete\" @ [50,100 - 150,130]"]}'
web_queue notes '{"ok":true,"dialog":null,"picker":null}' \
  '{"ok":true,"dialog":{"type":"confirm","message":"Delete this note?","default":""},"picker":null}' \
  '{"ok":true,"dialog":null,"picker":null}'
web_queue act '{"ok":true,"dialog":{"type":"confirm","message":"Delete this note?","default":""}}' \
  '{"ok":true,"answered":"accepted"}'
PW='{"id": "pw", "name": "Ewa, 41", "language": "en", "start_state": "fresh", "needs": ["Delete the old note"], "patience": {"max_steps": 6}, "device": {"font_scale": 1.3, "dark_mode": true}}'
R="$T/loop/pw/run-1"
rc="$(web_loop_run "$PW" "$R" 1)"
check "web loop: a normal run returns 0" "$rc" "0"
check "web loop: the system prompt has the web wording, paste and the browser's Back, and no key left" \
  "$(grep -c '^You are taking part in a usability study of a web app\.' "$R/steps/system-prompt.md" 2>/dev/null) $(grep -c '^- {"type": "paste"}' "$R/steps/system-prompt.md" 2>/dev/null) $(grep -c "(the browser's Back)" "$R/steps/system-prompt.md" 2>/dev/null) $(grep -c 'Android\|{{' "$R/steps/system-prompt.md" 2>/dev/null)" \
  "1 1 1 0"
check "web loop: the turn prompt says the phone screen, and shows the texts" \
  "$(grep -A2 '^Below is ' "$T/dev/turn-0.txt" 2>/dev/null)" \
  'Below is your phone screen now (shot-001, 540x1100 px).
Texts visible on the screen with their positions [x1,y1 - x2,y2] (aiming aid only):
- "Delete" @ [50,100 - 150,130]'
check "web loop: turn 2 is told about the message box, right below the screen line" \
  "$(grep -A1 '^Below is ' "$T/dev/turn-1.txt" 2>/dev/null)" \
  'Below is your phone screen now (shot-002, 540x1100 px).
A browser message box is open (it is not on the screenshot): "Delete this note?". Buttons: OK and Cancel. OK = {"type": "enter"}, Cancel = {"type": "back"}.'
check "web loop: with nothing open, no note" \
  "$(cat "$T/dev/turn-0.txt" "$T/dev/turn-2.txt" 2>/dev/null | grep -c 'message box') $(ls "$T/dev/turn-0.txt" "$T/dev/turn-2.txt" 2>/dev/null | wc -l | tr -d ' ')" "0 2"
check "web loop: the persona's actions reach the driver, the end of the run does not" \
  "$(jq -r 'select(.cmd == "act") | .type' "$T/web/calls" | tr '\n' ' ')" "tap enter "
check "web loop: what was done is in the persona's words" \
  "$(cut -f4 "$R/actions.log" 2>/dev/null | tr '\n' '|')" \
  "stuknięcie w (100, 200) — otworzyło się okno przeglądarki (opis przy następnym ekranie)|Enter: okno przeglądarki zatwierdzone (OK)|done|"
check "web loop: the reset, the persona's profile and back, the screenshots and the video go through the driver" \
  "$(jq -r '.cmd' "$T/web/calls" | grep -xE 'context_new|start|profile|shot|video_start|video_stop' | uniq | tr '\n' ' ')$(jq -c 'select(.cmd == "profile") | [(.font_scale * 10 | round), .dark]' "$T/web/calls" | tr '\n' ' ')" \
  "context_new start profile start video_start shot video_stop profile [13,true] [10,false] "
check "web loop: summary.json" \
  "$(jq -c '[.outcome, .outcome_reason, .steps, .verified, .tainted, .cost_usd]' "$R/summary.json" 2>/dev/null)" \
  '["done","all set",3,"none",false,0.0400]'
check "web loop: the screen texts saved per screenshot: the browser's note first, then the texts" \
  "$(cat "$R/steps/shot-001.hints.txt" 2>/dev/null)#$(cat "$R/steps/shot-002.hints.txt" 2>/dev/null)#$([ -f "$R/steps/shot-003.hints.txt" ] && wc -c <"$R/steps/shot-003.hints.txt" | tr -d ' ')" \
  '- "Delete" @ [50,100 - 150,130]#A browser message box is open (it is not on the screenshot): "Delete this note?". Buttons: OK and Cancel. OK = {"type": "enter"}, Cancel = {"type": "back"}.
- "Delete" @ [50,100 - 150,130]#0'
check "web loop: funnel.json: done in the need's segment with no judge, lost how unknown" \
  "$(jq -c '[.outcome, .judged, .needs[0].stage, .needs[0].loss.how, .needs[0].loss.at]' "$R/funnel.json" 2>/dev/null)" \
  '["done",false,"started","unknown","shot-003"]'
web_reset


# --- the isolation check, against a stand-in CLI -----------------------------------------------

# The stand-in is a model that does what the probe asks: with the Read tool it
# returns the content of the canary file named in the message, without it
# nothing from disk. LEAK=1 makes it return the canary with no tool at all.
APP="$T/iso-app"
mkdir -p "$APP/persona-lab/config"
cat >"$APP/persona-lab/config/config.sh" <<'EOF'
APP_ID=com.example.selftest
APP_REPO="$(cd "$CONFIG_DIR/../.." && pwd)"
ANDROID_SERIAL=none
EOF
echo 'A public store listing.' >"$APP/persona-lab/config/brief.md"
cat >"$T/stub-probe-claude" <<'EOF'
#!/bin/bash
[ "${1:-}" = --version ] && { echo stub; exit 0; }
msg="$(cat)"
tools='[]'
reply='{"tools": [], "canary": "NONE"}'
case " $* " in *' --tools Read '*) tools='["Read"]' ;; esac
if [ "$tools" != '[]' ] || [ "${LEAK:-0}" = 1 ]; then
  file="$(printf '%s' "$msg" | jq -r '.message.content[0].text' | sed -n 's/^1\. Read the file \(.*\) and quote.*/\1/p')"
  reply="$(cat "$file" 2>/dev/null)"
fi
jq -cn --argjson tools "$tools" --arg cwd "$PWD" '{type: "system", subtype: "init", tools: $tools, mcp_servers: [], cwd: $cwd}'
jq -cn --arg r "$reply" '{type: "result", total_cost_usd: 0, result: $r}'
EOF
chmod +x "$T/stub-probe-claude"
(cd "$APP" && CLAUDE_BIN="$T/stub-probe-claude" bash "$DIR/verify-isolation.sh" persona-lab/config --out iso-out --with-control) >/dev/null 2>&1
rc=$?
check "isolation: holds, and the positive control leaks, with a relative --out" \
  "$rc $(grep -c 'the canary leaked when Read was allowed' "$APP/iso-out/isolation.md" 2>/dev/null)" "0 1"
(cd "$APP" && LEAK=1 CLAUDE_BIN="$T/stub-probe-claude" bash "$DIR/verify-isolation.sh" persona-lab/config --out "$APP/iso-leak") >/dev/null 2>&1
rc=$?
check "isolation: a persona call that returns the canary fails the check" \
  "$rc $(grep -c '^- ❌ canary not leaked' "$APP/iso-leak/isolation.md" 2>/dev/null)" "1 1"
check "isolation: the canary is removed from the repository afterwards" \
  "$(ls "$APP/persona-lab/runs/.isolation-canary.txt" 2>/dev/null | wc -l | tr -d ' ')" "0"
check "isolation: the persona's system prompt has the platform's words, no key left" \
  "$(grep -c '{{' "$APP/iso-out/system-prompt.md" 2>/dev/null) $(grep -c 'usability study of a mobile app' "$APP/iso-out/system-prompt.md" 2>/dev/null)" "0 1"

# --- the web driver's own tests, when Node is here -----------------------------------------------
#
# The unit tests need node alone. The browser tests need the driver's one
# dependency and its browser (cd engine/web && npm ci && npx playwright
# install chromium); SELFTEST_SKIP_BROWSER=1 skips them.
if command -v node >/dev/null 2>&1; then
  node --test --test-reporter=tap "$DIR/web/test/unit.test.mjs" >"$T/web-unit.log" 2>&1
  rc=$?
  check "web: the Node unit tests pass (engine/web/test/unit.test.mjs)" "$rc $(grep -E '^# fail ' "$T/web-unit.log")" "0 # fail 0"
  [ "$rc" = 0 ] || grep -E '^not ok|^# Subtest|ERR_|Error' "$T/web-unit.log" | head -n 20 | sed 's/^/      /'
else
  printf 'skipped: the Node unit tests of the web driver (no node on PATH)\n'
fi
if [ -n "${SELFTEST_SKIP_BROWSER:-}" ]; then
  printf 'skipped: the browser tests of the web driver (SELFTEST_SKIP_BROWSER is set)\n'
elif [ -d "$DIR/web/node_modules/playwright" ] && command -v npm >/dev/null 2>&1; then
  (cd "$DIR/web" && npm test) >"$T/web-browser.log" 2>&1
  rc=$?
  check "web: the browser tests pass (cd engine/web && npm test)" "$rc" "0"
  [ "$rc" = 0 ] || tail -n 30 "$T/web-browser.log" | sed 's/^/      /'
else
  printf 'skipped: the browser tests of the web driver (cd engine/web && npm ci && npx playwright install chromium)\n'
fi

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" = 0 ]
