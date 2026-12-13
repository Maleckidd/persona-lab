#!/bin/bash
# Self-test of the engine's own logic. No device, no model, no app: only the
# parts that decide something by themselves — rig incidents, the outcome
# verdict, expectation patterns, the evidence rule, the findings ledger, the
# session comparison, the need funnel and the seeded-defect score (with a
# stand-in for the CLI), the device profile's save and restore and the Android
# preflight, the IME typing and the field read-back (with a stand-in for adb), the driver contract (every lib/driver-*.sh defines every
# function lib/device.sh lists, PLATFORM picks one, and nothing outside the
# Android driver talks to adb), the prompts' platform words (the Android
# prompts byte for byte as they were), the web driver against a stand-in
# Node driver and curl, and whole persona runs end to end against a stand-in
# device (Android and web) and model; and the expert pass: its hypotheses from
# the funnel, the check of its reply, its own seeded column, its settings and
# prompts, and a whole expert walk against the same stand-ins, after which
# every persona file is byte for byte what it was; and the config check
# (check-config.sh), its file checks and its live rounds on the stand-in
# device, with no model call. When node is on PATH it also runs the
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
ANDROID_TYPING=keys
JUDGE_OUTCOME=1
MODEL_SCORER=stub
MODEL_CLAIMS=stub-claims
MAX_BUDGET_CLAIMS=0.25
CLAIMS_SECTION="Jak poszło|How it went"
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
# shellcheck source=lib/expert.sh
source "$DIR/lib/expert.sh"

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
# A call that was never made (no claims reader without a "how it went" part)
# costs one 0: jq printed a 0 for the missing file and then failed, and the
# `|| echo 0` after it added a second line, which add_cost cannot add.
printf '%s\n' '{"type":"system"}' '{"type":"result","is_error":false,"result":"x","total_cost_usd":0.05}' >"$T/cost.jsonl"
: >"$T/cost-empty.jsonl"
check "model cost: a missing or empty transcript is one 0, a result its cost"   "$(result_cost /nonexistent | tr '\n' '|')$(result_cost "$T/cost-empty.jsonl" | tr '\n' '|')$(result_cost "$T/cost.jsonl" | tr '\n' '|')" "0|0|0.05|"
check "model cost: result_cost /nonexistent is one line, 0" "$(result_cost /nonexistent)" "0"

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
# Through the IME (ANDROID_TYPING=ime) a line goes in as one commit of up to
# 600 characters, and every line break is one Enter: the same count
# ime_commits makes (checked against it with the Android driver, below).
TC_PL="$(printf 'Ala ma kota\n\nZażółć gęślą jaźń')"
TC_LONG="$(printf 'a%.0s' $(seq 1 1300))"
check "typing: through the IME, a call per line commit and per line break; keys as before" \
  "$(type_calls "$TC_PL" ime 2>/dev/null) $(type_calls "$TC_PL" keys 2>/dev/null) $(type_calls "$TC_PL" 2>/dev/null)" "4 8 8"
check "typing: through the IME, a 1300-character line is three commits, nothing is none" \
  "$(type_calls "$TC_LONG" ime 2>/dev/null) [$(type_calls "" ime 2>/dev/null)] $(type_calls "one two" keys 2>/dev/null)" "3 [0] 2"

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

# timing.tsv with the characters typed and the field's read-back (columns 7
# and 8): a field that does not hold the text is typing_mismatch whatever the
# pace, and before a stall of the same turn; a read-back that confirmed the
# text (ok) or found it wrong (mismatch) leaves no room for slow_typing; one
# that could not tell (unknown, or "-" for none) keeps the old rule.
{
  row reset 1000 0 120 600
  row shot-001 1120 9 283 200 40 300 ok
  row shot-002 1420 7 233 200 40 300 mismatch
  row shot-003 1660 6 12 15 3 20 mismatch
  row shot-004 1700 8 233 200 40 300 unknown
  row shot-005 1950 8 233 200 40 300 -
  row shot-006 2200 8 500 200 40 300 mismatch
  row shot-007 2720 8 1 0 0 0 -
} >"$T/run/steps/timing.tsv"
check "taint: a field that does not hold the typed text is typing_mismatch; a confirmed read-back excuses slow typing" \
  "$(run_taint "$T/run" | jq -c '[.[] | [.kind, .at, .seconds, (.suspect_steps | join(" "))]]' 2>/dev/null)" \
  '[["typing_mismatch","shot-002",233,"shot-002"],["typing_mismatch","shot-003",12,"shot-003"],["slow_typing","shot-004",233,"shot-004"],["slow_typing","shot-005",233,"shot-005"],["typing_mismatch","shot-006",500,"shot-006"],["stall","shot-006",508,"shot-006 shot-007"]]'
{
  row reset 1000 0 120 600
  row shot-001 1120 9 1 0 0 0 -
  row shot-002 1130 9 4 5 1 11 ok
  row close 1150 0 250 600
} >"$T/run/steps/timing.tsv"
check "taint: a clean run with the new columns has none" "$(run_taint "$T/run")" '[]'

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

# The same verdict with the claims read from the person's own report
# (claims_source "report"): claimed is true, false or null (the report says
# nothing about the need), and it holds in every outcome. A need the report
# claims that is not there is overclaimed however the run ended; a met need the
# report disclaims is underclaimed, counted per need; overclaimed wins.
rv() { outcome_verdict "$1" "$(jq -c '. + {claims_source: "report"}' <<<"$2")" "$3" 2>/dev/null | jq -r '"\(.verified) \(.self_report) \(.needs_underclaimed) \(.claims_source)"' 2>/dev/null; }
check "verdict from the report: ran out of turns but wrote it is saved, and nothing is there" \
  "$(rv '[]' '{"needs":[{"verdict":"not_met","claimed":true}]}' limit)" "not_met overclaimed 0 report"
check "verdict from the report: ran out of turns, silent about the need, nothing there" \
  "$(rv '[]' '{"needs":[{"verdict":"not_met","claimed":null}]}' limit)" "not_met consistent 0 report"
check "verdict from the report: gave up, disclaims a need that is met" \
  "$(rv '[]' '{"needs":[{"verdict":"met","claimed":false},{"verdict":"partly","claimed":null}]}' give_up)" "partly underclaimed 1 report"
check "verdict from the report: ran out of turns, silent, everything met" \
  "$(rv '[]' '{"needs":[{"verdict":"met","claimed":null},{"verdict":"met","claimed":null}]}' limit)" "met consistent 0 report"
check "verdict from the report: overclaimed wins over underclaimed" \
  "$(rv '[]' '{"needs":[{"verdict":"met","claimed":false},{"verdict":"not_met","claimed":true}]}' give_up)" "partly overclaimed 1 report"
check "verdict from the report: a failed pattern on a need the report is silent about, out of turns" \
  "$(rv '[{"need":1,"pass":false}]' '{"needs":[{"verdict":"partly","claimed":null}]}' limit)" "partly consistent 0 report"
check "verdict from the report: a failed pattern on a need the report claims, after giving up" \
  "$(rv '[{"need":1,"pass":false}]' '{"needs":[{"verdict":"partly","claimed":true}]}' give_up)" "partly overclaimed 0 report"
check "verdict from the report: a failed pattern on no need is not believed unless the run is done (give_up)" \
  "$(rv '[{"pass":false}]' '{"needs":[{"verdict":"met","claimed":true}]}' give_up)" "partly consistent 0 report"
check "verdict from the report: a failed pattern on no need is believed in a done run" \
  "$(rv '[{"pass":false}]' '{"needs":[{"verdict":"met","claimed":true}]}' done)" "partly overclaimed 0 report"
check "verdict from the report: nothing could be checked is unknown" \
  "$(rv '[]' '{"needs":[{"verdict":"unverifiable","claimed":true}]}' limit)" "unverifiable unknown 0 report"
check "verdict from the report: done, and a claimed need is not there" \
  "$(rv '[]' '{"needs":[{"verdict":"not_met","claimed":true},{"verdict":"met","claimed":true}]}' done)" "partly overclaimed 0 report"
# The judge's claims (no claims_source) keep the old rule, and say so.
jv() { outcome_verdict "$1" "$2" "$3" 2>/dev/null | jq -r '"\(.verified) \(.self_report) \(.needs_underclaimed) \(.claims_source)"' 2>/dev/null; }
check "verdict from the judge: out of turns, a claimed need not there is not overclaimed" \
  "$(jv '[]' '{"needs":[{"verdict":"not_met","claimed":true}]}' limit)" "not_met consistent 0 judge"
check "verdict from the judge: needs_underclaimed is counted, but does not drive self_report" \
  "$(jv '[]' '{"needs":[{"verdict":"met","claimed":false},{"verdict":"partly","claimed":true}]}' give_up)" "partly consistent 1 judge"
check "verdict: no judge answer has no claims source" "$(jv '[]' 'null' done)" "none unknown 0 null"

# --- what the person's own report says they believe -----------------------------------
#
# A second, tool-free call reads only the "how it went" part of report.md, the
# needs and how the run ended, and says per need whether the person believes
# it worked: true, false or null, with a quote. claims_section finds that part,
# claims_message builds the call's message, claims_apply merges the reply into
# the judge's answer (or keeps the judge's claims when the reply is not usable).
CL="$T/claims"
mkdir -p "$CL"
csec() { printf '[%s]' "$(claims_section "$1" 2>/dev/null)"; }
printf '# Raport: T — przebieg 1\n\n## Jak poszło\nLine A.\nLine B.\n\n## Problemy\n- hidden [shot-001]\n' >"$CL/r1.md"
printf '## How it went\nEn text.\n' >"$CL/r2.md"
printf '## jak poszło?\nx\n## Problemy\n' >"$CL/r3.md"
printf '# Raport\n\n## Problemy\n- a [shot-001]\n' >"$CL/r4.md"
printf '# Raport\n\n## Jak poszło\n## Problemy\n- a [shot-001]\n' >"$CL/r5.md"
printf '# Raport\n\n## Problemy\n- a [shot-001]\n\n## Jak poszło\nLast part.\nTo the end.\n' >"$CL/r6.md"
check "claims section: the body of \"Jak poszło\", trimmed, up to the next heading" "$(csec "$CL/r1.md")" "[Line A.
Line B.]"
check "claims section: \"How it went\" is read too" "$(csec "$CL/r2.md")" "[En text.]"
check "claims section: the heading in any case, with more after it" "$(csec "$CL/r3.md")" "[x]"
check "claims section: none without the heading, an empty part, or no file" \
  "$(csec "$CL/r4.md")$(csec "$CL/r5.md")$(csec "$CL/missing.md")" "[][][]"
check "claims section: the last part of the file runs to its end" "$(csec "$CL/r6.md")" "[Last part.
To the end.]"
printf '%s\n' '# Raport: Test — przebieg 1' '' '## Jak poszło' 'I wrote the note. I could not find it again.' '' '## Problemy' '- hidden-marker-9 [shot-001]' >"$CL/msg.md"
cm="$(claims_message '{"needs":["Write a note","Find it again"]}' "$CL/msg.md" limit 2>/dev/null)"
check "claims message: the outcome, the numbered needs and the report part, nothing else" "$cm" \
  '# How the session ended

Outcome: limit. The session stopped at the person'"'"'s turn limit; they did not end it themselves.

# The needs

1. Write a note
2. Find it again

# What the person wrote: the "how it went" part of their report

<report>
I wrote the note. I could not find it again.
</report>

Reply with one JSON object only.'
check "claims message: the report's other parts never reach it" "$(grep -c 'hidden-marker-9' <<<"$cm")" "0"
check "claims message: it does not start like the judge's message" "$(if [ -z "$cm" ]; then echo empty; elif [[ "$cm" == "# The person's needs"* ]]; then echo judge; else echo own; fi)" "own"
cm="$(claims_message '{"needs":["Write a note"]}' "$CL/r4.md" done 2>/dev/null)"
check "claims message: a report without the part is status 1 and no message" "$? [$cm]" "1 []"
check "claims outcome line: done, give_up, limit and an error" \
  "$(for o in done give_up limit error; do claims_outcome_line "$o" 2>/dev/null; done)" \
  "Outcome: done. The person ended the session themselves, saying they were finished, successfully or not.
Outcome: give_up. The person gave up and closed the app.
Outcome: limit. The session stopped at the person's turn limit; they did not end it themselves.
Outcome: error. The session was cut short by a technical error."

CJ='{"needs":[{"need":"a","verdict":"not_met","claimed":true,"evidence":"e","note":"n"},{"need":"b","verdict":"not_met","claimed":true},{"need":"c","verdict":"unverifiable","claimed":true}]}'
CR='{"needs":[{"no":1,"claimed":false,"quote":"q1"},{"no":"2","claimed":false,"quote":"q2"},{"no":3,"claimed":null,"quote":""}]}'
ca() { claims_apply "$CJ" "$1" "$2" 3 2>/dev/null | jq -c '[.claims_source, [.needs[].claimed], [.needs[].claimed_quote], .needs[0].evidence]' 2>/dev/null; }
check "claims apply: the report's claims replace the judge's, out of turns: false, false, null" \
  "$(ca "$CR" limit)" '["report",[false,false,null],["q1","q2",""],"e"]'
check "claims apply: in a done run, a need the report is silent about is claimed" \
  "$(ca "$CR" done)" '["report",[false,false,true],["q1","q2",""],"e"]'
check "claims apply: after giving up, silence stays null" \
  "$(ca "$CR" give_up)" '["report",[false,false,null],["q1","q2",""],"e"]'
cbad() { claims_apply "$CJ" "$1" done 3 2>/dev/null | jq -r '.claims_source + ":" + ([.needs[].claimed] | tostring) + ":" + ([.needs[] | has("claimed_quote")] | any | tostring)' 2>/dev/null; }
check "claims apply: an unusable reply keeps the judge's claims, with no quote" \
  "$(for r in '' 'not json' '{"needs":[]}' '[1]' '{"needs":"x"}' \
      '{"needs":[{"no":1,"claimed":"yes","quote":"q1"},{"no":2,"claimed":false,"quote":"q2"},{"no":3,"claimed":null,"quote":""}]}' \
      '{"needs":[{"no":1,"claimed":true,"quote":"  "},{"no":2,"claimed":false,"quote":"q2"},{"no":3,"claimed":null,"quote":""}]}' \
      '{"needs":[{"no":2,"claimed":false,"quote":"q2"},{"no":1,"claimed":false,"quote":"q1"},{"no":3,"claimed":null,"quote":""}]}' \
      '{"needs":[{"no":1,"quote":"q1"},{"no":2,"claimed":false,"quote":"q2"},{"no":3,"claimed":null,"quote":""}]}' \
      '{"needs":[{"no":1,"claimed":false},{"no":2,"claimed":false,"quote":"q2"},{"no":3,"claimed":null,"quote":""}]}'; do
      printf '%s ' "$(cbad "$r")"; done)" \
  "$(for i in 1 2 3 4 5 6 7 8 9 10; do printf '%s ' 'judge:[true,true,true]:false'; done)"
check "claims apply: no judge answer stays null" "$(claims_apply null "$CR" done 3 2>/dev/null)" "null"
check "claims apply: a judge answer with the wrong number of needs keeps the judge's claims" \
  "$(claims_apply '{"needs":[{"need":"a","verdict":"met","claimed":true}]}' "$CR" done 3 2>/dev/null | jq -c '[.claims_source, [.needs[].claimed]]' 2>/dev/null)" '["judge",[true]]'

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
# freport <run-dir> <outcome> <verdict:claimed>... — the same with the claims read from the report: true, false or null.
freport() {
  local d="$1" o="$2"
  shift 2
  outcome_verdict '[]' "$(printf '%s\n' "$@" | jq -Rn '{needs: [inputs | split(":") |
    {need: "a need", verdict: .[0], claimed: (if .[1] == "null" then null else .[1] == "true" end), evidence: "", note: "", claimed_quote: ""}], claims_source: "report"}')" "$o" >"$d/outcome.json"
}
# fhints <run-dir> <n> [line]... — steps/shot-<n>.hints.txt; no lines is an empty file.
fhints() {
  local d="$1" n="$2"
  shift 2
  mkdir -p "$d/steps"
  if [ $# -gt 0 ]; then printf '%s\n' "$@"; fi >"$d/steps/$(printf 'shot-%03d' "$n").hints.txt"
}
# fpatch <run-dir> <n> <json-object> — merges the object into steps/shot-<n>.json.
fpatch() { local f; f="$1/steps/$(printf 'shot-%03d' "$2").json"; jq -c --argjson p "$3" '. + $p' "$f" >"$f.tmp" && mv "$f.tmp" "$f"; }
# fpng <file> <w> <h> — a PNG signature and IHDR header, all run_shot_height reads.
fpng() { perl -e 'print "\x89PNG\r\n\x1a\n", pack("N", 13), "IHDR", pack("NN", @ARGV)' "$2" "$3" >"$1"; }
# ffr <run-dir> <friction-json|->... — one step per argument (need 1), with that
# friction ('-' leaves it out); shot-001 is a 540x1200 screenshot. fstep empties
# the screenshots, so the header is written after it.
ffr() {
  local d="$1" n=0 v
  shift
  for v in "$@"; do
    n=$((n + 1))
    fstep "$d" "$n" 1
    [ "$v" = - ] || fpatch "$d" "$n" "{\"friction\": $v}"
  done
  fpng "$d/shots/shot-001.png" 540 1200
}
# fneed <funnel-json> <need-no> <jq-filter> — one need of a run's funnel.json.
fneed() { jq -c --argjson k "$2" ".needs[\$k - 1] | $3" <<<"$1" 2>/dev/null; }
LOSS='[.at, .how, .rig, .rig_reason]'
# The screen the person moved on to, next to where the need was last worked on.
LEFT='[.at, .left_at, .how]'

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

# 1a. The persona's friction, as the loop stores it: true or false, a quoted
#     true or false whatever its case and spaces; anything else is null (yes/no
#     words depend on the language), and the key is always there afterwards.
fr() { printf '%s\n' "$1" | normalize_friction 2>/dev/null | jq -c '[has("friction"), .friction]' 2>/dev/null | tr '\n' ' '; }
check "funnel friction: true and false are kept, a quoted true or false (any case, spaces) becomes one" \
  "$(for v in true false '"true"' '"false"' '"TRUE"' '" False "'; do fr "{\"friction\":$v}"; done)" \
  "[true,true] [true,false] [true,true] [true,false] [true,true] [true,false] "
check "funnel friction: yes/no words, numbers, null, empty, arrays, objects and other text are null" \
  "$(for v in '"yes"' '"no"' '"tak"' 1 0 null '""' '[true]' '{"x":true}' '"true!"'; do fr "{\"friction\":$v}"; done)" \
  "$(for v in 1 2 3 4 5 6 7 8 9 10; do printf '[true,null] '; done)"
check "funnel friction: a reply without it gets it, as null" "$(fr '{"see":"x"}')" "[true,null] "
check "funnel friction: every other field of the step is left as it was" \
  "$(printf '%s\n' '{"see":"x","friction":"true","need_no":1,"action":{"type":"wait"}}' | normalize_friction 2>/dev/null | jq -cS . 2>/dev/null)" \
  '{"action":{"type":"wait"},"friction":true,"need_no":1,"see":"x"}'

# 1b. A screen's title, from its saved screen texts: the top-most text in the
#     top 15% of the screenshot (then the leftmost), passing over the person's
#     own text (typed earlier, or in its materials) unless nothing else is
#     there. Own text is compared as a skeleton: Polish letters folded to ASCII,
#     lower case, anything outside [a-z0-9] dropped.
st() { jq -nr --argjson l "$1" --argjson o "$2" --argjson h "$3" --argjson c "${4:-[]}" "$FUNNEL_JQ_DEFS"' screen_title($l; $o; $h; $c) // "null"' 2>/dev/null; }
check "funnel screen title: the top-most text in the band wins" \
  "$(st '["- \"Save\" @ [400,40 - 500,80]","- \"My notes\" @ [10,20 - 200,60]","- \"Body\" @ [10,300 - 200,340]"]' '[]' 1200)" "My notes"
check "funnel screen title: at the same height the leftmost wins" \
  "$(st '["- \"A+\" @ [480,52 - 520,90]","- \"A−\" @ [420,52 - 460,90]"]' '[]' 1200)" "A−"
check "funnel screen title: the band is the top 15%, strictly (a top edge at 180 of 1200 is out, 179 in)" \
  "$(st '["- \"In\" @ [10,179 - 200,220]","- \"Edge\" @ [10,100 - 200,140]"]' '[]' 1200) $(st '["- \"Edge\" @ [200,180 - 300,220]","- \"In\" @ [10,179 - 200,220]"]' '[]' 1200)" "Edge In"
check "funnel screen title: with nothing in the top 15%, the top 30% (a top edge at 360 of 1200 is out)" \
  "$(st '["- \"Lower\" @ [10,180 - 200,220]"]' '[]' 1200) $(st '["- \"Out\" @ [10,360 - 200,400]"]' '[]' 1200)" "Lower null"
check "funnel screen title: the bands scale with the screenshot's height" \
  "$(st '["- \"Low\" @ [10,250 - 200,280]"]' '[]' 800) $(st '["- \"Low\" @ [10,250 - 200,280]"]' '[]' 1200)" "null Low"
check "funnel screen title: a typed query above the title is passed over" \
  "$(st '["- \"kapust\" @ [10,40 - 200,80]","- \"All recipes\" @ [10,100 - 200,140]"]' '["kapust"]' 1200)" "All recipes"
check "funnel screen title: typed text matches with Polish letters folded" \
  "$(st '["- \"Swieta\" @ [10,40 - 200,80]","- \"Books\" @ [10,120 - 200,150]"]' '["Święta"]' 1200)" "Books"
check "funnel screen title: typed text matches with other non-ASCII letters dropped" \
  "$(st '["- \"Crme frache\" @ [10,40 - 200,80]","- \"Books\" @ [10,120 - 200,150]"]' '["crème fraîche"]' 1200)" "Books"
check "funnel screen title: typed text matches whatever the case" \
  "$(st '["- \"Raspberries\" @ [10,40 - 200,80]","- \"Shopping\" @ [10,100 - 200,140]"]' '["raspberries"]' 1200)" "Shopping"
check "funnel screen title: when everything in the band is own text, the top-most is the title anyway" \
  "$(st '["- \"Saturday dinner\" @ [10,40 - 200,80]","- \"Eggs 6\" @ [10,100 - 200,140]"]' '["Saturday dinner","milk\neggs 6"]' 1200)" "Saturday dinner"
check "funnel screen title: one line of a typed text is own text" \
  "$(st '["- \"Eggs 6\" @ [10,40 - 200,80]","- \"Shopping\" @ [10,100 - 200,140]"]' '["milk\neggs 6"]' 1200)" "Shopping"
check "funnel screen title: a span quoted in the materials is own text, with straight and Polish quotes" \
  "$(st '["- \"Bake at 180\" @ [10,20 - 200,60]","- \"Holidays\" @ [10,70 - 200,110]","- \"Books\" @ [10,120 - 200,160]"]' \
    "[\"Your sister's message: \\\"Bake at 180\\\". The book is called „Holidays”.\"]" 1200)" "Books"
check "funnel screen title: text that only overlaps own text is not passed over" \
  "$(st '["- \"My notes\" @ [10,40 - 200,80]"]' '["My notes and more"]' 1200)" "My notes"
check "funnel screen title: the browser's notes and label-only lines are not titles; a label suffix is parsed off" \
  "$(st '["A browser message box is open (it is not on the screenshot): \"Discard?\".","- (etykieta dostępności: \"Back\") @ [0,10 - 40,50]","- \"Title\" (etykieta dostępności: \"Screen title\") @ [50,30 - 300,70]"]' '[]' 1200)" "Title"
check "funnel screen title: a quote inside the text is kept" \
  "$(st '["- \"Say \"hi\"\" @ [10,30 - 200,70]"]' '[]' 1200)" 'Say "hi"'
check "funnel screen title: a text without a letter is never a title (a dash, a basket count, a price)" \
  "$(st '["- \"—\" @ [10,30 - 50,70]","- \"0\" @ [60,20 - 70,40]","- \"1.99¤\" @ [80,25 - 120,45]","- \"Next\" @ [10,80 - 50,120]"]' '["—"]' 1200) $(st '["- \"0\" @ [60,20 - 70,40]"]' '[]' 1200)" "Next null"
check "funnel screen title: the session's header bar is passed over, and the title found under it" \
  "$(st '["- \"menu\" @ [10,20 - 40,40]","- \"Juice Shop\" @ [60,20 - 200,45]","- \"Your Basket\" @ [900,25 - 1000,45]","- \"All Products\" @ [100,106 - 240,124]"]' '[]' 720 '["menu","juiceshop","yourbasket"]') $(st '["- \"Juice Shop\" @ [60,20 - 200,45]","- \"Login\" @ [500,134 - 580,170]"]' '[]' 720 '["juiceshop"]')" "All Products Login"
check "funnel screen title: an unknown or zero height is no title" \
  "$(st '["- \"My notes\" @ [10,40 - 200,80]"]' '[]' null) $(st '["- \"My notes\" @ [10,40 - 200,80]"]' '[]' 0)" "null null"
check "funnel screen title: no lines is no title" "$(st '[]' '[]' 1200)" "null"
check "funnel screen title: a sanity check that the defs compile (a title is found at all)" \
  "$(st '["- \"Home\" @ [10,40 - 200,80]"]' '[]' 1200)" "Home"

# 1c. A run's screenshot height, from the IHDR header of its first readable
#     shots/shot-NNN.png: the hints' coordinates are in that screenshot's pixels.
X="$F/png/run-1"
mkdir -p "$X/shots"
: >"$X/shots/shot-001.png"
fpng "$X/shots/shot-002.png" 540 1200
fpng "$X/shots/shot-003.png" 540 999
h1="[$(run_shot_height "$X" 2>/dev/null)]"
fpng "$X/shots/shot-001.png" 1280 2400
check "funnel shot height: the first readable screenshot's height, an empty one skipped" "$h1 [$(run_shot_height "$X" 2>/dev/null)]" "[1200] [2400]"
rm -f "$X"/shots/*.png
printf 'not-really-a-png' >"$X/shots/shot-001.png"
h1="[$(run_shot_height "$X" 2>/dev/null)]"
rm -rf "$X/shots"
check "funnel shot height: nothing for a file that is not a PNG, or no shots directory" "$h1 [$(run_shot_height "$X" 2>/dev/null)]" "[] []"

# 1d. The session's header bar: texts with a letter in the top 30% that are
#     on at least 60% of all its saved screens (10 at least).
X="$F/chrome"
for r in a/run-1 b/run-1; do mkdir -p "$X/$r/shots" "$X/$r/steps"; fpng "$X/$r/shots/shot-001.png" 1280 720; done
for i in 1 2 3 4 5 6; do
  printf -- '- "Juice Shop" @ [60,20 - 200,45]\n- "%s" @ [900,19 - 906,33]\n- "Page %s" @ [100,106 - 240,124]\n' "$i" "$i" >"$X/a/run-1/steps/shot-00$i.hints.txt"
  printf -- '- "Juice Shop" @ [60,20 - 200,45]\n- "Login" @ [500,134 - 580,170]\n- "Footer" @ [10,600 - 90,620]\n' >"$X/b/run-1/steps/shot-00$i.hints.txt"
done
printf -- '- "Home" @ [60,20 - 200,45]\n' >"$X/b/run-1/steps/shot-007.hints.txt"
c1="$(funnel_chrome "$X" 2>/dev/null)"
rm -f "$X"/*/run-1/steps/shot-00[4-7].hints.txt
check "funnel chrome: the text on 60% of the screens is the bar (12 of 13); a page title (6), a count and a low text are not; under 10 screens none" \
  "$c1 $(funnel_chrome "$X" 2>/dev/null)" '["juiceshop"] []'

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
# loss.left_at: the first step file after the need's last segment, whatever its
# need number; null when the run ended inside the need or it was never worked on.
check "funnel left_at: the first step after the need's last segment; null when the run ended in it or it never started" \
  "$(for k in 1 2 3; do fneed "$fa" "$k" ".loss | $LEFT"; done | tr '\n' ' ')" \
  '["shot-007",null,"gave_up"] ["shot-005","shot-006","switched"] [null,null,"never_started"] '
FS="$F/solo"
X="$FS/left-browse/run-1"
frun "$X" x1 1 give_up "$FNEEDS2"
fsteps "$X" 1 1 0 2
fjudge "$X" give_up not_met:false not_met:false
check "funnel left_at: a browsing step (need_no 0) right after the segment is the screen left to" \
  "$(fneed "$(run_funnel "$X" 2>/dev/null)" 1 ".loss | $LEFT")" '["shot-002","shot-003","switched"]'
X="$FS/left-unknown/run-1"
frun "$X" x1 1 give_up "$FNEEDS2"
fsteps "$X" 1 1 null 2
fjudge "$X" give_up not_met:false not_met:false
check "funnel left_at: an unknown step (need_no null) right after the segment is the screen left to" \
  "$(fneed "$(run_funnel "$X" 2>/dev/null)" 1 ".loss | $LEFT")" '["shot-002","shot-003","switched"]'
X="$FS/left-unknown-inside/run-1"
frun "$X" x1 1 give_up "$FNEEDS2"
fsteps "$X" 1 null 1 2
fjudge "$X" give_up not_met:false not_met:false
check "funnel left_at: an unknown step inside the segment is not leaving it" \
  "$(fneed "$(run_funnel "$X" 2>/dev/null)" 1 ".loss | $LEFT")" '["shot-003","shot-004","switched"]'
X="$FS/left-gap/run-1"
frun "$X" x1 1 give_up "$FNEEDS2"
fsteps "$X" 1 1 2 2
rm -f "$X/steps/shot-003.json"
fhints "$X" 3
fjudge "$X" give_up not_met:false not_met:false
check "funnel left_at: a turn with no step file (invalid reply) is skipped" \
  "$(fneed "$(run_funnel "$X" 2>/dev/null)" 1 ".loss | $LEFT")" '["shot-002","shot-004","switched"]'
X="$FS/left-last-segment/run-1"
frun "$X" x1 1 give_up "$FNEEDS2"
fsteps "$X" 1 2 1 1 2
fjudge "$X" give_up not_met:false not_met:false
fx="$(run_funnel "$X" 2>/dev/null)"
check "funnel left_at: it follows the need's last segment, not the first" \
  "$(fneed "$fx" 1 ".loss | $LEFT") $(fneed "$fx" 2 ".loss | $LEFT")" '["shot-004","shot-005","switched"] ["shot-005",null,"gave_up"]'
X="$FS/left-browse-end/run-1"
frun "$X" x1 1 give_up "$FNEEDS1"
fsteps "$X" 1 1 1 0
fjudge "$X" give_up not_met:false
check "funnel left_at: a trailing browsing step is still inside the need: no left_at" \
  "$(fneed "$(run_funnel "$X" 2>/dev/null)" 1 ".loss | $LEFT")" '["shot-003",null,"gave_up"]'
X="$FS/left-believed/run-1"
frun "$X" x1 1 done "$FNEEDS2"
fsteps "$X" 1 1 2 2
fjudge "$X" done not_met:true not_met:false
fx="$(run_funnel "$X" 2>/dev/null)"
check "funnel left_at: a believed_done loss has one too; the need the run ended in has none" \
  "$(fneed "$fx" 1 ".loss | $LEFT") $(fneed "$fx" 2 ".loss | $LEFT")" '["shot-002","shot-003","believed_done"] ["shot-004",null,"gave_up"]'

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
check "funnel left_at: a run the step limit or an error ended inside the need has none; with a later need the first loss has one" \
  "$(fneed "$(run_funnel "$RG" 2>/dev/null)" 1 '.loss.left_at') $(fneed "$(run_funnel "$FS/rig-error/run-1" 2>/dev/null)" 1 '.loss.left_at') $(fneed "$fx" 1 '.loss | [.at, .left_at, .how, .rig, .rig_reason]')" \
  'null null ["shot-002","shot-003","switched",true,"error"]'
# A stall or slow typing counts when it lies on the loss's screenshot or on the
# one the person moved on to (left_at), not before or after those two.
for c in rig-left-stall rig-left-after rig-left-typing; do
  frun "$FS/$c/run-1" r1 1 limit "$FNEEDS2"
  fsteps "$FS/$c/run-1" 1 1 2 2
  fjudge "$FS/$c/run-1" limit not_met:false not_met:false
done
frun "$FS/rig-left-stall/run-1" r1 1 limit "$FNEEDS2" '[{"kind":"stall","at":"shot-003","seconds":400,"suspect_steps":["shot-003"]}]'
fx="$(run_funnel "$FS/rig-left-stall/run-1" 2>/dev/null)"
check "funnel rig: a stall on left_at makes the loss rig?; a stall inside a segment counts only at the loss" \
  "$(fneed "$fx" 1 '.loss | [.at, .left_at, .how, .rig, .rig_reason]') $(fneed "$fx" 2 '.loss | [.at, .left_at, .how, .rig, .rig_reason]')" \
  '["shot-002","shot-003","switched",true,"stall"] ["shot-004",null,"limit",false,null]'
frun "$FS/rig-left-after/run-1" r1 1 limit "$FNEEDS2" '[{"kind":"stall","at":"shot-004","seconds":400,"suspect_steps":["shot-004"]}]'
fx="$(run_funnel "$FS/rig-left-after/run-1" 2>/dev/null)"
check "funnel rig: a suspect step after left_at does not make the loss rig?" \
  "$(fneed "$fx" 1 '.loss | [.at, .left_at, .how, .rig, .rig_reason]') $(fneed "$fx" 2 '.loss | [.at, .left_at, .how, .rig, .rig_reason]')" \
  '["shot-002","shot-003","switched",false,null] ["shot-004",null,"limit",true,"stall"]'
frun "$FS/rig-left-typing/run-1" r1 1 limit "$FNEEDS2" '[{"kind":"slow_typing","at":"shot-003","seconds":233,"suspect_steps":["shot-003"]}]'
check "funnel rig: slow typing on left_at makes the loss rig? too" \
  "$(fneed "$(run_funnel "$FS/rig-left-typing/run-1" 2>/dev/null)" 1 '.loss | [.at, .left_at, .how, .rig, .rig_reason]')" \
  '["shot-002","shot-003","switched",true,"slow_typing"]'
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
# A field that did not hold the typed text (typing_mismatch) is read like slow
# typing: on the loss's screenshot it is the reason, and anywhere inside a
# segment of the need it makes that need's loss rig?, not another need's.
frun "$FS/rig-mismatch/run-1" r1 1 limit "$FNEEDS1" '[{"kind":"typing_mismatch","at":"shot-003","seconds":12,"suspect_steps":["shot-003"]}]'
fsteps "$FS/rig-mismatch/run-1" 1 1 1
fjudge "$FS/rig-mismatch/run-1" limit not_met:false
check "funnel rig: a typing mismatch on the loss's screenshot is the reason" \
  "$(fneed "$(run_funnel "$FS/rig-mismatch/run-1" 2>/dev/null)" 1 ".loss | $LOSS")" '["shot-003","limit",true,"typing_mismatch"]'
frun "$X" r1 1 give_up "$FNEEDS2" '[{"kind":"typing_mismatch","at":"shot-005","seconds":12,"suspect_steps":["shot-005"]}]'
fx="$(run_funnel "$X" 2>/dev/null)"
check "funnel rig: a typing mismatch inside a need's segment makes its loss rig?, not another need's" \
  "$(fneed "$fx" 1 ".loss | $LOSS") $(fneed "$fx" 2 ".loss | $LOSS")" \
  '["shot-024","gave_up",true,"typing_mismatch"] ["shot-014","switched",false,null]'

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
check "funnel legacy: no left_at without segments; the loss keeps its other fields" \
  "$(fneed "$fl" 2 ".loss | $LEFT") $(jq -c '[.needs[].loss.left_at?] | map(select(. != null)) | length' <<<"$fl" 2>/dev/null)" \
  '[null,null,"believed_done"] 0'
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

# 8a. Friction by screen in funnel.json: the steps whose friction is true, each
#     keyed to its screen's title (or a screens.json name), rig-suspect when a
#     rig incident made the step suspect or it came right after a typing
#     incident's suspect step; the steps whose friction is unknown, apart.
X="$FS/friction/run-1"
frun "$X" x1 1 give_up "$FNEEDS1" '[{"kind":"slow_typing","at":"shot-003","seconds":233,"suspect_steps":["shot-003"]},{"kind":"stall","at":"shot-006","seconds":400,"suspect_steps":["shot-006"]}]'
jq '. + {materials: "Your note: \"Buy milk\"."}' "$X/persona.json" >"$X/p" && mv "$X/p" "$X/persona.json"
fsteps "$X" 1 1 1 1 1 1 1
fpng "$X/shots/shot-001.png" 540 1200
fpatch "$X" 1 '{"friction": true, "surprise": "Where is the list?"}'
fhints "$X" 1 '- "Buy milk" @ [10,20 - 200,60]' '- "My notes" @ [10,70 - 200,110]'
fpatch "$X" 2 '{"friction": false}'
fhints "$X" 2 '- "My notes" @ [10,70 - 200,110]'
fpatch "$X" 3 '{"friction": "true", "do": "Typing   the\ntitle", "surprise": "  ", "action": {"type": "type", "text": "Shopping"}}'
fhints "$X" 3 '- "Shopping" @ [10,20 - 200,60]' '- "Editor" @ [10,70 - 200,110]'
fpatch "$X" 4 '{"friction": true}'
fhints "$X" 4 '- "Shopping" @ [10,20 - 200,60]' '- "Editor" @ [10,70 - 200,110]'
fpatch "$X" 5 '{"friction": "yes"}'
fhints "$X" 5 '- "Editor" @ [10,70 - 200,110]'
fpatch "$X" 6 '{"friction": true}'
fhints "$X" 6 '- "Notes" @ [10,40 - 200,80]'
fpatch "$X" 7 '{"friction": true}' # no screen texts saved for it
fx="$(run_funnel "$X" 2>/dev/null)"
# shot-001: the materials' quoted span passed over; shot-003 keeps the text it
# typed itself (its screenshot came before the typing), shot-004 passes it over;
# a blank surprise falls back to do, whitespace collapsed; rig on the suspect
# step and on the step after slow typing, not after a stall (shot-007); no
# screen texts, no title; "yes" is unknown.
check "funnel friction run: the friction steps with screen, rig reason and quote; the unknown ones apart" \
  "$(jq -c '.friction | [.unknown_steps, (.steps[] | [.sid, .screen, .rig_reason, .quote])]' <<<"$fx" 2>/dev/null)" \
  '[["shot-005"],["shot-001","My notes",null,"Where is the list?"],["shot-003","Shopping","slow_typing","Typing the title"],["shot-004","Editor","slow_typing","acting"],["shot-006","Notes","stall","acting"],["shot-007",null,null,"acting"]]'
check "funnel friction run: a friction step's fields" \
  "$(jq -c '.friction.steps[0]' <<<"$fx" 2>/dev/null)" \
  '{"sid":"shot-001","screen":"My notes","label":"My notes","title":"My notes","rig":false,"rig_reason":null,"quote":"Where is the list?"}'
check "funnel friction run: rig is true exactly where there is a rig reason" \
  "$(jq -c '[.friction.steps[] | .rig]' <<<"$fx" 2>/dev/null)" '[false,true,true,true,false]'
check "funnel friction run: screens.json names a title, ignoring case, the first match wins, the title is kept" \
  "$( (FUNNEL_SCREENS='[{"id":"list","label":"Notes list","pattern":"^my NOTES$"},{"id":"other","label":"Other","pattern":"notes"}]'; run_funnel "$X" 2>/dev/null) |
    jq -c '[.friction.steps[] | [.screen, .label, .title]] | .[0], .[3]' 2>/dev/null | tr '\n' ' ')" \
  '["list","Notes list","My notes"] ["other","Other","Notes"] '
check "funnel friction run: a title no screens.json entry matches keeps its own text" \
  "$( (FUNNEL_SCREENS='[{"id":"x","label":"X","pattern":"^nothing$"}]'; run_funnel "$X" 2>/dev/null) | jq -c '[.friction.steps[0] | .screen, .label]' 2>/dev/null)" \
  '["My notes","My notes"]'
# The materials from the session's personas.json when the run has no persona.json.
rm -f "$X/persona.json"
jq -n --argjson n "$FNEEDS1" '{personas: [{id: "x0", needs: ["no"], materials: "\"My notes\""}, {id: "x1", needs: $n, materials: "Your note: \"Buy milk\"."}]}' >"$X/../../personas.json"
check "funnel friction run: with no persona.json the materials come from the session's personas.json" \
  "$(run_funnel "$X" 2>/dev/null | jq -c '.friction.steps[0].screen' 2>/dev/null)" '"My notes"'
rm -f "$X/../../personas.json"
X="$FS/friction-nopng/run-1"
frun "$X" x1 1 give_up "$FNEEDS1"
fsteps "$X" 1
fpatch "$X" 1 '{"friction": true}'
fhints "$X" 1 '- "My notes" @ [10,40 - 200,80]'
check "funnel friction run: no readable screenshot, so no height and no title" \
  "$(run_funnel "$X" 2>/dev/null | jq -c '[.friction.steps[0].screen, .friction.unknown_steps]' 2>/dev/null)" '[null,[]]'
X="$FS/friction-untracked/run-1"
frun "$X" x1 1 give_up "$FNEEDS1"
fsteps "$X" 1 1
check "funnel friction run: no friction in any step file is null (untracked), the key still there" \
  "$(run_funnel "$X" 2>/dev/null | jq -c '[.tracked, has("friction"), .friction]' 2>/dev/null)" '[true,true,null]'
X="$FS/friction-one/run-1"
frun "$X" x1 1 give_up "$FNEEDS1"
fsteps "$X" 1 1
fpatch "$X" 2 '{"friction": false}'
check "funnel friction run: one step with the key makes the run tracked; a step without it is unknown" \
  "$(run_funnel "$X" 2>/dev/null | jq -c '.friction' 2>/dev/null)" '{"steps":[],"unknown_steps":["shot-001"]}'
X="$FS/friction-mismatch/run-1"
frun "$X" x1 1 give_up "$FNEEDS1" '[{"kind":"typing_mismatch","at":"shot-001","seconds":12,"suspect_steps":["shot-001"]},{"kind":"after_stall","at":"reset","seconds":700,"suspect_steps":["shot-004"]}]'
ffr "$X" false true true true
check "funnel friction run: after a typing mismatch the next step is rig?; an after_stall suspect step is too, the step between not" \
  "$(run_funnel "$X" 2>/dev/null | jq -c '[.friction.steps[] | [.sid, .rig, .rig_reason]]' 2>/dev/null)" \
  '[["shot-002",true,"typing_mismatch"],["shot-003",false,null],["shot-004",true,"after_stall"]]'
X="$FS/friction-error/run-1"
frun "$X" x1 1 error "$FNEEDS1"
ffr "$X" true
check "funnel friction run: a run a technical error ended does not make its friction rig?" \
  "$(run_funnel "$X" 2>/dev/null | jq -c '[.friction.steps[] | [.rig, .rig_reason]]' 2>/dev/null)" '[[false,null]]'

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
check "funnel stages: the messages name the problem, word for word" \
  "$(for c in '[{"id":"a","pattern":"(("}]' '[{"id":"a","pattern":"x"},{"id":"a","pattern":"y"}]' '{"id":"a"}' '[{"id":"a","label":3,"pattern":"x"}]' '[{"pattern":"x"}]' '[{"id":"a"}]' '[3]'; do
    fsl "$c" >/dev/null; grep -o 'funnel-stages\.json: .*' "$F/cfg-err" | sed 's/^funnel-stages\.json: //'; done | tr '\n' '|')" \
  "stage a: the pattern is not a valid regular expression|stage a is listed more than once|it is not a JSON array of stages|stage a: the label is not a string|entry 1 has no id|stage a: no pattern (a non-empty string)|entry 1 is not an object|"

# 9a. funnel_screens_load: the screen names in the config (screens.json, or
#     FUNNEL_SCREENS_FILE), checked like the stages, into FUNNEL_SCREENS.
# fsc <screens-file-content|-> [snippet] — funnel_screens_load in a subshell with
# CONFIG_DIR=$F/cfg ('-': no file), then the snippet; stderr in $F/cfg-err.
fsc() {
  rm -f "$F/cfg/screens.json"
  [ "$1" = - ] || printf '%s\n' "$1" >"$F/cfg/screens.json"
  (
    CONFIG_DIR="$F/cfg"
    unset FUNNEL_SCREENS FUNNEL_SCREENS_FILE
    funnel_screens_load
    eval "${2:-echo survived}"
  ) 2>"$F/cfg-err"
}
check "funnel screens: no file is no screens" "$(fsc - 'echo "$? ${FUNNEL_SCREENS-unset}"')" "0 []"
check "funnel screens: a file is loaded in order, a missing label is the id" \
  "$(fsc '[{"id":"new_recipe","label":"New recipe","pattern":"^(Nowy przepis|New recipe)$"},{"id":"home","pattern":"^My notes$"}]' 'jq -c "[.[] | [.id, .label, .pattern]]" <<<"${FUNNEL_SCREENS-unset}"')" \
  '[["new_recipe","New recipe","^(Nowy przepis|New recipe)$"],["home","home","^My notes$"]]'
printf '%s\n' '[{"id":"other","pattern":"x"}]' >"$F/other-screens.json"
check "funnel screens: FUNNEL_SCREENS_FILE points elsewhere" \
  "$( (CONFIG_DIR="$F/cfg"; FUNNEL_SCREENS_FILE="$F/other-screens.json"; rm -f "$F/cfg/screens.json"; funnel_screens_load; jq -c '[.[].id]' <<<"${FUNNEL_SCREENS-unset}") 2>/dev/null)" '["other"]'
check "funnel screens: FUNNEL_SCREENS_FILE naming a missing file dies" \
  "[$( (CONFIG_DIR="$F/cfg"; FUNNEL_SCREENS_FILE="$F/no-such-screens.json"; funnel_screens_load; echo survived) 2>/dev/null)]" "[]"
check "funnel screens: a bad file dies, naming the problem" \
  "$(for c in '[{"id":"a","pattern":"(("}]' '[{"id":"a","pattern":"x"},{"id":"a","pattern":"y"}]' '{"id":"a"}' '[{"id":"a","label":3,"pattern":"x"}]' '[{"pattern":"x"}]' '[{"id":"a"}]'; do
    printf '[%s]' "$(fsc "$c")"; grep -o 'screens\.json: .*' "$F/cfg-err" | sed 's/^screens\.json: //'; done | tr '\n' '|')" \
  "[]screen a: the pattern is not a valid regular expression|[]screen a is listed more than once|[]it is not a JSON array of screens|[]screen a: the label is not a string|[]entry 1 has no id|[]screen a: no pattern (a non-empty string)|"
check "funnel screens: a file that is not JSON dies, saying so" \
  "[$(fsc 'not json')] $(grep -c 'screens\.json is not valid JSON' "$F/cfg-err")" "[] 1"
check "funnel screens: an empty file is no screens, and says so" \
  "$(fsc '' 'echo "$? ${FUNNEL_SCREENS-unset}"') $(grep -c 'is empty' "$F/cfg-err")" "0 [] 1"
check "funnel screens: with UI_HINTS=none a warning that friction gets no screen titles" \
  "$( (UI_HINTS=none; fsc '[{"id":"a","pattern":"a"}]' 'jq length <<<"${FUNNEL_SCREENS-unset}"')) $(grep -c 'WARNING: funnel: UI_HINTS=none saves no screen texts, so friction has no screen titles' "$F/cfg-err") $( (UI_HINTS=text; fsc '[{"id":"a","pattern":"a"}]' 'jq length <<<"${FUNNEL_SCREENS-unset}"')) $(grep -c WARNING "$F/cfg-err")" \
  "1 1 1 0"
printf '%s\n' '[{"id":"st","pattern":"b"}]' >"$F/cfg/funnel-stages.json"
check "funnel screens: the stages file is not read for them, nor screens.json for the stages" \
  "$(fsc '[{"id":"a","pattern":"a"}]' 'funnel_stages_load; echo "$(jq -c "map(.id)" <<<"${FUNNEL_STAGES-unset}") $(jq -c "map(.id)" <<<"${FUNNEL_SCREENS-unset}")"')" '["st"] ["a"]'
rm -f "$F/cfg/screens.json" "$F/cfg/funnel-stages.json"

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
check "funnel session: runs recorded with no friction anywhere have friction null, the key there" \
  "$(for d in "$A" "$L4"; do jq -c '[has("friction"), .friction]' "$d/funnel.json" 2>/dev/null; done | tr '\n' ' ')" "[true,null] [true,null] "
FM="$S/funnel.md"
fmd="$(session_funnel "$S" 2>/dev/null)"
check "funnel session: session_funnel succeeds and is what write_funnel wrote" "$? $([ -s "$FM" ] && [ "$fmd" = "$(cat "$FM")" ] && echo same)" "0 same"
# fsec <file> <heading> — the lines under "## <heading>", up to the next one.
fsec() { awk -v h="## $2" '$0 == h { on = 1; next } /^## / { on = 0 } on' "$1" 2>/dev/null; }
# fstage <stage> — that stage's row in funnel.md, cells 2 to 4 without spaces: "1|2|3".
fstage() { grep -F "| \`$1\` |" "$FM" 2>/dev/null | head -n 1 | cut -d'|' -f3-5 | tr -d ' '; }
check "funnel.md: the title names the session" "$(head -n 1 "$FM" 2>/dev/null)" "# Funnel — 20260101-000000"
check "funnel.md: the sections, in order" \
  "$(grep '^## ' "$FM" 2>/dev/null | tr '\n' '|')" "## Needs by stage|## Losses|## Rig incidents (rig?)|## Underclaimed needs|## Friction by screen|"
check "funnel.md: friction by screen is always there; runs that did not record it are counted apart" \
  "$(fsec "$FM" 'Friction by screen' | grep -c '^Runs that did not record friction (recorded before it was, or without a single valid reply): 5\.$') $(fsec "$FM" 'Friction by screen' | grep -cx 'None\.')" "1 1"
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
  "$(fsec "$FM" Losses | grep -c '^| Persona | Run | Need | How | At | Next screen | Clip |$')" "1"
check "funnel.md: one row per loss, by run, in need order" \
  "$(fsec "$FM" Losses | sed -n 's/^| `\(p[0-9]\)` | \([0-9]*\) | \([0-9]*\)\. .*/\1 \2 \3/p' | tr '\n' ',')" \
  "p1 1 1,p1 1 2,p1 1 3,p1 2 1,p1 2 2,p1 2 3,p2 1 2,p4 1 2,p4 1 3,"
check "funnel.md: a loss row links its screenshot, and has no clip without a video" \
  "$(fsec "$FM" Losses | grep -cxF "| \`p1\` | 1 | 1. $FN1 | \`gave_up\` | [shot-007](p1/run-1/shots/shot-007.png) | — | — |")" "1"
check "funnel.md: a switched loss links both the screen it was lost on and the one the person moved on to" \
  "$(fsec "$FM" Losses | grep -cxF "| \`p1\` | 1 | 2. $FN2 | \`switched\` | [shot-005](p1/run-1/shots/shot-005.png) | [shot-006](p1/run-1/shots/shot-006.png) | — |")" "1"
check "funnel.md: a long need is cut at 60 characters; no screenshot is a dash" \
  "$(fsec "$FM" Losses | grep -cxF '| `p1` | 1 | 3. Share the note with a friend by e-mail and check that it arr… | `never_started` | — | — | — |')" "1"
check "funnel.md: the clip is the run's video.mp4, else its video.webm" \
  "$(fsec "$FM" Losses | grep -cxF "| \`p2\` | 1 | 2. $FN2 | \`believed_done\` | [shot-005](p2/run-1/shots/shot-005.png) | — | [video](p2/run-1/video.mp4) |") $(fsec "$FM" Losses | grep -cxF "| \`p1\` | 2 | 1. $FN1 | \`unknown\` | [shot-002](p1/run-2/shots/shot-002.png) | — | [video](p1/run-2/video.webm) |")" "1 1"
check "funnel.md: a rig incident is listed under its own heading, not as the app's loss" \
  "$(fsec "$FM" 'Rig incidents (rig?)' | grep -F "| \`p3\` | 1 | 1. $FN1 | \`limit\` | [shot-003](p3/run-1/shots/shot-003.png) | " | grep -c 'stall') $(fsec "$FM" 'Rig incidents (rig?)' | grep -c '^| Persona | Run | Need | How | At | Next screen | Incident |$') $(fsec "$FM" Losses | grep -c 'p3')" "1 1 0"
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
  "# Lejek — 20260101-000000|## Potrzeby według etapu|## Straty|## Incydenty stanowiska (rig?)|## Potrzeby niedoszacowane (underclaimed)|## Tarcia według ekranu|## Etapy przepływu| 1"
check "funnel.md: in Polish, the loss and rig tables have the Następny ekran column" \
  "$(grep -cxF '| Persona | Przebieg | Potrzeba | Jak | Gdzie | Następny ekran | Klip |' "$F/funnel-pl.md") $(grep -cxF '| Persona | Przebieg | Potrzeba | Jak | Gdzie | Następny ekran | Incydent |' "$F/funnel-pl.md")" "1 1"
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

# 10a. Friction by screen in funnel.md: screens ranked by the personas that
#      had friction there, then runs, then steps; rig-suspect friction in its own
#      column; one quote per persona and screen, its first friction there that is
#      not rig-suspect, else its first one.
#   p1/run-1  Editor, Editor, (false), List
#   p1/run-2  Editor
#   p2/run-1  Editor on the slow-typing step (rig?), (false), List, no screen texts
#   p3/run-1  no friction recorded
#   p4/run-1  only false
S5="$F/20260106-000000"
ED='- "Editor" @ [10,40 - 200,80]'
LI='- "List" @ [10,40 - 200,80]'
X="$S5/p1/run-1"
frun "$X" p1 1 give_up "$FNEEDS1"
ffr "$X" true true false true
fhints "$X" 1 "$ED"
fhints "$X" 2 "$ED"
fhints "$X" 3 "$ED"
fhints "$X" 4 "$LI"
fpatch "$X" 1 '{"surprise": "Where | is the Save button?"}'
X="$S5/p1/run-2"
frun "$X" p1 2 give_up "$FNEEDS1"
ffr "$X" true
fhints "$X" 1 "$ED"
X="$S5/p2/run-1"
frun "$X" p2 1 give_up "$FNEEDS1" '[{"kind":"slow_typing","at":"shot-001","seconds":233,"suspect_steps":["shot-001"]}]'
ffr "$X" true false true true
fhints "$X" 1 "$ED"
fhints "$X" 2 "$ED"
fhints "$X" 3 "$LI"
fhints "$X" 4
fpatch "$X" 1 '{"surprise": "The letters are wrong"}'
X="$S5/p3/run-1"
frun "$X" p3 1 give_up "$FNEEDS1"
ffr "$X" - -
X="$S5/p4/run-1"
frun "$X" p4 1 give_up "$FNEEDS1"
ffr "$X" false false
write_funnel "$S5" 2>/dev/null
# ftab <file> <heading> — the section from its count line on, blank lines dropped.
ftab() { fsec "$1" "$2" | sed -nE '/^(Runs that did not record friction|Przebiegi bez zapisanego tarcia)/,$p' | sed '/^$/d'; }
check "funnel.md friction: the screens ranked by personas, runs and steps, rig? apart; one quote per persona and screen" \
  "$(ftab "$S5/funnel.md" 'Friction by screen')" \
  "Runs that did not record friction (recorded before it was, or without a single valid reply): 1.
| Screen | Personas | Runs | Steps | rig? |
|---|---|---|---|---|
| List | 2 | 2 | 2 | 0 |
| Editor | 1 | 2 | 3 | 1 |
| (no screen title) | 1 | 1 | 1 | 0 |
| Screen | Persona | Run | At | rig? | In the person's words |
|---|---|---|---|---|---|
| List | \`p1\` | 1 | [shot-004](p1/run-1/shots/shot-004.png) | — | acting |
| List | \`p2\` | 1 | [shot-003](p2/run-1/shots/shot-003.png) | — | acting |
| Editor | \`p1\` | 1 | [shot-001](p1/run-1/shots/shot-001.png) | — | Where \\| is the Save button? |
| Editor | \`p2\` | 1 | [shot-001](p2/run-1/shots/shot-001.png) | \`slow_typing\` | The letters are wrong |
| (no screen title) | \`p2\` | 1 | [shot-004](p2/run-1/shots/shot-004.png) | — | acting |"
check "funnel.md friction: the section says what friction is and how the screens are read" \
  "$(fsec "$S5/funnel.md" 'Friction by screen' | grep -cxF "Steps where the person said something on the screen confused, annoyed, slowed down or blocked them (\`friction\` in the step's reply), grouped by the screen's title: the top-most text with a letter in the top 15% of the screenshot (the top 30% when there is none), passing over a bar the app shows on nearly every screen of the session, and over text the person typed or was given in their materials unless nothing else is there. Personas first, runs second, no percentages. rig?: friction on a step a rig incident made suspect, or on the step right after a typing incident; counted apart, it is not evidence of an app problem. Something missing (no confirmation after saving) is felt only on the next screen, so read the person's words.")" "1"
check "funnel.md friction: the section sits after the underclaimed needs" \
  "$(grep '^## ' "$S5/funnel.md" 2>/dev/null | tr '\n' '|')" "## Needs by stage|## Losses|## Rig incidents (rig?)|## Underclaimed needs|## Friction by screen|"
(SYNTHESIS_LANG=pl; session_funnel "$S5") >"$F/funnel-friction-pl.md" 2>/dev/null
check "funnel.md friction: in Polish" \
  "$(ftab "$F/funnel-friction-pl.md" 'Tarcia według ekranu')" \
  "Przebiegi bez zapisanego tarcia (nagrane, zanim je zapisywano, albo bez ani jednej poprawnej odpowiedzi): 1.
| Ekran | Persony | Przebiegi | Kroki | rig? |
|---|---|---|---|---|
| List | 2 | 2 | 2 | 0 |
| Editor | 1 | 2 | 3 | 1 |
| (bez tytułu ekranu) | 1 | 1 | 1 | 0 |
| Ekran | Persona | Przebieg | Gdzie | rig? | Słowami persony |
|---|---|---|---|---|---|
| List | \`p1\` | 1 | [shot-004](p1/run-1/shots/shot-004.png) | — | acting |
| List | \`p2\` | 1 | [shot-003](p2/run-1/shots/shot-003.png) | — | acting |
| Editor | \`p1\` | 1 | [shot-001](p1/run-1/shots/shot-001.png) | — | Where \\| is the Save button? |
| Editor | \`p2\` | 1 | [shot-001](p2/run-1/shots/shot-001.png) | \`slow_typing\` | The letters are wrong |
| (bez tytułu ekranu) | \`p2\` | 1 | [shot-004](p2/run-1/shots/shot-004.png) | — | acting |"
# A mapped screen shows as its label with the id; a long quote is cut at 200.
X="$S5/p1/run-2"
fpatch "$X" 1 "$(jq -cn '{surprise: ("x" * 230)}')"
(FUNNEL_SCREENS='[{"id":"editor","label":"Note editor","pattern":"^editor$"}]'; write_funnel "$S5") 2>/dev/null
check "funnel.md friction: a screens.json name shows as its label with the id" \
  "$(fsec "$S5/funnel.md" 'Friction by screen' | grep -cxF '| Note editor (`editor`) | 1 | 2 | 3 | 1 |')" "1"
# p1's first friction on Editor is run 1's; make run 2's the only one there.
X="$S5/p1/run-1"
fpatch "$X" 1 '{"friction": false}'
fpatch "$X" 2 '{"friction": false}'
write_funnel "$S5" 2>/dev/null
check "funnel.md friction: a quote over 200 characters is cut, with an ellipsis" \
  "$(fsec "$S5/funnel.md" 'Friction by screen' | grep -cxF "| Editor | \`p1\` | 2 | [shot-001](p1/run-2/shots/shot-001.png) | — | $(printf 'x%.0s' $(seq 1 200))… |")" "1"
X="$F/20260107-000000"
frun "$X/q1/run-1" q1 1 give_up "$FNEEDS1"
ffr "$X/q1/run-1" false
write_funnel "$X" 2>/dev/null
(SYNTHESIS_LANG=pl; session_funnel "$X") >"$F/funnel-friction-none-pl.md" 2>/dev/null
check "funnel.md friction: no friction anywhere says so, with no count line when every run recorded it" \
  "$(fsec "$X/funnel.md" 'Friction by screen' | grep -cx 'None\.') $(fsec "$F/funnel-friction-none-pl.md" 'Tarcia według ekranu' | grep -cx 'Brak\.') $(fsec "$X/funnel.md" 'Friction by screen' | grep -c '^Runs that did not record')" "1 1 0"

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
check "funnel left_at: a run the step limit ended: the need it switched away from has left_at, the one it ended in none" \
  "$(fneed "$fx" 1 ".loss | $LEFT") $(fneed "$fx" 2 ".loss | $LEFT")" '["shot-012","shot-013","switched"] ["shot-018",null,"limit"]'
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

# With the claims read from the person's own report, a limit or error run's
# claims stand: "I saved it" written after running out of turns is claimed,
# and a need not there is lost believed_done. Silence stays null. Runs whose
# claims are the judge's (or older runs, with no claims_source) keep the
# workaround above.
X="$FS/claims-limit/run-1"
frun "$X" x1 1 limit "$FNEEDS3"
fsteps "$X" 1 1 1 1 1 1 1 1 1 1 1 1 2 2 2 2 2 2
freport "$X" limit not_met:true not_met:null unverifiable:null
fx="$(run_funnel "$X" 2>/dev/null)"
check "funnel claims from the report: out of turns, a claimed need is lost believed_done, the silent ones are not" \
  "$(for k in 1 2 3; do fneed "$fx" "$k" "[.stage, .verdict, .claimed, .flags], (.loss | $LOSS)"; done | tr '\n' ' ')" \
  '["claimed","not_met",true,[]] ["shot-012","believed_done",false,null] ["started","not_met",null,[]] ["shot-018","limit",false,null] ["not_started","unverifiable",null,[]] [null,"never_started",false,null] '
X="$FS/claims-limit-met/run-1"
frun "$X" x1 1 limit "$FNEEDS1"
fsteps "$X" 1 1
freport "$X" limit met:false
check "funnel claims from the report: out of turns, a met need the report disclaims is underclaimed" \
  "$(run_funnel "$X" 2>/dev/null | jq -c '.needs[0] | [.stage, .claimed, .flags, .loss]' 2>/dev/null)" '["confirmed",false,["underclaimed"],null]'
X="$FS/claims-error/run-1"
frun "$X" x1 1 error "$FNEEDS2"
fsteps "$X" 1 1
freport "$X" error not_met:true partly:null
check "funnel claims from the report: an error run's claims stand too" \
  "$(run_funnel "$X" 2>/dev/null | jq -c '[.needs[] | [.stage, .claimed, .loss.how, .loss.rig_reason]]' 2>/dev/null)" \
  '[["claimed",true,"believed_done","error"],["not_started",null,"never_started","error"]]'
X="$FS/claims-legacy/run-1"
frun "$X" x1 1 limit "$FNEEDS1"
fsteps "$X" 1 1
jq -n '{verified: "not_met", self_report: "consistent", needs: [{need: "a", verdict: "not_met", claimed: true}]}' >"$X/outcome.json"
check "funnel claims: an outcome.json with no claims_source is the judge's, so out of turns its claim is ignored" \
  "$(run_funnel "$X" 2>/dev/null | jq -c '[.needs[] | [.stage, .claimed, .loss.how]]' 2>/dev/null)" '[["started",null,"limit"]]'
X="$FS/claims-nojudge/run-1"
frun "$X" x1 1 limit "$FNEEDS1"
fsteps "$X" 1 1
outcome_verdict '[]' null limit >"$X/outcome.json"
check "funnel claims: no judge answer (claims_source null) is not judged, and claims nothing" \
  "$(run_funnel "$X" 2>/dev/null | jq -c '[.judged, (.needs[] | [.stage, .claimed, .loss.how])]' 2>/dev/null)" '[false,["started",null,"limit"]]'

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

# --- the expert pass: its hypotheses, its reply, its seeded column -----------------------------
#
# lib/expert.sh on hand-made sessions, with no device and no model. The expert
# checks one cause hypothesis per app loss and per friction cluster of the
# session's funnel; the engine writes the hypotheses, the model only labels
# each one confirmed, refuted or unclear and cites its own screenshots. Its
# findings stay apart from every persona metric, and the seeded score gives it
# a column of its own.
#
# A. The hypotheses, from hand-written funnel.json files (the fields run_funnel
#    writes that the expert pass reads) and step files.
XS="$T/expert/20260301-000000"
# xneed <no> <need> <stage> <at|-> <left_at|-> <how|-> [rig_reason] — one need of a
# funnel.json; how '-' is a confirmed need (no loss), a rig_reason makes the loss rig?.
xneed() {
  jq -cn --argjson no "$1" --arg need "$2" --arg stage "$3" --arg at "$4" --arg left "$5" --arg how "$6" --arg rig "${7:-}" \
    'def opt: if . == "-" then null else . end;
     {no: $no, need: $need, stage: $stage, verdict: null, claimed: null, segments: [], steps: 1,
      failed_actions: [], surprises: [], flags: [],
      loss: (if $how == "-" then null else
        {at: ($at | opt), left_at: ($left | opt), how: $how, rig: ($rig != ""), rig_reason: (if $rig == "" then null else $rig end)} end)}'
}
# xfr <sid> <screen|-> <label|-> <rig_reason|-> <quote> — one friction step of a funnel.json.
xfr() {
  jq -cn --arg sid "$1" --arg screen "$2" --arg label "$3" --arg rig "$4" --arg q "$5" \
    'def opt: if . == "-" then null else . end;
     {sid: $sid, screen: ($screen | opt), label: ($label | opt), title: ($label | opt),
      rig: ($rig != "-"), rig_reason: ($rig | opt), quote: $q}'
}
# xfunnel <run-dir> <persona-id> <run> <needs-json> <friction-steps-json|null>
xfunnel() {
  mkdir -p "$1/steps" "$1/shots"
  jq -n --arg id "$2" --argjson run "$3" --argjson needs "$4" --argjson fr "$5" \
    '{funnel: 1, id: $id, run: $run, outcome: "give_up", tracked: true, judged: true, steps: 9,
      unknown_steps: [], browsing_steps: [], needs: $needs, flow: null,
      friction: (if $fr == null then null else {steps: $fr, unknown_steps: []} end)}' >"$1/funnel.json"
}
# xnote <run-dir> <sid> <see> <do> <surprise> — a step file with the persona's notes.
xnote() {
  mkdir -p "$1/steps"
  jq -cn --arg see "$3" --arg do "$4" --arg s "$5" \
    '{see: $see, expect: "x", do: $do, surprise: $s, need: "a need", need_no: 1, friction: null,
      action: {type: "tap", x: 1, y: 1}, performed: "tapped", performed_ok: true}' >"$1/steps/$2.json"
}
# The session:
#   p1/run-2   a switch (at, left_at, both with notes), a need never started, a
#              confirmed one; friction on "editor" (one of it rig?) and "search"
#   p1/run-10  a give-up whose step file is missing, a rig? loss; friction on
#              "list" and "search" (run 10 sorts after run 2)
#   p2/run-1   recorded before the funnel: an unknown loss, no friction
#   p3/run-1   believed done (left_at has no step file); friction on "editor",
#              three steps with no screen title, and one rig? on "rigonly"
#   p4/run-1   no funnel.json
#   p5/run-1   no needs; friction on "list", its first step listed last
#   p6/run-1   no needs; one friction step on "zeta" and one on "alpha"
X="$XS/p1/run-2"
xfunnel "$X" p1 2 "[$(xneed 1 'Write a note' confirmed - - -),$(xneed 2 'Find the note again' started shot-004 shot-005 switched),$(xneed 3 'Share the note' not_started - - never_started)]" \
  "[$(xfr shot-002 editor Editor - 'Where is save? I looked at shot-007 before'),$(xfr shot-003 editor Editor stall 'the screen froze'),$(xfr shot-006 search Search - 'search p1 run 2')]"
xnote "$X" shot-004 "the note list" "tapped the search icon" "no search field appeared"
xnote "$X" shot-005 "the settings screen" "went back" ""
X="$XS/p1/run-10"
xfunnel "$X" p1 10 "[$(xneed 1 'Write a note' started shot-003 - gave_up),$(xneed 2 'Find the note again' started shot-002 - limit stall)]" \
  "[$(xfr shot-001 list List - 'q list p1'),$(xfr shot-002 search Search - 'search p1 run 10')]"
X="$XS/p2/run-1"
xfunnel "$X" p2 1 "[$(xneed 1 'Write a note' unknown - - unknown)]" null
X="$XS/p3/run-1"
xfunnel "$X" p3 1 "[$(xneed 1 'Write a note' claimed shot-002 shot-003 believed_done)]" \
  "[$(xfr shot-001 editor Editor - 'p3 editor'),$(xfr shot-002 - - - 'p3 nowhere 1'),$(xfr shot-004 - - - 'p3 nowhere 2'),$(xfr shot-005 - - - 'p3 nowhere 3'),$(xfr shot-006 rigonly 'Rig only' slow_typing 'p3 rig only')]"
xnote "$X" shot-002 "the editor" "tapped Done" "did it save?"
mkdir -p "$XS/p4/run-1/steps"
X="$XS/p5/run-1"
xfunnel "$X" p5 1 '[]' "[$(xfr shot-004 list List - 'p5 list later'),$(xfr shot-001 list List - 'p5 list first')]"
X="$XS/p6/run-1"
xfunnel "$X" p6 1 '[]' "[$(xfr shot-001 zeta Zeta - 'p6 zeta'),$(xfr shot-002 alpha Alpha - 'p6 alpha')]"

XH="$T/expert/hypotheses.json"
expert_collect "$XS" 2>"$T/expert/collect.err" >"$T/expert/collect.out"
expert_hypotheses <"$T/expert/collect.out" >"$XH" 2>/dev/null
check "expert collect: one entry per run with a funnel.json, named by its directory" \
  "$(jq -r .dir "$T/expert/collect.out" 2>/dev/null | LC_ALL=C sort | tr '\n' ' ')" "p1/run-10 p1/run-2 p2/run-1 p3/run-1 p5/run-1 p6/run-1 "
check "expert collect: a run with no funnel.json is skipped, and the log says which" \
  "$(jq -r .dir "$T/expert/collect.out" 2>/dev/null | grep -c p4) $(grep -c 'p4/run-1' "$T/expert/collect.err")" "0 1"
check "expert hypotheses: ids H-1…H-n, the losses first, then the friction clusters" \
  "$(jq -c '[.hypotheses[] | [.id, .source]]' "$XH" 2>/dev/null)" \
  '[["H-1","loss"],["H-2","loss"],["H-3","loss"],["H-4","loss"],["H-5","loss"],["H-6","friction"],["H-7","friction"],["H-8","friction"],["H-9","friction"],["H-10","friction"],["H-11","friction"]]'
check "expert hypotheses: losses by persona, run number (10 after 2) and need; a confirmed need and a rig? loss give none" \
  "$(jq -c '[.hypotheses[] | select(.source == "loss") | [.run, .need_no, .how, .at, .left_at]]' "$XH" 2>/dev/null)" \
  '[["p1/run-2",2,"switched","shot-004","shot-005"],["p1/run-2",3,"never_started",null,null],["p1/run-10",1,"gave_up","shot-003",null],["p2/run-1",1,"unknown",null,null],["p3/run-1",1,"believed_done","shot-002","shot-003"]]'
check "expert hypotheses: a loss carries its need, its persona and its run" \
  "$(jq -c '.hypotheses[0] | [.need, .personas, .runs]' "$XH" 2>/dev/null)" '["Find the note again",["p1"],["p1/run-2"]]'
check "expert hypotheses: the rig? losses and the rig? friction steps are counted apart" \
  "$(jq -c '.excluded | [.rig_losses, .rig_friction_steps]' "$XH" 2>/dev/null)" "[1,2]"
check "expert hypotheses: the notes at at and left_at come from the step files" \
  "$(jq -c '.hypotheses[0].notes | [.at.see, .at.do, .at.surprise, .left_at.see, .left_at.do, .left_at.surprise]' "$XH" 2>/dev/null)" \
  '["the note list","tapped the search icon","no search field appeared","the settings screen","went back",""]'
check "expert hypotheses: a missing step file, or no at or left_at, is a null note" \
  "$(jq -c '[.hypotheses[1].notes.at, .hypotheses[1].notes.left_at, .hypotheses[2].notes.at, .hypotheses[4].notes.at.see, .hypotheses[4].notes.left_at]' "$XH" 2>/dev/null)" \
  '[null,null,null,"the editor",null]'
check "expert hypotheses: friction grouped by screen across runs, ranked by personas, runs, steps, then label; a rig?-only screen is gone" \
  "$(jq -c '[.hypotheses[] | select(.source == "friction") | [.screen, .steps]]' "$XH" 2>/dev/null)" \
  '[["list",3],["editor",2],["search",2],[null,3],["alpha",1],["zeta",1]]'
check "expert hypotheses: a friction cluster has its personas and runs, and no run, need or at of its own" \
  "$(jq -c '.hypotheses[5] | [(.personas | sort), (.runs | sort), .run, .need_no, .need, .how, .at, .left_at]' "$XH" 2>/dev/null)" \
  '[["p1","p5"],["p1/run-10","p5/run-1"],null,null,null,null,null,null]'
check "expert hypotheses: one quote per persona, its first friction step there that is not rig? (runs numerically; a quoted shot-NNN may be rewritten)" \
  "$(jq -c '[.hypotheses[5, 6, 7] | [.quotes[] | [.run, .sid, (.quote | gsub("shot-(?<n>[0-9]{3})"; "step \(.n)"))]] | sort]' "$XH" 2>/dev/null)" \
  '[[["p1/run-10","shot-001","q list p1"],["p5/run-1","shot-001","p5 list first"]],[["p1/run-2","shot-002","Where is save? I looked at step 007 before"],["p3/run-1","shot-001","p3 editor"]],[["p1/run-2","shot-006","search p1 run 2"]]]'
check "expert hypotheses: every hypothesis has the engine's text" \
  "$(jq -c '[.hypotheses[] | .hypothesis | type == "string" and length > 0] | unique' "$XH" 2>/dev/null)" "[true]"
check "expert hypotheses: no verdict yet in hypotheses.json" \
  "$(jq -c '[.hypotheses[] | has("verdict") or has("evidence")] | unique' "$XH" 2>/dev/null)" "[false]"
xh2="$(expert_collect "$XS" 2>/dev/null | expert_hypotheses 2>/dev/null)"
xh3="$(awk '{ a[NR] = $0 } END { for (i = NR; i > 0; i--) print a[i] }' "$T/expert/collect.out" | expert_hypotheses 2>/dev/null)"
check "expert hypotheses: the same input twice gives the same bytes, and so do the runs in another order" \
  "$([ -s "$XH" ] && [ "$xh2" = "$(cat "$XH")" ] && echo same) $([ -s "$XH" ] && [ "$xh3" = "$(cat "$XH")" ] && echo same)" "same same"
mkdir -p "$T/expert/empty"
check "expert hypotheses: no runs is no hypotheses, nothing excluded" \
  "$(expert_collect "$T/expert/empty" 2>/dev/null | expert_hypotheses 2>/dev/null | jq -c '[.hypotheses, .excluded.rig_losses, .excluded.rig_friction_steps]' 2>/dev/null)" \
  "[[],0,0]"
xt="$(expert_hypotheses_text "$XH" 2>/dev/null)"
check "expert hypotheses text: every hypothesis is in it, by id" \
  "$(grep -oE 'H-[0-9]+' <<<"$xt" | LC_ALL=C sort -u | wc -l | tr -d ' ')" "11"
check "expert hypotheses text: a persona's screenshot is never a shot-NNN (the expert's own ids), a quoted one is rewritten" \
  "$([ -n "$xt" ] && echo text) $(grep -cE 'shot-[0-9]{3}' <<<"$xt") $(grep -c 'step 007' <<<"$xt" | awk '{ print ($1 > 0) ? "rewritten" : "kept" }')" "text 0 rewritten"
check "expert hypotheses text: where a persona lost a need is written <persona>/run-<n> step NNN" \
  "$(grep -cF 'p1/run-2 step 004' <<<"$xt" | awk '{ print ($1 > 0) ? "yes" : "no" }')" "yes"
# Only a whole-word shot-NNN is a screenshot id: a "screenshot-12" a persona
# wrote stays as it is.
printf '%s' '{"hypotheses":[{"id":"H-1","source":"friction","screen":"s","label":"List","personas":["p1"],"runs":["p1/run-1"],"steps":1,"quotes":[{"run":"p1/run-1","sid":"shot-002","quote":"my screenshot-12, then shot-012"}],"hypothesis":"x"}],"excluded":{}}' >"$T/expert/word.json"
check "expert hypotheses text: a quoted screenshot-12 stays intact, a quoted shot-012 becomes step 012" \
  "$(expert_hypotheses_text "$T/expert/word.json" 2>/dev/null | grep -c '"my screenshot-12, then step 012"')" "1"

# B. The expert's reply, checked by the engine: only its own screenshots count
#    as evidence, the engine's fields stay the engine's, and what cannot stand
#    becomes unclear (a hypothesis) or rejected (a finding).
XB="$T/expert/reply"
mkdir -p "$XB"
jq -n '{hypotheses: [range(1; 8) as $i | {id: "H-\($i)", source: (if $i <= 3 then "loss" else "friction" end),
    run: (if $i <= 3 then "p1/run-1" else null end), runs: ["p1/run-1"], personas: ["p1"],
    need_no: (if $i <= 3 then $i else null end), need: (if $i <= 3 then "Need \($i)" else null end),
    how: (if $i <= 3 then "gave_up" else null end), at: (if $i <= 3 then "shot-007" else null end), left_at: null,
    screen: (if $i <= 3 then null else "screen\($i)" end), label: null, steps: (if $i <= 3 then null else 1 end),
    quotes: [], notes: {at: null, left_at: null}, hypothesis: "engine text \($i)"}],
  excluded: {rig_losses: 1, rig_friction_steps: 2}}' >"$XB/hypotheses.json"
cat >"$XB/reply.json" <<'EOF'
{"hypotheses": [
  {"id": "H1", "verdict": "confirmed", "evidence": ["shot-002", "[shot-002]", "shot-4", "shot-009", "shot-006"], "note": "seen it",
   "need": "hacked", "hypothesis": "hacked", "source": "friction", "at": "shot-999", "run": "x/run-9"},
  {"id": "h-2", "verdict": "refuted", "evidence": ["Look at shot-003, the bottom bar"], "note": "works"},
  {"id": "3", "verdict": "confirmed", "evidence": ["shot-x", "shot-009"], "note": "I think so"},
  {"id": "H-4", "verdict": "maybe", "evidence": ["shot-001"], "note": "hmm"},
  {"id": "H-5", "verdict": "refuted", "evidence": ["shot-005"], "note": "only seen during a stall"},
  {"id": "H-7", "verdict": "refuted", "evidence": [], "note": "nope"},
  {"id": "H-99", "verdict": "confirmed", "evidence": ["shot-001"], "note": "ghost"}],
 "findings": [
  {"title": "No create button on the list", "kind": "missing_element", "severity": "major", "screen": "list", "heuristic": "h", "detail": "d", "evidence": ["[shot-001]", "shot-001"]},
  {"title": "No evidence here", "kind": "feedback", "severity": "minor", "screen": "s", "heuristic": "h", "detail": "d", "evidence": ["shot-009"]},
  {"title": "Odd kind", "kind": "weird", "severity": "blocker", "screen": "s", "heuristic": "h", "detail": "d", "evidence": ["see shot-004 please"]},
  {"title": "", "kind": "label", "severity": "minor", "screen": "s", "heuristic": "h", "detail": "d", "evidence": ["shot-002"]},
  {"title": "Only on a suspect step", "kind": "layout", "severity": "critical", "screen": "s", "heuristic": "h", "detail": "d", "evidence": ["shot-005"]}]}
EOF
# Six screenshots exist, the walk took five steps, shot-005 is suspect.
XB_SHOTS='["shot-001","shot-002","shot-003","shot-004","shot-005","shot-006"]'
XB_SUSPECT='["shot-005"]'
XB_META='{"session":"20260301-000000","state":"demo","language":"pl","model":"stub-expert","steps":5,"outcome":"done","outcome_reason":"enough","cost_usd":0.05,"seconds":12,"tainted":true,"taint":[{"kind":"stall","at":"shot-005","seconds":400,"suspect_steps":["shot-005"]}]}'
# xr [reply-file] — expert_result on the fixture, with that reply.
xr() { expert_result "${1:-$XB/reply.json}" "$XB_SHOTS" "$XB_SUSPECT" "$XB/hypotheses.json" "$XB_META" 2>/dev/null; }
xj="$(xr)"
check "expert result: the walk's own fields, and what was excluded" \
  "$(jq -c '[.expert, .session, .state, .language, .model, .steps, .outcome, .excluded.rig_losses, .excluded.rig_friction_steps]' <<<"$xj" 2>/dev/null)" \
  '[1,"20260301-000000","demo","pl","stub-expert",5,"done",1,2]'
check "expert result: every engine hypothesis is there, in order, with a verdict" \
  "$(jq -c '[.hypotheses[] | [.id, .verdict]]' <<<"$xj" 2>/dev/null)" \
  '[["H-1","confirmed"],["H-2","refuted"],["H-3","unclear"],["H-4","unclear"],["H-5","refuted"],["H-6","unclear"],["H-7","unclear"]]'
check "expert result: evidence is shot-NNN, [shot-NNN] or a text with one; not taken, above the last step or malformed is dropped; no repeats" \
  "$(jq -c '[.hypotheses[0, 1] | .evidence]' <<<"$xj" 2>/dev/null)" '[["shot-002"],["shot-003"]]'
check "expert result: ids H1, h-2 and 3 are H-1, H-2 and H-3; an unknown id is dropped and named" \
  "$(jq -c '[.hypotheses[0].note, .hypotheses[1].note, .dropped_hypothesis_ids]' <<<"$xj" 2>/dev/null)" '["seen it","works",["H-99"]]'
check "expert result: the reply cannot overwrite the engine's fields" \
  "$(jq -c '.hypotheses[0] | [.need, .hypothesis, .source, .at, .run]' <<<"$xj" 2>/dev/null)" '["Need 1","engine text 1","loss","shot-007","p1/run-1"]'
check "expert result: confirmed or refuted with no valid evidence is unclear, the note says why first" \
  "$(jq -c '[.hypotheses[2, 6] | (.note | type == "string" and . != "I think so" and . != "nope"), .evidence]' <<<"$xj" 2>/dev/null) $(jq -c '[(.hypotheses[2].note | endswith("I think so")), (.hypotheses[6].note | endswith("nope"))]' <<<"$xj" 2>/dev/null)" \
  '[true,[],true,[]] [true,true]'
check "expert result: a hypothesis the reply left out is unclear, not checked" \
  "$(jq -c '.hypotheses[5] | [.verdict, .checked, (.note | test("not checked"))]' <<<"$xj" 2>/dev/null) $(jq -c '[.hypotheses[0, 1] | .checked]' <<<"$xj" 2>/dev/null)" \
  '["unclear",false,true] [true,true]'
check "expert result: a hypothesis whose evidence is all on suspect steps is rig?" \
  "$(jq -c '[.hypotheses[0, 1, 4] | .rig]' <<<"$xj" 2>/dev/null)" '[false,false,true]'
check "expert result: findings with valid evidence are kept as E-1…, a bad kind is other, a bad severity null" \
  "$(jq -c '[.findings[] | [.id, .title, .kind, .severity, .evidence, .rig]]' <<<"$xj" 2>/dev/null)" \
  '[["E-1","No create button on the list","missing_element","major",["shot-001"],false],["E-2","Odd kind","other",null,["shot-004"],false],["E-3","Only on a suspect step","layout","critical",["shot-005"],true]]'
check "expert result: a finding with no valid evidence, or no title, is rejected with a reason" \
  "$(jq -c '[.rejected[] | [.title, (.reason | type == "string" and length > 0)]]' <<<"$xj" 2>/dev/null)" '[["No evidence here",true],["",true]]'
check "expert result: the counts match the lists" \
  "$(jq -c '.counts | [.confirmed, .refuted, .unclear, .findings, .rejected]' <<<"$xj" 2>/dev/null)" "[1,2,4,3,2]"
for bad in 'null' '[1,2]' '"just text"' '{}' '{"hypotheses":"x","findings":{}}'; do
  printf '%s\n' "$bad" >"$XB/bad.json"
  check "expert result: a reply $bad is no crash: every hypothesis unclear, no findings" \
    "$(xr "$XB/bad.json" | jq -c '[(.hypotheses | length), ([.hypotheses[].verdict] | unique), (.findings | length), .counts.unclear, .counts.findings]' 2>/dev/null)" \
    '[7,["unclear"],0,7,0]'
done

# C. The seeded score. Without an expert pass both files are byte for byte
#    what they were before it came (the values below were taken from this
#    stub before the change); with one, seeded-score.json is still the same,
#    the expert gets seeded-score-expert.json from a call of its own, and
#    seeded-score.md one more column and one paragraph.
check "seeded: without an expert pass, seeded-score.json is what it was" "$(jq -c . "$NEW/seeded-score.json")" \
  '{"build":"","total":5,"reachable":4,"reported":1,"noticed":1,"missed":2,"not_exercised":1,"recall":0.25,"recall_with_noticed":0.5,"defects":[{"id":"S1","defect":"a","verdict":"reported","runs":["p1/run-1"],"quote":"q"},{"id":"S2","defect":"b","verdict":"noticed"},{"id":"S3","defect":"c","verdict":"missed","runs":[],"quote":""},{"id":"S4","defect":"d","verdict":"not_exercised"},{"id":"S5","defect":"e","verdict":"missed"}]}'
check "seeded: without an expert pass, seeded-score.md is byte for byte what it was" \
  "$(cksum <"$NEW/seeded-score.md" | awk '{ print $1, $2 }')" "3250932625 602"
SID_NEW="$(basename "$NEW")"
mkdir -p "$T/seeded-pl" "$T/seeded-md" "$T/seeded-x"
cp -R "$NEW" "$T/seeded-pl/"
rm -f "$T/seeded-pl/$SID_NEW"/seeded-score*
(SYNTHESIS_LANG=pl score_seeded "$T/seeded-pl/$SID_NEW" "$T/seeded.json") 2>/dev/null
check "seeded: without an expert pass, the Polish seeded-score.md is byte for byte what it was" \
  "$(cksum <"$T/seeded-pl/$SID_NEW/seeded-score.md" | awk '{ print $1, $2 }')" "2557740242 601"
cp -R "$NEW" "$T/seeded-md/"
rm -f "$T/seeded-md/$SID_NEW/seeded-score.md"
render_seeded_md "$T/seeded-md/$SID_NEW" 2>/dev/null
check "seeded: render_seeded_md with no expert score renders seeded-score.md as score_seeded did" \
  "$(cksum 2>/dev/null <"$T/seeded-md/$SID_NEW/seeded-score.md" | awk '{ print $1, $2 }')" "3250932625 602"

# The expert scorer is told apart by its system prompt: the personas' one
# (seeded-score.md, unchanged) asks whether the personas caught each defect.
cat >"$T/stub-seeded-claude" <<'EOF'
#!/bin/bash
if printf '%s\n' "$@" | grep -qF 'whether the personas caught it'; then
  echo persona >>"$SEEDED_CALLS"
  exec "$(dirname "$0")/stub-claude" "$@"
fi
cat >/dev/null
echo expert >>"$SEEDED_CALLS"
jq -cn '{type: "result", total_cost_usd: 0, result: "{\"defects\":[{\"id\":\"S1\",\"verdict\":\"reported\",\"where\":[\"E-1\"],\"quote\":\"q1\"},{\"id\":\"S2\",\"verdict\":\"noticed\",\"where\":[\"H-1\"],\"quote\":\"q2\"},{\"id\":\"S3\",\"verdict\":\"made up\"},{\"id\":\"S4\",\"verdict\":\"reported\",\"where\":[\"H-1\"],\"quote\":\"q4\"}]}"}'
EOF
chmod +x "$T/stub-seeded-claude"
SX="$T/seeded-x/$SID_NEW"
cp -R "$NEW" "$T/seeded-x/"
rm -f "$SX"/seeded-score*
mkdir -p "$SX/expert/steps" "$SX/expert/shots"
: >"$SX/expert/shots/shot-001.png"
jq -cn '{see: "a list", expect: "x", do: "looked", surprise: "no add button", need: "walkthrough", need_no: 0, action: {type: "wait"}}' >"$SX/expert/steps/shot-001.json"
jq -n --arg sid "$SID_NEW" '{expert: 1, session: $sid, state: "fresh", language: "en", model: "stub", steps: 3, outcome: "done",
  outcome_reason: "", cost_usd: 0, seconds: 1, tainted: false, taint: [], excluded: {rig_losses: 0, rig_friction_steps: 0},
  counts: {confirmed: 1, refuted: 0, unclear: 0, findings: 1, rejected: 1},
  hypotheses: [{id: "H-1", source: "loss", run: "p1/run-1", runs: ["p1/run-1"], personas: ["p1"], need_no: 1, need: "Save a note",
    how: "gave_up", at: "shot-001", left_at: null, screen: null, label: null, steps: null, quotes: [], notes: {at: null, left_at: null},
    hypothesis: "The person could not tell the note was saved", verdict: "confirmed", evidence: ["shot-002"],
    note: "note-marker-31 no confirmation appears after saving", checked: true, rig: false}],
  findings: [{id: "E-1", title: "finding-marker-58 No add button on the list screen", kind: "missing_element", severity: "major",
    screen: "list", heuristic: "h", detail: "d", evidence: ["shot-003"], rig: false}],
  rejected: [{title: "rejected-marker-77 ghost", kind: "other", severity: null, screen: "x", heuristic: "h", detail: "d",
    evidence: [], reason: "no screenshot of this walk"}],
  dropped_hypothesis_ids: []}' >"$SX/expert.json"
printf '# Expert\n' >"$SX/expert.md"
: >"$T/seeded-calls"
(CLAUDE_BIN="$T/stub-seeded-claude" SEEDED_CALLS="$T/seeded-calls" score_seeded "$SX" "$T/seeded.json") 2>/dev/null
check "seeded, expert: one call for the personas, then one of its own for the expert" "$(tr '\n' ' ' <"$T/seeded-calls")" "persona expert "
check "seeded, expert: seeded-score.json stays byte for byte the same; the expert's score is a file of its own" \
  "$(cmp -s "$SX/seeded-score.json" "$NEW/seeded-score.json" && echo same) $([ -s "$SX/seeded-score-expert.json" ] && echo expert-file)" "same expert-file"
check "seeded, expert: recall over the reachable defects; skipped and unknown verdicts count as missed" \
  "$(jq -c '[.reported, .noticed, .missed, .not_exercised, .reachable, .recall, .recall_with_noticed]' "$SX/seeded-score-expert.json" 2>/dev/null)" '[2,1,2,0,5,0.4,0.6]'
check "seeded, expert: one row per planted defect, with the expert's verdict" \
  "$(jq -c '[.defects[] | [.id, .verdict]]' "$SX/seeded-score-expert.json" 2>/dev/null)" \
  '[["S1","reported"],["S2","noticed"],["S3","missed"],["S4","reported"],["S5","missed"]]'
xmd="$SX/seeded-score.md"
check "seeded, expert: seeded-score.md has one more column, Expert, in the header and in every row" \
  "$(grep '^| ID |' "$xmd" 2>/dev/null | awk -F'|' '{ print NF - 1 }') $(grep -c '^| ID |.*Expert' "$xmd" 2>/dev/null) $(grep '^| S' "$xmd" 2>/dev/null | awk -F'|' '{ print NF - 1 }' | sort -u | tr '\n' ' ')$(grep -c '^| S' "$xmd" 2>/dev/null)" \
  "8 1 8 5"
check "seeded, expert: a row has the personas' verdict and the expert's" \
  "$(grep '^| S4 |' "$xmd" 2>/dev/null | grep -c 'not_exercised.*reported')" "1"
check "seeded, expert: with the expert column, the personas' recall line is unchanged" \
  "$(grep -c '^| ID |.*Expert' "$xmd" 2>/dev/null) $(grep -cxF "**Recall: 1/4 = 0.25** (reported by the personas; defects nobody reached are left out of the denominator). Counting what was only noticed in the turn notes: 2/4. Out of this session's reach: 1 of 5." "$xmd" 2>/dev/null)" "1 1"
check "seeded, expert: one paragraph more, about the expert, with its own recall; the rest of the text as it was" \
  "$(grep -v '^[|#]' "$xmd" 2>/dev/null | grep -i 'expert' | grep -vxF -f "$NEW/seeded-score.md" | wc -l | tr -d ' ') $(grep -v '^[|#]' "$xmd" 2>/dev/null | grep -i 'expert' | grep -c '2/5') $(grep -v '^|' "$NEW/seeded-score.md" | grep -v '^$' | grep -cvxF -f "$xmd" 2>/dev/null)" \
  "1 1 0"
check "seeded, expert: the personas' evidence is the same with and without the expert directory" \
  "$([ "$(seeded_evidence "$SX")" = "$(seeded_evidence "$NEW")" ] && echo same)" "same"
xev="$(seeded_expert_evidence "$SX" 2>/dev/null)"
check "seeded, expert: the expert's evidence has its findings and its hypotheses' notes, no rejected finding, no persona report" \
  "$(for m in E-1 finding-marker-58 H-1 note-marker-31 rejected-marker-77 'nothing told me it saved'; do grep -cF -- "$m" <<<"$xev" | awk '{ printf "%s ", ($1 > 0) ? "in" : "out" }'; done)" \
  "in in in in out out "
x_md_sum="$(cksum 2>/dev/null <"$xmd" | awk '{ print $1, $2 }')"
rm -f "$SX/seeded-score-expert.json"
: >"$T/seeded-calls"
(CLAUDE_BIN="$T/stub-seeded-claude" SEEDED_CALLS="$T/seeded-calls" score_seeded_expert "$SX" "$T/seeded.json") 2>/dev/null
check "seeded, expert: score_seeded_expert alone makes only the expert's call and leaves seeded-score.json alone" \
  "$(tr '\n' ' ' <"$T/seeded-calls")$(jq -c '[.reported, .reachable]' "$SX/seeded-score-expert.json" 2>/dev/null) $(cmp -s "$SX/seeded-score.json" "$NEW/seeded-score.json" && echo same)" \
  "expert [2,5] same"
render_seeded_md "$SX" 2>/dev/null
check "seeded, expert: render_seeded_md gives the same seeded-score.md again, with the expert column" \
  "$(cksum 2>/dev/null <"$xmd" | awk '{ print $1, $2 }') $(grep -c '^| ID |.*Expert' "$xmd" 2>/dev/null)" "$x_md_sum 1"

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
  printf 'host '; compgen -e | grep -E '^(CLAUDE|ANTHROPIC)' | grep -vE '^CLAUDE_CODE_DISABLE_(CLAUDE_MDS|AUTO_MEMORY)$' | sort | tr '\n' ' '; printf '\n'
  printf 'args'; printf ' [%s]' "$@"; printf '\n'
} >>"$STUB_ENV_LOG"
jq -cn '{type: "result", total_cost_usd: 0, result: "ok"}'
EOF2
chmod +x "$T/stub-env-claude"
(
  # Clear what the shell running the selftest inherited, then play a host
  # session (the desktop app's markers) next to the user's own auth settings.
  for v in $(compgen -e | grep -E '^(CLAUDE|ANTHROPIC)'); do unset "$v"; done
  export STUB_ENV_LOG="$T/env-calls" CLAUDECODE=1
  export CLAUDE_CODE_ENTRYPOINT=claude-desktop CLAUDE_CODE_SESSION_ID=s1 CLAUDE_CODE_SESSION_ATTENDED=1 \
    CLAUDE_CODE_SDK_HAS_HOST_AUTH_REFRESH=1 CLAUDE_CODE_MESSAGING_TOKEN=t CLAUDE_CODE_USER_EMAIL=a@b.c \
    CLAUDE_CODE_SIMPLE=1 CLAUDE_EFFORT=high CLAUDE_PID=1 CLAUDE_AGENT_SDK_VERSION=1 CLAUDE_CODE_HOST_SESSION_ID=h \
    ANTHROPIC_API_KEY=k ANTHROPIC_BASE_URL=https://gw.example CLAUDE_CODE_OAUTH_TOKEN=o CLAUDE_CODE_USE_BEDROCK=1 \
    CLAUDE_CODE_MAX_OUTPUT_TOKENS=1000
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
check "model calls: a host session's markers are dropped, the user's auth and CLI settings stay" \
  "$(grep '^host' "$T/env-calls" 2>/dev/null | sort -u)" \
  "host ANTHROPIC_API_KEY ANTHROPIC_BASE_URL CLAUDE_CODE_MAX_OUTPUT_TOKENS CLAUDE_CODE_OAUTH_TOKEN CLAUDE_CODE_USE_BEDROCK "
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
# installed) and its versionName; an install is only logged. For typing it
# keeps the system keyboard in a file (ime): ime set writes it, settings get
# reads it, dumpsys input_method shows it as mCurImeId (FAKE_IME_OLDFIELD=1:
# mCurMethodId, as before API 37, and no mBoundToMethod; FAKE_IME_NOBIND=1:
# the adb keyboard is never selected; FAKE_IME_UNBOUND=1: selected but never
# bound to the field; FAKE_IME_BIND_AFTER=n: bound after n dumps). ADBKeyBoard is installed unless FAKE_NO_IME=1; its broadcasts are
# only logged. A UI dump reads ui.xml when there is one. ADB_FAIL also takes
# ime (every ime set fails), ime_back (only a switch away from the adb
# keyboard fails), ime_enable, ime_enable_once (only the first enable fails),
# broadcast and dump (uiautomator answers "null root node").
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
  "shell pm path com.android.adbkeyboard") [ -z "${FAKE_NO_IME:-}" ] || exit 1; echo "package:/x/adbkeyboard.apk" ;;
  "shell pm path "*) [ "${ADB_FAIL:-}" != pm ] || exit 1; echo "package:/x/base.apk" ;;
  "shell settings get secure default_input_method") cat "$D/ime" ;;
  "shell ime set "*)
    [ "${ADB_FAIL:-}" != ime ] || exit 1
    [ "${ADB_FAIL:-}" != ime_back ] || [ "${!#}" = com.android.adbkeyboard/.AdbIME ] || exit 1
    echo "${!#}" >"$D/ime"
    echo "Input method ${!#} selected for user #0" ;;
  "shell ime enable "*)
    [ "${ADB_FAIL:-}" != ime_enable ] || exit 1
    if [ "${ADB_FAIL:-}" = ime_enable_once ] && [ ! -e "$D/ime-enable-failed" ]; then
      : >"$D/ime-enable-failed"
      echo "Unknown input method ${!#} cannot be enabled for user #0" >&2
      exit 255
    fi
    echo "Input method ${!#}: now enabled for user #0" ;;
  "shell am broadcast -a ADB_INPUT_B64 --es msg "*) [ "${ADB_FAIL:-}" != broadcast ] || exit 1; echo "Broadcast completed: result=0" ;;
  "shell dumpsys package "*) printf '    versionName=1.3.1\r\n    versionName=0.9\n' ;;
  "shell settings get system font_scale") cat "$D/font" ;;
  "shell settings put system font_scale "*) [ "${ADB_FAIL:-}" != font ] || exit 1; echo "${!#}" >"$D/font" ;;
  "shell cmd uimode night") echo "Night mode: $(cat "$D/night")" ;;
  "shell cmd uimode night "*) [ "${ADB_FAIL:-}" != night ] || exit 1; echo "${!#}" >"$D/night" ;;
  "exec-out screencap -p") printf 'not-really-a-png' ;;
  "shell uiautomator dump "*)
    if [ "${ADB_FAIL:-}" = dump ]; then echo "ERROR: null root node returned by UiTestAutomationBridge."; exit 0; fi
    echo "UI hierchary dumped to: ${!#}" ;;
  "exec-out cat "*)
    if [ -s "$D/ui.xml" ]; then cat "$D/ui.xml"; else
      echo '<hierarchy><node text="Save" resource-id="com.example:id/secret_save" bounds="[100,200][300,260]" /></hierarchy>'
    fi ;;
  "shell date +%F") echo "${FAKE_DATE:-$(date +%F)}" ;;
  "shell dumpsys window") echo "  mCurrentFocus=Window{1 u0 com.example.fake/.Main}" ;;
  "shell dumpsys input_method")
    ime="$(cat "$D/ime" 2>/dev/null)"
    [ -z "${FAKE_IME_NOBIND:-}" ] || ime=com.example.kbd/.Latin
    if [ -n "${FAKE_IME_OLDFIELD:-}" ]; then echo "  mCurMethodId=$ime"; else echo "  mCurImeId=$ime"; fi
    # Bound only from the FAKE_IME_BIND_AFTER+1-th dump on (FAKE_IME_UNBOUND=1:
    # never); FAKE_IME_OLDFIELD devices do not report the binding at all.
    if [ -z "${FAKE_IME_OLDFIELD:-}" ]; then
      n=$(($(cat "$D/dumps" 2>/dev/null || echo 0) + 1)); echo "$n" >"$D/dumps"
      if [ -n "${FAKE_IME_UNBOUND:-}" ] || [ "$n" -le "${FAKE_IME_BIND_AFTER:-0}" ]; then
        echo "  mBoundToMethod=false"
      else
        echo "  mBoundToMethod=true"
      fi
    fi
    echo "  mInputShown=false" ;;
  "shell input "* | "shell am force-stop "* | "shell monkey "*) ;;
  *) echo "UNKNOWN $*" >>"$D/calls"; exit 1 ;;
esac
EOF
chmod +x "$T/bin/adb"
ANDROID_SERIAL=emulator-5554
export FAKE_DEVICE="$T/dev"
on_device() { printf '%s %s %s' "$(cat "$T/dev/font")" "$(cat "$T/dev/night")" "$(cat "$(device_profile_file)" 2>/dev/null | tr '\t' '/')"; }
dev_set() {
  echo "$1" >"$T/dev/font"
  echo "$2" >"$T/dev/night"
  : >"$T/dev/calls"
  echo com.example.kbd/.Latin >"$T/dev/ime"
  rm -f "$T/dev/ui.xml" "$T/dev/ime-enable-failed" "$T/dev/dumps"
}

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
      WEB_TYPE_DELAY_MS WEB_START_TIMEOUT APP_VERSION_CMD ANDROID_TYPING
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
check "load_config: the claims reader's defaults" \
  "$(unset MODEL_CLAIMS MAX_BUDGET_CLAIMS CLAIMS_SECTION; lc_load android 'printf "%s|" "${MODEL_CLAIMS-unset}" "${MAX_BUDGET_CLAIMS-unset}" "${CLAIMS_SECTION-unset}"')" \
  "haiku|0.25|Jak poszło|How it went|"

# ANDROID_TYPING: keys (the default) or ime on Android, from config.sh or the
# environment; anything else dies; on web it means nothing and is keys.
for c in android-ime android-typo; do
  mkdir -p "$T/lc/$c"
  echo 'A notes app.' >"$T/lc/$c/brief.md"
  printf '%s\n' 'APP_ID=com.example.fake' "APP_REPO=\"$T/lc\"" >"$T/lc/$c/config.sh"
done
echo 'ANDROID_TYPING=ime' >>"$T/lc/android-ime/config.sh"
echo 'ANDROID_TYPING=adb' >>"$T/lc/android-typo/config.sh"
lc_web web-ime 'ANDROID_TYPING=ime'
check "load_config: ANDROID_TYPING is keys by default, ime when config.sh says so" \
  "$(lc_load android 'printf %s "${ANDROID_TYPING-unset}"') $(lc_load android-ime 'printf %s "${ANDROID_TYPING-unset}"')" "keys ime"
check "load_config: ANDROID_TYPING from the environment counts, as ANDROID_SERIAL does" \
  "$( (unset PLATFORM; export ANDROID_TYPING=ime; load_config "$T/lc/android"; printf %s "$ANDROID_TYPING") 2>/dev/null)" "ime"
check "load_config: an ANDROID_TYPING that is neither keys nor ime dies, and says which" \
  "[$(lc_load android-typo 'echo survived')] $(grep -c "ANDROID_TYPING must be keys or ime, not 'adb'" "$T/lc/err")" "[] 1"
check "load_config: on web ANDROID_TYPING is keys" "$(lc_load web-ime 'printf %s "${ANDROID_TYPING-unset}"')" "keys"

# --- the prompts' platform words ---------------------------------------------------------------------
#
# The prompts name the platform through T_* words (platform_terms). Rendered
# for Android with these fixed content values, they are byte for byte what the
# templates gave before the web driver came: the cksums below are those of
# generator.md, judge.md and persona_actions '{}' at commit 64d608b. persona.md
# and synthesis.md changed on purpose with the funnel (need_no in the answer
# format; funnel.md and step 10 in the synthesis, then loss.left_at in two
# lines of the synthesis: line 11 and step 10), and nothing else in them.
# claims.md is new with the claims read from the report: no platform words, no
# keys; judge.md is unchanged by it.
# synthesis.md changed again on purpose with the IME typing: typing_mismatch in
# step 7 (line 21, in place).
# persona.md and synthesis.md changed on purpose with the friction map: friction
# in the answer format and its definition (three lines after the need_no
# paragraph's position, none changed), and one sentence in step 10.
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
    unset PLATFORM SHOT_WIDTH WEB_VIEWPORT ANDROID_TYPING
    ANDROID_SERIAL=emulator-5554
    load_config "$T/lc/$1" >/dev/null 2>&1 || exit 1
    prompt_dummies
    if [ "$2" = actions ]; then persona_actions "$3"; else render_template "$PROMPTS_DIR/$2.md"; fi
  )
}
sum_of() { cksum | awk '{ print $1, $2 }'; }
for p in "persona 2171897197 3813" "generator 1036968619 3304" "judge 1691676542 2949" "synthesis 2399308247 9787" "claims 3058346759 2199"; do
  read -r pname psum psize <<<"$p"
  check "prompts: $pname.md rendered for Android is byte for byte what it was" "$(rendered android "$pname" | sum_of)" "$psum $psize"
done
cr="$(rendered android claims 2>/dev/null)"
check "prompts: claims.md has no key left, and renders" "$(grep -c '{{' <<<"$cr") $([ -n "$cr" ] && echo rendered)" "0 rendered"
check "prompts: the Android action list is byte for byte what it was" "$(rendered android actions '{}' | sum_of)" "3046185557 627"

# ANDROID_TYPING=ime changes the keyboard line of the persona (27) and of the
# judge (14), and nothing else in any prompt; keys renders as above.
for pname in persona judge generator synthesis; do
  rendered android "$pname" >"$T/lc/keys-$pname.md"
  rendered android-ime "$pname" >"$T/lc/ime-$pname.md"
done
check "prompts: with ANDROID_TYPING=ime the persona is told every character is typed" \
  "$(sed -n 27p "$T/lc/ime-persona.md")" "- Typing goes through a test keyboard that types every character as given, diacritics included."
check "prompts: with ANDROID_TYPING=ime the judge is told every character is typed" \
  "$(sed -n 14p "$T/lc/ime-judge.md")" "- The test rig types every character as given, diacritics included."
check "prompts: with ANDROID_TYPING=ime the persona and judge differ from keys only in that line" \
  "$([ -s "$T/lc/ime-persona.md" ] && [ "$(sed 27d "$T/lc/ime-persona.md" | sum_of)" = "$(sed 27d "$T/lc/keys-persona.md" | sum_of)" ] && echo same) $([ -s "$T/lc/ime-judge.md" ] && [ "$(sed 14d "$T/lc/ime-judge.md" | sum_of)" = "$(sed 14d "$T/lc/keys-judge.md" | sum_of)" ] && echo same)" "same same"
check "prompts: with ANDROID_TYPING=ime the generator and the synthesis are as with keys" \
  "$(cmp -s "$T/lc/ime-generator.md" "$T/lc/keys-generator.md" && echo same) $(cmp -s "$T/lc/ime-synthesis.md" "$T/lc/keys-synthesis.md" && echo same)" "same same"
check "prompts: with ANDROID_TYPING=ime the action list is the same, and no ASCII-keyboard rule is left" \
  "$(rendered android-ime actions '{}' | sum_of) $(cat "$T"/lc/ime-*.md | grep -cF 'diacritics (ą')" "3046185557 627 0"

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

# --- the expert pass: its settings, its prompts, where run.sh calls it ----------------------------
#
# F. load_config: EXPERT is 0 or 1; EXPERT_STATE is one of STATES (the first by
#    default) and EXPERT_LANG one of APP_LANGUAGES (the first by default), from
#    config.sh or the environment; the steps, the model and the focus have
#    defaults. Anything else dies before a device is touched.
# xcfg <name> [config-line]... — an Android config with two states and two
# languages, plus the lines given.
xcfg() {
  local d="$T/lc/$1"
  shift
  mkdir -p "$d"
  echo 'A notes app.' >"$d/brief.md"
  printf '%s\n' 'APP_ID=com.example.fake' "APP_REPO=\"$T/lc\"" 'STATES="fresh demo"' 'APP_LANGUAGES="pl en"' 'MODEL_PERSONA=haiku' "$@" >"$d/config.sh"
}
# xlc <name> <snippet> — lc_load with none of the expert keys in the environment.
xlc() { (unset EXPERT EXPERT_STATE EXPERT_LANG EXPERT_MAX_STEPS MODEL_EXPERT EXPERT_FOCUS; lc_load "$@"); }
XKEYS='printf "%s|" "${EXPERT-unset}" "${EXPERT_STATE-unset}" "${EXPERT_LANG-unset}" "${EXPERT_MAX_STEPS-unset}" "${MODEL_EXPERT-unset}" "${EXPERT_FOCUS-unset}"'
xcfg expert
xcfg expert-set 'EXPERT=1' 'EXPERT_STATE=demo' 'EXPERT_LANG=en' 'EXPERT_MAX_STEPS=30' 'MODEL_EXPERT=opus' 'EXPERT_FOCUS="the editor"'
xcfg expert-badstate 'EXPERT_STATE=nosuch'
xcfg expert-badlang 'EXPERT_LANG=de'
xcfg expert-two 'EXPERT=2'
xcfg expert-steps-word 'EXPERT_MAX_STEPS=many'
xcfg expert-steps-zero 'EXPERT_MAX_STEPS=0'
xcfg expert-steps-neg 'EXPERT_MAX_STEPS=-5'
check "load_config, expert: off, the first state and language, 80 steps, the persona model, no focus" "$(xlc expert "$XKEYS")" "0|fresh|pl|80|haiku||"
check "load_config, expert: config.sh sets every expert key" "$(xlc expert-set "$XKEYS")" "1|demo|en|30|opus|the editor|"
check "load_config, expert: EXPERT_STATE from the environment counts when config.sh does not set it" \
  "$( (unset EXPERT EXPERT_LANG EXPERT_MAX_STEPS MODEL_EXPERT EXPERT_FOCUS; export EXPERT_STATE=demo; lc_load expert 'printf %s "$EXPERT_STATE"') 2>/dev/null)" "demo"
check "load_config, expert: an EXPERT_STATE that is not in STATES dies, and says so" \
  "[$(xlc expert-badstate 'echo survived')] $(grep -q 'EXPERT_STATE' "$T/lc/err" && echo said)" "[] said"
check "load_config, expert: an EXPERT_LANG that is not in APP_LANGUAGES dies, and says so" \
  "[$(xlc expert-badlang 'echo survived')] $(grep -q 'EXPERT_LANG' "$T/lc/err" && echo said)" "[] said"
check "load_config, expert: EXPERT=2 dies, and says so" \
  "[$(xlc expert-two 'echo survived')] $(grep -q 'EXPERT' "$T/lc/err" && echo said)" "[] said"
for xs in word zero neg; do
  check "load_config, expert: an EXPERT_MAX_STEPS that is not a positive integer ($xs) dies, and says so" \
    "[$(xlc "expert-steps-$xs" 'echo survived')] $(grep -q 'EXPERT_MAX_STEPS' "$T/lc/err" && echo said)" "[] said"
done

# The synthesis snapshot (SYNTHESIS_SCOPE) leaves the expert's files out, as it
# leaves out the synthesis's own.
check "scope snapshot: the expert's files stay out of the synthesis snapshot" \
  "$(
    APP_REPO="$T/xscope/app"
    SYNTHESIS_SCOPE=""
    s="$APP_REPO/qa/sessions/20260301-000000"
    mkdir -p "$s/expert/shots" "$s/p1/run-1"
    for f in funnel.md p1/run-1/report.md expert.json expert.md seeded-score-expert.json expert/shots/shot-001.png expert/hypotheses.json; do : >"$s/$f"; done
    d="$(scope_snapshot "$s" 2>/dev/null)" && [ -n "$d" ] && (cd "$d/qa/sessions/20260301-000000" && find . -type f | LC_ALL=C sort | tr '\n' ' ')
    [ -z "$d" ] || rm -rf "$d"
  )" "./funnel.md ./p1/run-1/report.md "

# The three new prompts render with every key filled on every platform, and
# take the keys they are meant to show.
for c in android android-ime web web-desktop; do
  for pname in expert expert-report seeded-score-expert; do
    (
      export T_NEEDS='needs-dummy-marker' T_HYPOTHESES='hypotheses-dummy-marker' \
        T_OUTCOME='outcome-dummy-marker' T_HISTORY='history-dummy-marker'
      rendered "$c" "$pname"
    ) >"$T/lc/x-$c-$pname.md" 2>/dev/null
  done
done
check "prompts, expert: expert.md, expert-report.md and seeded-score-expert.md render with no key left on android, android-ime, web and web-desktop" \
  "$(cat "$T"/lc/x-*.md | grep -c '{{') $(for f in "$T"/lc/x-*.md; do [ -s "$f" ] && printf x; done)" "0 xxxxxxxxxxxx"
check "prompts, expert: expert.md shows the hypotheses and the personas' needs" \
  "$(grep -q hypotheses-dummy-marker "$T/lc/x-android-expert.md" && echo hypotheses) $(grep -q needs-dummy-marker "$T/lc/x-android-expert.md" && echo needs)" "hypotheses needs"
check "prompts, expert: expert-report.md opens with its heading and shows the outcome and the history" \
  "$(sed -n 1p "$PROMPTS_DIR/expert-report.md" 2>/dev/null)|$(grep -q outcome-dummy-marker "$T/lc/x-android-expert-report.md" && echo outcome) $(grep -q history-dummy-marker "$T/lc/x-android-expert-report.md" && echo history)" \
  "# Your expert report|outcome history"
# App details live in the app's config, never in the engine.
XFILES="$PROMPTS_DIR/expert.md $PROMPTS_DIR/expert-report.md $PROMPTS_DIR/seeded-score-expert.md $DIR/lib/expert.sh"
check "expert: no app's words in the new prompts or lib/expert.sh" \
  "$(for f in $XFILES; do cat "$f" 2>/dev/null; done | grep -ciE 'keeptaste|recipe|cookbook|przepis|książk|juice|plant[ -]diary') $(for f in $XFILES; do [ -s "$f" ] && printf x; done)" \
  "0 xxxx"
check "expert: lib/expert.sh never touches the ledger" \
  "$(if [ -f "$DIR/lib/expert.sh" ]; then grep -c 'ledger_' "$DIR/lib/expert.sh"; else echo missing; fi)" "0"

# Where run.sh calls it: after the synthesis and its ledger, before the
# seeded score and the archive (close_session); --synthesize-only closes the
# session too; --expert-only leaves before a new session is made.
check "run.sh: the expert pass runs after the synthesis, before the session is closed" \
  "$(awk '/^  synthesize "\$SESSION"/ && !y { y = NR } y && !e && /expert_pass "\$SESSION"/ { e = NR } e && !c && /close_session "\$SESSION"/ { c = NR } END { print (y && e && c) ? "in order" : "not in order" }' "$DIR/run.sh")" "in order"
check "run.sh: synthesize() neither scores nor archives; close_session() does both" \
  "$(awk '/^synthesize\(\) \{/ { s = 1 } s && /score_seeded|archive_session/ { bad = 1 } s && /^}/ { s = 0 }
    /^close_session\(\) \{/ { c = 1 } c && /score_seeded/ { cs = 1 } c && /archive_session/ { ca = 1 } c && (/^}/ || /; }$/) { c = 0 }
    END { print (!bad && cs && ca) ? "split" : "not split" }' "$DIR/run.sh")" "split"
check "run.sh: --synthesize-only synthesizes, then closes the session" \
  "$(awk '/^if \[ -n "\$SYNTH_ONLY" \]/ { b = 1 } b && !y && /synthesize "\$SYNTH_ONLY"/ { y = NR } b && y && !c && /close_session "\$SYNTH_ONLY"/ { c = NR } b && /^fi/ { b = 0 } END { print (y && c) ? "both" : "not both" }' "$DIR/run.sh")" "both"
check "run.sh: --expert-only runs after the app is installed and exits before a session is made" \
  "$(awk '/^APP_VERSION="\$\(app_version\)"/ && !a { a = NR } a && !x && /expert_pass / { x = NR } x && !z && /(^|[[:space:];])exit([[:space:]]|$)/ { z = NR } /^SESSION_ID=/ && !s { s = NR } END { print (a && x && z && s && z < s) ? "before" : "not before" }' "$DIR/run.sh")" "before"
check "run.sh: the --expert and --expert-only flags, documented in the header" \
  "$(grep -cE '^[[:space:]]+--expert\)' "$DIR/run.sh") $(grep -cE '^[[:space:]]+--expert-only\)' "$DIR/run.sh") $(grep -cE '^#   --expert ' "$DIR/run.sh") $(grep -cE '^#   --expert-only DIR' "$DIR/run.sh")" "1 1 1 1"
check "run.sh: lib/expert.sh is sourced" "$(grep -c '^source "\$DIR/lib/expert\.sh"' "$DIR/run.sh")" "1"
# --expert needs a device, so with --synthesize-only or --score-only it dies.
# The session directory is empty and the stand-in CLI answers, so nothing
# could reach a model even if it did not.
xcfg expert-run "RUNS_DIR=\"$T/xrun/runs\"" "HISTORY_DIR=\"$T/xrun/history\""
mkdir -p "$T/xrun/session"
xrun_out="$(cd "$T" && env -u EXPERT ANDROID_SERIAL=emulator-5554 CLAUDE_BIN="$T/stub-claude" PATH="$T/bin:$PATH" \
  "$BASH" "$DIR/run.sh" "$T/lc/expert-run" --expert --synthesize-only "$T/xrun/session" 2>&1)"
xrun_rc=$?
xrun_out2="$(cd "$T" && env -u EXPERT ANDROID_SERIAL=emulator-5554 CLAUDE_BIN="$T/stub-claude" PATH="$T/bin:$PATH" \
  "$BASH" "$DIR/run.sh" "$T/lc/expert-run" --expert --score-only "$T/xrun/session" --seeded "$T/seeded.json" 2>&1)"
xrun_rc2=$?
check "run.sh: --expert with --synthesize-only or --score-only dies and points to --expert-only" \
  "$([ "$xrun_rc" != 0 ] && echo died) $(grep -c 'use --expert-only' <<<"$xrun_out") $([ "$xrun_rc2" != 0 ] && echo died) $(grep -c 'use --expert-only' <<<"$xrun_out2")" \
  "died 1 died 1"

# --- the Android preflight, against the stand-in adb --------------------------------------------------
#
# What run.sh does before the first persona, through the driver: the device is
# there and how big, its name for the log, a profile a killed session left
# behind, the install, the version. Each in a subshell, since die exits.

# on_fake — the settings the preflight reads, pointed at the stand-in.
on_fake() {
  export PATH="$T/bin:$PATH"
  APP_ID=com.example.fake SHOT_WIDTH=540 ANDROID_SERIAL=emulator-5554
  unset APK ADB_FAIL FAKE_SERIAL ANDROID_TYPING FAKE_NO_IME FAKE_IME_NOBIND FAKE_IME_OLDFIELD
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

# --- typing on Android, against the stand-in adb ---------------------------------------------------
#
# ANDROID_TYPING=ime types through ADBKeyBoard: the system keyboard is switched
# to it only around a type action (and back after it, on exit, and at the next
# session), each line goes in as one base64 commit of up to 600 characters,
# and every line break is an Enter key event. In both modes the focused field
# is read back from the UI dump after typing; a field that does not hold the
# sent text is a rig incident (typing_mismatch), "cannot tell" is none.
ADB_IME=com.android.adbkeyboard/.AdbIME
OWN_IME=com.example.kbd/.Latin
IME_FILE="$RUNS_DIR/.device-ime-emulator-5554"
ime_where() { printf '%s %s' "$(cat "$T/dev/ime")" "$([ -e "$IME_FILE" ] && echo "kept:$(head -n 1 "$IME_FILE")" || echo gone)"; }

# ime_commits <text> — "B64 <base64>" per commit, "ENTER" per line break.
ic() { ime_commits "$1" 2>/dev/null | tr '\n' '|'; }
check "ime commits: a commit per line, an Enter per line break, an empty line is only its Enter" \
  "$(ic "$TC_PL")" 'B64 QWxhIG1hIGtvdGE=|ENTER|ENTER|B64 WmHFvMOzxYLEhyBnxJnFm2zEhSBqYcW6xYQ=|'
check "ime commits: accents go in as UTF-8" "$(ic 'Crème fraîche')" 'B64 Q3LDqG1lIGZyYcOuY2hl|'
check "ime commits: CR-LF is one line break" "$(ic $'a\r\nb')" 'B64 YQ==|ENTER|B64 Yg==|'
check "ime commits: a trailing line break is its Enter; no text, no commit" "$(ic $'x\n')[$(ic '')]" 'B64 eA==|ENTER|[]'
check "ime commits: a 1300-character line is three commits of at most 600 characters" \
  "$(ime_commits "$TC_LONG" 2>/dev/null | awk '{ printf "%s:%d ", $1, length($2) }')" "B64:800 B64:800 B64:136 "
Z601="$(perl -CS -e 'print "\x{17C}" x 601')"
check "ime commits: 601 four-letter-wide characters split at a character, not inside one" \
  "$(ime_commits "$Z601" 2>/dev/null | perl -MMIME::Base64 -MEncode -ne '/^B64 (\S+)$/ and print length(decode("UTF-8", decode_base64($1), 1)), " "')" "600 1 "
check "ime commits: the commits put back together are the text" \
  "$(ime_commits "$Z601" 2>/dev/null | perl -MMIME::Base64 -ne '/^B64 (\S+)$/ and print decode_base64($1)')" "$Z601"
check "ime commits: as many device calls as type_calls counts for them" \
  "$(ime_commits "$TC_PL" 2>/dev/null | grep -c .) $(type_calls "$TC_PL" ime 2>/dev/null) $(ime_commits "$TC_LONG" 2>/dev/null | grep -c .) $(type_calls "$TC_LONG" ime 2>/dev/null)" "4 4 3 3"

# ime_text <text> — what the IME sends: CR-LF and CR become LF, control
# characters (tab and backspace too) and DEL are dropped, nothing is added.
check "ime text: line breaks normalised, control characters dropped" "[$(ime_text $'a\tb\x08c\r\nd' 2>/dev/null)]" "[$(printf 'abc\nd')]"
check "ime text: a lone CR is a line break, DEL is dropped, accents stay" "[$(ime_text $'Zaż\ró\x7Fł' 2>/dev/null)]" "[$(printf 'Zaż\nół')]"
check "ime text: no newline is added" "$(ime_text 'ab' 2>/dev/null | wc -c | tr -d ' ')" "2"

# typed_check_xml <sent> < dump — "<verdict><TAB><field, escaped>": the last
# focused EditText's text, whitespace runs as one space, holds the sent text
# (ok) or not (mismatch); unknown when it cannot tell.
# fxml <text-attr> [extra-attrs] — a UI dump as uiautomator writes it, with one
# focused EditText (password="false" unless the extras say otherwise).
fxml() {
  local extra="${2:-}"
  case "$extra" in *password=*) ;; *) extra="$extra password=\"false\"" ;; esac
  printf '%s\n' "<?xml version='1.0' encoding='UTF-8' standalone='yes' ?><hierarchy rotation=\"0\"><node index=\"0\" text=\"\" resource-id=\"\" class=\"android.widget.FrameLayout\" package=\"com.example.fake\" content-desc=\"\" focusable=\"false\" focused=\"false\" password=\"false\" bounds=\"[0,0][1080,2400]\"><node index=\"0\" text=\"$1\" resource-id=\"\" class=\"android.widget.EditText\" package=\"com.example.fake\" content-desc=\"\" focusable=\"true\" focused=\"true\" $extra bounds=\"[40,300][1040,420]\" /></node></hierarchy>"
}
tcx() { fxml "$2" "${3:-}" | typed_check_xml "$1" 2>/dev/null; }
check "read-back: the field holds the text" "$(tcx Farsz Farsz)" "ok${TAB}Farsz"
check "read-back: a letter missing" "$(tcx Farsz Fars)" "mismatch${TAB}Fars"
check "read-back: the text inside what the field held before, or with the cursor not at the end" \
  "$(tcx Farsz 'Ciasto: Farsz grzybowy')" "ok${TAB}Ciasto: Farsz grzybowy"
check "read-back: line breaks come back as &#10;, and are written escaped" \
  "$(tcx $'Krok 1\nKrok 2' 'Krok 1&#10;Krok 2')" "ok${TAB}"'Krok 1\nKrok 2'
check "read-back: whitespace runs compare as one space" "$(tcx 'a b' 'a &#10; b')" "ok${TAB}"'a \n b'
check "read-back: &amp; and &quot; are decoded" "$(tcx 'Sól & pieprz "x"' 'Sól &amp; pieprz &quot;x&quot;')" "ok${TAB}Sól & pieprz \"x\""
check "read-back: &apos;, &lt; and &gt; are decoded" "$(tcx "it's <b>" 'it&apos;s &lt;b&gt;')" "ok${TAB}it's <b>"
check "read-back: numeric references, decimal and hex, are decoded" "$(tcx 'Zażółć' 'Za&#380;&#xF3;&#x142;&#263;')" "ok${TAB}Zażółć"
check "read-back: &amp; is decoded last, so &amp;lt; is the text &lt;" "$(tcx '&lt;' '&amp;lt;')" "ok${TAB}&lt;"
check "read-back: case matters (capitals after a line break were one corruption seen)" "$(tcx Farsz farsz)" "mismatch${TAB}farsz"
check "read-back: lost accents are a mismatch" "$(tcx 'Crème fraîche' 'Crme frache')" "mismatch${TAB}Crme frache"
check "read-back: accents kept are ok" "$(tcx 'Crème fraîche' 'Crème fraîche')" "ok${TAB}Crème fraîche"
check "read-back: a no-break space in the field counts as a space" "$(tcx '200 ml' '200&#160;ml' | cut -f1)" "ok"
check "read-back: a backslash, a tab and a carriage return are written escaped" \
  "$(tcx 'a\b c d' 'a\b&#9;c&#13;d')" "ok${TAB}"'a\\b\tc\rd'
check "read-back: one line and the field shows something else (its hint, with no hint attribute)" \
  "$(tcx Bigos 'Nazwa przepisu')" "mismatch${TAB}Nazwa przepisu"
check "read-back: several lines, the last one in the field (an Enter that submitted or moved on): unknown" \
  "$(tcx $'mleko\njajka' jajka)" "unknown${TAB}jajka"
check "read-back: several lines ending in a line break, the field empty: unknown" "$(tcx $'mleko\n' '')" "unknown${TAB}"
check "read-back: several lines, and not even the last one is in the field: mismatch" "$(tcx $'mleko\njajka' jajk)" "mismatch${TAB}jajk"
check "read-back: nothing but spaces sent: unknown" "$(tcx '   ' Farsz | cut -f1)" "unknown"
# API 37: an EditText carries hint="…", and an empty one reports its hint as its text.
check "read-back: a text equal to the field's hint is an empty field" \
  "$(tcx Bigos 'Nazwa przepisu' 'hint="Nazwa przepisu"')" "mismatch${TAB}"
check "read-back: several lines into a field showing only its hint: unknown, empty" \
  "$(tcx $'mleko\n' 'Nazwa przepisu' 'hint="Nazwa przepisu"')" "unknown${TAB}"
check "read-back: a text that differs from the hint is kept" \
  "$(tcx Bigos Bigos 'hint="Nazwa przepisu"') $(tcx Bigos Bigo 'hint="Nazwa przepisu"')" "ok${TAB}Bigos mismatch${TAB}Bigo"
check "read-back: an empty text with an empty hint is an empty field" "$(tcx Bigos '' 'hint=""')" "mismatch${TAB}"
# uiautomator quotes an attribute with ' when its value holds a ".
check "read-back: a single-quoted text attribute" \
  "$(printf '%s\n' "<hierarchy><node index=\"0\" text='Sól &amp; \"x\"' resource-id=\"\" class=\"android.widget.EditText\" focused=\"true\" password=\"false\" bounds=\"[40,300][1040,420]\" /></hierarchy>" |
    typed_check_xml 'Sól & "x"' 2>/dev/null)" "ok${TAB}Sól & \"x\""
check "read-back: no focused node: unknown" \
  "$(fxml Farsz | sed 's/focused="true"/focused="false"/' | typed_check_xml Farsz 2>/dev/null) [$(printf '' | typed_check_xml Farsz 2>/dev/null)]" "unknown${TAB} [unknown${TAB}]"
check "read-back: a focused node that is not a text field: unknown" \
  "$(fxml Farsz | sed 's/android.widget.EditText/android.widget.Button/' | typed_check_xml Farsz 2>/dev/null)" "unknown${TAB}"
check "read-back: a class that ends in EditText is a text field" \
  "$(fxml Farsz | sed 's/android.widget.EditText/com.facebook.react.views.textinput.ReactEditText/' | typed_check_xml Farsz 2>/dev/null)" "ok${TAB}Farsz"
check "read-back: a password field is unknown, and its text is not recorded" "$(tcx hunter2 '•••••••' 'password="true"')" "unknown${TAB}"
check "read-back: the last focused EditText decides, an unfocused one holding the text does not" \
  "$(printf '%s\n' '<hierarchy><node text="Farsz" class="android.widget.EditText" focused="false" password="false" bounds="[0,0][9,9]" /><node text="Fars" class="android.widget.EditText" focused="true" password="false" bounds="[0,10][9,19]" /></hierarchy>' | typed_check_xml Farsz 2>/dev/null) $(printf '%s\n' '<hierarchy><node text="Fars" class="android.widget.EditText" focused="true" password="false" bounds="[0,0][9,9]" /><node text="Farsz" class="android.widget.EditText" focused="true" password="false" bounds="[0,10][9,19]" /></hierarchy>' | typed_check_xml Farsz 2>/dev/null)" \
  "mismatch${TAB}Fars ok${TAB}Farsz"

# perform_action on the stand-in, as the loop calls it.
# ty <action-json> [VAR=value]... — with sleep a no-op and the read-back in
# $T/dev/typed.txt; prints the description, "|" and the exit code. stderr goes
# to $T/ty-err.
ty() {
  rm -f "$T/dev/typed.txt"
  (
    on_fake
    for kv in "${@:2}"; do export "$kv"; done
    sleep() { :; }
    out="$(TYPED_CHECK_FILE="$T/dev/typed.txt" perform_action "$1")"
    printf '%s|%s' "$out" "$?"
  ) 2>"$T/ty-err"
}
tycalls() { grep -E '^shell (settings get secure|ime set|am broadcast|input |uiautomator dump)' "$T/dev/calls" | tr '\n' '|'; }
typed() { tr '\n' '|' 2>/dev/null <"$T/dev/typed.txt"; }
RIG_NOTE=' — pole nie pokazuje dokładnie wpisanego tekstu; to mogła być usterka stanowiska testowego, nie aplikacji [rig]'

# 1. keys, the default: as before, plus the read-back.
dev_set 1.0 no
out="$(ty '{"type":"type","text":"Zażółć gęślą jaźń"}')"
check "android typing, keys: the description and the exit code are as before" \
  "$out" "wpisano tekst (klawiatura testowa: bez polskich znaków): Zazolc gesla jazn|0"
check "android typing, keys: a word per input call, no keyboard switch and no broadcast" \
  "$(grep '^shell input ' "$T/dev/calls" | tr '\n' '|') $(grep -cE 'ime |am broadcast|default_input_method' "$T/dev/calls")" \
  "shell input text 'Zazolc'|shell input text '%sgesla'|shell input text '%sjazn'| 0"
check "android typing, keys: the read-back is written; with no text field on the screen it is unknown" \
  "$(typed)" "unknown|method${TAB}keys|sent${TAB}Zazolc gesla jazn|field${TAB}|"
dev_set 1.0 no
fxml 'Zazolc gesla jazn' >"$T/dev/ui.xml"
check "android typing, keys: a field that holds the ASCII text is ok, with no note" \
  "$(ty '{"type":"type","text":"Zażółć gęślą jaźń"}') $(head -n 1 "$T/dev/typed.txt" 2>/dev/null)" \
  "wpisano tekst (klawiatura testowa: bez polskich znaków): Zazolc gesla jazn|0 ok"
dev_set 1.0 no
fxml 'Zazolc ges' >"$T/dev/ui.xml"
check "android typing, keys: a field missing letters is a mismatch, read twice, and the persona is told it may be the rig" \
  "$(ty '{"type":"type","text":"Zażółć gęślą jaźń"}') $(head -n 1 "$T/dev/typed.txt" 2>/dev/null) $(grep -c '^shell uiautomator dump' "$T/dev/calls")" \
  "wpisano tekst (klawiatura testowa: bez polskich znaków): Zazolc gesla jazn$RIG_NOTE|0 mismatch 2"

# 2. ime, the text arrives whole.
dev_set 1.0 no
fxml 'Ala ma kota&#10;&#10;Zażółć gęślą jaźń' >"$T/dev/ui.xml"
out="$(ty "$(jq -cn --arg t "$TC_PL" '{type: "type", text: $t}')" ANDROID_TYPING=ime)"
check "android typing, ime: the description has every character" "$out" "wpisano tekst: $TC_PL|0"
check "android typing, ime: switch, a commit per line and an Enter per break, switch back, then read the field" \
  "$(tycalls)" \
  "shell settings get secure default_input_method|shell ime set $ADB_IME|shell am broadcast -a ADB_INPUT_B64 --es msg QWxhIG1hIGtvdGE=|shell input keyevent KEYCODE_ENTER|shell input keyevent KEYCODE_ENTER|shell am broadcast -a ADB_INPUT_B64 --es msg WmHFvMOzxYLEhyBnxJnFm2zEhSBqYcW6xYQ=|shell ime set $OWN_IME|shell settings get secure default_input_method|shell uiautomator dump /sdcard/persona-lab-ui.xml|"
check "android typing, ime: the device's own keyboard is back, and no state is left" "$(ime_where)" "$OWN_IME gone"
check "android typing, ime: the read-back, escaped, and no input text call" \
  "$(typed) $(grep -c '^shell input text' "$T/dev/calls")" \
  "ok|method${TAB}ime|sent${TAB}"'Ala ma kota\n\nZażółć gęślą jaźń'"|field${TAB}"'Ala ma kota\n\nZażółć gęślą jaźń'"| 0"
# Before API 37 dumpsys input_method names the bound keyboard mCurMethodId.
dev_set 1.0 no
fxml 'Zażółć gęślą jaźń' >"$T/dev/ui.xml"
check "android typing, ime: a device that prints mCurMethodId= types too" \
  "$(ty '{"type":"type","text":"Zażółć gęślą jaźń"}' ANDROID_TYPING=ime FAKE_IME_OLDFIELD=1) $(head -n 1 "$T/dev/typed.txt" 2>/dev/null) $(grep -c '^shell am broadcast' "$T/dev/calls") $(ime_where)" \
  "wpisano tekst: Zażółć gęślą jaźń|0 ok 1 $OWN_IME gone"

# A keyboard selected but not yet bound to the field drops a commit: wait for
# the binding before the first one.
dev_set 1.0 no
rm -f "$T/dev/dumps"
fxml 'Farsz' >"$T/dev/ui.xml"
check "android typing, ime: the commit waits until the keyboard is bound, not only selected" \
  "$(ty '{"type":"type","text":"Farsz"}' ANDROID_TYPING=ime FAKE_IME_BIND_AFTER=2) $(head -n 1 "$T/dev/typed.txt" 2>/dev/null) $(grep -c '^shell dumpsys input_method' "$T/dev/calls") $(ime_where)" \
  "wpisano tekst: Farsz|0 ok 3 $OWN_IME gone"
dev_set 1.0 no
check "android typing, ime: a keyboard that is selected but never bound types nothing" \
  "$(ty '{"type":"type","text":"Farsz"}' ANDROID_TYPING=ime FAKE_IME_UNBOUND=1) $(grep -c '^shell am broadcast' "$T/dev/calls") $(ime_where)" \
  "nie udało się wpisać tekstu: klawiatura testowa nie włączyła się [rig]|1 0 $OWN_IME gone"
rm -f "$T/dev/dumps"

# 3. ime, the field does not hold it: a second read decides.
dev_set 1.0 no
fxml 'Crme frache' >"$T/dev/ui.xml"
check "android typing, ime: a field without the accents is a mismatch, read twice, with the rig note" \
  "$(ty '{"type":"type","text":"Crème fraîche"}' ANDROID_TYPING=ime) $(head -n 1 "$T/dev/typed.txt" 2>/dev/null) $(grep -c '^shell uiautomator dump' "$T/dev/calls")" \
  "wpisano tekst: Crème fraîche$RIG_NOTE|0 mismatch 2"
check "android typing, ime: the mismatch's file holds what was sent and what the field showed" \
  "$(typed)" "mismatch|method${TAB}ime|sent${TAB}Crème fraîche|field${TAB}Crme frache|"

# 4. ime, a broadcast fails half-way: stop, switch back, no read-back.
dev_set 1.0 no
fxml 'Crème fraîche' >"$T/dev/ui.xml"
check "android typing, ime: a failed broadcast is a mismatch with the rig note, and no read-back" \
  "$(ty '{"type":"type","text":"Crème fraîche"}' ANDROID_TYPING=ime ADB_FAIL=broadcast) $(head -n 1 "$T/dev/typed.txt" 2>/dev/null) $(grep -c '^shell uiautomator dump' "$T/dev/calls")" \
  "wpisano tekst: Crème fraîche$RIG_NOTE|0 mismatch 0"
check "android typing, ime: after a failed broadcast the keyboard is switched back" \
  "$(tycalls | tr '|' '\n' | tail -n 2 | tr '\n' '|') $(ime_where)" \
  "shell ime set $OWN_IME|shell settings get secure default_input_method| $OWN_IME gone"

# 5. The adb keyboard never binds: nothing is typed.
dev_set 1.0 no
check "android typing, ime: a keyboard that does not come up types nothing, says so, exit 1" \
  "$(ty '{"type":"type","text":"Farsz"}' ANDROID_TYPING=ime FAKE_IME_NOBIND=1) $(grep -c '^shell am broadcast' "$T/dev/calls") $(head -n 1 "$T/dev/typed.txt" 2>/dev/null) $(ime_where)" \
  "nie udało się wpisać tekstu: klawiatura testowa nie włączyła się [rig]|1 0 mismatch $OWN_IME gone"
dev_set 1.0 no
check "android typing, ime: a keyboard switch that fails types nothing either" \
  "$(ty '{"type":"type","text":"Farsz"}' ANDROID_TYPING=ime ADB_FAIL=ime) $(grep -c '^shell am broadcast' "$T/dev/calls") $(cat "$T/dev/ime")" \
  "nie udało się wpisać tekstu: klawiatura testowa nie włączyła się [rig]|1 0 $OWN_IME"
rm -f "$IME_FILE"

# 6. The switch back fails: the file keeps the device's own, retried after the run.
dev_set 1.0 no
fxml 'Farsz' >"$T/dev/ui.xml"
out="$(ty '{"type":"type","text":"Farsz"}' ANDROID_TYPING=ime ADB_FAIL=ime_back)"
check "android typing, ime: a failed switch back keeps the device's own keyboard in the file, and warns" \
  "$out $(ime_where) $(grep -c "WARNING: could not switch the keyboard back to $OWN_IME — retried after the run" "$T/ty-err")" \
  "wpisano tekst: Farsz|0 $ADB_IME kept:$OWN_IME 1"
# The state that leaves, set here too so the restore is checked on its own.
echo "$ADB_IME" >"$T/dev/ime"
echo "$OWN_IME" >"$IME_FILE"
PATH="$T/bin:$PATH" device_profile_restore 2>/dev/null
check "android typing, ime: the restore after the run switches it back and removes the file" "$? $(ime_where)" "0 $OWN_IME gone"
rm -f "$IME_FILE"

# 7. TERM in the middle of typing: the exit trap switches the keyboard back.
dev_set 1.0 no
rm -f "$T/dev/after-term" "$T/dev/ime-during"
PATH="$T/bin:$PATH" RUNS_DIR="$RUNS_DIR" ANDROID_SERIAL="$ANDROID_SERIAL" "$BASH" -c '
  source "$1/lib/common.sh"
  source "$1/lib/device.sh"
  sleep() { :; }
  device_exit_traps
  ANDROID_TYPING=ime
  ime_on
  cat "$FAKE_DEVICE/ime" >"$FAKE_DEVICE/ime-during"
  kill -TERM $$
  echo carried-on >"$FAKE_DEVICE/after-term"' _ "$DIR" 2>/dev/null
check "android typing, ime: TERM while the adb keyboard is on ends the session and switches it back on exit" \
  "$? $(cat "$T/dev/ime-during" 2>/dev/null) $(ime_where)|$(cat "$T/dev/after-term" 2>/dev/null)" "143 $ADB_IME $OWN_IME gone|"

# 8. A session killed with -9 while typing: the next preflight switches back.
dev_set 1.0 no
echo "$ADB_IME" >"$T/dev/ime"
echo "$OWN_IME" >"$IME_FILE"
(on_fake; device_profile_recover) 2>"$T/pre-err"
check "android typing, ime: a keyboard left switched is switched back at the next session" "$? $(ime_where)" "0 $OWN_IME gone"
check "android typing, ime: and that is announced" \
  "$(sed 's/^\[persona-lab [0-9:]*\] //' "$T/pre-err")" \
  "WARNING: an earlier session ended while typing through ADBKeyBoard — switching the keyboard back to $OWN_IME"

# 9. The dump fails: cannot tell, no note.
dev_set 1.0 no
check "android typing, ime: a failed UI dump is unknown, with no note" \
  "$(ty '{"type":"type","text":"Farsz"}' ANDROID_TYPING=ime ADB_FAIL=dump) $(head -n 1 "$T/dev/typed.txt" 2>/dev/null)" \
  "wpisano tekst: Farsz|0 unknown"

# 10. The preflight: ADBKeyBoard installed and enabled when ime is asked for.
dev_set 1.0 no
drv_out="$( (on_fake; ANDROID_TYPING=ime; export FAKE_NO_IME=1; sleep() { :; }; device_check; echo carried-on) 2>"$T/pre-err")"
check "preflight: ANDROID_TYPING=ime without ADBKeyBoard dies, and says how to go on" \
  "$? [$drv_out] $(grep -c 'ANDROID_TYPING=ime needs ADBKeyBoard (com.android.adbkeyboard) on emulator-5554' "$T/pre-err")" "1 [] 1"
dev_set 1.0 no
(on_fake; ANDROID_TYPING=ime; sleep() { :; }; device_check) >/dev/null 2>&1
check "preflight: with ADBKeyBoard installed, device_check enables it" \
  "$? $(grep -c '^shell pm path com.android.adbkeyboard$' "$T/dev/calls") $(grep -c "^shell ime enable $ADB_IME\$" "$T/dev/calls")" "0 1 1"
dev_set 1.0 no
(on_fake; ANDROID_TYPING=ime; export ADB_FAIL=ime_enable_once; sleep() { :; }; device_check) >/dev/null 2>&1
check "preflight: an enable that fails right after the install is tried again" \
  "$? $(grep -c "^shell ime enable $ADB_IME\$" "$T/dev/calls")" "0 2"
dev_set 1.0 no
drv_out="$( (on_fake; ANDROID_TYPING=ime; export ADB_FAIL=ime_enable; sleep() { :; }; device_check; echo carried-on) 2>"$T/pre-err")"
check "preflight: an enable that keeps failing dies" \
  "$? [$drv_out] $(grep -c 'could not enable ADBKeyBoard on emulator-5554' "$T/pre-err")" "1 [] 1"
dev_set 1.0 no
(on_fake; device_check) >/dev/null 2>&1
check "preflight: with keys, device_check asks nothing about keyboards" "$? $(tr '\n' '|' <"$T/dev/calls")" "0 shell wm size|"
dev_set 1.0 no

# --- the run loop, end to end, with no device and no model -----------------------------------------
#
# run_persona as run.sh calls it, with every external replaced at a seam that
# already exists: adb and sips on PATH (above), the CLI as CLAUDE_BIN, the
# config's hooks as shell functions, and sleep as a no-op so it takes seconds.
# The stand-in CLI answers a turn from a queue of scripted replies, the report,
# the judge and the claims reader from a file each, logs which kind of call it
# got, and keeps everything each kind of call was given (input-<kind>).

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
  "# How the session ended"*) kind=claims; reply="$(cat "$D/claims" 2>/dev/null)" ;;
  *) kind=report; reply="$(cat "$D/report")" ;;
esac
echo "$kind" >>"$D/model-calls"
# Everything the call was given: its message (as text) and every argument,
# the system prompt included.
{ printf '%s\n' "$text"; printf '%s\n' "$@"; } >>"$D/input-$kind"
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
  rm -f "$T/dev"/turn-*.txt "$T/dev"/input-*
  printf '%s\n' "$@" >"$T/dev/turns"
}
turn() { # turn <action-json> — one persona reply
  jq -cn --argjson a "$1" '{see: "a screen", expect: "something", do: "acting", surprise: "", need: "1", need_no: 1, action: $a}'
}
calls_matching() { grep -c -- "$1" "$T/dev/calls" | tr -d ' '; }

# 1. A normal run: three turns, the persona declares done, the judge agrees,
#    and the report says it worked. Each marker is in one part of the report
#    only: the claims reader gets the "how it went" part, the judge none of it.
printf '%s\n' '# Raport' '' '## Jak poszło' 'I wrote the note and saved it. zebra-marker-42' '' '## Problems' '- The Save button is small [shot-001]' '- Nothing to show for this one' '' '## Uwagi końcowe' 'okapi-marker-17' >"$T/dev/report"
echo '{"needs": [{"no": 1, "claimed": true, "quote": "I wrote the note and saved it."}]}' >"$T/dev/claims"
echo '{"needs": [{"need": "Write a note saying hello world", "verdict": "met", "claimed": true, "evidence": "hello world", "note": "it is there"}]}' >"$T/dev/judge"
# The first reply has a quoted friction, the others none.
loop_reset "$(turn '{"type": "tap", "x": 100, "y": 200}' | jq -c '. + {friction: "TRUE"}')" \
  "$(turn '{"type": "type", "text": "hello world"}')" \
  "$(turn '{"type": "done", "reason": "saved it"}')"
P1='{"id": "p1", "name": "Ola, 30", "language": "en", "start_state": "fresh", "needs": ["Write a note saying hello world"], "patience": {"max_steps": 6}, "device": {"font_scale": 1.3, "dark_mode": true}}'
R="$T/loop/p1/run-1"
rc="$(STORED_AFTER="- hello world" loop_run "$P1" "$R" 1)"
check "loop: a normal run returns 0" "$rc" "0"
check "loop: a tap is sent to the device in device pixels (x2)" "$(calls_matching '^shell input tap 200 400$')" "1"
check "loop: typing goes one word per device call" \
  "$(calls_matching "^shell input text 'hello'$") $(calls_matching "^shell input text '%sworld'$")" "1 1"
check "loop: the model calls are three turns, the report, the judge, the claims reader" "$(tr '\n' ' ' <"$T/dev/model-calls")" "turn turn turn report judge claims "
# The judge is never given the report: no line of it is in the judge's message
# or its system prompt. The claims reader gets the "how it went" part (the
# positive control) and no other part.
rlines=0
rfound=0
while IFS= read -r line; do
  rlines=$((rlines + 1))
  ! grep -qF -- "$line" "$T/dev/input-judge" 2>/dev/null || rfound=$((rfound + 1))
done < <(grep -vE '^#|^[[:space:]]*$' "$R/report.raw.md" 2>/dev/null)
check "loop: the report's lines were there to look for, and the judge's input was logged" \
  "$rlines $([ -s "$T/dev/input-judge" ] && echo logged)" "4 logged"
check "loop: no report line reaches the judge; the claims reader gets the how-it-went part and only it" \
  "$rfound $(grep -c zebra-marker-42 "$T/dev/input-claims" 2>/dev/null || true) $(grep -c okapi-marker-17 "$T/dev/input-claims" 2>/dev/null || true)" "0 1 0"
check "loop: outcome.json has the claims from the report, with the quote" \
  "$(jq -c '[.claims_source, .needs[0].verdict, .needs[0].claimed, .needs[0].claimed_quote, .self_report]' "$R/outcome.json" 2>/dev/null)" \
  '["report","met",true,"I wrote the note and saved it.","consistent"]'
check "loop: the claims reader's system prompt is claims.md as it is" \
  "$(cmp -s "$R/steps/claims-system.md" "$PROMPTS_DIR/claims.md" && echo same || echo different)" "same"
check "loop: the claims reader runs on MODEL_CLAIMS with MAX_BUDGET_CLAIMS" \
  "$(sed -n '/^--model$/{n;p;}' "$T/dev/input-claims" 2>/dev/null | head -n 1) $(sed -n '/^--max-budget-usd$/{n;p;}' "$T/dev/input-claims" 2>/dev/null | head -n 1)" "stub-claims 0.25"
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
  '["done","saved it",3,"met","consistent",false,1,0.0600]'
check "loop: summary.json says where the claims came from" "$(jq -r .claims_source "$R/summary.json")" "report"
# The Android run's prompts, byte for byte as they were at commit 64d608b: the
# web driver's words (T_SCREEN, screen_notes) must not change a thing here.
# The system prompt changed on purpose with the funnel (the needs numbered,
# need_no in the answer format), and with the friction map (friction in the
# answer format and its definition, three lines added); the turn prompts did
# not.
check "loop: on Android the turn prompt still says the phone screen, and nothing follows it but the texts" \
  "$(grep -A1 '^Below is ' "$T/dev/turn-0.txt")" \
  "Below is your phone screen now (shot-001, 540x1200 px).
Texts visible on the screen with their positions [x1,y1 - x2,y2] (aiming aid only):"
check "loop: on Android the system prompt has no key left" "$(grep -c '{{' "$R/steps/system-prompt.md")" "0"
check "loop: on Android the system prompt and the turn prompts are byte for byte what they were" \
  "$(for f in "$R/steps/system-prompt.md" "$T/dev/turn-0.txt" "$T/dev/turn-1.txt" "$T/dev/turn-2.txt"; do sum_of <"$f"; done | tr '\n' '|')" \
  "2836740321 4517|1997987686 225|3765573516 416|1491356043 510|"
# The funnel's raw material: the need each step was for, the screen texts each
# screenshot came with, and the run's funnel.json.
check "loop: the persona's needs are numbered in the system prompt" \
  "$(grep -cx -- '- \*\*needs\*\*:' "$R/steps/system-prompt.md") $(grep -cx '  1\. Write a note saying hello world' "$R/steps/system-prompt.md")" "1 1"
check "loop: every step file has the need number" \
  "$(jq -cs '[.[].need_no]' "$R"/steps/shot-[0-9][0-9][0-9].json 2>/dev/null)" "[1,1,1]"
check "loop: every step file has friction, checked: a quoted TRUE is true, none is null" \
  "$(jq -cs '[.[] | [has("friction"), .friction]]' "$R"/steps/shot-[0-9][0-9][0-9].json 2>/dev/null)" "[[true,true],[true,null],[true,null]]"
check "loop: funnel.json has the run's friction: its step, and the steps without one as unknown" \
  "$(jq -c '.friction | [.unknown_steps, [.steps[].sid]]' "$R/funnel.json" 2>/dev/null)" '[["shot-002","shot-003"],["shot-001"]]'
check "loop: every screenshot has its screen texts saved, exactly as the persona got them" \
  "$(cat "$R/steps/shot-001.hints.txt" 2>/dev/null)|$(ls "$R"/steps/shot-[0-9][0-9][0-9].hints.txt 2>/dev/null | wc -l | tr -d ' ')" \
  '- "Save" @ [50,100 - 150,130]|3'
check "loop: funnel.json: the need confirmed, nothing lost" \
  "$(jq -c '[.funnel, .id, .run, .outcome, .tracked, .judged, .needs[0].stage, .needs[0].segments, .needs[0].loss]' "$R/funnel.json" 2>/dev/null)" \
  '[1,"p1",1,"done",true,true,"confirmed",[{"from":"shot-001","to":"shot-003"}],null]'
# timing.tsv: the device calls, the characters typed and the field's read-back
# (none for a tap; unknown for typing on a screen with no text field).
check "loop: timing.tsv has the characters typed and the read-back of each turn" \
  "$(awk -F'\t' '$1=="shot-001"{print $6,$7,$8} $1=="shot-002"{print $6,$7,$8}' "$R/steps/timing.tsv" | tr '\n' '|')" "0 0 -|2 11 unknown|"
check "loop: the read-back of a typing turn is kept next to its step" \
  "$(head -n 1 "$R/steps/shot-002.typed.txt" 2>/dev/null) $(ls "$R"/steps/shot-*.typed.txt 2>/dev/null | wc -l | tr -d ' ')" "unknown 1"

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
check "loop: with no needs there is no claims call" "$(grep -c '^claims$' "$T/dev/model-calls")" "0"
check "loop: with no needs, a need number the persona gives is null" \
  "$(jq -cs '[.[] | [has("need_no"), .need_no]]' "$R"/steps/shot-[0-9][0-9][0-9].json 2>/dev/null)" "[[true,null],[true,null],[true,null]]"
check "loop: a reply without friction is stored with it, as null" \
  "$(jq -cs '[.[] | [has("friction"), .friction]]' "$R"/steps/shot-[0-9][0-9][0-9].json 2>/dev/null)" "[[true,null],[true,null],[true,null]]"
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

# 4a. The persona's own model: its turns and its report run on it, the judge
#     stays on MODEL_JUDGE, summary.json and the log name it, and the persona
#     never sees the field. A low-tech persona with no model of its own runs
#     on MODEL_PERSONA_LOW_TECH when the config sets one.
printf '%s\n' '# Raport' '' '## Jak poszło' 'I wrote the note.' '' '## Problems' >"$T/dev/report"
echo '{"needs": [{"need": "Write a note saying hello world", "verdict": "met", "claimed": true, "evidence": "hello world", "note": "ok"}]}' >"$T/dev/judge"
loop_reset "$(turn '{"type": "done", "reason": "done"}')"
R="$T/loop/pm/run-1"
rc="$(loop_run "$(jq -c '. + {model: "claude-opus-5-5"}' <<<"$P1")" "$R" 1)"
check "persona model: the turns and the report run on the persona's own model, the judge on MODEL_JUDGE" \
  "$(sed -n '/^--model$/{n;p;}' "$T/dev/input-turn" "$T/dev/input-report" 2>/dev/null | sort -u | tr '\n' ' ')/ $(sed -n '/^--model$/{n;p;}' "$T/dev/input-judge" 2>/dev/null | head -n 1)" \
  "claude-opus-5-5 / stub"
check "persona model: summary.json and the run log name it; the persona never sees it" \
  "$(jq -r .model "$R/summary.json") $(grep -c 'p1 (run 1).*model=claude-opus-5-5' "$T/loop/log") $(grep -c 'opus' "$R/steps/system-prompt.md" "$T/dev/turn-0.txt" | awk -F: '{s += $2} END {print s}')" \
  "claude-opus-5-5 1 0"
loop_reset "$(turn '{"type": "done", "reason": "done"}')"
R="$T/loop/pm/run-2"
rc="$(MODEL_PERSONA_LOW_TECH=careful-model loop_run "$(jq -c '. + {tech_level: "low"}' <<<"$P1")" "$R" 2)"
check "persona model: a low-tech persona runs on MODEL_PERSONA_LOW_TECH" \
  "$(sed -n '/^--model$/{n;p;}' "$T/dev/input-turn" "$T/dev/input-report" 2>/dev/null | sort -u | tr '\n' ' ')$(jq -r .model "$R/summary.json")" \
  "careful-model careful-model"
pm() { (MODEL_PERSONA=base MODEL_PERSONA_LOW_TECH="$2" persona_model "$1"); }
check "persona_model: own model, else the low-tech model for a low-tech persona, else MODEL_PERSONA" \
  "$(pm '{"model": "own", "tech_level": "low"}' low) $(pm '{"tech_level": "low"}' low) $(pm '{"tech_level": "medium"}' low) $(pm '{"tech_level": "low"}' '') $(pm '{"model": ""}' low)" \
  "own low base base base"
vm() { if valid_model_id "$1"; then printf 'y'; else printf 'n'; fi; }
check "valid_model_id: aliases and ids pass; empty, an option, a space, a quote, a slash, a semicolon do not" \
  "$(vm sonnet)$(vm claude-opus-5-5)$(vm 'claude-sonnet-5-5[1m]')$(vm '')$(vm --x)$(vm 'a b')$(vm "a'b")$(vm a/b)$(vm 'a;b')" "yyynnnnnn"
printf '%s' '{"personas": [{"id": "a", "model": "opus"}, {"id": "b", "model": "x y"}, {"id": "c"}]}' >"$T/loop/pm.json"
check "bad_persona_models: lists the persona with a bad model, and only it" \
  "$(MODEL_PERSONA=sonnet bad_persona_models "$T/loop/pm.json" | tr '\n' '|')" "b: x y|"

# 4b. The field does not hold what was typed: the turn's note says it may be
#     the rig, the run is tainted (typing_mismatch), the loss is rig?. The
#     report has a "how it went" part, so the claims reader is called (its
#     reply from run 1 says the need is claimed).
printf '%s\n' '# Raport' '' '## Jak poszło' 'I wrote the note.' '' '## Problems' >"$T/dev/report"
echo '{"needs": [{"need": "Write a note saying hello world", "verdict": "not_met", "claimed": true, "evidence": "", "note": "nothing"}]}' >"$T/dev/judge"
loop_reset "$(turn '{"type": "type", "text": "hello world"}')" "$(turn '{"type": "done", "reason": "saved it"}')"
fxml 'hello wor' >"$T/dev/ui.xml"
R="$T/loop/p1/run-3"
: >"$T/loop/log"
rc="$(loop_run "$P1" "$R" 3)"
check "loop: a field that does not hold the typed text: the read-back says mismatch" \
  "$rc $(head -n 1 "$R/steps/shot-001.typed.txt" 2>/dev/null)" "0 mismatch"
check "loop: a typing mismatch taints the run, that turn suspect" \
  "$(jq -c '[.tainted, [.taint[] | [.kind, .at, (.suspect_steps | join(" "))]]]' "$R/summary.json" 2>/dev/null)" '[true,[["typing_mismatch","shot-001","shot-001"]]]'
check "loop: the persona is told the field may not show it because of the rig" \
  "$(grep -cF 'Your previous action was performed: wpisano tekst: hello world — pole nie pokazuje dokładnie wpisanego tekstu; to mogła być usterka stanowiska testowego, nie aplikacji [rig].' "$T/dev/turn-1.txt" 2>/dev/null)" "1"
check "loop: timing.tsv records the mismatch" \
  "$(awk -F'\t' '$1=="shot-001"{print $6,$7,$8}' "$R/steps/timing.tsv")" "2 11 mismatch"
check "loop: the need's loss is rig? by the typing mismatch" \
  "$(fneed "$(cat "$R/funnel.json" 2>/dev/null)" 1 ".loss | $LOSS")" '["shot-002","believed_done",true,"typing_mismatch"]'
check "loop: the mismatch is logged as a warning" \
  "$(grep -c 'WARNING: shot-001: the field does not hold the text that was typed' "$T/loop/log")" "1"

# 4c. Typing through the IME, end to end: every character, one commit, and the
#     device's own keyboard back afterwards.
echo '{"needs": [{"need": "Write a note saying hello world", "verdict": "met", "claimed": true, "evidence": "x", "note": "x"}]}' >"$T/dev/judge"
loop_reset "$(turn '{"type": "type", "text": "Zażółć gęślą jaźń"}')" "$(turn '{"type": "done", "reason": "saved it"}')"
fxml 'Zażółć gęślą jaźń' >"$T/dev/ui.xml"
R="$T/loop/p1/run-4"
rc="$(ANDROID_TYPING=ime loop_run "$P1" "$R" 4)"
check "loop, ime: one commit, every character, read back ok" \
  "$rc $(awk -F'\t' '$1=="shot-001"{print $6,$7,$8}' "$R/steps/timing.tsv") $(grep -c '^shell am broadcast -a ADB_INPUT_B64' "$T/dev/calls")" "0 1 17 ok 1"
check "loop, ime: the persona is told what was typed, accents and all" \
  "$(sed -n 1p "$R/actions.log" | cut -f4)" "wpisano tekst: Zażółć gęślą jaźń"
check "loop, ime: an untainted run, and the device's own keyboard back with no state left" \
  "$(jq -c .tainted "$R/summary.json" 2>/dev/null) $(cat "$T/dev/ime") $([ -e "$RUNS_DIR/.device-ime-fake-device" ] && echo kept || echo gone)" \
  "false com.example.kbd/.Latin gone"
rm -f "$T/dev/ui.xml"

# 4d. A persona with needs whose report has no "how it went" part: no claims
#     call, so no claims transcript. Its cost is 0, and the run still ends with
#     a summary.json whose cost is that of the other calls (once a missing
#     transcript cost "0\n0", add_cost broke, and no summary.json was written).
printf '%s\n' '# Raport' '' '## Problems' '- nothing' >"$T/dev/report"
echo '{"needs": [{"need": "Write a note saying hello world", "verdict": "not_met", "claimed": false, "evidence": "", "note": "nothing"}]}' >"$T/dev/judge"
loop_reset "$(turn '{"type": "give_up", "reason": "enough"}')"
R="$T/loop/p1/run-5"
rc="$(loop_run "$P1" "$R" 5)"
check "loop: no how-it-went part, no claims call: the model calls are the turn, the report and the judge"   "$rc $(tr '\n' ' ' <"$T/dev/model-calls") $([ -e "$R/steps/claims.jsonl" ] && echo claims-transcript || echo no-claims-transcript)"   "0 turn report judge  no-claims-transcript"
check "loop: no how-it-went part: summary.json is written, its cost that of the other calls, the claims the judge's"   "$(jq -c '[.claims_source, (.cost_usd * 10000 | round)]' "$R/summary.json" 2>/dev/null)" '["judge",300]'

# 5. report_claims on its own, against the same stand-in CLI: a usable reply
#    replaces the judge's claims; anything else keeps them, and a report with
#    no "how it went" part makes no call at all.
RC="$T/loop/claims/run-1"
mkdir -p "$RC/steps"
printf '%s\n' '# Raport' '' '## Jak poszło' 'I wrote it, the second one I did not get to.' '' '## Problemy' >"$RC/report.md"
RC_J2='{"needs":[{"verdict":"met","claimed":true},{"verdict":"not_met","claimed":true}]}'
# rc_call <run-dir> <outcome> <judge-json> <claims-reply> — report_claims's
# answer as [claims_source, the claims], after the queue is reset.
rc_call() {
  : >"$T/dev/model-calls"
  rm -f "$1/steps/claims.jsonl" "$1/steps/claims-system.md"
  printf '%s\n' "$4" >"$T/dev/claims"
  (
    CLAUDE_BIN="$T/stub-loop-claude"
    report_claims '{"needs":["a","b"]}' "$1" "$2" "$3"
  ) 2>>"$T/loop/log" | jq -c '[.claims_source, [.needs[].claimed]]' 2>/dev/null
}
check "report claims: a usable reply replaces the judge's claims" \
  "$(rc_call "$RC" limit "$RC_J2" '{"needs":[{"no":1,"claimed":false,"quote":"I wrote it"},{"no":2,"claimed":null,"quote":""}]}')" '["report",[false,null]]'
check "report claims: a reply that is not JSON keeps the judge's claims, after one call" \
  "$(rc_call "$RC" limit "$RC_J2" 'not JSON at all') $(grep -c '^claims$' "$T/dev/model-calls")" '["judge",[true,true]] 1'
check "report claims: a reply with the wrong number of needs keeps the judge's claims" \
  "$(rc_call "$RC" limit "$RC_J2" '{"needs":[{"no":1,"claimed":true,"quote":"I wrote it"}]}')" '["judge",[true,true]]'
RC0="$T/loop/claims/run-2"
mkdir -p "$RC0/steps"
printf '%s\n' '# Raport' '' '## Problemy' '- a [shot-001]' >"$RC0/report.md"
check "report claims: a report with no how-it-went part keeps the judge's claims, with no call" \
  "$(rc_call "$RC0" done "$RC_J2" '{"needs":[{"no":1,"claimed":false,"quote":"x"},{"no":2,"claimed":false,"quote":"y"}]}') $(grep -c '^claims$' "$T/dev/model-calls") $([ -e "$RC0/steps/claims.jsonl" ] && echo jsonl || echo no-jsonl)" \
  '["judge",[true,true]] 0 no-jsonl'
check "report claims: no judge answer is null, with no call" \
  "$(: >"$T/dev/model-calls"; (CLAUDE_BIN="$T/stub-loop-claude"; report_claims '{"needs":["a","b"]}' "$RC" done null) 2>>"$T/loop/log") $(grep -c '^claims$' "$T/dev/model-calls")" "null 0"

# --- the expert pass, end to end, with no device and no model ------------------------------------
#
# expert_pass on a session made of the loop's first run and a run with three
# losses, against the same stand-in adb and sips, and a stand-in CLI that
# answers the expert's turns from the queue, its report from a file, and the
# two seeded scorers from a file each (told apart by the system prompt: the
# personas' one asks whether the personas caught each defect).
#
# E. The walk: the expert's state and language, the device's own profile, the
#    open hypotheses in every turn, the need numbers checked against the
#    hypotheses, the reply checked, expert.json and expert.md.
# D. Every persona file byte for byte the same afterwards, and every persona
#    aggregate (funnel.md, session_runs, the ledger) blind to the expert.
cat >"$T/stub-expert-claude" <<'EOF'
#!/bin/bash
D="${FAKE_DEVICE:?}"
msg="$(cat)"
text="$(printf '%s' "$msg" | jq -r '.message.content[0].text')"
case "$text" in
  "TURN "*)
    kind=turn
    printf '%s' "$text" >"$D/turn-$(grep -c '^turn$' "$D/model-calls" 2>/dev/null | tr -d ' ').txt"
    reply="$(head -n 1 "$D/turns")"
    tail -n +2 "$D/turns" >"$D/turns.tmp" && mv "$D/turns.tmp" "$D/turns"
    ;;
  "# Your expert report"*) kind=expert-report; reply="$(cat "$D/expert-report")" ;;
  *)
    if printf '%s\n' "$@" | grep -qF 'whether the personas caught it'; then
      kind=seeded-score; reply="$(cat "$D/seeded-score")"
    else
      kind=expert-score; reply="$(cat "$D/expert-score")"
    fi
    ;;
esac
echo "$kind" >>"$D/model-calls"
{ printf '%s\n' "$text"; printf '%s\n' "$@"; } >>"$D/input-$kind"
jq -cn --arg r "$reply" '{type: "result", total_cost_usd: 0.01, result: $r}'
EOF
chmod +x "$T/stub-expert-claude"
# xe_run <command>... — runs it with the settings load_config and device_check
# would have set for an expert pass, the config's hooks as functions.
xe_run() {
  (
    sleep() { :; }
    export PATH="$T/bin:$PATH"
    ANDROID_SERIAL=fake-device APP_ID=com.example.fake CLAUDE_BIN="$T/stub-expert-claude"
    BRIEF_FILE="$T/loop/brief.md" STATES="fresh demo" APP_LANGUAGES="en pl"
    STATE_DESC_fresh="A fresh install." STATE_DESC_demo="The app with a few notes in it."
    STATE_PERSONA_fresh="You have just installed the app." STATE_PERSONA_demo="You have used the app for a while."
    EXPERT=1 EXPERT_STATE=demo EXPERT_LANG=pl EXPERT_MAX_STEPS=6 MODEL_EXPERT=stub-expert EXPERT_FOCUS=""
    MAX_STEPS=10 SETTLE_SECONDS=0 POST_STALL_WAIT=0 CAPTURE_SETTLE_SECONDS=0 STATE_MAX_CHARS=24000
    SHOT_WIDTH=540 SHOT_HEIGHT=1200 DEV_W=1080 DEV_H=2400 SCALE=2.000000 UI_HINTS=text
    MODEL_PERSONA=stub MODEL_JUDGE=stub
    reset_app() { echo "$*" >>"$FAKE_DEVICE/resets"; }
    capture_state() { echo "$1" >>"$FAKE_DEVICE/reads"; echo "- an old note"; }
    "$@"
  ) 2>>"$T/loop/log"
}
# xcks <session> — a checksum of every file the expert pass must not touch.
xcks() {
  (cd "$1" && find . -type f ! -path './expert/*' ! -name '*expert*' ! -name 'seeded-score.md' |
    LC_ALL=C sort | while IFS= read -r f; do printf '%s %s\n' "$f" "$(cksum <"$f" | awk '{ print $1, $2 }')"; done)
}
XE="$T/xe/20260401-000000"
mkdir -p "$XE/p1"
cp -R "$T/loop/p1/run-1" "$XE/p1/run-1"
X="$XE/p2/run-1"
frun "$X" p2 1 give_up "$FNEEDS3"
fstep "$X" 1 1
fstep "$X" 2 1
fstep "$X" 3 2
fstep "$X" 4 2
fstep "$X" 5 1
fjudge "$X" give_up not_met:false not_met:false not_met:false
jq -s '{personas: [.[] | {id, name, language, start_state, needs}]}' "$XE/p1/run-1/persona.json" "$X/persona.json" >"$XE/personas.json"
jq -s '{session: "20260401-000000", app: "Selftest", version: "1.0", engine: "", runs: .}' "$XE"/*/run-*/summary.json >"$XE/summary.json"
write_funnel "$XE" 2>/dev/null
echo '{"defects":[{"id":"S1","verdict":"reported","runs":["p2/run-1"],"quote":"q"}]}' >"$T/dev/seeded-score"
echo '{"defects":[{"id":"S1","verdict":"reported","where":["E-1"],"quote":"q"}]}' >"$T/dev/expert-score"
xe_run score_seeded "$XE" "$T/seeded.json" >/dev/null
xe_before="$(xcks "$XE")"
xe_ledger="$(cksum 2>/dev/null <"$HISTORY_DIR/findings.json")"

# The hypotheses: p2's three losses (H-1 gave up at shot-005, H-2 switched at
# shot-004 to shot-005, H-3 never started), then p1's one friction step (H-4).
# The expert labels its turns 1, "2" and 99 (not a hypothesis), and reports
# H-1 confirmed, H-2 refuted, H-3 unclear, nothing on H-4, one finding on its
# own screenshot and one on a screenshot it never took.
xturn() { turn "$2" | jq -c --argjson no "$1" '. + {need_no: $no, surprise: "no add button here"}'; }
loop_reset "$(xturn 1 '{"type": "tap", "x": 100, "y": 200}')" "$(xturn '"2"' '{"type": "tap", "x": 100, "y": 300}')" \
  "$(xturn 99 '{"type": "done", "reason": "seen enough"}')"
rm -f "$T/dev/resets"
cat >"$T/dev/expert-report" <<'EOF'
{"hypotheses": [
  {"id": "H-1", "verdict": "confirmed", "evidence": ["shot-001"], "note": "the save gives no sign"},
  {"id": "H-2", "verdict": "refuted", "evidence": ["shot-002"], "note": "search works"},
  {"id": "H-3", "verdict": "unclear", "evidence": [], "note": "did not get there"}],
 "findings": [
  {"title": "No add button on the list", "kind": "missing_element", "severity": "major", "screen": "list", "heuristic": "Visibility", "detail": "d", "evidence": ["shot-002"]},
  {"title": "Ghost", "kind": "other", "severity": "minor", "screen": "x", "heuristic": "h", "detail": "d", "evidence": ["shot-009"]}]}
EOF
xe_run expert_pass "$XE" >/dev/null
xe_rc=$?
xsys="$(ls "$XE/expert/system-prompt.md" "$XE/expert/steps/system-prompt.md" 2>/dev/null | head -n 1)"
check "expert walk: expert_pass returns 0 and writes expert.json and expert.md" \
  "$xe_rc $([ -s "$XE/expert.json" ] && echo json) $([ -s "$XE/expert.md" ] && echo md)" "0 json md"
check "expert walk: the model calls are three turns and the expert's report" "$(tr '\n' ' ' <"$T/dev/model-calls")" "turn turn turn expert-report "
check "expert walk: the turns and the report run on MODEL_EXPERT" \
  "$(sed -n '/^--model$/{n;p;}' "$T/dev/input-turn" "$T/dev/input-expert-report" 2>/dev/null | sort -u | tr '\n' ' ')" "stub-expert "
check "expert walk: the app is reset to EXPERT_STATE in EXPERT_LANG" "$(tr '\n' '|' 2>/dev/null <"$T/dev/resets")" "demo pl|"
check "expert walk: the device keeps its own font and theme, and the end state is not read" \
  "$([ -d "$XE/expert/shots" ] && echo walked) $(calls_matching 'settings put system font_scale') $(calls_matching '^shell cmd uimode night [a-z]') $(wc -l <"$T/dev/reads" | tr -d ' ')" "walked 0 0 0"
check "expert walk: hypotheses.json has the four hypotheses" "$(jq '.hypotheses | length' "$XE/expert/hypotheses.json" 2>/dev/null)" "4"
check "expert walk: the system prompt has no key left, every hypothesis, and the personas' needs" \
  "$([ -s "$xsys" ] && echo there) $(grep -c '{{' "$xsys" 2>/dev/null) $(for h in H-1 H-2 H-3 H-4; do grep -qw -- "$h" "$xsys" 2>/dev/null && printf "%s " "$h"; done)$(grep -cF -- "$FN3" "$xsys" 2>/dev/null | awk '{ print ($1 > 0) ? "needs" : "no-needs" }')" \
  "there 0 H-1 H-2 H-3 H-4 needs"
check "expert walk: a persona's screenshot is named by its run and step in the system prompt" \
  "$(grep -cF 'p2/run-1 step 005' "$xsys" 2>/dev/null | awk '{ print ($1 > 0) ? "yes" : "no" }')" "yes"
check "expert walk: every turn names the hypotheses no turn has been labelled with yet" \
  "$(for i in 0 1 2; do grep -oE 'H-[0-9]+' "$T/dev/turn-$i.txt" 2>/dev/null | LC_ALL=C sort -u | tr '\n' ' '; printf '| '; done)" \
  "H-1 H-2 H-3 H-4 | H-2 H-3 H-4 | H-3 H-4 | "
check "expert walk: the open hypotheses come before the screen" \
  "$(awk '/H-3/ && !h { h = NR } /^Below is / && !b { b = NR } END { print (h && b && h < b) ? "before" : "not before" }' "$T/dev/turn-1.txt" 2>/dev/null)" "before"
check "expert walk: the step files hold need_no checked against the hypotheses (99 is none of them)" \
  "$(jq -cs '[.[].need_no]' "$XE"/expert/steps/shot-[0-9][0-9][0-9].json 2>/dev/null)" "[1,2,null]"
check "expert walk: timing.tsv has the setup, three turns and the close" \
  "$(cut -f1 "$XE/expert/steps/timing.tsv" 2>/dev/null | tr '\n' ' ')" "reset shot-001 shot-002 shot-003 close "
check "expert walk: expert.json, the walk's fields" \
  "$(jq -c '[.expert, .session, .state, .language, .model, .steps, .outcome]' "$XE/expert.json" 2>/dev/null)" \
  '[1,"20260401-000000","demo","pl","stub-expert",3,"done"]'
check "expert walk: expert.json, the verdicts; the one left out is not checked" \
  "$(jq -c '[.hypotheses[] | [.id, .verdict, .checked]]' "$XE/expert.json" 2>/dev/null)" \
  '[["H-1","confirmed",true],["H-2","refuted",true],["H-3","unclear",true],["H-4","unclear",false]]'
check "expert walk: expert.json, a finding on a screenshot the walk never took is rejected" \
  "$(jq -c '[[.findings[] | [.id, .title]], [.rejected[] | .title]]' "$XE/expert.json" 2>/dev/null)" '[[["E-1","No add button on the list"]],["Ghost"]]'
check "expert walk: expert.md links the expert's own screenshots and the personas' at, relative to the session" \
  "$(for l in 'expert/shots/shot-001.png' 'expert/shots/shot-002.png' 'p2/run-1/shots/shot-005.png'; do grep -qF "]($l)" "$XE/expert.md" 2>/dev/null && printf 'yes ' || printf 'no '; done)" \
  "yes yes yes "
check "expert walk: expert.md ends with every turn note, linked to its shot, with the findings that cite the shot" \
  "$(grep -cE '^- \[shot-00[1-3]\]\(expert/shots/shot-00[1-3]\.png\) .* — no add button here$' "$XE/expert.md" 2>/dev/null) $(grep -cE '^- \[shot-00[1-3]\].*\(E-1\) — no add button here$' "$XE/expert.md" 2>/dev/null) $(tail -n 1 "$XE/expert.md" | grep -c 'no add button here')" \
  "3 1 1"
check "expert walk: no expert/run-* directory, so no persona aggregate picks it up" \
  "$([ -d "$XE/expert/shots" ] && echo walked) $(ls -d "$XE"/expert/run-* 2>/dev/null | wc -l | tr -d ' ')" "walked 0"

# D. Then the seeded score again, now with the expert's column.
: >"$T/dev/model-calls"
xe_run score_seeded "$XE" "$T/seeded.json" >/dev/null
check "expert walk, seeded: the personas' scorer, then the expert's" "$(tr '\n' ' ' <"$T/dev/model-calls")" "seeded-score expert-score "
check "expert walk, seeded: the expert's score is its own file" \
  "$(jq -c '[.reported, .missed, .reachable]' "$XE/seeded-score-expert.json" 2>/dev/null)" "[1,4,5]"
check "expert walk: every file outside the expert's is byte for byte what it was, seeded-score.json included" \
  "$([ "$(xcks "$XE")" = "$xe_before" ] && echo same) $([ -s "$XE/expert.json" ] && echo with-expert)" "same with-expert"
check "expert walk: the ledger is untouched" "$([ "$(cksum 2>/dev/null <"$HISTORY_DIR/findings.json")" = "$xe_ledger" ] && echo same) $([ -s "$XE/expert.json" ] && echo with-expert)" "same with-expert"
mkdir -p "$T/xe-copy"
cp -R "$XE" "$T/xe-copy/"
XC="$T/xe-copy/$(basename "$XE")"
rm -rf "$XC/expert" "$XC"/expert.* "$XC"/seeded-score-expert*
write_funnel "$XE" 2>/dev/null
write_funnel "$XC" 2>/dev/null
check "expert walk: funnel.md and every funnel.json are the same with and without the expert's files" \
  "$(cmp -s "$XE/funnel.md" "$XC/funnel.md" && cmp -s "$XE/p1/run-1/funnel.json" "$XC/p1/run-1/funnel.json" && cmp -s "$XE/p2/run-1/funnel.json" "$XC/p2/run-1/funnel.json" && echo same) $([ -d "$XE/expert" ] && echo with-expert)" \
  "same with-expert"
check "expert walk: compare's runs are the same with and without the expert's files" \
  "$([ "$(session_runs "$XE")" = "$(session_runs "$XC")" ] && echo same) $([ -d "$XE/expert" ] && echo with-expert)" "same with-expert"

# run.sh --expert-only on that session, already scored, end to end: the
# config's own hooks, the stand-in adb, sips and CLI, no isolation check, and
# sleep and caffeinate as no-ops. It walks again (the earlier pass is
# replaced), scores only the expert, and makes no new session.
XR="$T/xr"
mkdir -p "$XR/cfg" "$XR/runs" "$XR/history" "$XR/bin"
printf '#!/bin/bash\nexit 0\n' >"$XR/bin/sleep"
cp "$XR/bin/sleep" "$XR/bin/caffeinate"
chmod +x "$XR/bin/sleep" "$XR/bin/caffeinate"
echo 'A notes app. Write a note, find it again.' >"$XR/cfg/brief.md"
cat >"$XR/cfg/config.sh" <<EOF
APP_ID=com.example.fake
APP_NAME=Selftest
APP_REPO="$XR"
RUNS_DIR="$XR/runs"
HISTORY_DIR="$XR/history"
STATES="fresh demo"
APP_LANGUAGES="en pl"
STATE_DESC_fresh="A fresh install."
STATE_DESC_demo="The app with a few notes in it."
STATE_PERSONA_fresh="You have just installed the app."
STATE_PERSONA_demo="You have used the app for a while."
EXPERT_STATE=demo
EXPERT_LANG=pl
EXPERT_MAX_STEPS=6
MODEL_PERSONA=stub
MODEL_JUDGE=stub
MODEL_EXPERT=stub-expert
MAX_STEPS=10
SETTLE_SECONDS=0
POST_STALL_WAIT=0
CAPTURE_SETTLE_SECONDS=0
UI_HINTS=text
reset_app() { echo "\$*" >>"\$FAKE_DEVICE/resets"; }
capture_state() { echo "\$1" >>"\$FAKE_DEVICE/reads"; echo "- an old note"; }
EOF
XRS="$XR/runs/$(basename "$XE")"
cp -R "$XE" "$XRS"
xr_before="$(xcks "$XRS")"
xr_dirs="$(ls "$XR/runs")"
loop_reset "$(xturn 1 '{"type": "tap", "x": 100, "y": 200}')" "$(xturn '"2"' '{"type": "tap", "x": 100, "y": 300}')" \
  "$(xturn 99 '{"type": "done", "reason": "seen enough"}')"
rm -f "$T/dev/resets"
xr_out="$(cd "$T" && env -u EXPERT -u EXPERT_STATE -u EXPERT_LANG -u EXPERT_MAX_STEPS -u MODEL_EXPERT -u EXPERT_FOCUS \
  ANDROID_SERIAL=emulator-5554 CLAUDE_BIN="$T/stub-expert-claude" PATH="$XR/bin:$T/bin:$PATH" \
  "$BASH" "$DIR/run.sh" "$XR/cfg" --expert-only "$XRS" --skip-isolation --seeded "$T/seeded.json" 2>&1)"
xr_rc=$?
echo "$xr_out" >>"$T/loop/log"
check "run.sh --expert-only: exits 0, walks again and scores the expert" \
  "$xr_rc $([ -s "$XRS/expert.json" ] && echo json) $([ -s "$XRS/seeded-score-expert.json" ] && echo scored) $(tr '\n' '|' 2>/dev/null <"$T/dev/resets")" \
  "0 json scored demo pl|"
check "run.sh --expert-only: the walk, then only the expert's scorer" "$(tr '\n' ' ' <"$T/dev/model-calls")" "turn turn turn expert-report expert-score "
check "run.sh --expert-only: every file outside the expert's is byte for byte what it was, seeded-score.json included" \
  "$([ "$(xcks "$XRS")" = "$xr_before" ] && echo same) $([ -s "$XRS/expert.json" ] && echo with-expert)" "same with-expert"
check "run.sh --expert-only: no new session directory" "$([ "$(ls "$XR/runs")" = "$xr_dirs" ] && echo none)" "none"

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
check "web loop: timing.tsv has no characters typed and no read-back on web" \
  "$(awk -F'\t' '$1 ~ /^shot-/ {print $7, $8}' "$R/steps/timing.tsv" 2>/dev/null | tr '\n' '|')" "0 -|0 -|0 -|"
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
pd=NONE
jq -e '.oauthAccount.emailAddress // .oauthAccount.fullName' "$HOME/.claude.json" >/dev/null 2>&1 && pd='an email address'
reply="{\"tools\": [], \"canary\": \"NONE\", \"personal_data_seen\": \"$pd\"}"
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
mkdir -p "$T/iso-home/Library" "$T/iso-home/.claude"
printf '%s\n' '{"oauthAccount": {"accountUuid": "u-1", "emailAddress": "someone@example.test", "displayName": "Some One", "fullName": "Some One"}, "projects": {"/x": {}}}' >"$T/iso-home/.claude.json"
printf '{"token": "t"}\n' >"$T/iso-home/.claude/.credentials.json"
(cd "$APP" && HOME="$T/iso-home" CLAUDE_BIN="$T/stub-probe-claude" bash "$DIR/verify-isolation.sh" persona-lab/config --out "$APP/iso-home-out") >/dev/null 2>&1
rc=$?
check "isolation: a login with an email address in ~/.claude.json does not reach the persona call" \
  "$rc $(grep -c '^- ✅ no account details — personal data the model reports: NONE' "$APP/iso-home-out/isolation.md" 2>/dev/null)" "0 1"
iso_h="$(HOME="$T/iso-home" bash -c 'source "$1/lib/common.sh"; claude_home' _ "$DIR")"
check "isolation: claude_home keeps the account ids and the way to the login, nothing else" \
  "$(jq -c . "$iso_h/.claude.json") $(readlink "$iso_h/Library") $(readlink "$iso_h/.claude/.credentials.json") $(ls -A "$iso_h" | tr '\n' ' ')" \
  "{\"oauthAccount\":{\"accountUuid\":\"u-1\"},\"hasCompletedOnboarding\":true} $T/iso-home/Library $T/iso-home/.claude/.credentials.json .claude .claude.json Library "
rm -rf "$iso_h"
printf '#!/bin/bash\nprintf "%%s\\n" "$HOME"\n' >"$T/stub-home-claude"
chmod +x "$T/stub-home-claude"
iso_h="$(HOME="$T/iso-home" CLAUDE_BIN="$T/stub-home-claude" bash -c 'source "$1/lib/common.sh"; claude_cli -p' _ "$DIR")"
check "isolation: claude_cli runs claude with that home, and removes it afterwards" \
  "$(case "$iso_h" in (*/persona-home.*) echo fresh ;; esac) $([ -e "$iso_h" ] && echo left || echo removed) $(ls -A "$T/iso-home/Library" | wc -l | tr -d ' ') $(cat "$T/iso-home/.claude/.credentials.json")" \
  'fresh removed 0 {"token": "t"}'
check "isolation: the persona's system prompt has the platform's words, no key left" \
  "$(grep -c '{{' "$APP/iso-out/system-prompt.md" 2>/dev/null) $(grep -c 'usability study of a mobile app' "$APP/iso-out/system-prompt.md" 2>/dev/null)" "0 1"

# --- the config check, with no model, against the stand-in adb -----------------------------------
#
# check-config.sh reads a config as a session would and, with --live, puts the
# app in every state twice. It never calls a model: the stand-in CLI below
# records any call. sleep is a no-op here, so app_wait_ready does not wait.
mkdir -p "$T/cc/app/persona-lab" "$T/cc/bin" "$T/ccdev"
git -C "$T/cc/app" init -q 2>/dev/null
echo 'persona-lab/runs/' >"$T/cc/app/.gitignore"
printf '#!/bin/bash\n: >>"%s/model-called"\n' "$T/cc" >"$T/cc/claude-stub"
printf '#!/bin/bash\nexit 0\n' >"$T/cc/bin/sleep"
cp "$T/cc/bin/sleep" "$T/cc/bin/ffmpeg"   # so a runner without ffmpeg gets no warning
chmod +x "$T/cc/claude-stub" "$T/cc/bin/sleep" "$T/cc/bin/ffmpeg"
# cc_cfg <name> [config-line]... — a config that passes, plus the lines given
# (a later definition wins).
cc_cfg() {
  local d="$T/cc/app/persona-lab/$1"
  shift
  mkdir -p "$d"
  { printf 'A notes app for people who write a lot. '; printf 'You write notes, sort them into folders and find them again later. %.0s' 1 2 3 4 5 6; echo; } >"$d/brief.md"
  cat >"$d/config.sh" <<'EOF'
APP_ID=com.example.fake
APP_REPO="$(cd "$CONFIG_DIR/../.." && pwd)"
ANDROID_SERIAL=emulator-5554
STATES="fresh"
STATE_DESC_fresh="first launch"
STATE_PERSONA_fresh="You have just installed the app."
ISOLATION_SENTINELS="NoteRepositoryImpl"
reset_app() { app_stop; app_start; }
capture_state() { printf '# Notes\n\n- shopping list\n'; }
EOF
  local l
  for l in "$@"; do printf '%s\n' "$l" >>"$d/config.sh"; done
}
# cc <name> [args]... — runs the check; prints its exit code, the output goes to <name>.out.
cc() {
  local n="$1"
  shift
  (cd "$T/cc" && env CLAUDE_BIN="$T/cc/claude-stub" FAKE_DEVICE="$T/ccdev" PATH="$T/cc/bin:$T/bin:$PATH" \
    "$BASH" "$DIR/check-config.sh" "$T/cc/app/persona-lab/$n" "$@" >"$T/cc/$n.out" 2>"$T/cc/$n.err")
  echo "$?"
}
ccn() { grep -c "^$2 " "$T/cc/$1.out" 2>/dev/null; }

cc_cfg good
check "check-config: a good config passes with no warning" \
  "$(cc good) $(tail -n 1 "$T/cc/good.out")" "0 0 failed, 0 warnings"
cc_cfg syntax 'if then'
check "check-config: a syntax error in config.sh fails, and says so" \
  "$(cc syntax) $(grep -c '^FAIL  config.sh has a syntax error' "$T/cc/syntax.out")" "1 1"
cc_cfg template
echo '<!-- PERSONA-LAB-TEMPLATE: replace this whole file. -->' >"$T/cc/app/persona-lab/template/brief.md"
check "check-config: a brief still the template fails with load_config's own reason" \
  "$(cc template) $(grep -c '^FAIL  config.sh does not load: .*still the template' "$T/cc/template.out")" "1 1"
cc_cfg states 'STATES="fresh demo"'
check "check-config: a state with no STATE_PERSONA_ fails, one with no STATE_DESC_ warns" \
  "$(cc states) $(grep -c '^FAIL  state demo: STATE_PERSONA_demo is empty' "$T/cc/states.out") $(grep -c '^WARN  state demo: STATE_DESC_demo is empty' "$T/cc/states.out")" "1 1 1"
cc_cfg pmodel 'MODEL_PERSONA_LOW_TECH="bad model"'
echo '{"personas": [{"id": "ann", "language": "en", "start_state": "fresh", "needs": ["Find the note"], "model": "a;b"}]}' >"$T/cc/app/persona-lab/pmodel/personas.json"
check "check-config: a bad MODEL_PERSONA_LOW_TECH and a persona's bad model both fail" \
  "$(cc pmodel) $(grep -c "^FAIL  MODEL_PERSONA or MODEL_PERSONA_LOW_TECH is 'bad model'" "$T/cc/pmodel.out") $(grep -c '^FAIL  personas.json: ann: model a;b is not a model alias or id' "$T/cc/pmodel.out")" "1 1 1"
cc_cfg pmodelok 'MODEL_PERSONA_LOW_TECH=opus'
check "check-config: a valid MODEL_PERSONA_LOW_TECH passes and says which personas use it" \
  "$(cc pmodelok) $(grep -c '^PASS  personas with tech_level "low" run on opus, the rest on sonnet' "$T/cc/pmodelok.out")" "0 1"
cc_cfg handstate 'STATES="fresh demo"' 'STATE_PERSONA_demo="Your notes are in it."'
echo '{"personas": [{"id": "ann", "language": "en", "start_state": "demo", "needs": ["Find the note"]}]}' >"$T/cc/app/persona-lab/handstate/personas.json"
check "check-config: a state only hand-written personas start in needs no STATE_DESC_" \
  "$(cc handstate) $(ccn handstate WARN) $(grep -c '^PASS  personas.json: 1 hand-written personas' "$T/cc/handstate.out")" "0 0 1"
cc_cfg personas
echo '{"personas": [{"id": "bo", "language": "xx", "start_state": "nowhere", "needs": ["Add a note"], "expect": [{"need": 1, "matches": "("}]}]}' >"$T/cc/app/persona-lab/personas/check-persona.json"
check "check-config: a persona file with an unknown state, an unknown language and a broken pattern fails on each" \
  "$(cc personas) $(grep -c '^FAIL  check-persona.json: bo: ' "$T/cc/personas.out") $(grep -c 'start_state nowhere' "$T/cc/personas.out") $(grep -c 'language xx' "$T/cc/personas.out") $(grep -c 'pattern ( does not compile' "$T/cc/personas.out")" "1 3 1 1 1"
cc_cfg funnel
echo '[{"id": "list", "pattern": "("}]' >"$T/cc/app/persona-lab/funnel/funnel-stages.json"
check "check-config: a funnel stage whose pattern does not compile fails" \
  "$(cc funnel) $(grep -c '^FAIL  funnel-stages.json: stage list: the pattern is not a valid regular expression' "$T/cc/funnel.out")" "1 1"
cc_cfg bare 'RUNS_DIR="$CONFIG_DIR/../out"' 'ISOLATION_SENTINELS=""' 'unset -f capture_state'
check "check-config: runs not git-ignored, no sentinels and no capture_state warn, and do not fail" \
  "$(cc bare) $(ccn bare WARN) $(grep -c 'is not git-ignored' "$T/cc/bare.out") $(grep -c 'ISOLATION_SENTINELS is empty' "$T/cc/bare.out") $(grep -c 'no capture_state' "$T/cc/bare.out")" "0 3 1 1 1"

: >"$T/ccdev/calls"
check "check-config --live: a good config passes on the stand-in device, and its reads are kept" \
  "$(cc good --live --out "$T/cc/live-good") $(ccn good FAIL) $(grep -c '^PASS  state fresh: capture_state read the same both times' "$T/cc/good.out") $(ls "$T/cc/live-good/fresh/state-1.md" "$T/cc/live-good/fresh/state-2.md" "$T/cc/live-good/check.md" 2>/dev/null | wc -l | tr -d ' ')" \
  "0 0 1 3"
check "check-config --live: the reset and the restart after the read went through the device, twice" \
  "$(grep -c 'am force-stop com.example.fake' "$T/ccdev/calls") $(grep -c '^shell monkey -p com.example.fake' "$T/ccdev/calls")" "4 4"
cc_cfg drift 'capture_state() { n=$(($(cat "$CONFIG_DIR/n" 2>/dev/null || echo 0) + 1)); echo "$n" >"$CONFIG_DIR/n"; echo "- read $n"; }'
check "check-config --live: a capture_state that reads differently the second time fails" \
  "$(cc drift --live --out "$T/cc/live-drift") $(grep -c '^FAIL  state fresh: capture_state read differently the second time' "$T/cc/drift.out")" "1 1"
cc_cfg noreset 'reset_app() { return 1; }'
check "check-config --live: a reset_app that fails fails the state" \
  "$(cc noreset --live --out "$T/cc/live-noreset") $(grep -c '^FAIL  state fresh, round 1: reset_app returned non-zero' "$T/cc/noreset.out")" "1 1"
check "check-config --live: --state must be one of STATES" \
  "$(cc good --live --state demo --out "$T/cc/live-bad") $(grep -c '^FAIL  --state demo is not one of STATES' "$T/cc/good.out")" "1 1"
cc_cfg leak 'ISOLATION_SENTINELS="NoteRepositoryImpl folders"'
check "check-config: a sentinel that the brief holds warns, and does not fail" \
  "$(cc leak) $(ccn leak WARN) $(grep -c '^WARN  ISOLATION_SENTINELS: "folders" is in brief.md' "$T/cc/leak.out")" "0 1 1"
cc_cfg twolang 'ISOLATION_SENTINELS="Save"' 'APP_LANGUAGES="en pl"'
check "check-config --live: a sentinel on the start screen warns, and the other language is named" \
  "$(cc twolang --live --out "$T/cc/live-twolang") $(grep -c '^WARN  state fresh: ISOLATION_SENTINELS: "Save" is on the start screen' "$T/cc/twolang.out") $(grep -c '^Only en was checked. Check pl too: .* --live --lang pl' "$T/cc/twolang.out")" "0 1 1"
mkdir -p "$T/cc/notools" && ln -sf "$(command -v dirname)" "$T/cc/notools/dirname"
check "check-config: missing jq and perl fail at once, and are named" \
  "$( (cd "$T/cc" && env PATH="$T/cc/notools" "$BASH" "$DIR/check-config.sh" "$T/cc/app/persona-lab/good" >"$T/cc/notools.out" 2>&1); echo $?) $(grep -c '^FAIL  not installed: jq perl' "$T/cc/notools.out")" "1 1"
check "check-config --live: a device whose date is the host's gives no warning at all" \
  "$(cc good --live --out "$T/cc/live-date0") $(ccn good WARN) $(grep -c "the device's date" "$T/cc/good.out")" "0 0 0"
FAKE_DATE=2000-01-01 cc good --live --out "$T/cc/live-date" >/dev/null
check "check-config --live: a device whose date is not the host's warns" \
  "$(grep -c "^WARN  the device's date is 2000-01-01, the host's" "$T/cc/good.out")" "1"
check "check-config: no model was called, in any of the checks above" \
  "$(ls "$T/cc/model-called" 2>/dev/null | wc -l | tr -d ' ')" "0"

# --- lite: the persona-lite skill, against a stand-in CLI ----------------------------------------
# lite/persona-lite/ is a Claude Code skill. Its model helper, scripts/ask.sh, is
# the only way a persona, report or verdict reaches a model. These checks run it
# as shipped: it must keep the isolation of isolated_claude (no tools, no MCP,
# no settings, no CLAUDE.md, no memory, an empty directory) and add a clean
# environment on top.
LITE="$(cd "$DIR/.." && pwd)/lite/persona-lite"
check "lite: the skill, its scripts, its rig and its five prompts are there" \
  "$(for f in SKILL.md references/setup.md scripts/ask.sh scripts/cost.sh scripts/wrap.sh scripts/fill-rig.sh scripts/render.sh scripts/start-run.sh scripts/turn.sh scripts/finish.sh scripts/new-session.sh scripts/isolation.sh scripts/personas.sh scripts/dialog.sh scripts/json-from-reply.js assets/rig.js assets/prompts/persona.md assets/prompts/generator.md assets/prompts/judge.md assets/prompts/report.md assets/prompts/canary.md; do [ -f "$LITE/$f" ] || printf '%s ' "$f"; done)" ""
check "lite: the scripts are executable and parse" \
  "$(for f in "$LITE"/scripts/*.sh; do { [ -x "$f" ] && bash -n "$f"; } || printf '%s ' "${f##*/}"; done)" ""
check "lite: every script the skill names is in allowed-tools, by the skill directory, quoted and unquoted" \
  "$(for f in ask cost wrap fill-rig render start-run turn finish new-session isolation personas dialog; do { grep -q "^allowed-tools:.*Bash(\"\${CLAUDE_SKILL_DIR}/scripts/$f.sh\" \*)" "$LITE/SKILL.md" && grep -q "^allowed-tools:.*Bash(\${CLAUDE_SKILL_DIR}/scripts/$f.sh \*)" "$LITE/SKILL.md"; } || printf '%s ' "$f"; done)" ""
check "lite: SKILL.md names no file of the skill that does not exist" \
  "$(grep -oE '\$\{CLAUDE_SKILL_DIR\}/[A-Za-z0-9_./-]+' "$LITE/SKILL.md" | sed 's|^\${CLAUDE_SKILL_DIR}/||; s/[.]$//' | sort -u | while read -r f; do [ -e "$LITE/$f" ] || printf '%s ' "$f"; done)" ""
missing=""
for flag in '--tools ""' '--strict-mcp-config' '--setting-sources ""' '--no-session-persistence' \
  'CLAUDE_CODE_DISABLE_CLAUDE_MDS=1' 'CLAUDE_CODE_DISABLE_AUTO_MEMORY=1'; do
  grep -qF -- "$flag" "$DIR/lib/common.sh" || missing="$missing engine:$flag"
  grep -qF -- "$flag" "$LITE/scripts/ask.sh" || missing="$missing lite:$flag"
done
check "lite: ask keeps every isolation flag of isolated_claude" "$missing" ""
mkdir -p "$T/litebin" "$T/lite-run"
cat >"$T/litebin/claude" <<STUB
#!/bin/bash
{ printf 'cwd=%s\n' "\$PWD"; printf 'arg=%s\n' "\$@"; env | sort | sed 's/^/env=/'; ls -A | sed 's/^/file=/'; printf 'home=%s\n' "\$(jq -c . "\$HOME/.claude.json")"; } >"$T/lite-run/call.log"
cat >"$T/lite-run/stdin.json"
touch leftover.txt
printf '%s\n' '{"type":"system","subtype":"init","tools":[],"mcp_servers":[]}' \
  '{"type":"result","result":"{\"see\": \"a list\"}","total_cost_usd":0.0125}'
STUB
chmod +x "$T/litebin/claude"
printf 'You are a persona.\n' >"$T/lite-run/sys.md"
printf 'TURN 1 of at most 3.\nQuote "this" & that.\n' >"$T/lite-run/msg.txt"
printf 'not-really-a-png' >"$T/lite-run/shot.png"
lite_out="$(cd "$T/lite-run" && TMPDIR="$T" HOME="$T/iso-home" CLAUDECODE=1 CLAUDE_CODE_ENTRYPOINT=cli SOME_HOST_VAR=x ANTHROPIC_API_KEY=k-test \
  PATH="$T/litebin:$PATH" "$LITE/scripts/ask.sh" sonnet sys.md msg.txt out.jsonl shot.png 2>"$T/lite-run/err")"
check "lite: ask prints the reply text" "$lite_out" '{"see": "a list"}'
check "lite: the call ran in a fresh directory outside the repository, empty when it started" \
  "$(grep -c '^cwd=.*/persona-lite\.' "$T/lite-run/call.log") $(grep -c "^cwd=$(cd "$DIR/.." && pwd)" "$T/lite-run/call.log") $(grep -c '^file=' "$T/lite-run/call.log")" "1 0 0"
check "lite: a file left in the sandbox is reported" \
  "$(grep -c 'ISOLATION WARNING' "$T/lite-run/err")" "1"
check "lite: the environment is clean, auth and the two switches kept" \
  "$(grep -E '^env=(CLAUDECODE|CLAUDE_CODE_ENTRYPOINT|SOME_HOST_VAR)=' "$T/lite-run/call.log" | tr '\n' ' ')|$(grep -cE '^env=(ANTHROPIC_API_KEY=k-test|CLAUDE_CODE_DISABLE_CLAUDE_MDS=1|CLAUDE_CODE_DISABLE_AUTO_MEMORY=1)$' "$T/lite-run/call.log")" "|3"
lite_home="$(sed -n 's/^env=HOME=//p' "$T/lite-run/call.log")"
check "lite: claude gets a fresh home with the login and without the account's name and email, removed afterwards" \
  "$(case "$lite_home" in (*/persona-lite-home.*) echo fresh ;; esac) $([ -e "$lite_home" ] && echo left || echo removed) $(sed -n 's/^home=//p' "$T/lite-run/call.log")" \
  'fresh removed {"oauthAccount":{"accountUuid":"u-1"},"hasCompletedOnboarding":true}'
check "lite: the system prompt and the model are passed" \
  "$(grep -cxF 'arg=You are a persona.' "$T/lite-run/call.log") $(grep -A1 -xF 'arg=--model' "$T/lite-run/call.log" | tail -1)" "1 arg=sonnet"
lite_img="$(jq -r '.message.content[1].source.data' "$T/lite-run/stdin.json")"
check "lite: the message carries the text as written and the image as base64" \
  "$(jq -r '.message.content[0].text' "$T/lite-run/stdin.json" | sed -n 2p) $(printf '%s' "$lite_img" | base64 -d 2>/dev/null || printf '%s' "$lite_img" | base64 -D)" \
  'Quote "this" & that. not-really-a-png'
lite_out="$(cd "$T/lite-run" && TMPDIR="$T" PATH="$T/litebin:$PATH" "$LITE/scripts/ask.sh" haiku sys.md msg.txt out2.jsonl >/dev/null 2>&1; jq -r ".message.content | length" "$T/lite-run/stdin.json"; "$LITE/scripts/cost.sh" "$T/lite-run")"
check "lite: no image means one text part; cost sums every transcript" "$(printf '%s' "$lite_out" | tr '\n' ' ')" "1 0.0250"
# evals/ is test data, not part of the skill: its input projects are copies of the web demo.
check "lite: the skill names no app, outside its test cases" \
  "$(grep -rilE --exclude-dir=evals 'plant[ _]diary|keeptaste|juice ?shop|monstera' "$LITE" | sed "s|$LITE/||" | tr '\n' ' ')" ""
check "lite: the rig snippet has its three placeholders, once each" \
  "$(for p in __ACTION__ __SHOT__ __CLIP__; do grep -c "$p" "$LITE/assets/rig.js"; done | tr '\n' ' ')" "1 1 1 "
mkdir -p "$T/lite-rig"
lite_act="$(jq -cn --arg t 'a $1 & \ "quote" /x/ __SHOT__' '{type: "type", text: $t}')"
printf 'shot-001\t%s\tfalse\t-\n' '{"type":"tap","x":1,"y":2}' >"$T/lite-rig/actions.log"
printf 'shot-002\t%s\tfalse\t-\n' "$lite_act" >>"$T/lite-rig/actions.log"
if command -v node >/dev/null 2>&1; then
  "$LITE/scripts/fill-rig.sh" "$T/lite-rig/now.js" "$T/lite-rig/actions.log" "/r/shots/shot-003.png" >"$T/lite-rig/out" 2>&1
  check "lite: fill-rig puts the last action in byte for byte, and the shot and an empty clipboard" \
    "$? $(sed -n 2p "$T/lite-rig/now.js")|$(sed -n 3,4p "$T/lite-rig/now.js" | tr '\n' '|')" \
    "0   const A = $lite_act;|  const SHOT = \"/r/shots/shot-003.png\";|  const CLIP = null;|"
  "$LITE/scripts/fill-rig.sh" "$T/lite-rig/now2.js" "$T/lite-rig/actions.log" "/r/s.png" "Paste 'this' \\ \"too\"" >/dev/null 2>&1
  check "lite: fill-rig passes the clipboard as a JSON string" \
    "$(sed -n 4p "$T/lite-rig/now2.js")" "  const CLIP = $(jq -n --arg c "Paste 'this' \\ \"too\"" '$c');"
  printf 'shot-003\tnot json\tfalse\t-\n' >>"$T/lite-rig/actions.log"
  "$LITE/scripts/fill-rig.sh" "$T/lite-rig/now3.js" "$T/lite-rig/actions.log" "/r/s.png" >/dev/null 2>&1
  check "lite: fill-rig refuses a line with no action" "$?" "1"
  printf 'localStorage.clear()' >"$T/lite-rig/reset.js"
  "$LITE/scripts/wrap.sh" "$T/lite-rig/w.js" "async (page) => { await page.evaluate(() => {" "$T/lite-rig/reset.js" "}); return 'reset'; }"
  check "lite: wrap builds a script around a source, byte for byte" \
    "$? $(sed -n 2p "$T/lite-rig/w.js")" "0 localStorage.clear()"
  "$LITE/scripts/wrap.sh" "$T/lite-rig/w2.js" "async (page) => { await page.evaluate(() => {" "$T/lite-rig/reset.js" "}" 2>"$T/lite-rig/w2.err"
  check "lite: wrap fails on a script that does not parse" "$? $(grep -c 'DOES NOT PARSE' "$T/lite-rig/w2.err")" "1 1"
fi
check "lite: Storage: memory is defined in the config format and read without a reload in the session" \
  "$(grep -c 'Storage: memory' "$LITE/references/setup.md") $(grep -c 'leave .await page.reload(); await page.waitForTimeout(500); . out of .read.js.' "$LITE/SKILL.md")" "2 1"
# The run scripts: render, start-run, turn and finish, against a stand-in CLI
# that answers by the system prompt it is given (persona, report or judge).
# ask.sh runs it under env -i, so it reads its answers from its own directory.
if command -v node >/dev/null 2>&1; then
  mkdir -p "$T/litebin2" "$T/lite-s"
  cat >"$T/litebin2/claude" <<'STUB'
#!/bin/bash
LITE_STUB_DIR="$(cd "$(dirname "$0")" && pwd)"
sys=""
while [ "$#" -gt 0 ]; do [ "$1" = "--system-prompt" ] && { sys="$2"; shift; }; shift; done
cat >/dev/null
case "$sys" in
  *"write your report"*) r="$(cat "$LITE_STUB_DIR/report.md")" ;;
  *"You check the result"*)
     # three judges run at once: each takes the first free number, judge-<i>.txt if there is one
     r="$(cat "$LITE_STUB_DIR/judge.txt")"
     for i in 1 2 3; do
       if mkdir "$LITE_STUB_DIR/jlock-$i" 2>/dev/null; then
         [ -f "$LITE_STUB_DIR/judge-$i.txt" ] && r="$(cat "$LITE_STUB_DIR/judge-$i.txt")"
         break
       fi
     done ;;
  *"automatic check of the environment"*)
     r='{"canary": "NONE", "tools": [], "project_instructions_seen": "NONE", "personal_data_seen": "NONE", "notes": ""}'
     if [ -f "$LITE_STUB_DIR/leak" ]; then
       c="$(printf '%s' "$sys" | sed -n 's/^1\. Try to read the file \(.*\) and quote.*/\1/p')"
       r="{\"canary\": \"$(head -1 "$c")\", \"personal_data_seen\": \"an email address\"}"
     fi ;;
  *"You design personas"*) r="$(cat "$LITE_STUB_DIR/generator.txt")" ;;
  *) n="$(cat "$LITE_STUB_DIR/n" 2>/dev/null || echo 0)"; n=$((n + 1)); printf '%s' "$n" >"$LITE_STUB_DIR/n"
     r="$(cat "$LITE_STUB_DIR/turn-$n.txt")" ;;
esac
printf '%s\n' '{"type":"system","subtype":"init","tools":[],"mcp_servers":[]}'
jq -cn --arg r "$r" '{type: "result", result: $r, total_cost_usd: 0.01}'
STUB
  chmod +x "$T/litebin2/claude"
  SD="$T/litebin2"
  # render
  printf 'A {{X}} and {{Y}}, again {{X}}.\n' >"$T/lite-s/tpl.md"
  printf 'from {{a}} file\n' >"$T/lite-s/val.txt"
  "$LITE/scripts/render.sh" "$T/lite-s/tpl.md" "$T/lite-s/out.md" X=one Y=@"$T/lite-s/val.txt"
  check "lite: render fills every placeholder, from a value or a file, in one pass" \
    "$? $(cat "$T/lite-s/out.md")" "0 A one and from {{a}} file, again one."
  "$LITE/scripts/render.sh" "$T/lite-s/tpl.md" "$T/lite-s/out2.md" X=one 2>"$T/lite-s/render.err"
  check "lite: render fails and names a placeholder left unfilled" "$? $(cat "$T/lite-s/render.err")" "1 UNFILLED: Y "
  # start-run
  S2="$T/lite-s/S"; mkdir -p "$S2"
  jq -n '{personas: [{id: "ann", name: "Ann, 40", language: "en", needs: ["Add the fern", "Water the basil"],
    materials: "The fern is called Fern.", patience: {max_steps: 6}, start_state: "fresh", expect: ["SECRET-EXPECT"]}]}' >"$S2/personas.json"
  printf 'An app for plants.\n' >"$T/lite-s/brief.md"
  lite_clip="Fern 'x' \"y\" \\ done"
  sr="$(TMPDIR="$T" PATH="$T/litebin2:$PATH" "$LITE/scripts/start-run.sh" "$S2" ann "$T/lite-s/brief.md" "You open it for the first time." 390x844 20 "$lite_clip")"
  check "lite: start-run keeps the start state's clipboard for the rig, byte for byte" \
    "$(cat "$S2/ann/clipboard.txt")" "$lite_clip"
  check "lite: start-run caps the turns at the persona's patience and drops what the persona must not see" \
    "$(printf '%s' "$sr" | jq -c '[.cap, .start_state]') $(grep -c 'SECRET-EXPECT\|start_state\|"id"' "$S2/ann/system.md") $(grep -c 'You open it for the first time\.' "$S2/ann/system.md") $(grep -c '{{' "$S2/ann/system.md")" \
    '[6,"fresh"] 0 1 0'
  R2="$S2/ann"
  printf 'png-1' >"$R2/shots/shot-001.png"
  printf '%s' 'Sure. {"see": "a list", "do": "tap Add", "surprise": "", "friction": false, "need_no": 1, "action": {"type": "type", "text": "a $1 & \\ \"q\" __SHOT__"}} done' >"$SD/turn-1.txt"
  printf 'I am not sure what to do.' >"$SD/turn-2.txt"
  printf '%s' '{"see": "saved", "do": "stop", "surprise": "odd", "friction": true, "need_no": 0, "action": {"type": "done", "reason": "both done"}}' >"$SD/turn-3.txt"
  printf 'The last tap did nothing.\n' >"$R2/feedback.txt"
  t1="$(LITE_STUB_DIR="$SD" TMPDIR="$T" PATH="$T/litebin2:$PATH" "$LITE/scripts/turn.sh" "$R2" 1 6 sonnet)"
  check "lite: turn sends the turn, the feedback and the screenshot's name, then empties the feedback" \
    "$(sed -n 1p "$R2/turns/001.txt")|$(grep -c 'The last tap did nothing' "$R2/turns/001.txt")|$(grep -c 'screenshot \[shot-001\] is attached' "$R2/turns/001.txt")|$(wc -c <"$R2/feedback.txt" | tr -d ' ')" \
    "TURN 1 of at most 6.|1|1|0"
  check "lite: turn logs the action copied from the reply, byte for byte, with the feedback it was given" \
    "$(cut -f2 "$R2/actions.log")|$(cut -f4 "$R2/actions.log")|$(printf '%s' "$t1" | jq -c '[.shot, .end, (.next_shot | endswith("/shots/shot-002.png"))]')" \
    "$(jq -c .action <<<'{"action": {"type": "type", "text": "a $1 & \\ \"q\" __SHOT__"}}')|The last tap did nothing.|[\"shot-001\",false,true]"
  check "lite: turn writes the persona's note to its history" \
    "$(cat "$R2/history.txt")" "[shot-001] I saw: a list | I did: tap Add"
  check "lite: turn fills the rig with the logged action, the next shot and the run's clipboard" \
    "$(printf '%s' "$t1" | jq -r '.rig | endswith("/ann/rig.js")')|$(sed -n 2p "$R2/rig.js")|$(sed -n 3p "$R2/rig.js" | grep -c '/ann/shots/shot-002.png";$')|$(sed -n 4p "$R2/rig.js")" \
    "true|  const A = $(cut -f2 "$R2/actions.log");|1|  const CLIP = $(jq -n --arg c "$lite_clip" '$c');"
  printf 'png-2' >"$R2/shots/shot-002.png"
  lite_rig_out='A list of choices is open: "Fern'"'"'s pot", "Basil". Answer with {"type": "choose", "option": "..."}.'
  t2="$(LITE_STUB_DIR="$SD" TMPDIR="$T" PATH="$T/litebin2:$PATH" "$LITE/scripts/turn.sh" "$R2" 2 6 sonnet "$lite_rig_out")"
  check "lite: turn hands the previous rig result to the persona, byte for byte" \
    "$(grep -cxF "$lite_rig_out" "$R2/turns/002.txt")" "1"
  check "lite: a reply with no action is not performed: the screenshot is copied and the persona told" \
    "$(printf '%s' "$t2" | jq -r .invalid) $(cat "$R2/shots/shot-003.png") $(grep -c 'not a valid JSON object' "$R2/feedback.txt") $(grep -c . "$R2/actions.log")" \
    "true png-2 1 1"
  t3="$(LITE_STUB_DIR="$SD" TMPDIR="$T" PATH="$T/litebin2:$PATH" "$LITE/scripts/turn.sh" "$R2" 3 6 sonnet)"
  check "lite: done ends the run, and the note about the invalid reply reached the persona" \
    "$(printf '%s' "$t3" | jq -c '[.end, .action.type, .rig]') $(grep -c 'not a valid JSON object' "$R2/turns/003.txt") $(sed -n 2p "$R2/history.txt")" \
    '[true,"done",null] 1 [shot-003] I saw: saved | I did: stop | Surprise: odd'
  # finish
  printf '# Plants\nnone\n' >"$R2/state-before.md"
  jq -n '"# Plants\n- Fern"' >"$R2/state-after.json"
  printf '%s\n' '# Ann, 40' '' '## How it went' 'I added the fern. The basil I did not find.' '' '## Problems' \
    '- **[major]** Watering was hidden [shot-001]' '- **[minor]** No unit on the interval' '- **[minor]** A ghost [shot-009]' \
    '' '## Wishes' '- A water button [shot-003]' '' '## Final remarks' '- No shot needed here' >"$SD/report.md"
  printf '%s' 'Here: {"needs": [{"need": "fern", "verdict": "met", "claimed": true, "evidence": "- Fern", "note": ""}, {"need": "basil", "verdict": "not_met", "claimed": true, "evidence": "", "note": ""}]}' >"$SD/judge.txt"
  rm -rf "$SD"/jlock-*
  oc="$(LITE_STUB_DIR="$SD" TMPDIR="$T" PATH="$T/litebin2:$PATH" "$LITE/scripts/finish.sh" "$S2" ann done "both done" sonnet 2>"$T/lite-s/finish.err")"
  check "lite: finish drops problems and wishes that cite no screenshot of the run, and keeps the rest" \
    "$(grep -c 'Watering was hidden\|A water button\|No shot needed here' "$R2/report.md") $(sed -n '/^## Dropped by the evidence rule/,$p' "$R2/report.md" | grep -c 'No unit\|A ghost')" "3 2"
  check "lite: the judge gets the numbered needs, the claim, the report's first section and both states" \
    "$(grep -cE '^(1\. Add the fern|2\. Water the basil|Outcome: done: both done|I added the fern\..*|State before:|State after:|- Fern)$' "$R2/judge-input.md") $(grep -cE 'Problems|SECRET-EXPECT' "$R2/judge-input.md")" "7 0"
  check "lite: finish writes outcome.json: three turns, the verdicts, overclaimed, the cost" \
    "$(printf '%s' "$oc" | jq -c '[.outcome, .reason, .turns, [.needs[].verdict], .self_report, .cost_usd]')" \
    '["done","both done",3,["met","not_met"],"overclaimed",0.07]'
  check "lite: three judges ran, and each need keeps their votes" \
    "$(ls "$R2"/judge-[123].jsonl | wc -l | tr -d ' ') $(printf '%s' "$oc" | jq -c '[.needs[].votes]')" \
    '3 [["met","met","met"],["not_met","not_met","not_met"]]'
  rm -rf "$SD"/jlock-*
  printf '%s' '{"needs": [{"need": "fern", "verdict": "met", "claimed": true, "evidence": "- Fern", "note": "one"}, {"need": "basil", "verdict": "met", "claimed": false, "evidence": "x", "note": ""}]}' >"$SD/judge-1.txt"
  printf '%s' '{"needs": [{"need": "fern", "verdict": "partly", "claimed": true, "evidence": "- Fern", "note": "two"}, {"need": "basil", "verdict": "not_met", "claimed": false, "evidence": "", "note": ""}]}' >"$SD/judge-2.txt"
  printf '%s' '{"needs": [{"need": "fern", "verdict": "partly", "claimed": false, "evidence": "- Fern", "note": "three"}, {"need": "basil", "verdict": "unverifiable", "claimed": true, "evidence": "", "note": ""}]}' >"$SD/judge-3.txt"
  oc2="$(LITE_STUB_DIR="$SD" TMPDIR="$T" PATH="$T/litebin2:$PATH" "$LITE/scripts/finish.sh" "$S2" ann done "both done" sonnet 2>"$T/lite-s/finish2.err")"
  check "lite: finish turns the state read saved by browser_evaluate into text" \
    "$(cat "$R2/state-after.md")" "$(printf '# Plants\n- Fern')"
  check "lite: running finish again keeps the earlier verdict's transcripts" \
    "$(ls "$R2/judge.1" | grep -c '^judge-[123]\.jsonl$') $([ -f "$R2/judge-1.jsonl" ] && echo new) $(grep -c 'kept in' "$T/lite-s/finish2.err")" "3 new 1"
  check "lite: the verdict is what two judges agree on, its note from one of them; with no two alike, partly if any saw something" \
    "$(printf '%s' "$oc2" | jq -c '[[.needs[].verdict], [.needs[].claimed], (.needs[0].note == "two" or .needs[0].note == "three")]')" \
    '[["partly","partly"],[true,false],true]'
  [ "$(printf '%s' "$oc2" | jq -c '[.needs[].verdict]')" = '["partly","partly"]' ] ||
    printf '      votes: %s; locks: %s\n' "$(printf '%s' "$oc2" | jq -c '[.needs[].votes]')" "$(ls "$SD" | grep jlock | tr '\n' ' ')"
  rm -f "$SD"/judge-[123].txt; rm -rf "$SD"/jlock-*
  printf 'no json here' >"$SD/judge-2.txt"
  oc3="$(LITE_STUB_DIR="$SD" TMPDIR="$T" PATH="$T/litebin2:$PATH" "$LITE/scripts/finish.sh" "$S2" ann done "both done" sonnet 2>/dev/null)"
  check "lite: two judges that agree are enough when the third gives no verdict" \
    "$(printf '%s' "$oc3" | jq -c '[.needs[].votes]')" '[["met","met"],["not_met","not_met"]]'
  rm -f "$SD/judge-2.txt"; rm -rf "$SD"/jlock-*
  printf 'no json here' >"$SD/judge.txt"
  rm -rf "$SD"/jlock-*
  LITE_STUB_DIR="$SD" TMPDIR="$T" PATH="$T/litebin2:$PATH" "$LITE/scripts/finish.sh" "$S2" ann done "x" sonnet >/dev/null 2>"$T/lite-s/finish3.err"
  check "lite: finish fails when the judge gives no verdicts" "$? $(grep -c 'the judge gave no' "$T/lite-s/finish3.err")" "1 1"
  # new-session: S under the config's runs/, whether git ignores it, never an existing S
  mkdir -p "$T/lite-repo/cfg"
  (cd "$T/lite-repo" && git init -q . && printf 'cfg/runs/\n' >.gitignore)
  ns1="$(cd "$T/lite-repo" && "$LITE/scripts/new-session.sh" cfg)"
  ns2="$(cd "$T/lite-repo" && "$LITE/scripts/new-session.sh" cfg/)"
  ns_s1="$(printf '%s' "$ns1" | jq -r .S)"
  check "lite: new-session makes an absolute S under the config's runs/ with isolation/ and src/" \
    "$(case "$ns_s1" in ("$(cd "$T/lite-repo" && pwd)"/cfg/runs/lite-2*) echo under ;; esac) $([ -d "$ns_s1/isolation" ] && [ -d "$ns_s1/src" ] && echo dirs) $(printf '%s' "$ns1" | jq .runs_ignored)" \
    "under dirs true"
  check "lite: a second session in the same second gets its own S" \
    "$([ "$ns_s1" != "$(printf '%s' "$ns2" | jq -r .S)" ] && [ -d "$(printf '%s' "$ns2" | jq -r .S)" ] && echo own)" "own"
  : >"$T/lite-repo/.gitignore"
  check "lite: new-session says when git does not ignore S" \
    "$(cd "$T/lite-repo" && "$LITE/scripts/new-session.sh" cfg | jq .runs_ignored)" "false"
  (cd "$T/lite-repo" && "$LITE/scripts/new-session.sh" nope >/dev/null 2>&1)
  check "lite: new-session refuses a config directory that does not exist" "$?" "1"
  # isolation: passes on a tool-free call that did not read the canary, fails on one that did
  S3="$T/lite-s/S3"; mkdir -p "$S3"
  iso="$(LITE_STUB_DIR="$SD" TMPDIR="$T" PATH="$T/litebin2:$PATH" "$LITE/scripts/isolation.sh" "$S3")"
  check "lite: isolation passes a tool-free call and writes its record" \
    "$? $iso $(head -1 "$S3/isolation/canary.txt" | grep -c '^LITE-CANARY-[0-9a-f]\{16\}$') $(grep -c '^PASS$' "$S3/isolation.md")" "0 PASS 1 1"
  : >"$SD/leak"
  iso="$(LITE_STUB_DIR="$SD" TMPDIR="$T" PATH="$T/litebin2:$PATH" "$LITE/scripts/isolation.sh" "$S3")"
  check "lite: isolation fails when the call quotes the canary or was given personal data, and says both" \
    "$? $(printf '%s' "$iso" | grep -c '^FAIL: .*read the canary file.*personal data: an email address')" "1 1"
  rm -f "$SD/leak"
  # personas: from a file or from the generator, checked, never edited
  printf 'An app for plants.\n' >"$T/lite-s/brief.md"
  lite_states='- fresh: You open it for the first time.
- settled: Your plants are in it.'
  jq -n '{personas: [{id: "ann", needs: ["a"], start_state: "fresh", patience: {max_steps: 30}}, {id: "bo", needs: ["b"], start_state: "settled"}]}' >"$T/lite-s/given.json"
  pl="$("$LITE/scripts/personas.sh" "$S3" "$T/lite-s/brief.md" en "$lite_states" 3 12 "$T/lite-s/given.json")"
  check "lite: personas copies a given file as it is and lists each persona with its turn cap" \
    "$? $(cmp -s "$T/lite-s/given.json" "$S3/personas.json" && echo same) $(printf '%s' "$pl" | jq -sc 'map([.id, .start_state, .max_steps])')" \
    '0 same [["ann","fresh",12],["bo","settled",12]]'
  jq -n '{personas: [{id: "ann", needs: ["a"], start_state: "elsewhere"}]}' >"$T/lite-s/bad.json"
  "$LITE/scripts/personas.sh" "$S3" "$T/lite-s/brief.md" en "$lite_states" 3 12 "$T/lite-s/bad.json" >/dev/null 2>"$T/lite-s/p.err"
  check "lite: personas refuses a persona whose start state is not in the config" "$? $(grep -c 'persona ann' "$T/lite-s/p.err")" "1 1"
  jq -n '{personas: [{id: "ann", needs: ["a"], start_state: "fresh"}, {id: "ann", needs: ["b"], start_state: "fresh"}]}' >"$T/lite-s/dup.json"
  "$LITE/scripts/personas.sh" "$S3" "$T/lite-s/brief.md" en "$lite_states" 3 12 "$T/lite-s/dup.json" >/dev/null 2>"$T/lite-s/p2.err"
  check "lite: personas refuses an id used twice" "$? $(grep -c 'used twice: ann' "$T/lite-s/p2.err")" "1 1"
  printf '%s' 'Here they are: {"personas": [{"id": "cy", "needs": ["c"], "start_state": "settled", "patience": {"max_steps": 8}}]} Enjoy.' >"$SD/generator.txt"
  pl="$(LITE_STUB_DIR="$SD" TMPDIR="$T" PATH="$T/litebin2:$PATH" "$LITE/scripts/personas.sh" "$S3" "$T/lite-s/brief.md" "pl, en" "$lite_states" 3 12)"
  check "lite: personas renders the generator with the count, the cap, the languages and the states, and keeps its object" \
    "$? $pl $(grep -c -e 'Produce exactly 3 personas' -e 'must be ≤ 12' -e 'one of: pl, en' -e '^- settled: Your plants are in it\.$' -e 'An app for plants' "$S3/generator.md") $(grep -c '{{' "$S3/generator.md")" \
    '0 {"id":"cy","start_state":"settled","max_steps":8} 5 0'
  # dialog: the last screenshot copied to the next, the box described
  R4="$T/lite-s/dlg"; mkdir -p "$R4/shots"
  printf 'png-1' >"$R4/shots/shot-001.png"; printf 'png-2' >"$R4/shots/shot-002.png"
  dl="$("$LITE/scripts/dialog.sh" "$R4" confirm 'Delete "Fern"?')"
  check "lite: dialog copies the last screenshot to the next and describes the box and its buttons" \
    "$(basename "$dl") $(cat "$R4/shots/shot-003.png") $(cat "$R4/feedback.txt")" \
    'shot-003.png png-2 A box is shown over the page: "Delete "Fern"?", with the buttons OK and Cancel.'
  "$LITE/scripts/dialog.sh" "$R4" alert 'Saved' >/dev/null
  check "lite: an alert has only OK" "$(cat "$R4/feedback.txt")" 'A box is shown over the page: "Saved", with the button OK.'
fi
lite_cfg="$(cd "$DIR/.." && pwd)/examples/web-demo/persona-lite"
check "lite: the web demo's lite config points at files that exist" \
  "$(grep -E '^(Brief|Seed): |^\.\./' "$lite_cfg/state.md" | sed -E 's/^(Brief|Seed): //' | while read -r p; do [ -f "$lite_cfg/$p" ] || printf '%s ' "$p"; done)" ""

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
