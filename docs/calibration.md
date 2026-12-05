# Calibration on seeded defects

Run once, on 2026-11-18: recall 3 of 4 reached defects, every verdict checked
by hand, in [`sample/seeded/`](../sample/seeded/README.md). What that number
does and does not say is in
[limitations.md](limitations.md#recall-rests-on-one-session-and-four-defects).

How much of what is wrong do the personas catch? Plant a handful of usability
defects in a build, list them in a manifest (`engine/templates/seeded.json`),
run a normal session with `--seeded <manifest>`, and the engine reports recall:
the mutation-testing idea applied to a usability test.

- The personas can't see any file, and the synthesis is written before the
  scoring. Recall is measured on the personas' reports, never on the synthesis,
  because the synthesis reads the repository and could come across the manifest.
- Per defect: `reported` (in a report), `noticed` (only in the turn notes: the
  persona ran into it and didn't report it), `missed`, or `not_exercised`
  (nobody got there; left out of the denominator).
- A seeded session is archived in `history/` but stays out of the ledger.
- It measures misses, not false alarms: on a real app nobody knows the full
  list of true problems, so a finding outside the manifest is not a false one.
- With six defects the number is coarse. Use it to compare engine versions,
  models and persona sets against each other, on the same manifest.
- A session with an expert pass ([how-it-works.md](how-it-works.md#the-expert-pass))
  is scored twice. The personas first, exactly as without it: `seeded-score.json`
  does not change. Then the expert by a call of its own
  (`seeded-score-expert.md`), on its findings, its verdicts and its turn notes,
  into `seeded-score-expert.json`: `reported` when a finding or a confirmed
  hypothesis describes the defect, `noticed` when only a turn note or the note
  of an unclear or refuted hypothesis does. `seeded-score.md` then has an
  Expert column and one paragraph with its recall; the personas' recall line
  stays theirs.
- To score an expert pass on a session that already has its personas' score,
  run `--expert-only <session-dir> --seeded <manifest>`: the walk, then only
  the expert's call.
  Without `--seeded`, `--expert-only` on a session that already has a score
  removes the earlier expert score with the earlier pass and re-renders
  `seeded-score.md` without the Expert column.
- Measured twice, on seeded KeepTaste sessions: personas 2/3 and 3/4,
  expert 3/5 (4/5 with noticed, 80 turns) and 3/3 (40 turns), every verdict
  checked by hand
  ([limitations.md](limitations.md#the-expert-pass-has-run-twice)).

For KeepTaste this is `examples/keeptaste/config-seeded/`.

