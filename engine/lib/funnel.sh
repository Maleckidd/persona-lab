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
# It also maps friction: the steps where the persona said something on the
# screen confused, annoyed, slowed down or blocked it (friction in the step
# file), each under the screen's title read from its screen texts, or the
# name the config's optional screens.json gives that title. As good as the
# persona's own friction labels, and the title is a guess.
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
#
# The rest serve the friction map. friction_valid: a step's friction as
# counted, true or false, quoted or not and whatever the case; anything else
# (yes/no words, numbers, an empty string) is null, unknown. screen_title
# reads a screen's title from its screen texts; its helpers are commented
# inside.
FUNNEL_JQ_DEFS='def need_no_valid($n):
  if type == "number" and . == floor and . >= 0 and . <= $n then .
  elif type == "string" and test("^[0-9]+$") and (tonumber <= $n) then tonumber
  else null end;
def friction_valid:
  if type == "boolean" then .
  elif type == "string" and test("^\\s*(true|false)\\s*$"; "i") then test("true"; "i")
  else null end;
# A text reduced to what survives typing and the app: Polish letters as ASCII
# (the keys rig types them so), lower case, letters and digits only. Text that
# reduces to nothing never matches anything.
def text_skeleton:
  gsub("[ąĄ]"; "a") | gsub("[ćĆ]"; "c") | gsub("[ęĘ]"; "e") | gsub("[łŁ]"; "l") | gsub("[ńŃ]"; "n") |
  gsub("[óÓ]"; "o") | gsub("[śŚ]"; "s") | gsub("[źżŹŻ]"; "z") | ascii_downcase | gsub("[^a-z0-9]"; "");
# The pieces of a text the person owns that may show on a screen: the whole
# text, each of its lines, and each span in quotes ("", single, „” or “”).
def own_pieces:
  if type == "string" then . else tojson end |
  ., (split("\n")[]), (match("\"([^\"\n]+)\"|\u0027([^\u0027\n]+)\u0027|„([^”\"\n]+)[”\"]|“([^”\n]+)”"; "g") | .captures[] | .string | strings);
# One hint line as {text, x1, y1}, or null: a line with no text (only an
# accessibility label) or a browser note has no box.
def hint_text_box:
  first(capture("^- \"(?<text>.*?)\"(?: \\(etykieta dostępności: \".*\"\\))? @ \\[(?<x1>-?[0-9]+),(?<y1>-?[0-9]+) - -?[0-9]+,-?[0-9]+\\]$") |
    {text, x1: (.x1 | tonumber), y1: (.y1 | tonumber)}) // null;
# The title: of the texts whose top edge is in the top 15% of the screen, the
# top-most (then left-most) one the person did not type earlier or get in
# their materials ($own); the top-most one when all of them are such text.
# Never a text without a letter (a basket count, a price, a dash), and never
# one of the $chrome of the session (skeletons, from funnel_chrome: a header bar the
# app shows on nearly every screen). With nothing left in the top 15%, the
# same from the top 30%: under a header bar the title sits lower. null with
# no text there, or with the height unknown.
def title_candidate($chrome):
  (.text | text_skeleton) as $k | ($k | test("[a-z]")) and ($chrome | index([$k]) == null);
def screen_title($lines; $own; $height; $chrome):
  if ($height | type) != "number" or $height <= 0 then null else
    [$own[] | own_pieces | text_skeleton | select(. != "")] as $mine |
    [$lines[] | hint_text_box | select(. != null and .y1 < $height * 0.3) | select(title_candidate($chrome))] | sort_by(.y1, .x1) |
    ([.[] | select(.y1 < $height * 0.15)] | if length > 0 then . else null end) as $top |
    ($top // .) |
    ((first(.[] | select((.text | text_skeleton) as $k | $mine | index([$k]) == null)) // .[0]) | .text?) // null
  end;
def screen_title($lines; $own; $height): screen_title($lines; $own; $height; []);'

# normalize_need_no <number-of-needs> — the persona's reply on stdin, printed
# with need_no checked: kept, turned into a number, or null. The key is always
# there afterwards; nothing else changes. A wrong value costs no turn.
normalize_need_no() {
  jq -c --argjson n "$1" "$FUNNEL_JQ_DEFS"' .need_no |= need_no_valid($n)'
}

# normalize_friction — the persona's reply on stdin, printed with friction
# checked the same way: true, false, or null. The key is always there
# afterwards; nothing else changes. A wrong value costs no turn.
normalize_friction() {
  jq -c "$FUNNEL_JQ_DEFS"' .friction |= friction_valid'
}

# run_shot_height <run-dir> — the height in pixels of the run's first readable
# screenshot, read from its PNG header (the IHDR chunk); nothing when there is
# none. The screen texts give their boxes in that screenshot's pixels, on
# both drivers, and nothing else records the height. od ends with a blank
# line, so its lines are joined before the 24 bytes are counted.
run_shot_height() {
  local b f
  for f in "$1"/shots/shot-[0-9][0-9][0-9].png; do
    [ -f "$f" ] || continue
    b="$(od -An -tu1 -N24 "$f" 2>/dev/null | tr -s ' \n' '  ')"
    # shellcheck disable=SC2086 # split into the 24 bytes on purpose
    set -- $b
    [ $# -eq 24 ] && [ "$2 $3 $4" = "80 78 71" ] && [ "${13} ${14} ${15} ${16}" = "73 72 68 82" ] || continue
    echo $(( (${21} << 24) | (${22} << 16) | (${23} << 8) | ${24} ))
    return 0
  done
}

# funnel_list_problem <file> <noun> — the first problem of a config list of
# {id, label?, pattern} (funnel-stages.json, screens.json), naming the bad
# entry as "<noun> <id>"; nothing when it has none. Fails when the file is
# not valid JSON.
funnel_list_problem() {
  jq -r --arg noun "$2" '
    def problems:
      if type != "array" then "it is not a JSON array of \($noun)s"
      else
        (to_entries[] | .key as $k | .value |
          if type != "object" then "entry \($k + 1) is not an object"
          elif (.id | type) != "string" or .id == "" then "entry \($k + 1) has no id"
          elif has("label") and (.label | type) != "string" then "\($noun) \(.id): the label is not a string"
          elif (.pattern | type) != "string" or .pattern == "" then "\($noun) \(.id): no pattern (a non-empty string)"
          elif (.pattern as $p | try ("" | test($p; "i") | false) catch true) then "\($noun) \(.id): the pattern is not a valid regular expression"
          else empty end),
        (group_by(.id)[] | select(length > 1) | "\($noun) \(.[0].id) is listed more than once")
      end;
    first(problems) // empty' "$1"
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
  problem="$(funnel_list_problem "$file" stage)" || die "$file is not valid JSON"
  [ -z "$problem" ] || die "$file: $problem"
  FUNNEL_STAGES="$(jq -c 'map({id, label: (.label // .id), pattern})' "$file")"
  log "funnel: flow stages $(jq -r 'map(.id) | join(", ")' <<<"$FUNNEL_STAGES") (from $file)"
  # The stages match the screen texts the persona was given, and with
  # UI_HINTS=none it is given none (on the web, only the browser's notes).
  [ "${UI_HINTS:-text}" != none ] ||
    log "WARNING: funnel: UI_HINTS=none saves no screen texts, so the flow stages will hardly ever be reached"
}

# funnel_screens_load — one name per screen for the friction map, from
# FUNNEL_SCREENS_FILE (default $CONFIG_DIR/screens.json), into FUNNEL_SCREENS
# as a JSON array of {id, label, pattern}; '[]' when the config has none, or
# an empty file. Each pattern is matched, whatever the case, against a title
# the engine read from a screen. Checked as funnel_stages_load checks its
# file, for the same reason.
funnel_screens_load() {
  local file="${FUNNEL_SCREENS_FILE:-$CONFIG_DIR/screens.json}" problem
  FUNNEL_SCREENS='[]'
  if [ ! -f "$file" ]; then
    [ -z "${FUNNEL_SCREENS_FILE:-}" ] || die "FUNNEL_SCREENS_FILE: no such file: $file"
    return 0
  fi
  if [ -z "$(tr -d '[:space:]' <"$file")" ]; then
    log "funnel: $file is empty — no screen names"
    return 0
  fi
  problem="$(funnel_list_problem "$file" screen)" || die "$file is not valid JSON"
  [ -z "$problem" ] || die "$file: $problem"
  FUNNEL_SCREENS="$(jq -c 'map({id, label: (.label // .id), pattern})' "$file")"
  log "funnel: screen names $(jq -r 'map(.id) | join(", ")' <<<"$FUNNEL_SCREENS") (from $file)"
  # The titles are read from the screen texts, and with UI_HINTS=none the
  # persona is given none.
  [ "${UI_HINTS:-text}" != none ] ||
    log "WARNING: funnel: UI_HINTS=none saves no screen texts, so friction has no screen titles"
}

# run_funnel <run-dir> — prints the run's funnel.json. Reads only the run's
# files (and the session's personas.json when the run has no persona.json);
# fails when summary.json cannot be read. What a run collects (its screen
# texts can run to megabytes) goes to jq on stdin, never as an argument: one
# argument is capped at 128 KiB on Linux.
run_funnel() {
  local run="${1%/}" summary steps hints sids="" needs judge claims_from taint materials height f
  local step_files=() hint_files=()
  summary="$(jq -c . "$run/summary.json")" && [ -n "$summary" ] || return 1

  for f in "$run"/steps/shot-[0-9][0-9][0-9].json; do
    [ -f "$f" ] && step_files+=("$f")
  done
  # One object per step file. A reply that was not valid JSON left none: that
  # turn is a gap, part of no need. For the friction map, also: the text the
  # step typed, and its quote (its surprise, else what it did, on one line).
  steps="$(jq -nc '[inputs | {sid: (input_filename | sub(".*/"; "") | sub("\\.json$"; "")),
    has_no: has("need_no"), need_no, ok: (.performed_ok != false), surprise: (.surprise // ""),
    has_friction: has("friction"), friction,
    typed: (if (.action | type) == "object" and .action.type == "type" then (.action.text // "" | if type == "string" then . else tojson end) else null end),
    quote: ([.surprise, .do] | map(if type == "string" then . elif . == null then "" else tojson end | gsub("\\s+"; " ") | ltrimstr(" ") | rtrimstr(" ")) |
      map(select(. != "")) | first // "")}]' \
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
  # The persona's materials (texts it was given, which may show on a screen
  # the way it typed them), from the same places as its needs; and the screen
  # height, for the screen titles.
  materials="$(jq -c '.materials // null' "$run/persona.json" 2>/dev/null)"
  [ -n "$materials" ] || materials="$(jq -c --argjson s "$summary" '.personas[]? | select(.id == $s.id) | .materials // null' \
    "$run/../../personas.json" 2>/dev/null | head -n 1)"
  [ -n "$materials" ] || materials=null
  height="$(run_shot_height "$run")"
  judge="$(jq -c '.needs | arrays' "$run/outcome.json" 2>/dev/null)"
  [ -n "$judge" ] || judge='[]'
  # Where the claims come from: "report" when the person's own report was read
  # for them; the judge's otherwise (older runs have no field).
  claims_from="$(jq -r '.claims_source // "judge"' "$run/outcome.json" 2>/dev/null)"
  [ -n "$claims_from" ] || claims_from=judge
  # Rig incidents, recomputed from the logs for a summary.json written before
  # they were recorded, as compare.sh does.
  taint="$(jq -c '.taint | arrays' <<<"$summary")"
  [ -n "$taint" ] || taint="$(run_taint "$run")"
  [ -n "$taint" ] || taint='[]'

  printf '%s\n' "$summary" "$steps" "$hints" "$needs" "$judge" "$taint" "$materials" |
    jq -n --argjson stages "${FUNNEL_STAGES:-[]}" --arg claims_from "$claims_from" \
      --argjson screens "${FUNNEL_SCREENS:-[]}" --argjson height "${height:-null}" \
      --argjson chrome "${FUNNEL_CHROME:-[]}" "$FUNNEL_JQ_DEFS"'
    input as $S | input as $steps | input as $hints | input as $needs | input as $judge | input as $taint | input as $materials |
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
       # Whether the person believed the need done. Claims read from the
       # report of the person (claims_from "report") stand in every run: "I
       # saved it" written after running out of turns is a belief. Those of the
       # judge do not in a run that ran out of turns or broke off: it declared
       # nothing, and the judge then calls every need claimed by default, which
       # is not a belief, so it is null there.
       (if $claims_from != "report" and ($S.outcome == "limit" or $S.outcome == "error") then null
        elif $j | has("claimed") then $j.claimed
        else null end) as $claimed |
       [$st[] | select(.need_no == $i)] as $mine |
       if_tracked([$segs[] | select(.no == $i) | {from, to}]) as $segments |
       # The furthest stage. A need nobody mentioned is claimed by default in a
       # done run (by the judge, or by the claims rule), so a claim only counts
       # for a need that was worked on.
       (if $verdict == "met" then "confirmed"
        elif $tracked and ($mine | length) == 0 then "not_started"
        elif $claimed == true then "claimed"
        elif $tracked then "started"
        else "unknown" end) as $stage |
       (($segments // []) | last | .to) as $at |
       # Where the person moved on from the need: the first step after its last
       # segment, whatever its need number (0 or unknown too). A turn whose reply
       # was not valid JSON left no step file and did nothing, so the next step saw
       # the same screen: it is skipped. None when the need was never worked on, in
       # an untracked run, or when the run ended inside the need ($last_no, as for
       # $how): the decision was then made on $at.
       (if $at != null and $last_no != $i
        then (first($st[] | select(.sid > $at) | .sid) // null) else null end) as $left_at |
       ([$at, $left_at] | map(strings)) as $loss_shots |
       (if $stage == "not_started" then "never_started"
        elif $stage == "claimed" then (if $verdict == "partly" or $verdict == "not_met" then "believed_done" else "unknown" end)
        elif $stage == "unknown" then "unknown"
        elif $last_no != $i then "switched"
        elif $S.outcome == "give_up" or ($S.outcome == "done" and $claimed == false) then "gave_up"
        elif $S.outcome == "limit" or $S.outcome == "error" then $S.outcome
        else "unknown" end) as $how |
       # A loss on a rig incident is marked rig?, apart from the losses of the
       # app. In this order: the run started right after a stall; the loss is
       # on a screenshot (at or left_at) a stall, slow typing or a typing
       # mismatch made suspect; slow typing or a typing mismatch anywhere
       # inside a segment of the need
       # (letters typed for the need may be lost, so the judge may have read a
       # corrupted text; a stall does not corrupt earlier work, so it counts
       # only at the loss); a technical error ended the run (every need of it,
       # not only the one it broke into).
       (if any($taint[]; .kind == "after_stall") then "after_stall"
        elif any($taint[]; any(.suspect_steps[]?; . as $x | any($loss_shots[]; . == $x))) then
          first($taint[] | select(any(.suspect_steps[]?; . as $x | any($loss_shots[]; . == $x))) | .kind)
        elif any($taint[] | select(.kind == "slow_typing" or .kind == "typing_mismatch"); any(.suspect_steps[]?; . as $x |
          any($segments[]?; .from <= $x and $x <= .to))) then
          first($taint[] | select(.kind == "slow_typing" or .kind == "typing_mismatch") |
            select(any(.suspect_steps[]?; . as $x | any($segments[]?; .from <= $x and $x <= .to))) | .kind)
        elif $S.outcome == "error" then "error"
        else null end) as $rig |
       {no: $i, need: ($needs[$i - 1] // "" | if type == "string" then . else tojson end),
        stage: $stage, verdict: $verdict, claimed: $claimed, segments: $segments,
        steps: if_tracked($mine | length),
        failed_actions: if_tracked([$mine[] | select(.ok | not) | .sid]),
        surprises: if_tracked([$mine[] | select(.surprise != "") | .sid]),
        flags: (if $verdict == "met" and $claimed == false then ["underclaimed"] else [] end),
        loss: (if $stage == "confirmed" then null else {at: $at, left_at: $left_at, how: $how, rig: ($rig != null), rig_reason: $rig} end)}],
     # The flow stages: each one at the first screenshot with a screen-text
     # line its pattern matches, whatever the case.
     flow: (if ($stages | length) == 0 then null
       elif $hints == null then "unknown"
       else
         ($hints | sort_by(.sid)) as $h |
         [$stages[] as $g | {id: $g.id, label: ($g.label // $g.id),
           at: (first($h[] | select(any(.lines[]; test($g.pattern; "i"))) | .sid) // null)}] as $reached |
         {stages: $reached, furthest: ([$reached[] | select(.at != null) | .id] | last)}
       end),
     # The friction map: null for a run with no friction key in any step file
     # (recorded before it was asked for). Else the steps with friction true,
     # each with its screen title and rig?, and the steps it is unknown for.
     # The own text that is no title: what the person typed in earlier steps
     # (the screenshot of a typing step was taken before it typed) and the
     # materials. rig?: the step is a suspect step of an incident, or comes
     # right after one of slow typing or a typing mismatch, whose lost letters
     # show only on the next screenshot; a stall does not reach the next step,
     # and a technical error does not make friction suspect.
     friction: (if ($st | any(.has_friction)) | not then null else
       ($st | map(.friction |= friction_valid)) as $sf |
       {steps: [range(0; $sf | length) as $k | $sf[$k] as $s | select($s.friction == true) |
          ([$sf[] | select(.sid < $s.sid and .typed != null) | .typed] + [$materials | select(. != null)]) as $own |
          ((first($hints[]? | select(.sid == $s.sid) | .lines) // null) as $lines |
           if $lines == null then null else screen_title($lines; $own; $height; $chrome) end) as $title |
          # The config name for the title: the first screens.json entry whose
          # pattern matches it, whatever the case; the title itself if none.
          (if $title == null then null else first($screens[] | select(.pattern as $p | $title | test($p; "i"))) // null end) as $map |
          (if $k > 0 then $sf[$k - 1].sid else null end) as $prev |
          ((first($taint[] | select(any(.suspect_steps[]?; . == $s.sid)) | .kind) //
            first($taint[] | select(.kind == "slow_typing" or .kind == "typing_mismatch") |
              select($prev != null and any(.suspect_steps[]?; . == $prev)) | .kind)) // null) as $rig |
          {sid: $s.sid, screen: ($map.id // $title), label: ($map.label // $title), title: $title,
           rig: ($rig != null), rig_reason: $rig, quote: $s.quote}],
        unknown_steps: [$sf[] | select(.friction == null) | .sid]}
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
# counted. Sections: needs by stage, losses, rig incidents, underclaimed
# needs, friction by screen, and the flow stages when the config has them.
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
    def shot($x; $s): if $s then "[\($s)](\($x.dir)/shots/\($s).png)" else "—" end;
    def loss_row($x; $last): "| `\($x.id)` | \($x.run) | \($x.no). \($x.need | cut | cell) | `\($x.loss.how)` | \(shot($x; $x.loss.at)) | \(shot($x; $x.loss.left_at)) | \($last) |";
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
      t("`at` to ostatni zrzut, na którym persona pracowała nad potrzebą, zanim ją straciła. Następny ekran (`left_at`) to pierwszy zrzut po nim, na którym od niej odeszła; kreska, gdy przebieg skończył się jeszcze przy tej potrzebie.";
        "`at` is the last screenshot where the person worked on the need before it was lost. The next screen (`left_at`) is the first screenshot after it, where the person moved on from the need; a dash when the run ended while still on it."), "",
      "| " + t("Jak"; "How") + " | " + t("Persony"; "Personas") + " | " + t("Przebiegi"; "Runs") + " | " + t("Potrzeby"; "Needs") + " |",
      "|---|---|---|---|",
      (("never_started", "switched", "gave_up", "limit", "believed_done", "error", "unknown") as $h |
        [$lost[] | select(.loss.how == $h)] as $x | select($x | length > 0) |
        "| `\($h)` | \($x | personas) | \($x | runs) | \($x | length) |"),
      "",
      "| Persona | " + t("Przebieg"; "Run") + " | " + t("Potrzeba"; "Need") + " | " + t("Jak"; "How") + " | " + t("Gdzie"; "At") + " | " + t("Następny ekran"; "Next screen") + " | " + t("Klip"; "Clip") + " |",
      "|---|---|---|---|---|---|---|",
      ($lost[] | loss_row(.; if .video then "[" + t("wideo"; "video") + "](\(.video))" else "—" end))
    end),
    "",
    "## " + t("Incydenty stanowiska (rig?)"; "Rig incidents (rig?)"), "",
    t("Straty na zrzucie, który incydent stanowiska uczynił podejrzanym, w przebiegu tuż po zawieszeniu albo przez błąd techniczny: \($rig | length). Nie są dowodem problemu aplikacji.";
      "Losses on a screenshot a rig incident made suspect, in a run right after a stall, or by a technical error: \($rig | length). They are not evidence of an app problem."), "",
    (if ($rig | length) == 0 then t("Brak."; "None.") else
      "| Persona | " + t("Przebieg"; "Run") + " | " + t("Potrzeba"; "Need") + " | " + t("Jak"; "How") + " | " + t("Gdzie"; "At") + " | " + t("Następny ekran"; "Next screen") + " | " + t("Incydent"; "Incident") + " |",
      "|---|---|---|---|---|---|---|",
      ($rig[] | loss_row(.; "`\(.loss.rig_reason)`"))
    end),
    "",
    "## " + t("Potrzeby niedoszacowane (underclaimed)"; "Underclaimed needs"), "",
    t("Stan końcowy pokazuje potrzebę spełnioną, a persona w to nie uwierzyła: aplikacja zrobiła swoje i tego nie pokazała.";
      "The end state shows the need met and the person did not believe it: the app did the job and failed to say so."), "",
    (if ($under | length) == 0 then t("Brak."; "None.") else
      ($under[] | "- `\(.id)`, " + t("przebieg"; "run") + " \(.run): \(.no). \(.need | cut | flat)")
    end),
    # Friction by screen, always there: the friction steps of every run,
    # grouped by screen and ranked like the rest, by personas, then runs,
    # with the friction on a rig incident (rig?) counted apart; then one
    # quote per persona and screen, its first friction there that is not on
    # a rig incident, else its first. Runs that did not record friction are
    # counted, not guessed.
    "",
    "## " + t("Tarcia według ekranu"; "Friction by screen"), "",
    t("Kroki, w których persona powiedziała, że coś na ekranie ją zdezorientowało, zirytowało, spowolniło albo zablokowało (`friction` w odpowiedzi kroku), pogrupowane według tytułu ekranu: najwyżej położonego tekstu z literami w górnych 15% zrzutu (gdy tam nic nie ma, w górnych 30%), z pominięciem paska, który aplikacja pokazuje na prawie każdym ekranie sesji, i tekstu, który persona wpisała albo dostała w materiałach, o ile jest tam coś innego. Najpierw persony, potem przebiegi, bez procentów. rig?: tarcie na kroku, który incydent stanowiska uczynił podejrzanym, albo na kroku tuż po incydencie przy wpisywaniu; liczone osobno, nie jest dowodem problemu aplikacji. Brak czegoś (np. potwierdzenia zapisu) persona odczuwa dopiero na następnym ekranie, więc czytaj jej słowa.";
      "Steps where the person said something on the screen confused, annoyed, slowed down or blocked them (`friction` in the step'"'"'s reply), grouped by the screen'"'"'s title: the top-most text with a letter in the top 15% of the screenshot (the top 30% when there is none), passing over a bar the app shows on nearly every screen of the session, and over text the person typed or was given in their materials unless nothing else is there. Personas first, runs second, no percentages. rig?: friction on a step a rig incident made suspect, or on the step right after a typing incident; counted apart, it is not evidence of an app problem. Something missing (no confirmation after saving) is felt only on the next screen, so read the person'"'"'s words."), "",
    ([$runs[] | select(.friction == null)] | length) as $fu |
    [$runs[] as $r | ($r.friction.steps // [])[] | . + {id: $r.id, run: $r.run, dir: $r.dir}] as $F |
    def screen_name: if .screen == null then t("(bez tytułu ekranu)"; "(no screen title)")
      elif .screen != .title then "\(.label | cell) (`\(.screen)`)" else (.screen | cell) end;
    ($F | group_by(.screen) | map({screen: .[0].screen, name: (.[0] | screen_name),
        app: map(select(.rig | not)), rig: map(select(.rig))}) |
      sort_by([-(.app | personas), -(.app | runs), -(.app | length), -(.rig | length), .name])) as $G |
    (if $fu > 0 then t("Przebiegi bez zapisanego tarcia (nagrane, zanim je zapisywano, albo bez ani jednej poprawnej odpowiedzi): \($fu).";
      "Runs that did not record friction (recorded before it was, or without a single valid reply): \($fu)."), "" else empty end),
    (if ($G | length) == 0 then t("Brak."; "None.") else
      "| " + t("Ekran"; "Screen") + " | " + t("Persony"; "Personas") + " | " + t("Przebiegi"; "Runs") + " | " + t("Kroki"; "Steps") + " | rig? |",
      "|---|---|---|---|---|",
      ($G[] | "| \(.name) | \(.app | personas) | \(.app | runs) | \(.app | length) | \(.rig | length) |"),
      "",
      "| " + t("Ekran"; "Screen") + " | Persona | " + t("Przebieg"; "Run") + " | " + t("Gdzie"; "At") + " | rig? | " + t("Słowami persony"; "In the person'"'"'s words") + " |",
      "|---|---|---|---|---|---|",
      ($G[] | .name as $name | (.app + .rig) | group_by(.id)[] |
        (sort_by([.rig, .run, .sid]) | .[0]) as $q |
        "| \($name) | `\($q.id)` | \($q.run) | \(shot($q; $q.sid)) | \(if $q.rig then "`\($q.rig_reason)`" else "—" end) | \($q.quote | if length > 200 then .[0:200] + "…" else . end | cell) |")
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
# funnel_chrome <session> — the session's header bar, as a JSON array of text
# skeletons: the texts with a letter in the top 30% of the screen that are on
# at least 60% of the session's screens (every saved screen text of every
# run, 10 at least, else none). Not more: a menu or a dialog over the page
# hides the bar from the screen texts (a seeded shop had it on 75% of its
# screens, its most frequent page title on 27%). The screen titles pass over them: on the web
# a header bar is the top-most text of every screen (the shop's name, a
# basket count), and the title is under it. A single screen the personas
# stayed on for most of the session would be passed over too, which is why
# it counts the whole session, not one run.
funnel_chrome() {
  local session="${1%/}" d h f out=""
  for d in "$session"/*/run-*/; do
    d="${d%/}"
    h="$(run_shot_height "$d")"
    [ -n "$h" ] || continue
    for f in "$d"/steps/shot-[0-9][0-9][0-9].hints.txt; do
      [ -f "$f" ] || continue
      out="$out$(jq -Rsc --argjson h "$h" "$FUNNEL_JQ_DEFS"'
        [split("\n")[] | select(length > 0) | hint_text_box | select(. != null and .y1 < $h * 0.3) |
         .text | text_skeleton | select(test("[a-z]"))] | unique' "$f" 2>/dev/null)
"
    done
  done
  printf '%s' "$out" | jq -sc 'length as $n | if $n < 10 then [] else [.[][]] | group_by(.) | map(select(length >= 0.6 * $n) | .[0]) end' 2>/dev/null ||
    echo '[]'
}

write_funnel() {
  local session="${1%/}" d
  local FUNNEL_CHROME
  FUNNEL_CHROME="$(funnel_chrome "$session")"
  [ -n "$FUNNEL_CHROME" ] || FUNNEL_CHROME='[]'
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
