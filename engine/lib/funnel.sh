# shellcheck shell=bash
#
# The need funnel: for each need of each run, how far it got (its stage) and
# the screenshot where it was lost. No model call: everything is counted from
# the run's own files, the need number the persona gave each step (need_no in
# steps/shot-NNN.json), the judge's outcome.json, summary.json and the screen
# texts each screenshot came with (steps/shot-NNN.hints.txt).
#
# It says where a need was lost, not why, and it is only as good as the
# persona's own need_no labels.
#
# Per run, funnel.json: written at the end of run_persona, rewritten by
# write_funnel. Per session, funnel.md: written before the synthesis, which
# reads it. Runs recorded before the funnel still get both; what they did not
# record is "unknown", never a guess.
#
# Source after common.sh and verify.sh (run_taint).

# need_no_valid($n), for jq: a step's need number as the funnel counts it.
# 1..N is a need of the persona's list, 0 is none (looking around). A quoted
# number counts (models quote numbers); anything else is null, an unknown step.
FUNNEL_JQ_DEFS='def need_no_valid($n):
  if type == "number" and . == floor and . >= 0 and . <= $n then .
  elif type == "string" and test("^[0-9]+$") and (tonumber <= $n) then tonumber
  else null end;'

# normalize_need_no <number-of-needs> — the persona's reply on stdin, printed
# with need_no checked: kept, turned into a number, or null. The key is always
# there afterwards; nothing else changes. A wrong value costs no turn.
normalize_need_no() {
  jq -c --argjson n "$1" "$FUNNEL_JQ_DEFS"' .need_no |= need_no_valid($n)'
}

# funnel_stages_load — the app's flow stages, from FUNNEL_STAGES_FILE (default
# $CONFIG_DIR/funnel-stages.json), into FUNNEL_STAGES as a JSON array of
# {id, label, pattern}; '[]' when the config has none, or an empty file. A
# bad file ends the session before anything runs, naming the bad entry: a
# pattern that does not compile would otherwise only show up as a funnel.json
# missing from every run.
funnel_stages_load() {
  local file="${FUNNEL_STAGES_FILE:-$CONFIG_DIR/funnel-stages.json}" problem
  FUNNEL_STAGES='[]'
  if [ ! -f "$file" ]; then
    [ -z "${FUNNEL_STAGES_FILE:-}" ] || die "FUNNEL_STAGES_FILE: no such file: $file"
    return 0
  fi
  if [ -z "$(tr -d '[:space:]' <"$file")" ]; then
    log "funnel: $file is empty — no flow stages"
    return 0
  fi
  problem="$(jq -r '
    def problems:
      if type != "array" then "it is not a JSON array of stages"
      else
        (to_entries[] | .key as $k | .value |
          if type != "object" then "entry \($k + 1) is not an object"
          elif (.id | type) != "string" or .id == "" then "entry \($k + 1) has no id"
          elif has("label") and (.label | type) != "string" then "stage \(.id): the label is not a string"
          elif (.pattern | type) != "string" or .pattern == "" then "stage \(.id): no pattern (a non-empty string)"
          elif (.pattern as $p | try ("" | test($p; "i") | false) catch true) then "stage \(.id): the pattern is not a valid regular expression"
          else empty end),
        (group_by(.id)[] | select(length > 1) | "stage \(.[0].id) is listed more than once")
      end;
    first(problems) // empty' "$file")" || die "$file is not valid JSON"
  [ -z "$problem" ] || die "$file: $problem"
  FUNNEL_STAGES="$(jq -c 'map({id, label: (.label // .id), pattern})' "$file")"
  log "funnel: flow stages $(jq -r 'map(.id) | join(", ")' <<<"$FUNNEL_STAGES") (from $file)"
  # The stages match the screen texts the persona was given, and with
  # UI_HINTS=none it is given none (on the web, only the browser's notes).
  [ "${UI_HINTS:-text}" != none ] ||
    log "WARNING: funnel: UI_HINTS=none saves no screen texts, so the flow stages will hardly ever be reached"
}

# run_funnel <run-dir> — prints the run's funnel.json. Reads only the run's
# files (and the session's personas.json when the run has no persona.json);
# fails when summary.json cannot be read. What a run collects (its screen
# texts can run to megabytes) goes to jq on stdin, never as an argument: one
# argument is capped at 128 KiB on Linux.
run_funnel() {
  local run="${1%/}" summary steps hints sids="" needs judge taint f
  local step_files=() hint_files=()
  summary="$(jq -c . "$run/summary.json")" && [ -n "$summary" ] || return 1

  for f in "$run"/steps/shot-[0-9][0-9][0-9].json; do
    [ -f "$f" ] && step_files+=("$f")
  done
  # One object per step file. A reply that was not valid JSON left none: that
  # turn is a gap, part of no need.
  steps="$(jq -nc '[inputs | {sid: (input_filename | sub(".*/"; "") | sub("\\.json$"; "")),
    has_no: has("need_no"), need_no, ok: (.performed_ok != false), surprise: (.surprise // "")}]' \
    ${step_files[@]+"${step_files[@]}"} </dev/null)" || return 1

  # The screen texts, one entry per file, an empty file included (the persona
  # got no texts on that screen). No file at all is a run recorded before
  # they were saved: null. awk reads the files one by one, so a last line
  # without its newline stays in its own file.
  for f in "$run"/steps/shot-[0-9][0-9][0-9].hints.txt; do
    [ -f "$f" ] || continue
    hint_files+=("$f")
    sids="$sids,\"$(basename "$f" .hints.txt)\""
  done
  if [ -z "$sids" ]; then
    hints=null
  else
    hints="$(awk 'length($0) { s = FILENAME; sub(/.*\//, "", s); sub(/\.hints\.txt$/, "", s); print s "\t" $0 }' "${hint_files[@]}" |
      jq -nRc --argjson sids "[${sids#,}]" '[inputs | split("\t") | {sid: .[0], line: (.[1:] | join("\t"))}] as $l |
        [$sids[] as $sid | {sid: $sid, lines: [$l[] | select(.sid == $sid) | .line]}]')" || return 1
  fi

  # The needs, in the persona's order: the run's persona.json, else the
  # session's personas.json, else the judge's own list, else none.
  needs="$(jq -c '.needs | arrays' "$run/persona.json" 2>/dev/null)"
  [ -n "$needs" ] || needs="$(jq -c --argjson s "$summary" '.personas[]? | select(.id == $s.id) | .needs | arrays' \
    "$run/../../personas.json" 2>/dev/null | head -n 1)"
  [ -n "$needs" ] || needs="$(jq -c '[.needs[]? | .need // ""] | select(length > 0)' "$run/outcome.json" 2>/dev/null)"
  [ -n "$needs" ] || needs='[]'
  judge="$(jq -c '.needs | arrays' "$run/outcome.json" 2>/dev/null)"
  [ -n "$judge" ] || judge='[]'
  # Rig incidents, recomputed from the logs for a summary.json written before
  # they were recorded, as compare.sh does.
  taint="$(jq -c '.taint | arrays' <<<"$summary")"
  [ -n "$taint" ] || taint="$(run_taint "$run")"
  [ -n "$taint" ] || taint='[]'

  printf '%s\n' "$summary" "$steps" "$hints" "$needs" "$judge" "$taint" |
    jq -n --argjson stages "${FUNNEL_STAGES:-[]}" "$FUNNEL_JQ_DEFS"'
    input as $S | input as $steps | input as $hints | input as $needs | input as $judge | input as $taint |
    ($needs | length) as $n |
    ($steps | sort_by(.sid) | map(.need_no |= need_no_valid($n))) as $st |
    # A run recorded before the funnel has no need_no anywhere: where its
    # needs were worked on is unknown, not "never".
    ($st | any(.has_no)) as $tracked |
    [$st[] | select(.need_no != null)] as $known |
    # Segments: maximal runs of consecutive known steps with one need_no. An
    # unknown step is skipped over; a browsing one (0) ends a segment.
    (reduce $known[] as $s ([];
      if length > 0 and .[-1].no == $s.need_no then .[-1].to = $s.sid
      else . + [{no: $s.need_no, from: $s.sid, to: $s.sid}] end)) as $segs |
    # The need the run ended in: its last labelled step. Browsing at the very
    # end (a final reply labelled 0) does not take the run out of it.
    ([$known[] | select(.need_no >= 1)] | last | .need_no) as $last_no |
    def if_tracked(f): if $tracked then f else null end;
    {funnel: 1, id: $S.id, run: $S.run, outcome: $S.outcome, tracked: $tracked,
     judged: (($judge | length) > 0), steps: ($S.steps // ($st | length)),
     unknown_steps: if_tracked([$st[] | select(.need_no == null) | .sid]),
     browsing_steps: if_tracked([$st[] | select(.need_no == 0) | .sid]),
     needs: [range(1; $n + 1) as $i |
       (($judge[$i - 1] | objects) // {}) as $j |
       ($j.verdict // null) as $verdict |
       # Whether the person believed the need done. A run that ran out of
       # turns or broke off declared nothing, and the judge then calls every
       # need claimed by default: that is not a belief, so it is null there.
       (if $S.outcome == "limit" or $S.outcome == "error" then null
        elif $j | has("claimed") then $j.claimed
        else null end) as $claimed |
       [$st[] | select(.need_no == $i)] as $mine |
       if_tracked([$segs[] | select(.no == $i) | {from, to}]) as $segments |
       # The furthest stage. The judge calls a need nobody mentioned claimed,
       # so a claim only counts for a need that was worked on.
       (if $verdict == "met" then "confirmed"
        elif $tracked and ($mine | length) == 0 then "not_started"
        elif $claimed == true then "claimed"
        elif $tracked then "started"
        else "unknown" end) as $stage |
       (($segments // []) | last | .to) as $at |
       (if $stage == "not_started" then "never_started"
        elif $stage == "claimed" then (if $verdict == "partly" or $verdict == "not_met" then "believed_done" else "unknown" end)
        elif $stage == "unknown" then "unknown"
        elif $last_no != $i then "switched"
        elif $S.outcome == "give_up" or ($S.outcome == "done" and $claimed == false) then "gave_up"
        elif $S.outcome == "limit" or $S.outcome == "error" then $S.outcome
        else "unknown" end) as $how |
       # A loss on a rig incident is marked rig?, apart from the losses of the
       # app. In this order: the run started right after a stall; the loss is
       # on a screenshot a stall or slow typing made suspect; slow typing
       # anywhere inside a segment of the need (letters typed for the need may
       # be lost, so the judge may have read a corrupted text; a stall does
       # not corrupt earlier work, so it counts only at the loss); a technical
       # error ended the run (every need of it, not only the one it broke into).
       (if any($taint[]; .kind == "after_stall") then "after_stall"
        elif $at != null and any($taint[]; any(.suspect_steps[]?; . == $at)) then
          first($taint[] | select(any(.suspect_steps[]?; . == $at)) | .kind)
        elif any($taint[] | select(.kind == "slow_typing"); any(.suspect_steps[]?; . as $x |
          any($segments[]?; .from <= $x and $x <= .to))) then "slow_typing"
        elif $S.outcome == "error" then "error"
        else null end) as $rig |
       {no: $i, need: ($needs[$i - 1] // "" | if type == "string" then . else tojson end),
        stage: $stage, verdict: $verdict, claimed: $claimed, segments: $segments,
        steps: if_tracked($mine | length),
        failed_actions: if_tracked([$mine[] | select(.ok | not) | .sid]),
        surprises: if_tracked([$mine[] | select(.surprise != "") | .sid]),
        flags: (if $verdict == "met" and $claimed == false then ["underclaimed"] else [] end),
        loss: (if $stage == "confirmed" then null else {at: $at, how: $how, rig: ($rig != null), rig_reason: $rig} end)}],
     # The flow stages: each one at the first screenshot with a screen-text
     # line its pattern matches, whatever the case.
     flow: (if ($stages | length) == 0 then null
       elif $hints == null then "unknown"
       else
         ($hints | sort_by(.sid)) as $h |
         [$stages[] as $g | {id: $g.id, label: ($g.label // $g.id),
           at: (first($h[] | select(any(.lines[]; test($g.pattern; "i"))) | .sid) // null)}] as $reached |
         {stages: $reached, furthest: ([$reached[] | select(.at != null) | .id] | last)}
       end)}'
}

# write_run_funnel <run-dir> — writes <run-dir>/funnel.json. Never fails the
# run: a run it cannot count is a warning, and no half-written file is left.
write_run_funnel() {
  local run="${1%/}"
  if run_funnel "$run" >"$run/funnel.json.tmp"; then
    mv "$run/funnel.json.tmp" "$run/funnel.json"
  else
    rm -f "$run/funnel.json.tmp"
    log "WARNING: could not count the funnel of $run"
  fi
  return 0
}

# session_funnel <session-dir> — prints funnel.md from the runs' funnel.json
# files, in SYNTHESIS_LANG. Links are relative to the session directory. A run
# directory without summary.json (a session cut short inside it) is named, not
# counted.
session_funnel() {
  local session="${1%/}" d rel video runs="" pl=0
  for d in "$session"/*/run-*/; do
    d="${d%/}"
    [ -d "$d" ] || continue
    rel="${d#"$session"/}"
    if [ ! -f "$d/summary.json" ]; then
      runs="$runs$(jq -nc --arg dir "$rel" '{dir: $dir, unfinished: true}')
"
      continue
    fi
    if [ "$(jq -r .outcome "$d/summary.json" 2>/dev/null)" = skipped ]; then
      runs="$runs$(jq -c '{id, run, skipped: true}' "$d/summary.json")
"
      continue
    fi
    video=""
    if [ -f "$d/video.mp4" ]; then video="$rel/video.mp4"; elif [ -f "$d/video.webm" ]; then video="$rel/video.webm"; fi
    runs="$runs$(jq -c --arg dir "$rel" --arg video "$video" '. + {dir: $dir, video: (if $video == "" then null else $video end)}' \
      "$d/funnel.json" 2>/dev/null || jq -nc --arg dir "$rel" '{dir: $dir, uncounted: true}')
"
  done
  [ "${SYNTHESIS_LANG:-en}" = pl ] && pl=1
  printf '%s' "$runs" | jq -rs --arg sid "$(basename "$session")" --argjson pl "$pl" '
    . as $R |
    def t($pl_text; $en_text): if $pl == 1 then $pl_text else $en_text end;
    def personas: map(.id) | unique | length;
    def runs: map("\(.id)/\(.run)") | unique | length;
    def cut: if length > 60 then .[0:60] + "…" else . end;
    def flat: gsub("[\r\n]+"; " ");
    def cell: flat | gsub("\\|"; "\\|");
    def shot($x): if $x.loss.at then "[\($x.loss.at)](\($x.dir)/shots/\($x.loss.at).png)" else "—" end;
    def loss_row($x; $last): "| `\($x.id)` | \($x.run) | \($x.no). \($x.need | cut | cell) | `\($x.loss.how)` | \(shot($x)) | \($last) |";
    def verdicts: (group_by(.verdict) | map(select(.[0].verdict != null) | "\(.[0].verdict): \(length)")) +
      ([.[] | select(.verdict == null)] | length | if . > 0 then [t("bez werdyktu"; "not judged") + ": \(.)"] else [] end) |
      if length == 0 then "—" else join(", ") end;
    [$R[] | select(.funnel)] as $runs |
    [$R[] | select(.skipped)] as $skipped |
    [$runs[] as $r | $r.needs[] | . + {id: $r.id, run: $r.run, dir: $r.dir, video: $r.video}] as $N |
    [$N[] | select(.loss != null and (.loss.rig | not))] as $lost |
    [$N[] | select(.loss.rig == true)] as $rig |
    [$N[] | select(.flags | index("underclaimed"))] as $under |
    "# " + t("Lejek"; "Funnel") + " — \($sid)", "",
    t("Policzony przez silnik z plików przebiegów, bez modelu. Każda potrzeba każdego przebiegu liczy się raz, na najdalszym etapie, do którego doszła. Najpierw persony, potem przebiegi, bez procentów: persony to mały, dobrany zestaw, więc liczba mówi, jak pewnie coś się tu powtarza, a nie ilu użytkowników by to dotknęło. Dla każdego przebiegu: `<persona-id>/run-<n>/funnel.json`.";
      "Counted by the engine from the runs'"'"' own files, without a model. Each need of each run is counted once, at the furthest stage it reached. Personas first, runs second, no percentages: the personas are a small hand-picked set, so a count says how robustly something reproduces here, not how many users it would affect. Per run: `<persona-id>/run-<n>/funnel.json`."),
    ([$R[] | select(.uncounted) | "`\(.dir)`"] | if length > 0 then "", t("Niepoliczone (brak czytelnego funnel.json): "; "Not counted (no readable funnel.json): ") + join(", ") + "." else empty end),
    ([$R[] | select(.unfinished) | "`\(.dir)`"] | if length > 0 then "", t("Niepoliczone (brak summary.json, przebieg się nie skończył): "; "Not counted (no summary.json, the run did not finish): ") + join(", ") + "." else empty end),
    "",
    "## " + t("Potrzeby według etapu"; "Needs by stage"), "",
    t("`not_started`: żaden krok jej nie dotyczył; `started`: persona nad nią pracowała; `claimed`: persona uznała ją za zrobioną, a stan końcowy tego nie potwierdza; `confirmed`: stan końcowy pokazuje ją spełnioną; `unknown`: przebieg tego nie zapisał.";
      "`not_started`: no step was for it; `started`: the person worked on it; `claimed`: the person believed it done and the end state does not confirm it; `confirmed`: the end state shows it met; `unknown`: the run did not record it."), "",
    "| " + t("Etap"; "Stage") + " | " + t("Persony"; "Personas") + " | " + t("Przebiegi"; "Runs") + " | " + t("Potrzeby"; "Needs") + " | " + t("Werdykty na tym etapie"; "Verdicts at this stage") + " |",
    "|---|---|---|---|---|",
    (("not_started", "started", "claimed", "confirmed", "unknown") as $s | [$N[] | select(.stage == $s)] as $x |
      "| `\($s)` | \($x | personas) | \($x | runs) | \($x | length) | \($x | verdicts) |"),
    "| `skipped` | \($skipped | personas) | \($skipped | runs) | — | — |",
    "",
    "## " + t("Straty"; "Losses"), "",
    ([$lost[] | select(.loss.how == "unknown")] | length) as $u |
    t("Straty aplikacji: \($lost | length) (" + (if $u > 0 then "w tym `unknown`: \($u); " else "" end) + "incydenty stanowiska liczone osobno, niżej).";
      "Losses of the app: \($lost | length) (" + (if $u > 0 then "\($u) of them `unknown`; " else "" end) + "rig incidents are counted separately below)."), "",
    (if ($lost | length) == 0 then t("Brak."; "None.") else
      t("`at` to ostatni zrzut, na którym persona pracowała nad potrzebą, zanim ją straciła.";
        "`at` is the last screenshot where the person worked on the need before it was lost."), "",
      "| " + t("Jak"; "How") + " | " + t("Persony"; "Personas") + " | " + t("Przebiegi"; "Runs") + " | " + t("Potrzeby"; "Needs") + " |",
      "|---|---|---|---|",
      (("never_started", "switched", "gave_up", "limit", "believed_done", "error", "unknown") as $h |
        [$lost[] | select(.loss.how == $h)] as $x | select($x | length > 0) |
        "| `\($h)` | \($x | personas) | \($x | runs) | \($x | length) |"),
      "",
      "| Persona | " + t("Przebieg"; "Run") + " | " + t("Potrzeba"; "Need") + " | " + t("Jak"; "How") + " | " + t("Gdzie"; "At") + " | " + t("Klip"; "Clip") + " |",
      "|---|---|---|---|---|---|",
      ($lost[] | loss_row(.; if .video then "[" + t("wideo"; "video") + "](\(.video))" else "—" end))
    end),
    "",
    "## " + t("Incydenty stanowiska (rig?)"; "Rig incidents (rig?)"), "",
    t("Straty na zrzucie, który incydent stanowiska uczynił podejrzanym, w przebiegu tuż po zawieszeniu albo przez błąd techniczny: \($rig | length). Nie są dowodem problemu aplikacji.";
      "Losses on a screenshot a rig incident made suspect, in a run right after a stall, or by a technical error: \($rig | length). They are not evidence of an app problem."), "",
    (if ($rig | length) == 0 then t("Brak."; "None.") else
      "| Persona | " + t("Przebieg"; "Run") + " | " + t("Potrzeba"; "Need") + " | " + t("Jak"; "How") + " | " + t("Gdzie"; "At") + " | " + t("Incydent"; "Incident") + " |",
      "|---|---|---|---|---|---|",
      ($rig[] | loss_row(.; "`\(.loss.rig_reason)`"))
    end),
    "",
    "## " + t("Potrzeby niedoszacowane (underclaimed)"; "Underclaimed needs"), "",
    t("Stan końcowy pokazuje potrzebę spełnioną, a persona w to nie uwierzyła: aplikacja zrobiła swoje i tego nie pokazała.";
      "The end state shows the need met and the person did not believe it: the app did the job and failed to say so."), "",
    (if ($under | length) == 0 then t("Brak."; "None.") else
      ($under[] | "- `\(.id)`, " + t("przebieg"; "run") + " \(.run): \(.no). \(.need | cut | flat)")
    end),
    # The flow stages, when the config has them. A run without saved screen
    # texts reached no known stage, and is counted apart.
    ([$runs[] | select(.flow | type == "object")] as $known |
     ([$runs[] | select(.flow == "unknown")] | length) as $unknown |
     def furthest: .flow as $f | ([$f.stages | to_entries[] | select(.value.id == $f.furthest) | .key] | first) // -1;
     def who: map({id, run});
     if ($known | length) == 0 and $unknown == 0 then empty else
       "", "## " + t("Etapy przepływu"; "Flow stages"), "",
       (if ($known | length) == 0 then empty else
         "| " + t("Etap"; "Stage") + " | " + t("Doszli: persony"; "Reached: personas") + " | " + t("Doszli: przebiegi"; "Reached: runs") +
           " | " + t("Zatrzymali się tu: persony"; "Stopped here: personas") + " | " + t("Zatrzymali się tu: przebiegi"; "Stopped here: runs") + " |",
         "|---|---|---|---|---|",
         ([$known[] | select(furthest == -1)] | who as $x | "| " + t("(przed pierwszym etapem)"; "(before the first stage)") + " | — | — | \($x | personas) | \($x | runs) |"),
         ($known[0].flow.stages | to_entries[] | .key as $k | .value as $g |
           ([$known[] | select(furthest >= $k)] | who) as $reached |
           ([$known[] | select(furthest == $k)] | who) as $stopped |
           "| \($g.label | cell) (`\($g.id)`) | \($reached | personas) | \($reached | runs) | \($stopped | personas) | \($stopped | runs) |")
       end),
       (if $unknown > 0 then "", t("Przebiegi bez zapisanych tekstów ekranu: \($unknown)."; "Runs without recorded screen texts: \($unknown).") else empty end)
     end)'
}

# write_funnel <session-dir> — rewrites every run's funnel.json (a skipped run
# has none), then <session-dir>/funnel.md. Never fails the session; it logs
# only what it could not write.
write_funnel() {
  local session="${1%/}" d
  for d in "$session"/*/run-*/; do
    d="${d%/}"
    [ -f "$d/summary.json" ] || continue
    [ "$(jq -r .outcome "$d/summary.json" 2>/dev/null)" != skipped ] || continue
    write_run_funnel "$d"
  done
  if session_funnel "$session" >"$session/funnel.md.tmp"; then
    mv "$session/funnel.md.tmp" "$session/funnel.md"
  else
    rm -f "$session/funnel.md.tmp"
    log "WARNING: could not write $session/funnel.md"
  fi
  return 0
}
