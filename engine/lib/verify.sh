# shellcheck shell=bash
#
# What the engine checks about a run on its own, without taking the persona's
# word for it:
#
#   run_taint           did the rig misbehave (host asleep, a hung call)?
#   check_expectations  the study owner's patterns against the end state
#   judge_outcome       per need: does the end state show it was achieved?
#   report_claims       per need: does the person's own report say they believe it was?
#
# A persona reports what it believes. A person who believes they saved a recipe
# and didn't is the most expensive kind of usability problem, and only a look
# at the app's real end state can find it.
#
# Source after common.sh and load_config.

# run_taint <run-dir> — prints a JSON array of rig incidents in this run.
#
# A turn normally takes seconds. One that took minutes means the host slept or
# a call hung, and what the persona saw right after (a failed request, a blank
# screen) says nothing about the app. Reads steps/timing.tsv; runs recorded
# before it existed fall back to the clock times in actions.log.
#
# timing.tsv: sid, start, think, act, allow, device calls, characters typed,
# read-back of the typed field (ok | mismatch | unknown | - for none). Older
# files have 5 or 6 columns; the missing ones read as 0 and "-".
#
# Each incident: {kind, at: "shot-NNN", seconds, suspect_steps: [...]}.
#
#   stall        a turn, the setup ("reset") or the part after the last turn
#                ("close": end state, report, judge) took longer than
#                STALL_SECONDS plus what it is allowed. suspect_steps are the
#                turns that started within POST_STALL_SECONDS after it, the
#                stalled one included.
#   typing_mismatch
#                right after the turn typed, the focused field did not hold the
#                sent text (the driver's read-back, column 8 of timing.tsv); a
#                device call that failed half-way, or a keyboard that did not
#                come up, counts too. Whatever the timing, and before a stall
#                of the same turn. Only that turn is suspect.
#   slow_typing  a typing turn of at least TYPE_SLOW_MIN_CALLS device calls
#                averaged more than TYPE_CALL_SECONDS a call. A loaded
#                emulator loses letters at that pace: in the session this rule
#                comes from, ten long texts typed at up to 4.6 s a call arrived
#                whole, the one at 5.8 s did not. Only that turn is suspect.
#                Only when the read-back could not tell (unknown, or none): one
#                that saw the text, whole or not, has said what the pace would.
#   after_stall  the run started within POST_STALL_SECONDS of a stall in the
#                run before it (see carried_stall). Every turn is suspect.
run_taint() {
  local dir="$1"
  if [ -s "$dir/steps/timing.tsv" ]; then
    perl -e '
      my ($stall, $post, $slow_min) = splice @ARGV, 0, 3;
      my (@rows, @out, $after);
      while (<>) {
        chomp; my @f = split /\t/;
        if ($f[0] eq "after") { $after = $f[2]; next }
        push @rows, { sid => $f[0], start => $f[1], think => $f[2], act => $f[3], allow => $f[4] // 0, calls => $f[5] // 0,
          chars => $f[6] // 0, typed => $f[7] // "-" };
      }
      if (defined $after) {
        push @out, sprintf(q({"kind":"after_stall","at":"reset","seconds":%d,"suspect_steps":[%s]}), $after,
          join(",", map { qq("$_->{sid}") } grep { $_->{sid} =~ /^shot-/ } @rows));
      }
      for my $i (0 .. $#rows) {
        my $r = $rows[$i];
        push @out, sprintf(q({"kind":"typing_mismatch","at":"%s","seconds":%d,"suspect_steps":["%s"]}), $r->{sid}, $r->{act}, $r->{sid})
          if $r->{typed} eq "mismatch";
        my $over = 0;
        $over = $r->{think} if $r->{think} > $stall;
        $over = $r->{think} + $r->{act} if $r->{act} > $stall + $r->{allow};
        if (!$over) {
          # Enough calls to speak of a rate, the rate below what the rig keeps,
          # and no read-back that saw the field.
          push @out, sprintf(q({"kind":"slow_typing","at":"%s","seconds":%d,"suspect_steps":["%s"]}), $r->{sid}, $r->{act}, $r->{sid})
            if $r->{calls} >= $slow_min && $r->{act} > $r->{allow} && $r->{typed} ne "ok" && $r->{typed} ne "mismatch";
          next;
        }
        my $end = $r->{start} + $r->{think} + $r->{act};
        my @sus = ($r->{sid});
        for my $j ($i + 1 .. $#rows) {
          next if $rows[$j]{sid} eq "close";
          push @sus, $rows[$j]{sid} if $rows[$j]{start} <= $end + $post || $j == $i + 1;
        }
        push @out, sprintf(q({"kind":"stall","at":"%s","seconds":%d,"suspect_steps":[%s]}), $r->{sid}, $over, join(",", map { qq("$_") } @sus));
      }
      print "[" . join(",", @out) . "]\n";
    ' "$STALL_SECONDS" "$POST_STALL_SECONDS" "${TYPE_SLOW_MIN_CALLS:-10}" "$dir/steps/timing.tsv"
  elif [ -s "$dir/actions.log" ]; then
    # Legacy: one clock time per turn, taken after the action. The gap between
    # two of them is a whole turn, so the threshold is doubled.
    perl -e '
      my ($stall, $post) = splice @ARGV, 0, 2;
      my (@rows, @out);
      while (<>) { my @f = split /\t/; next unless $f[1] =~ /^(\d+):(\d+):(\d+)$/; push @rows, { sid => $f[0], t => $1 * 3600 + $2 * 60 + $3 } }
      for my $i (1 .. $#rows) {
        my $gap = $rows[$i]{t} - $rows[$i - 1]{t};
        $gap += 86400 if $gap < 0;
        next unless $gap > 2 * $stall;
        my @sus = ($rows[$i]{sid});
        for my $j ($i + 1 .. $#rows) {
          my $d = $rows[$j]{t} - $rows[$i]{t};
          $d += 86400 if $d < 0;
          push @sus, $rows[$j]{sid} if $d <= $post || $j == $i + 1;
        }
        push @out, sprintf(q({"kind":"stall","at":"%s","seconds":%d,"suspect_steps":[%s]}), $rows[$i]{sid}, $gap, join(",", map { qq("$_") } @sus));
      }
      print "[" . join(",", @out) . "]\n";
    ' "$STALL_SECONDS" "$POST_STALL_SECONDS" "$dir/actions.log"
  else
    echo '[]'
  fi
}

# run_last_stall <run-dir> — "<end, epoch seconds><TAB><seconds>" of the last
# stall this run had itself, nothing when it had none. The session hands it to
# the next run.
run_last_stall() {
  [ -s "$1/steps/timing.tsv" ] || return 0
  perl -e '
    my $stall = shift @ARGV;
    my $last;
    while (<>) {
      chomp; my @f = split /\t/;
      next if $f[0] eq "after";
      my ($think, $act, $allow) = ($f[2], $f[3], $f[4] // 0);
      my $over = $think > $stall ? $think : 0;
      $over = $think + $act if $act > $stall + $allow;
      $last = join("\t", $f[1] + $think + $act, $over) if $over;
    }
    print "$last\n" if defined $last;
  ' "$STALL_SECONDS" "$1/steps/timing.tsv"
}

# carried_stall <last stall of the previous run> <start of this run> — the
# "after" row for this run's timing.tsv when it starts within
# POST_STALL_SECONDS of that stall, nothing otherwise.
#
# Inside a run the turns right after a stall are suspect. Across two runs that
# rule found nothing: the setup of the next run takes minutes, so its first
# turn is already outside the window, and a run that began four seconds after
# the host woke from a night's sleep came out clean. Such a run is marked as a
# whole. Whether its failures are artifacts is for the synthesis to weigh
# against the clean runs; the engine only says where the run stood.
carried_stall() {
  local end="${1%%	*}" seconds="${1#*	}"
  [ -n "$1" ] || return 0
  [ $(($2 - end)) -le "$POST_STALL_SECONDS" ] || return 0
  printf 'after\t%s\t%s\n' "$end" "$seconds"
}

# type_calls <text> [keys|ime] — how many device calls typing it takes. keys
# (the default): one per word and one per line break, the way type_text sends
# it. ime: one commit per 600 characters of a line (none for an empty line)
# and one per line break, the way the Android driver's ime_commits sends it.
# The allowance for a typing turn is counted from this.
type_calls() {
  if [ "${2:-keys}" = ime ]; then
    jq -rn --arg t "$1" '$t | split("\n") |
      (map(length | if . == 0 then 0 else ((. + 599) / 600 | floor) end) | add // 0) + ([length - 1, 0] | max)'
  else
    jq -rn --arg t "$1" '$t | split("\n") |
      (map(split(" ") | map(select(. != "")) | length) | add // 0) + ([length - 1, 0] | max)'
  fi
}

# state_new_lines <state-before> <state-after> — the lines the session added:
# what is in the second read of the app and was not in the first. Only that is
# the persona's doing; a recipe that was there before the session proves
# nothing about it. With no first read, everything counts.
state_new_lines() {
  if [ -s "$1" ]; then
    diff "$1" "$2" | sed -n 's/^> //p'
  else
    cat "$2"
  fi
}

# check_expectations <persona-json> <state-file> — prints a JSON array, one
# entry per pattern in the persona's "expect". The engine passes the new lines
# of the end state (state_new_lines), so "matches" means "the session put it
# there" and "lacks" means "the session did not leave it behind":
#
#   "expect": [{"need": 1, "label": "the cake is saved", "matches": "piernik"},
#              {"need": 3, "label": "no private notes left", "lacks": "buziaki"}]
#
# Patterns are Perl regular expressions, case-insensitive, matched against the
# end state. "pass" is true, false, or null for a pattern that does not
# compile. The persona never sees "expect".
check_expectations() {
  perl -MJSON::PP -e '
    my ($persona, $file) = @ARGV;
    my $p = JSON::PP->new->utf8->decode($persona);
    open my $fh, "<:encoding(UTF-8)", $file or die "cannot read $file";
    my $text = do { local $/; <$fh> };
    my @out;
    for my $e (@{ $p->{expect} // [] }) {
      for my $kind ("matches", "lacks") {
        next unless defined $e->{$kind};
        my $hit = eval { $text =~ /$e->{$kind}/i ? 1 : 0 };
        my $pass = $@ ? JSON::PP::null
          : (($kind eq "matches") == !!$hit) ? JSON::PP::true : JSON::PP::false;
        push @out, { need => $e->{need}, label => $e->{label} // "", kind => $kind, pattern => $e->{$kind}, pass => $pass };
      }
    }
    print JSON::PP->new->utf8->canonical->encode(\@out), "\n";
  ' "$1" "$2"
}

# judge_outcome <persona-json> <run-dir> <outcome> <outcome-reason> <lang> <system-prompt-out>
#
# One tool-free model call, isolated like a persona: the persona's needs and
# materials, what it claims, and the app's state before and after. Prints
# {"needs": [{need, verdict, claimed, evidence, note}]} or nothing when the call fails.
# The transcript goes to <run-dir>/steps/judge.jsonl.
judge_outcome() {
  local persona="$1" dir="$2" outcome="$3" reason="$4" lang="$5" sys="$6" before="" msg
  T_LANG="$lang" render_template "$(prompt_file judge.md)" >"$sys"
  [ -s "$dir/state-before.md" ] && before="$(head -c "$STATE_MAX_CHARS" "$dir/state-before.md")"
  msg="# The person's needs

$(jq -r '.needs // [] | to_entries | map("\(.key + 1). \(.value)") | join("\n")' <<<"$persona")

# The materials they had

$(jq -r '.materials // "(none)" | if type == "string" then . else tojson end' <<<"$persona")

# What the person claims

Outcome: $outcome. $reason

# The app BEFORE the session

<state-before>
${before:-(not captured)}
</state-before>

# The app AFTER the session (the evidence)

<state-after>
$(head -c "$STATE_MAX_CHARS" "$dir/state.md")
</state-after>

# Lines that are in AFTER and were not in BEFORE (computed, for orientation)

<added>
$(head -c "$STATE_MAX_CHARS" "$dir/state-new.md" 2>/dev/null)
</added>

Reply with one JSON object only."
  user_message "$msg" | isolated_claude "$MODEL_JUDGE" "$sys" "$dir/steps/judge.jsonl" | extract_json
}

# What the person believes they achieved, read from their own report.
#
# The judge decides what is in the app and is never shown the report: the
# person's words would colour its reading of the end state. What the person
# believes is a second question, and its answer is in the report's "how it
# went" part (CLAIMS_SECTION), so a second tool-free call reads that part, the
# needs and how the session ended, and nothing else: no app, no state, no
# think-aloud, not the reason given with "done". Its answer replaces the
# judge's "claimed" per need; when there is no part to read or the answer is
# not usable, the judge's claims stand (claims_source tells which).

# claims_section <report.md> — the body of the report's CLAIMS_SECTION part,
# trimmed, up to the next heading of any level (or the end of the file).
# Nothing when the file is missing or empty, the heading is absent or the part
# is empty. report.md is the file every run has; the part has no bullets, so
# check_citations leaves it as the person wrote it.
claims_section() {
  [ -s "$1" ] || return 0
  perl -e '
    my ($file, $sections) = @ARGV;
    open my $fh, "<", $file or exit 0;
    my ($on, @out);
    while (<$fh>) {
      if (/^#{1,6}\s/) { last if $on; $on = 1 if /^##\s*(?:$sections)/i; next }
      push @out, $_ if $on;
    }
    my $t = join "", @out; $t =~ s/^\s+//; $t =~ s/\s+$//;
    print "$t\n" if length $t;
  ' "$1" "${CLAIMS_SECTION:-Jak poszło|How it went}"
}

# claims_outcome_line <outcome> — how the session ended, in the words the
# claims reader is given. Only to help it read the report: a session that ran
# out of turns can still come with "I saved it".
claims_outcome_line() {
  case "$1" in
    done) echo "Outcome: done. The person ended the session themselves, saying they were finished, successfully or not." ;;
    give_up) echo "Outcome: give_up. The person gave up and closed the app." ;;
    limit) echo "Outcome: limit. The session stopped at the person's turn limit; they did not end it themselves." ;;
    *) echo "Outcome: $1. The session was cut short by a technical error." ;;
  esac
}

# claims_message <persona-json> <report.md> <outcome> — the claims reader's
# message: how the session ended, the numbered needs and the report's "how it
# went" part. Status 1 and nothing printed when the report has no such part.
# It must not start like the judge's message ("# The person's needs").
claims_message() {
  local section
  section="$(claims_section "$2")"
  [ -n "$section" ] || return 1
  printf '%s\n' "# How the session ended

$(claims_outcome_line "$3")

# The needs

$(jq -r '.needs // [] | to_entries | map("\(.key + 1). \(.value | if type == "string" then . else tojson end)") | join("\n")' <<<"$1")

# What the person wrote: the \"how it went\" part of their report

<report>
$section
</report>

Reply with one JSON object only."
}

# claims_apply <judge-json> <reply-text> <outcome> <n-needs> — the judge's
# answer with the claims from the reader's reply (printed).
#
# A usable reply has one entry per need, in order ("no" is its position, a
# quoted number accepted), each with "claimed" the JSON value true, false or
# null, and a quote for true and false. Then each need's "claimed" is the
# reply's, "claimed_quote" is added, and claims_source is "report". A need the
# report says nothing about (null) is claimed in a done run: the person ended
# the session saying they were finished and did not except it. Otherwise it
# stays null, believed neither way.
#
# Anything else (no reply, not JSON, a count or order that does not match, a
# string for a boolean, a true or false with no quote) keeps the judge's claims
# with claims_source "judge". No judge answer stays null. The judge's own
# fields (verdict, evidence, note) are never changed.
claims_apply() {
  jq -cn --argjson judge "${1:-null}" --arg reply "$2" --arg outcome "$3" --argjson n "$4" '
    def answer_ok($k):
      type == "object" and has("claimed") and ((.no | tostring) == ($k + 1 | tostring)) and
      (.claimed == true or .claimed == false or .claimed == null) and
      ((.quote // "") | type == "string") and
      (.claimed == null or ((.quote // "") | test("\\S")));
    def reply_ok:
      type == "object" and (.needs | type) == "array" and (.needs | length) == $n and
      (.needs | to_entries | all(.value as $v | .key as $k | $v | answer_ok($k)));
    (try ($reply | fromjson) catch null) as $r |
    if $judge == null then null
    elif (($judge.needs | type) != "array") or ($judge.needs | length) != $n or ((try ($r | reply_ok) catch false) | not) then
      $judge + {claims_source: "judge"}
    else
      $judge | .needs |= [to_entries[] | .key as $k | .value + {
        claimed: ($r.needs[$k].claimed | if . == null and $outcome == "done" then true else . end),
        claimed_quote: ($r.needs[$k].quote // "")}] | . + {claims_source: "report"}
    end'
}

# report_claims <persona-json> <run-dir> <outcome> <judge-json> — the judge's
# answer with the claims read from the report (see claims_apply), printed.
#
# One tool-free call, isolated like the judge, on MODEL_CLAIMS within
# MAX_BUDGET_CLAIMS. Its system prompt is steps/claims-system.md, its
# transcript steps/claims.jsonl. No judge answer (null) makes no call and stays
# null; a report with no "how it went" part makes no call and keeps the
# judge's claims.
report_claims() {
  local persona="$1" dir="$2" outcome="$3" judge="${4:-null}" msg="" reply="" merged
  if [ "$judge" = null ]; then
    echo null
    return 0
  fi
  if msg="$(claims_message "$persona" "$dir/report.md" "$outcome")"; then
    render_template "$(prompt_file claims.md)" >"$dir/steps/claims-system.md"
    reply="$(user_message "$msg" |
      MAX_BUDGET_PER_CALL="$MAX_BUDGET_CLAIMS" isolated_claude "$MODEL_CLAIMS" "$dir/steps/claims-system.md" "$dir/steps/claims.jsonl" | extract_json)"
  else
    msg=""
    log "WARNING: $dir/report.md has no \"how it went\" part — the judge's claims stand"
  fi
  merged="$(claims_apply "$judge" "$reply" "$outcome" "$(jq '[.needs[]?] | length' <<<"$persona")")"
  [ -z "$msg" ] || [ "$(jq -r .claims_source <<<"$merged")" = report ] ||
    log "WARNING: no usable claims from the report in $dir — the judge's claims stand (see steps/claims.jsonl)"
  printf '%s\n' "$merged"
}

# outcome_verdict <expect-json> <judge-json> <outcome> — folds both checks into
# the run's outcome.json (printed).
#
#   verified            met | partly | not_met | unverifiable   (none: nothing was checked)
#   self_report         consistent | overclaimed | underclaimed | unknown
#   claims_source       report | judge | null (no usable judge answer)
#   needs_underclaimed  needs that are met and that the person does not believe
#                       in (claimed false)
#
# "overclaimed" is the person leaving with a belief the end state contradicts:
# a need they believe in has nothing in the app (the judge's "not_met"), or one
# of the owner's patterns for such a need fails. Who decides what the person
# believes depends on where the claims come from (report_claims):
#
# From the report (claims_source "report"), "claimed" is what the person's own
# "how it went" part says: true, false, or null when it says nothing about the
# need (report_claims has already made null true in a done run). Only true is
# a belief. It holds however the run ended, so a person who ran out of turns
# and wrote "I saved it" over an empty app is overclaimed. "underclaimed" is
# per need: a met need the report calls a failure or doubts (false).
# Overclaimed wins when both apply. A failed pattern on no need is believed in
# a done run only.
#
# From the judge (claims_source "judge", and every run before the report was
# read), the old rules stand. "done" alone claims nothing: the action means "I
# am finished, successfully or not", and the claim is in the reason given with
# it. So the judge also says per need whether the person believes it was
# achieved ("claimed"), and a need the person reports as failed is not an
# overclaim however empty the state is. A missing "claimed" counts as
# believed, which errs towards flagging. Only a done run can be overclaimed,
# and "underclaimed" is a run that did not end with done and yet has
# everything met. needs_underclaimed is counted here too, but does not drive
# self_report.
#
# Either way "partly" makes "verified" partly and is never an overclaim by
# itself: the judge gives it for an inference it could not confirm as readily
# as for a missing step.
outcome_verdict() {
  jq -n --argjson expect "${1:-[]}" --argjson judge "${2:-null}" --arg outcome "$3" '
    ($judge.needs // []) as $needs |
    (if $judge == null then null else ($judge.claims_source // "judge") end) as $source |
    ($source == "report") as $from_report |
    def believes: if $from_report then . == true else . != false end;
    def believed($n):
      if ($n | type) == "number" and $n >= 1 and $n <= ($needs | length) then ($needs[$n - 1].claimed | believes)
      elif $from_report then $outcome == "done"
      else true end;
    ([$expect[] | select(.pass == false)] | length) as $failed |
    ([$needs[] | select(.verdict == "not_met" and (.claimed | believes))] | length) as $missing |
    ([$expect[] | select(.pass == false) | select(believed(.need))] | length) as $broken |
    ([$needs[] | select(.verdict == "met" and .claimed == false)] | length) as $under |
    ([$needs[] | select(.verdict == "met")] | length) as $met |
    ([$needs[] | select(.verdict == "partly")] | length) as $partly |
    ([$needs[] | select(.verdict == "not_met")] | length) as $not |
    ([$expect[] | select(.pass == true)] | length) as $passed |
    (if ($needs | length) == 0 and ($expect | length) == 0 then "none"
     elif $met + $partly + $not + $failed + $passed == 0 then "unverifiable"
     elif $not + $partly + $failed == 0 then "met"
     elif $met + $partly + $passed == 0 then "not_met"
     else "partly" end) as $verified |
    {verified: $verified,
     self_report: (if $verified == "none" or $verified == "unverifiable" then "unknown"
       elif $from_report then
         (if $missing + $broken > 0 then "overclaimed" elif $under > 0 then "underclaimed" else "consistent" end)
       elif $outcome == "done" and $missing + $broken > 0 then "overclaimed"
       elif $outcome != "done" and $verified == "met" then "underclaimed"
       else "consistent" end),
     claims_source: $source,
     needs_met: $met, needs_partly: $partly, needs_not_met: $not, needs_contradicted: $missing,
     needs_underclaimed: $under,
     expect_failed: $failed, expect: $expect, needs: $needs}'
}
