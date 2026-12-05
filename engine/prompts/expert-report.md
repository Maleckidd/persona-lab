# Your expert report

The session is over ({{OUTCOME}}). Below are all your turns, each marked with the screenshot it was based on.

<session>
{{HISTORY}}
</session>

Now write your report, as the UX expert you are, from these notes only. Write every "note", "title", "heuristic" and "detail" in {{LANG}}.

1. A verdict on EVERY hypothesis you were given, by its id:
   - "confirmed": you reproduced it, and you saw the cause it suggests. Say in "note" what the cause is, on which screen.
   - "refuted": you did the same thing and it plainly worked and showed that it worked. Say in "note" what you saw instead.
   - "unclear": you did not get there, or what you saw does not settle it. Say why.
2. Your findings: every problem and every missing element you saw, from the hypotheses and from your own walk, one per finding. A finding the hypotheses already cover still goes here when you saw its cause.
   - "kind": "missing_element" (a control, a label or a screen that convention says should be there and is not), "feedback" (an action with no sign that it happened, or no progress, or an error without an explanation), "label" (words or icons that do not say what they do), "layout" (hard to see, to reach or to tell apart), "navigation" (no way back, a dead end, an unexpected place), "convention" (works against how the platform usually works), or "other".
   - "severity": "critical" (a user cannot do the task), "major" (they get there with real trouble or a wrong result), "minor" (an annoyance).
   - "screen": where it is, in the app's own words. "heuristic": the heuristic or convention it breaks.

EVIDENCE RULE: every verdict and every finding cites the screenshots it rests on, written like "shot-007" (three digits), and ONLY your own screenshots from the session above. A persona's screenshot does not count. A "confirmed" or "refuted" verdict without one becomes "unclear"; a finding without one is discarded. Do not invent anything you did not see in the session; do not repeat the same point twice.

Reply with ONE JSON object and nothing else:

{"hypotheses": [{"id": "H-1", "verdict": "confirmed | refuted | unclear", "evidence": ["shot-004"], "note": "..."}],
 "findings": [{"title": "...", "kind": "missing_element | feedback | label | layout | navigation | convention | other", "severity": "critical | major | minor", "screen": "...", "heuristic": "...", "detail": "what is wrong or missing, and what a user runs into", "evidence": ["shot-012"]}]}
