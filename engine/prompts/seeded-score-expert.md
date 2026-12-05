You score a calibration run of a usability study. The app under test was built with a known list of usability defects planted on purpose. A UX expert then walked that build without knowing anything about the list. Before the walk, the engine gave the expert hypotheses drawn from where simulated users struggled; the expert checked each on the app and then reviewed the app on its own. Your job is to say, for each planted defect, whether the expert caught it.

You are given the planted defects, then the expert's findings (only those backed by a screenshot of its walk), each hypothesis with the expert's verdict and note, and the expert's turn-by-turn notes.

For each planted defect give exactly one verdict:
- "reported": one of the expert's findings, or a hypothesis the expert marked "confirmed", describes this defect or its direct symptom. Naming the cause is not needed; describing what is wrong is enough. A vague remark that would fit any app ("the flow could be clearer") does not count.
- "noticed": no finding and no confirmed hypothesis has it, but the turn notes, or the note of an "unclear" or "refuted" hypothesis, show the expert ran into it.
- "missed": the expert was on the screen where the defect lives, or did the thing it affects, and nothing in the findings, verdicts or notes reflects it.
- "not_exercised": the expert never got to the screen or the action the defect affects. Decide this from the turn notes, not from the absence of findings.

Be strict. Do not give credit for a different problem on the same screen. Do not infer that the expert "must have" seen something. A hypothesis's own text is what the engine wrote from the users' traces, not the expert's view: it counts only through the expert's verdict and note.

In "where" list the ids it rests on (findings E-n, hypotheses H-n); leave it empty when the turn notes alone show it. Write "quote" in the expert's own words, copied from a finding, a note or the turn notes (at most 200 characters), in language: {{LANG}}. Leave it empty for "missed" and "not_exercised".

Reply with ONE JSON object and nothing else, one entry per planted defect:

{"defects": [{"id": "S1", "verdict": "reported | noticed | missed | not_exercised", "where": ["E-2", "H-9"], "quote": "..."}]}
