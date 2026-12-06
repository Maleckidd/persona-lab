# shellcheck shell=bash
#
# Calibration on seeded defects: how much of what is wrong do the personas
# actually catch?
#
# The study owner builds the app with a handful of usability defects planted on
# purpose, lists them in a manifest, and runs a normal session on that build
# with --seeded <manifest.json>. Nobody in the session knows about the manifest:
# the personas cannot see any file, and the synthesis is written before the
# scoring. A scorer then compares the manifest with what the personas reported
# and gives recall — the mutation-testing idea, applied to a usability test.
#
# The manifest:
#   {"build": "free text: which build, which patch",
#    "defects": [{"id": "S1", "screen": "where it is, in user terms",
#                 "defect": "what was changed", "symptom": "what a user would run into"}]}
#
# Recall is measured on the personas' own reports, never on the synthesis: the
# synthesis reads the repository and could come across the manifest there.
#
# A session with an expert pass (expert.json, lib/expert.sh) is scored twice:
# the personas exactly as without it, then the expert by a call of its own,
# into seeded-score-expert.json. seeded-score.md then has one more column and
# one more paragraph; the personas' numbers never take in the expert's.
#
# Source after common.sh and load_config.

# seeded_evidence <session-dir> — everything the personas said, per run.
seeded_evidence() {
  local session="$1" d rel f
  for d in "$session"/*/run-*/; do
    [ -f "$d/report.md" ] || continue
    rel="${d#"$session"/}"
    printf '## %s (outcome: %s)\n\n### Report\n\n' "${rel%/}" "$(jq -r '.outcome // "?"' "$d/summary.json" 2>/dev/null)"
    # Bullets without screenshot evidence were rejected; they do not count here either.
    sed '/^## Odrzucone/,$d' "$d/report.md"
    printf '\n### Turn notes\n\n'
    for f in "$d"/steps/shot-*.json; do
      [ -f "$f" ] || continue
      jq -r --arg sid "$(basename "$f" .json)" '"[\($sid)] saw: \(.see // "") | did: \(.do // "")" +
        (if (.surprise // "") != "" then " | surprise: \(.surprise)" else "" end)' "$f"
    done
    printf '\n'
  done
}

# seeded_join <scorer-reply-json> <manifest.json> <default-json> — the score:
# the manifest's defects, each with the scorer's verdict, joined so that a
# defect the scorer skipped still shows up, with <default-json> (missed), and
# the counts over them. One join for the personas and for the expert.
seeded_join() {
  jq -n --argjson score "$1" --slurpfile manifest "$2" --argjson default "$3" '
    ($score.defects | map({key: .id, value: .}) | from_entries) as $by |
    [$manifest[0].defects[] | . + ($by[.id] // $default) |
      .verdict |= (if IN("reported", "noticed", "missed", "not_exercised") then . else "missed" end)] as $rows |
    ([$rows[] | select(.verdict != "not_exercised")] | length) as $reachable |
    ([$rows[] | select(.verdict == "reported")] | length) as $reported |
    ([$rows[] | select(.verdict == "noticed")] | length) as $noticed |
    {build: ($manifest[0].build // ""), total: ($rows | length), reachable: $reachable,
     reported: $reported, noticed: $noticed,
     missed: ([$rows[] | select(.verdict == "missed")] | length),
     not_exercised: ([$rows[] | select(.verdict == "not_exercised")] | length),
     recall: (if $reachable > 0 then ($reported / $reachable * 100 | round / 100) else null end),
     recall_with_noticed: (if $reachable > 0 then (($reported + $noticed) / $reachable * 100 | round / 100) else null end),
     defects: $rows}'
}

# score_seeded <session-dir> <manifest.json> — writes seeded-score.json and
# seeded-score.md into the session; with an expert pass in it, also
# seeded-score-expert.json (score_seeded_expert).
score_seeded() {
  local session="$1" manifest="$2" sys out
  jq -e '.defects | length > 0' "$manifest" >/dev/null 2>&1 || die "$manifest has no \"defects\" — see engine/templates/seeded.json"
  sys="$session/seeded-score-system.md"
  T_LANG="$SYNTHESIS_LANG" render_template "$(prompt_file seeded-score.md)" >"$sys"
  log "scoring $(jq '.defects | length' "$manifest") seeded defects ($MODEL_SCORER, no tools)…"
  out="$(user_message "# Planted defects

$(jq -r '.defects[] | "- \(.id) — screen: \(.screen // "?") — defect: \(.defect) — symptom: \(.symptom // "?")"' "$manifest")

# What the personas reported and noted

$(seeded_evidence "$session")

Reply with one JSON object only." |
    MAX_BUDGET_PER_CALL="$MAX_BUDGET_SYNTHESIS" isolated_claude "$MODEL_SCORER" "$sys" "$session/seeded-score.jsonl" | extract_json)"
  jq -e '.defects | type == "array"' <<<"${out:-null}" >/dev/null 2>&1 || {
    log "WARNING: the scorer gave no usable answer — see $session/seeded-score.jsonl; redo only the scoring with --score-only $session --seeded <manifest>"
    return 1
  }
  seeded_join "$out" "$manifest" '{"verdict": "missed", "runs": [], "quote": ""}' >"$session/seeded-score.json"
  # The expert's column, from a call of its own. A score left over from an
  # expert pass that is no longer there would be a column nobody earned.
  if [ -s "$session/expert.json" ]; then
    score_seeded_expert "$session" "$manifest" || true
  else
    rm -f "$session/seeded-score-expert.json"
  fi
  render_seeded_md "$session"
  log "seeded calibration → $session/seeded-score.md (recall $(jq -r '"\(.reported)/\(.reachable)"' "$session/seeded-score.json"))"
}

# render_seeded_md <session-dir> — seeded-score.md from seeded-score.json, in
# SYNTHESIS_LANG. With seeded-score-expert.json next to it, one paragraph on
# the expert's recall after the personas' and an Expert column after their
# verdict; without it, the file is what it was before the expert pass came.
render_seeded_md() {
  local session="$1" x expert=null
  x="$session/seeded-score-expert.json"
  [ -s "$x" ] && expert="$(jq -c . "$x" 2>/dev/null)"
  [ -n "$expert" ] || expert=null
  {
    if [ "$SYNTHESIS_LANG" = pl ]; then
      printf '## Kalibracja na zasianych defektach\n\n'
      jq -r '"Build: \(.build)\n\n**Recall: \(.reported)/\(.reachable)" + (if .recall != null then " = \(.recall)" else "" end) +
        "** (zgłoszone w raportach person; mianownik bez defektów, do których nikt nie dotarł). " +
        "Z samym zauważeniem w notatkach: \(.reported + .noticed)/\(.reachable). " +
        "Poza zasięgiem tej sesji: \(.not_exercised) z \(.total).\n\n" +
        "To miara na \(.total) defektach, więc przedział niepewności jest szeroki; porównuj ją między sesjami, nie traktuj jak odsetka.\n"' "$session/seeded-score.json"
      if [ "$expert" != null ]; then
        jq -r '"**Ekspert: \(.reported)/\(.reachable)" + (if .recall != null then " = \(.recall)" else "" end) +
          "** (zgłoszone w ustaleniach eksperta albo w hipotezach, które potwierdził; osobne wywołanie oceniające expert.json, poza recall person). " +
          "Z samym zauważeniem w notatkach: \(.reported + .noticed)/\(.reachable). " +
          "Poza zasięgiem jego przejścia: \(.not_exercised) z \(.total).\n"' <<<"$expert"
        printf '\n| ID | Ekran | Defekt | Wynik | Ekspert | Przebiegi | Cytat |\n|---|---|---|---|---|---|---|\n'
      else
        printf '\n| ID | Ekran | Defekt | Wynik | Przebiegi | Cytat |\n|---|---|---|---|---|---|\n'
      fi
    else
      printf '## Calibration on seeded defects\n\n'
      jq -r '"Build: \(.build)\n\n**Recall: \(.reported)/\(.reachable)" + (if .recall != null then " = \(.recall)" else "" end) +
        "** (reported by the personas; defects nobody reached are left out of the denominator). " +
        "Counting what was only noticed in the turn notes: \(.reported + .noticed)/\(.reachable). " +
        "Out of this session'"'"'s reach: \(.not_exercised) of \(.total).\n\n" +
        "This is a measure over \(.total) defects, so its uncertainty is wide; compare it between sessions, do not read it as a rate.\n"' "$session/seeded-score.json"
      if [ "$expert" != null ]; then
        jq -r '"**Expert pass: \(.reported)/\(.reachable)" + (if .recall != null then " = \(.recall)" else "" end) +
          "** (reported in the expert'"'"'s findings or in a hypothesis it confirmed; scored on expert.json by a call of its own, never part of the personas'"'"' recall). " +
          "Counting what it only noted: \(.reported + .noticed)/\(.reachable). " +
          "Out of its walk'"'"'s reach: \(.not_exercised) of \(.total).\n"' <<<"$expert"
        printf '\n| ID | Screen | Defect | Verdict | Expert | Runs | Quote |\n|---|---|---|---|---|---|---|\n'
      else
        printf '\n| ID | Screen | Defect | Verdict | Runs | Quote |\n|---|---|---|---|---|---|\n'
      fi
    fi
    jq -r --argjson expert "$expert" 'def cell: tostring | gsub("\\|"; "\\|") | gsub("\n"; " ");
      (if $expert == null then null else ($expert.defects | map({key: .id, value: .}) | from_entries) end) as $x |
      .defects[] | "| \(.id) | \(.screen // "" | cell) | \(.defect | cell) | \(.verdict) | " +
        (if $x == null then "" else (($x[.id] // {}) | if .verdict == null then "—"
          else .verdict + ((.where // []) | if type == "array" and length > 0 then " (\(map(tostring) | join(", ")))" else "" end) end | cell) + " | " end) +
        "\((.runs // []) | join(", ") | cell) | \(.quote // "" | cell) |"' "$session/seeded-score.json"
  } >"$session/seeded-score.md"
}

# seeded_expert_evidence <session-dir> — everything the expert pass said: its
# findings with a screenshot of its walk (rejected ones do not count, as a
# persona's rejected bullets do not), each hypothesis with its verdict and
# note, and the walk's turn notes. Nothing a persona wrote.
seeded_expert_evidence() {
  local session="$1" f
  jq -r '"## The expert'"'"'s walk (outcome: \(.outcome // "?"), \(.steps // 0) steps)", "",
    "### Findings", "",
    (if (.findings // []) | length == 0 then "None." else
      (.findings[] | "- \(.id) [\(.kind // "other"), \(.severity // "no severity")] screen: \(.screen // "?") — \(.title). Heuristic: \(.heuristic // ""). \(.detail // "") (evidence: \((.evidence // []) | join(", ")))") end),
    "", "### Hypotheses from the personas'"'"' funnel, as checked on the app", "",
    (if (.hypotheses // []) | length == 0 then "None." else
      (.hypotheses[] | "- \(.id) — \(.verdict): \(.hypothesis) Expert'"'"'s note: \(.note // "") (evidence: \((.evidence // []) | join(", ")))") end)' \
    "$session/expert.json"
  printf '\n### Turn notes\n\n'
  for f in "$session"/expert/steps/shot-*.json; do
    [ -f "$f" ] || continue
    jq -r --arg sid "$(basename "$f" .json)" '"[\($sid)] saw: \(.see // "") | did: \(.do // "")" +
      (if (.surprise // "") != "" then " | wrong or missing: \(.surprise)" else "" end)' "$f"
  done
}

# score_seeded_expert <session-dir> <manifest.json> — the expert's own score,
# from its own call (seeded-score-expert.md), into seeded-score-expert.json.
# Leaves seeded-score.json alone; render_seeded_md shows both.
score_seeded_expert() {
  local session="$1" manifest="$2" sys out
  rm -f "$session/seeded-score-expert.json"
  jq -e '.defects | length > 0' "$manifest" >/dev/null 2>&1 || die "$manifest has no \"defects\" — see engine/templates/seeded.json"
  [ -s "$session/expert.json" ] || {
    log "WARNING: $session has no expert.json — no expert score"
    return 1
  }
  sys="$session/seeded-score-expert-system.md"
  T_LANG="$SYNTHESIS_LANG" render_template "$(prompt_file seeded-score-expert.md)" >"$sys"
  log "scoring the expert pass on the seeded defects ($MODEL_SCORER, no tools)…"
  out="$(user_message "# Planted defects

$(jq -r '.defects[] | "- \(.id) — screen: \(.screen // "?") — defect: \(.defect) — symptom: \(.symptom // "?")"' "$manifest")

# What the expert reported and noted

$(seeded_expert_evidence "$session")

Reply with one JSON object only." |
    MAX_BUDGET_PER_CALL="$MAX_BUDGET_SYNTHESIS" isolated_claude "$MODEL_SCORER" "$sys" "$session/seeded-score-expert.jsonl" | extract_json)"
  jq -e '.defects | type == "array"' <<<"${out:-null}" >/dev/null 2>&1 || {
    log "WARNING: the expert's scorer gave no usable answer — see $session/seeded-score-expert.jsonl"
    return 1
  }
  seeded_join "$out" "$manifest" '{"verdict": "missed", "where": [], "quote": ""}' >"$session/seeded-score-expert.json"
  log "expert's seeded calibration → $session/seeded-score-expert.json (recall $(jq -r '"\(.reported)/\(.reachable)"' "$session/seeded-score-expert.json"))"
}
