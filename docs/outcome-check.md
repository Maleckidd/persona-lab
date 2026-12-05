# The outcome check

What the engine does about a persona whose account of the run and the app's
own state disagree. The rig and gesture controls are in
[how-it-works.md](how-it-works.md). What this check does *not* yet do is in
[limitations.md](limitations.md), and the sample session shows it on two
real runs ([../sample/](../sample/)).

**The outcome.** `done` is what the persona believes. With a `capture_state`
hook in the config the engine reads what is actually stored in the app, after
the reset and again after the run, both times after a restart so an unsaved
form doesn't count. The lines the second read adds are what the persona did.
Two checks use them:

- the persona's own `expect` patterns (hand-written personas only):
  `{"need": 1, "label": "the cake is saved", "matches": "piernik"}`,
  `{"need": 3, "label": "no private notes left", "lacks": "buziaki"}`. They
  are regular expressions and involve no model;
- a judge: one tool-free model call, isolated like a persona, that gets the
  needs, the materials and both states and answers per need `met`, `partly`,
  `not_met` or `unverifiable`, and, from the persona's closing words alone,
  whether the persona believes that need was achieved (`claimed`, now only the
  fallback: see below). The judge is never given the persona's report.

**What the persona believes.** After the judge, a second short tool-free call
(`MODEL_CLAIMS`, haiku by default, within `MAX_BUDGET_CLAIMS`, 0.25 USD) reads
the "how it went" part of the persona's own report (the `## Jak poszło`
heading, or whatever `CLAIMS_SECTION` names), the numbered needs and how the
session ended. It never gets the app, its state, the think-aloud, the reason
given with `done` or the report's other parts. Per need it answers `true`,
`false` or `null` (the report says nothing about it), with the words that show
it. A `null` becomes `true` only in a `done` run: the persona said it was
finished and did not except that need. `outcome.json` then has the answer as
each need's `claimed`, the words as `claimed_quote`, and `claims_source:
"report"`. When the report has no such part, or the answer is unusable (not
JSON, the wrong number or order of entries, a string for a boolean, `true` or
`false` without a quote), the judge's `claimed` stands and `claims_source` is
`"judge"`; with no usable judge answer there is no claims call and it is
`null`. The judge is never shown the report, so its verdict cannot lean on
what the persona wrote; the selftest proves it by running the real pipeline
with a marker sentence in the report and checking that no line of the report
reaches the judge's message or its system prompt.

`summary.json` then has `verified` (`met` / `partly` / `not_met` /
`unverifiable`, or `none` when nothing was checked), `self_report` and
`claims_source`. `overclaimed` means the persona left with a belief the end
state contradicts: a need it believes in has nothing in the app, or one of the
owner's patterns for such a need fails. That
is the most expensive kind of usability problem (the user leaves believing it
worked), and no report written by the persona can contain it. The synthesis
reports each one. The judge is a model reading a screen capture, so the
synthesis is told to open `state.md` itself before repeating a verdict.

**`self_report` with the claims from the report.** Only a `claimed: true` is a
belief, and it holds however the run ended: a persona that ran out of turns
and wrote "I saved it" over an empty app is `overclaimed`. `underclaimed` is
per need: a need that is `met` and that the report calls a failure or doubts
(`claimed: false`); `outcome.json` counts them in `needs_underclaimed`. When
both apply, `overclaimed` wins. A failed pattern on no particular need counts
as believed only in a `done` run. Runs whose claims are the judge's
(`claims_source: "judge"`) keep the old rule: only a `done` run can be
`overclaimed`, a need the judge does not mark `claimed: false` counts as
believed, and `underclaimed` is a run that did not end with `done` and yet has
everything met.

Two things are deliberately not an overclaim. `done` with a reason that says
"I only got the eggs onto the list" claims nothing about the rest: the action
means "I am finished, successfully or not". And `partly` alone lowers
`verified` without flagging the run, because the judge gives it for an
inference it could not confirm as readily as for a missing step. The first
session with the check (iteration 11) flagged both of its runs under the older
rule, "done and not fully met", and neither persona had believed anything
false.

The check sees only what `capture_state` reads. A part of the app the hook
does not visit comes out as `not_met` for every need that lives there, so when
a verdict looks wrong, look at what the hook covers before blaming the judge.

From this commit the `overclaimed`/`underclaimed` counts in `summary.json`,
the history page and `--compare` follow these rules; earlier sessions and runs
with `claims_source: "judge"` were counted under the old ones, so compare
across that line with care.
