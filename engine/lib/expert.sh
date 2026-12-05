# shellcheck shell=bash
#
# The expert pass: after the personas, one walk of the same app by a UX
# expert, in the same sandbox and through the same loop (persona_turns).
#
# The session's funnel drives it. Every loss of the app (a need a persona did
# not get done, not one on a rig incident) and every screen with friction
# becomes a cause hypothesis, written by the engine from the runs' own
# funnel.json files. The expert checks each one on the live app, labelling its
# turns with the hypothesis number as a persona labels its turns with a need,
# then walks the key flows against heuristics and platform conventions,
# looking for what is missing as much as for what is wrong. Its report gives a
# verdict per hypothesis (confirmed, refuted, unclear) and its own findings,
# each resting on screenshots of its own walk; the engine checks that, as it
# checks a persona's report.
#
# Its results are its own: expert.json and expert.md in the session, and a
# column of its own in the seeded score (lib/calibration.sh). The files live
# in expert/, never in a run-* directory, so no persona aggregate (the funnel,
# summary.json, compare, the seeded evidence) ever counts them, and nothing
# from here goes into the findings ledger.
#
# The expert is a persona to the loop: {"id": "expert"}, whose needs are the
# hypotheses (need_no 3 is H-3, 0 is its own walk). It uses the device's own
# font and theme, and its end state is not read.
#
# Source after common.sh, persona-loop.sh, funnel.sh, verify.sh and
# calibration.sh; the driver must be in place before expert_pass.

# expert_collect <session-dir> — one line per run with a funnel.json:
# {dir: "p1/run-2", funnel: <funnel.json>, notes: {sid: {see, do, surprise}}},
# the notes being the persona's own at each loss's at and left_at step. A run
# without funnel.json is named in the log and left out.
expert_collect() {
  local session="${1%/}" d rel sid notes f
  for d in "$session"/*/run-*/; do
    d="${d%/}"
    [ -d "$d" ] || continue
    rel="${d#"$session"/}"
    if [ ! -s "$d/funnel.json" ]; then
      log "expert: $rel has no funnel.json — its losses and friction are not checked"
      continue
    fi
    notes='{}'
    for sid in $(jq -r '[.needs[]?.loss | objects | .at, .left_at | strings | select(test("^shot-[0-9]{3}$"))] | unique | .[]' "$d/funnel.json" 2>/dev/null); do
      f="$d/steps/$sid.json"
      [ -f "$f" ] || continue
      notes="$(jq -c --arg sid "$sid" --slurpfile s "$f" 'def str: if type == "string" then . elif . == null then "" else tojson end;
        . + {($sid): ($s[0] | {see: (.see | str), do: (.do | str), surprise: (.surprise | str)})}' <<<"$notes" 2>/dev/null)" || notes='{}'
    done
    jq -c --arg dir "$rel" --argjson notes "$notes" '{dir: $dir, funnel: ., notes: $notes}' "$d/funnel.json" 2>/dev/null ||
      log "expert: $rel/funnel.json cannot be read — its losses and friction are not checked"
  done
}

# Shared jq definitions. run_no: the run number of a "p1/run-10" directory,
# so run-10 sorts after run-2. step_ref: a persona's screenshot as the expert
# is told about it, "<persona>/run-<n> step NNN": the expert's own screenshots
# are the only shot-NNN it may cite, and a persona's shot-022 is not its
# shot-022. no_shot_ids: the same rewrite for any text (a persona's quote),
# for a whole word only, so a "screenshot-12" in a quote stays as it is.
EXPERT_JQ_DEFS='def run_no: (capture("run-(?<n>[0-9]+)") | .n | tonumber) // 0;
def persona_of: split("/")[0];
def step_ref($dir; $sid): if $sid == null then null else "\($dir) step \($sid | ltrimstr("shot-"))" end;
def no_shot_ids: gsub("\\bshot-(?<n>[0-9]+)"; "step \(.n)");
def loss_text($dir):
  step_ref($dir; .at) as $at | step_ref($dir; .left_at) as $left |
  if .how == "never_started" then "The person never started on this need. The way into it may not have been clear: a label that does not say where it leads, a path that ends somewhere unexpected, an error on the way, a layout that puts the way in out of sight, or a way in that is hidden or not there at all."
  elif .how == "switched" then "The person worked on this need until \($at // "a step the run did not record") and moved on to something else at \($left // "the next step") without getting it done. Something there may have blocked it: an unclear label, an unexpected destination, an error, a layout problem, a hidden or missing control, or a result that was not clear."
  elif .how == "gave_up" then "The person gave up on this need at \($at // "a step the run did not record"). Something on that screen may have stopped them: a label that does not say what it does, a step that led somewhere unexpected, an error, a layout that crowds or hides what they needed, a control that is hidden or missing, or a result that was not clear."
  elif .how == "limit" then "The person ran out of patience while still on this need, last at \($at // "a step the run did not record"). The way may be too long, or something on it may have kept them going in circles."
  elif .how == "error" then "The run broke off with a technical error while on this need, at \($at // "a step the run did not record"). Check whether the app itself fails there."
  elif .how == "believed_done" then "The person believed this need was done, last at \($at // "a step the run did not record"), and the end state of the app shows it was not. They may have misread a label, ended up somewhere other than they thought, missed an error, overlooked a step the layout made easy to miss, met a control that is hidden or missing, or been unable to tell whether the action took effect."
  else "The run did not record where this need was lost, and it was not met. Try the need yourself and see where it gets hard." end;
def friction_text:
  (if .screen == null then "on screens whose title the engine could not read" else "on the screen \"\(.label // .screen)\"" end) as $where |
  "Personas said something \($where) confused, annoyed, slowed down or blocked them. Something on it may be unclear, misleading or missing.";'

# expert_hypotheses — expert_collect's lines on stdin; prints hypotheses.json:
# {hypotheses: [...], excluded: {rig_losses, rig_friction_steps}}. The losses
# first, by persona, run number and need; then one cluster per screen of the
# friction steps of every run, ranked like the funnel's friction map
# (personas, runs, steps, then the name), with one quote per persona. A loss
# or a friction step on a rig incident (rig?) is only counted: it says
# nothing about the app. Deterministic, whatever order the runs come in.
expert_hypotheses() {
  jq -s "$EXPERT_JQ_DEFS"'
    . as $R |
    [$R[] | .dir as $dir | .notes as $notes | (.funnel.id // ($dir | persona_of)) as $pid |
      (.funnel.needs // [])[] | select(.loss != null) |
      {dir: $dir, pid: $pid, rn: ($dir | run_no), need: ., notes: $notes}] as $L |
    [$R[] | .dir as $dir | (.funnel.id // ($dir | persona_of)) as $pid |
      (.funnel.friction.steps // [])[] | . + {dir: $dir, pid: $pid, rn: ($dir | run_no)}] as $F |
    ([$L[] | select(.need.loss.rig != true)] | sort_by(.pid, .rn, .need.no) | map(
      .dir as $dir | .notes as $notes | .need.loss as $l |
      {source: "loss", run: $dir, runs: [$dir], personas: [.pid], need_no: .need.no, need: .need.need,
       how: $l.how, at: $l.at, left_at: $l.left_at, screen: null, label: null, steps: null, quotes: [],
       notes: {at: (if $l.at == null then null else $notes[$l.at] // null end),
               left_at: (if $l.left_at == null then null else $notes[$l.left_at] // null end)},
       hypothesis: ($l | loss_text($dir))})) as $losses |
    ([$F[] | select(.rig != true)] | group_by(.screen) | map(
      sort_by(.pid, .rn, .sid) as $s |
      {source: "friction", run: null,
       runs: ($s | unique_by(.dir) | sort_by(.pid, .rn) | map(.dir)),
       personas: ($s | map(.pid) | unique),
       need_no: null, need: null, how: null, at: null, left_at: null,
       screen: $s[0].screen, label: ($s[0].label // $s[0].screen), steps: ($s | length),
       quotes: ($s | group_by(.pid) | map(.[0] | {run: .dir, sid, quote: (.quote // "" | tostring)})),
       notes: {at: null, left_at: null}} | . + {hypothesis: friction_text}) |
      sort_by(-(.personas | length), -(.runs | length), -.steps, (.label // ""), (.screen // ""))) as $clusters |
    {hypotheses: ($losses + $clusters | to_entries | map({id: "H-\(.key + 1)"} + .value)),
     excluded: {rig_losses: ([$L[] | select(.need.loss.rig == true)] | length),
                rig_friction_steps: ([$F[] | select(.rig == true)] | length)}}'
}

# expert_hypotheses_text <hypotheses.json> — the hypotheses as the expert's
# system prompt shows them. A persona's screenshot is always "<persona>/run-<n>
# step NNN" here, in a quote too: the expert cites only its own shot-NNN.
expert_hypotheses_text() {
  jq -r "$EXPERT_JQ_DEFS"'
    def q: tostring | gsub("[\r\n]+"; " ") | "\"\(.)\"";
    def note_line($dir; $sid; $n):
      if $n == null then empty else
        "  What the person noted at \(step_ref($dir; $sid)): saw \($n.see | q); did \($n.do | q)" +
        (if ($n.surprise // "") != "" then "; surprised by \($n.surprise | q)" else "" end) end;
    (.hypotheses // []) as $H | (.excluded // {}) as $X |
    (if ($H | length) == 0 then
      "None: the personas lost no need and reported no friction the engine could tie to the app. Spend the whole session on your own walk (need_no 0)."
    else
      ($H[] |
        if .source == "loss" then
          "\(.id): a lost need. Persona \(.personas[0]), \(.run), need \(.need_no): \(.need | q). How it was lost: \(.how)" +
            (if .at != null then "; last worked on at \(step_ref(.run; .at))" else "" end) +
            (if .left_at != null then "; moved on at \(step_ref(.run; .left_at))" else "" end) + ".",
          note_line(.run; .at; .notes.at),
          note_line(.run; .left_at; .notes.left_at),
          "  Hypothesis: \(.hypothesis)", ""
        else
          "\(.id): friction " + (if .screen == null then "on screens with no readable title" else "on the screen \(.label // .screen | q)" end) +
            ": \(.personas | length) persona(s), \(.runs | length) run(s), \(.steps) step(s) (\(.runs | join(", "))).",
          "  In their words: " + ([.quotes[] | "\(step_ref(.run; .sid)): \(.quote | q)"] | join("; ")),
          "  Hypothesis: \(.hypothesis)", ""
        end)
    end),
    (if (($X.rig_losses // 0) + ($X.rig_friction_steps // 0)) > 0 then
      "Left out: \($X.rig_losses // 0) lost need(s) and \($X.rig_friction_steps // 0) friction step(s) on rig incidents (a host that stalled, typing that got lost). They say nothing about the app."
    else empty end) | no_shot_ids' "$1"
}

# expert_open_note — the turn note (persona_turns' turn_note): the hypotheses
# no turn of the walk has been labelled with yet. Runs in persona_turns' scope:
# out is the walk's directory.
expert_open_note() {
  local files=() f open
  for f in "$out"/steps/shot-[0-9][0-9][0-9].json; do
    [ -f "$f" ] && files+=("$f")
  done
  open="$(jq -nr --slurpfile h "$out/hypotheses.json" '[inputs | .need_no | numbers] as $done |
    [$h[0].hypotheses[]? | .id | select((ltrimstr("H-") | tonumber) as $n | any($done[]; . == $n) | not)] |
    if ($h[0].hypotheses // [] | length) == 0 then "There are no hypotheses to check: this is your own walk (need_no 0)."
    elif length == 0 then "Every hypothesis has had a turn. Go on with your own walk (need_no 0), or go back to one that is still unclear."
    else "Hypotheses no turn has been labelled with yet: \(join(", "))." end' ${files[@]+"${files[@]}"} </dev/null 2>/dev/null)"
  printf '%s' "$open"
}

# expert_result <reply.json> <shots-json> <suspect-json> <hypotheses.json> <meta-json>
# — prints expert.json: the walk (meta), every hypothesis of the engine with
# the expert's verdict, evidence and note, and its findings. Nothing in the
# reply can change what the engine wrote. Evidence counts only as the walk's
# own screenshots: an id in <shots-json> (those taken), not above meta.steps.
# A confirmed or refuted verdict without such evidence is unclear, and so is
# a hypothesis the reply left out (not checked); a finding without it, or
# without a title, is rejected and kept apart. rig?: everything it rests on
# is a step a rig incident made suspect (<suspect-json>).
expert_result() {
  local reply
  reply="$(jq -cs 'if length == 1 then .[0] else null end' "$1" 2>/dev/null)"
  [ -n "$reply" ] || reply=null
  jq -n --argjson reply "$reply" --argjson shots "$2" --argjson suspect "$3" --slurpfile hyp "$4" --argjson meta "$5" '
    def str: if type == "string" then . elif . == null then "" else tojson end;
    def norm_id: if type == "number" then "H-\(floor)"
      elif type == "string" then (capture("^\\s*[Hh]?\\s*-?\\s*(?<n>[0-9]+)\\s*$") | "H-\(.n | tonumber)") // null
      else null end;
    def evidence: [(if type == "array" then .[] else . end) | strings | match("shot-[0-9]{3}(?![0-9])"; "g") | .string |
      select(. as $s | any($shots[]; . == $s)) |
      select((ltrimstr("shot-") | tonumber) as $n | $n >= 1 and $n <= ($meta.steps // 0))] | unique;
    def on_rig: length > 0 and all(.[]; . as $s | any($suspect[]; . == $s));
    (($hyp[0] // {}).hypotheses // []) as $H |
    ($reply | if type == "object" and (.hypotheses | type) == "array" then [.hypotheses[] | objects] else [] end) as $RH |
    ($reply | if type == "object" and (.findings | type) == "array" then [.findings[] | objects] else [] end) as $RF |
    ([$H[].id]) as $ids |
    (reduce $RH[] as $r ({}; ($r.id | norm_id) as $k | if $k == null or has($k) then . else . + {($k): $r} end)) as $by |
    ([$RH[] | (.id | norm_id) as $k | select($k == null or ($ids | index([$k])) == null) | ($k // (.id | str))] |
      reduce .[] as $x ([]; if index([$x]) then . else . + [$x] end)) as $dropped |
    [$H[] | . as $h | $by[$h.id] as $r |
      if $r == null then $h + {verdict: "unclear", evidence: [], note: "not checked: the report gave no verdict on it", checked: false, rig: false}
      else
        ($r.evidence | evidence) as $ev |
        ($r.note | str) as $note |
        ($r.verdict | str | ascii_downcase | gsub("^\\s+|\\s+$"; "")) as $v |
        (if ($v | IN("confirmed", "refuted", "unclear")) | not then
           {verdict: "unclear", note: "unclear, as the verdict \($r.verdict | tojson) is none of confirmed, refuted, unclear: \($note)"}
         elif $v != "unclear" and ($ev | length) == 0 then
           {verdict: "unclear", note: "unclear, as \($v) cites no screenshot of this walk: \($note)"}
         else {verdict: $v, note: $note} end) as $d |
        $h + {verdict: $d.verdict, evidence: $ev, note: $d.note, checked: true, rig: ($ev | on_rig)}
      end] as $hyps |
    [$RF[] | . as $f | ($f.evidence | evidence) as $ev | ($f.title | str | gsub("^\\s+|\\s+$"; "")) as $t |
      if $t == "" then {rejected: ($f + {reason: "no title"})}
      elif ($ev | length) == 0 then {rejected: ($f + {reason: "no screenshot of this walk"})}
      else {kept: {title: $t,
        kind: (if ($f.kind | IN("missing_element", "feedback", "label", "layout", "navigation", "convention", "other")) then $f.kind else "other" end),
        severity: (if ($f.severity | IN("critical", "major", "minor")) then $f.severity else null end),
        screen: ($f.screen | str), heuristic: ($f.heuristic | str), detail: ($f.detail | str),
        evidence: $ev, rig: ($ev | on_rig)}} end] as $sorted |
    ([$sorted[] | .kept | objects] | to_entries | map({id: "E-\(.key + 1)"} + .value)) as $findings |
    ([$sorted[] | .rejected | objects]) as $rejected |
    {expert: 1} + $meta +
    {excluded: (($hyp[0] // {}).excluded // {rig_losses: 0, rig_friction_steps: 0}),
     counts: {confirmed: ([$hyps[] | select(.verdict == "confirmed")] | length),
              refuted: ([$hyps[] | select(.verdict == "refuted")] | length),
              unclear: ([$hyps[] | select(.verdict == "unclear")] | length),
              findings: ($findings | length), rejected: ($rejected | length)},
     hypotheses: $hyps, findings: $findings, rejected: $rejected, dropped_hypothesis_ids: $dropped}'
}

# expert_render_md <session-dir> — expert.md from expert.json, in
# SYNTHESIS_LANG. Links are relative to the session directory: the expert's
# screenshots under expert/shots/, a persona's at and left_at under its run.
expert_render_md() {
  local session="${1%/}" pl=0 video=""
  [ "${SYNTHESIS_LANG:-en}" = pl ] && pl=1
  if [ -f "$session/expert/video.mp4" ]; then video="expert/video.mp4"; elif [ -f "$session/expert/video.webm" ]; then video="expert/video.webm"; fi
  jq -r --argjson pl "$pl" --arg video "$video" "$EXPERT_JQ_DEFS"'
    def t($pl_text; $en_text): if $pl == 1 then $pl_text else $en_text end;
    def flat: tostring | gsub("[\r\n]+"; " ");
    def cell: flat | gsub("\\|"; "\\|");
    def own($s): "[\($s)](expert/shots/\($s).png)";
    def theirs($dir; $s): if $s == null then "—" else "[\(step_ref($dir; $s))](\($dir)/shots/\($s).png)" end;
    def evidence: if length == 0 then "—" else map(own(.)) | join(", ") end;
    def rig: if .rig then " (rig?)" else "" end;
    "# " + t("Przejście eksperta"; "Expert pass") + " — \(.session)", "",
    t("Ekspert UX przeszedł aplikację po personach, na tym samym stanowisku: stan `\(.state)`, język `\(.language)`, model `\(.model)`, \(.steps) kroków, wynik `\(.outcome)`. Sprawdził jedną hipotezę na każdą stratę aplikacji i każdy ekran z tarciem z lejka sesji, potem kluczowe przepływy według heurystyk i konwencji platformy. Jego ustalenia są tylko tutaj: nie wchodzą do lejka, wyników person, rejestru ustaleń ani recall person. Dowodem są wyłącznie zrzuty z jego przejścia.";
      "A UX expert walked the app after the personas, on the same rig: state `\(.state)`, language `\(.language)`, model `\(.model)`, \(.steps) steps, outcome `\(.outcome)`. It checked one hypothesis per loss of the app and per screen with friction in the session'"'"'s funnel, then the key flows against heuristics and platform conventions. Its findings are here only: they are not part of the funnel, the personas'"'"' outcomes, the findings ledger or the personas'"'"' recall. Its only evidence is the screenshots of its own walk."),
    (if $video != "" then "", "[" + t("Wideo przejścia"; "Video of the walk") + "](\($video))" else empty end),
    (if .tainted then "", t("**Incydent stanowiska w tym przejściu** (\([.taint[]?.kind] | unique | join(", "))): to, co opiera się tylko na podejrzanych krokach, ma oznaczenie rig?.";
      "**A rig incident in this walk** (\([.taint[]?.kind] | unique | join(", "))): what rests only on suspect steps is marked rig?.") else empty end),
    "",
    "## " + t("Hipotezy z lejka"; "Hypotheses from the funnel"), "",
    t("Potwierdzone: \(.counts.confirmed), obalone: \(.counts.refuted), niejasne: \(.counts.unclear). Pominięte jako incydenty stanowiska: \(.excluded.rig_losses // 0) strat, \(.excluded.rig_friction_steps // 0) kroków z tarciem.";
      "Confirmed: \(.counts.confirmed), refuted: \(.counts.refuted), unclear: \(.counts.unclear). Left out as rig incidents: \(.excluded.rig_losses // 0) losses, \(.excluded.rig_friction_steps // 0) friction steps."), "",
    (if (.hypotheses | length) == 0 then t("Brak."; "None.") else
      "| ID | " + t("Źródło"; "Source") + " | " + t("Hipoteza"; "Hypothesis") + " | " + t("Werdykt"; "Verdict") + " | " + t("Dowód"; "Evidence") + " | " + t("Notatka eksperta"; "Expert'"'"'s note") + " |",
      "|---|---|---|---|---|---|",
      (.hypotheses[] |
        (if .source == "loss" then
          "\(.run), " + t("potrzeba"; "need") + " \(.need_no): \(.need | cell); `\(.how)`; " + t("gdzie"; "at") + " \(theirs(.run; .at)); " + t("następny ekran"; "next screen") + " \(theirs(.run; .left_at))"
        else
          t("tarcie"; "friction") + ": " + (if .screen == null then t("(bez tytułu ekranu)"; "(no screen title)") else (.label // .screen | cell) end) +
            "; \(.personas | length) " + t("person"; "personas") + ", \(.runs | length) " + t("przebiegów"; "runs") + ", \(.steps) " + t("kroków"; "steps")
        end) as $src |
        "| \(.id) | \($src) | \(.hypothesis | cell) | `\(.verdict)`\(rig)\(if .checked then "" else " (" + t("niesprawdzona"; "not checked") + ")" end) | \(.evidence | evidence) | \(.note | cell) |")
    end),
    "",
    "## " + t("Ustalenia eksperta"; "The expert'"'"'s findings"), "",
    (if (.findings | length) == 0 then t("Brak."; "None.") else
      (.findings[] | "- **\(.id)** [\(.severity // "—")] `\(.kind)`\(rig) — \(.title | flat). " + t("Ekran"; "Screen") + ": \(.screen | flat). " +
        t("Heurystyka"; "Heuristic") + ": \(.heuristic | flat). \(.detail | flat) \(.evidence | evidence)")
    end),
    (if (.rejected | length) == 0 then empty else
      "", "## " + t("Odrzucone (brak dowodu na zrzucie z tego przejścia)"; "Rejected (no screenshot of this walk)"), "",
      (.rejected[] | "- \(.title // "" | flat) — \(.reason)")
    end),
    (if (.dropped_hypothesis_ids | length) == 0 then empty else
      "", t("Odpowiedź wymieniła hipotezy, których nie było: "; "The reply named hypotheses that do not exist: ") + (.dropped_hypothesis_ids | join(", ")) + "."
    end)' "$session/expert.json"
  expert_notes_md "$session" "$pl"
}

# expert_notes_md <session-dir> <pl 0|1> — the appendix of expert.md: every
# non-empty turn note of the walk, in step order, with its screenshot and the
# findings that cite that screenshot. The report is written from these notes
# and can leave a problem out; here none is lost. Prints nothing when the
# walk left no step files.
expert_notes_md() {
  local session="${1%/}" pl="$2" files=() f
  for f in "$session"/expert/steps/shot-[0-9]*.json; do
    case "$f" in *[0-9].json) [ -f "$f" ] && files+=("$f") ;; esac
  done
  [ ${#files[@]} -gt 0 ] || return 0
  for f in "${files[@]}"; do
    jq -c --arg s "$(basename "$f" .json)" '{s: $s, need: (.need // "" | tostring), note: ((.surprise // "") | tostring | gsub("[\r\n]+"; " ") | gsub("^ +| +$"; ""))}' "$f" 2>/dev/null
  done | jq -rs --argjson pl "$pl" --slurpfile x "$session/expert.json" '
    def t($pl_text; $en_text): if $pl == 1 then $pl_text else $en_text end;
    ([$x[0].findings[]? | {id, ev: (.evidence // [])}]) as $f |
    map(select(.note != "")) | sort_by(.s) |
    "", "## " + t("Notatki z przejścia"; "Notes from the walk"), "",
    t("Każda niepusta notatka eksperta, krok po kroku. Raport powstał z nich i mógł coś pominąć; tu jest wszystko. W nawiasie ustalenia, które cytują ten zrzut.";
      "Every non-empty note of the expert, step by step. The report was written from them and can leave something out; everything is here. In brackets, the findings that cite this screenshot."), "",
    (if length == 0 then t("Brak."; "None.") else
      .[] | .s as $s | ([$f[] | select(.ev | index($s)) | .id]) as $by |
      "- [\(.s)](expert/shots/\(.s).png)" + (if .need != "" then " `\(.need)`" else "" end) +
        (if ($by | length) > 0 then " (" + ($by | join(", ")) + ")" else "" end) + " — \(.note)"
    end)'
}

# expert_clear <session-dir> — removes an earlier expert pass and its score,
# so a new one never mixes with it. The seeded table loses its expert column
# until the new pass is scored.
expert_clear() {
  local session="${1%/}"
  rm -rf "$session/expert" "$session/expert.json" "$session/expert.md" \
    "$session/seeded-score-expert.json" "$session/seeded-score-expert-system.md" "$session/seeded-score-expert.jsonl"
  [ ! -s "$session/seeded-score.json" ] || render_seeded_md "$session"
}

# expert_walk <session-dir> — the walk, from expert/hypotheses.json: reset to
# EXPERT_STATE in EXPERT_LANG at the device's own font and theme, the turns
# (persona_turns, on MODEL_EXPERT, each with the hypotheses still open), then
# the report from the turn notes. Writes everything under expert/, the walk's
# own fields for expert.json into expert/walk.json, and the report's JSON into
# expert/report.json. Timed like a run (timing.tsv), so a rig incident marks
# it the same way. Fails only when the app cannot be put into the state.
expert_walk() {
  local session="${1%/}"
  local out="$session/expert"
  local persona='{"id": "expert", "name": "UX expert", "avoids": []}'
  local sys="$out/system-prompt.md" max_steps="$EXPERT_MAX_STEPS" n_needs needs focus=""
  local t_run_start started_at step=0 history="" feedback="" outcome="limit" outcome_reason="" cost=0 bad=0
  local turn_model="$MODEL_EXPERT" turn_note=expert_open_note
  mkdir -p "$out/shots" "$out/steps"
  n_needs="$(jq '.hypotheses | length' "$out/hypotheses.json")"
  t_run_start="$(date +%s)"
  log "▶ expert: $n_needs hypotheses, state=$EXPERT_STATE lang=$EXPERT_LANG, at most $max_steps steps ($MODEL_EXPERT)"

  # The device's own profile, no state read: the expert is not a person with
  # a font size, and there is no need of its own to check in the end state.
  if ! (reset_app "$EXPERT_STATE" "$EXPERT_LANG") || ! app_wait_ready 90 ||
    { declare -F state_ready >/dev/null && ! (state_ready "$EXPERT_STATE" "$EXPERT_LANG"); }; then
    log "WARNING: could not put the app into state '$EXPERT_STATE' ($EXPERT_LANG) — no expert pass"
    return 1
  fi

  # The tasks real users came with: every persona's needs, each once.
  needs="$(jq -r '[.personas[]?.needs[]? | if type == "string" then . else tojson end] |
    reduce .[] as $x ([]; if index([$x]) then . else . + [$x] end) | map("- " + .) | join("\n")' "$session/personas.json" 2>/dev/null)"
  [ -n "$needs" ] || needs="(this session recorded no needs)"
  [ -z "$EXPERT_FOCUS" ] || focus="- The study owner asks you to look especially at: $EXPERT_FOCUS"
  T_BRIEF="$(cat "$(brief_for "$EXPERT_LANG")")" \
    T_STATE="$(state_desc "$EXPERT_STATE")" \
    T_NEEDS="$needs" \
    T_HYPOTHESES="$(expert_hypotheses_text "$out/hypotheses.json")" \
    T_ACTIONS="$(persona_actions "$persona")" \
    T_FOCUS="$focus" \
    T_LANG="$SYNTHESIS_LANG" T_MAX_STEPS="$max_steps" T_SHOT_W="$SHOT_WIDTH" T_SHOT_H="$SHOT_HEIGHT" \
    render_template "$(prompt_file expert.md)" >"$sys"

  video_start "$out/video.webm"
  started_at="$(date +%s)"
  : >"$out/actions.log"
  {
    carried_stall "${LAST_STALL:-}" "$t_run_start"
    printf 'reset\t%s\t0\t%s\t%s\n' "$t_run_start" "$((started_at - t_run_start))" "$RESET_ALLOW_SECONDS"
  } >"$out/steps/timing.tsv"

  persona_turns

  sleep 1
  video_stop
  local t_close outcome_text attempt json="" taint
  t_close="$(date +%s)"
  video_compact "$out/video.webm" "$out/video.mp4"

  # The report, from the turn notes; once more when it has no list of verdicts.
  case "$outcome" in
    done) outcome_text="you finished: $outcome_reason" ;;
    give_up) outcome_text="you stopped early: $outcome_reason" ;;
    limit) outcome_text="you used all $max_steps turns" ;;
    *) outcome_text="the session was interrupted by a technical error" ;;
  esac
  T_OUTCOME="$outcome_text" T_HISTORY="$history" T_LANG="$SYNTHESIS_LANG" \
    render_template "$(prompt_file expert-report.md)" >"$out/report-prompt.md"
  for attempt in 1 2; do
    if [ "$attempt" = 1 ]; then
      user_message "$(cat "$out/report-prompt.md")"
    else
      log "WARNING: the expert's report had no list of verdicts — asking once more"
      user_message "$(cat "$out/report-prompt.md")

Your previous reply was not one JSON object with a \"hypotheses\" array. Reply with that JSON object only."
    fi | isolated_claude "$MODEL_EXPERT" "$sys" "$out/report-$attempt.jsonl" >"$out/report.raw.txt"
    cost="$(add_cost "$cost" "$(result_cost "$out/report-$attempt.jsonl")")"
    json="$(extract_json <"$out/report.raw.txt")"
    jq -e '.hypotheses | type == "array"' <<<"${json:-null}" >/dev/null 2>&1 && break
  done
  printf '%s\n' "${json:-null}" >"$out/report.json"

  printf 'close\t%s\t0\t%s\t%s\n' "$t_close" "$(($(date +%s) - t_close))" "$CLOSE_ALLOW_SECONDS" >>"$out/steps/timing.tsv"
  taint="$(run_taint "$out")"
  [ -n "$taint" ] || taint="[]"
  jq -n --arg sid "$(basename "$session")" --arg state "$EXPERT_STATE" --arg lang "$EXPERT_LANG" --arg model "$MODEL_EXPERT" \
    --argjson steps "$step" --arg outcome "$outcome" --arg reason "$outcome_reason" \
    --argjson cost "$cost" --argjson secs "$(($(date +%s) - started_at))" --argjson taint "$taint" \
    '{session: $sid, state: $state, language: $lang, model: $model, steps: $steps, outcome: $outcome,
      outcome_reason: $reason, cost_usd: $cost, seconds: $secs,
      tainted: (($taint | length) > 0 or $outcome == "error"), taint: $taint}' >"$out/walk.json"
}

# expert_pass <session-dir> — the whole pass: the hypotheses from the runs'
# funnel.json files (read, never rewritten), the walk, the engine's check of
# the report, then expert.json and expert.md in the session. Returns 1 when
# there is no walk; the session goes on without it.
expert_pass() {
  local session="${1%/}" out shots suspect
  out="$session/expert"
  mkdir -p "$out"
  expert_collect "$session" | expert_hypotheses >"$out/hypotheses.json" && [ -s "$out/hypotheses.json" ] || {
    log "WARNING: could not write the expert's hypotheses — no expert pass"
    return 1
  }
  log "expert pass: $(jq -r '"\(.hypotheses | length) hypotheses from the funnel (\([.hypotheses[] | select(.source == "loss")] | length) losses, \([.hypotheses[] | select(.source == "friction")] | length) friction screens; left out as rig incidents: \(.excluded.rig_losses) losses, \(.excluded.rig_friction_steps) friction steps)"' "$out/hypotheses.json")"
  expert_walk "$session" || return 1
  shots="$(for f in "$out"/shots/shot-[0-9][0-9][0-9].png; do [ -f "$f" ] && basename "$f" .png; done | jq -Rsc 'split("\n") | map(select(. != ""))')"
  suspect="$(jq -c '[.taint[]?.suspect_steps[]?] | unique' "$out/walk.json")"
  if ! expert_result "$out/report.json" "$shots" "$suspect" "$out/hypotheses.json" "$(jq -c . "$out/walk.json")" >"$session/expert.json.tmp" ||
    ! jq -e '.expert == 1' "$session/expert.json.tmp" >/dev/null 2>&1; then
    rm -f "$session/expert.json.tmp"
    log "WARNING: could not check the expert's report — see $out/report.raw.txt"
    return 1
  fi
  mv "$session/expert.json.tmp" "$session/expert.json"
  expert_render_md "$session" >"$session/expert.md"
  log "■ expert: $(jq -r '"\(.outcome) after \(.steps) steps; hypotheses confirmed \(.counts.confirmed), refuted \(.counts.refuted), unclear \(.counts.unclear); findings \(.counts.findings), rejected \(.counts.rejected)" + (if .tainted then ", TAINTED" else "" end) + ", $\(.cost_usd)"' "$session/expert.json") → $session/expert.md"
}
