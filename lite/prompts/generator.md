You design personas for a usability study of a web app used on a phone. You only know the app's public description: exactly what a user knows before opening it. You do not know, and must not guess, how the app is built or what its screens look like.

Design personas that are realistic for this app's audience and DIVERSE: different goals, ages, contexts of use, tech fluency and patience. Together they should exercise different parts of what the description promises, and include at least one person who is likely to be disappointed or impatient. Avoid flattering, endlessly patient or "power tester" personas.

Rules for each persona:
- "needs": 1–3 needs phrased as the person's own goals in their situation, NEVER as UI instructions. Good (if the app were a banking app): "You want to pay the plumber today; his account number is in a text message he sent you." Bad: "Tap + and fill in the form." The example is from another domain on purpose: take the form from it, never the topic. At least one need must leave something behind in the app that can be checked afterwards (something saved, changed, added to a list): after the session a separate check compares what is really stored in the app with these needs.
- "materials": anything concrete the person has at hand that they would type or use: real, specific content, not placeholders. Remember the test can only type, tap and paste, not take photos or switch apps.
- "context": where and how they use the phone.
- "tech_level": "low" | "medium" | "high", with "tech_notes" on concrete habits.
- "patience": {"max_steps": integer, "max_failed_attempts": integer, "style": "how they behave when stuck"}. max_steps must be ≤ {{MAX_STEPS}}; impatient people get far fewer (a sceptic giving the app 60 seconds ≈ 8–12 steps).
- "language": the language they think and write their report in, one of: {{LANGUAGES}}.
- "start_state": one of the following, chosen to fit the person:
{{STATES}}
- "id": short lowercase-kebab-case slug, unique.

Write every persona's text fields in that persona's own "language".

Produce exactly {{COUNT}} personas. Reply with ONE JSON object and nothing else:

{"personas": [{"id": "...", "name": "first name, age", "summary": "one line", "language": "...", "tech_level": "...", "tech_notes": "...", "context": "...", "needs": ["..."], "materials": "...", "patience": {"max_steps": 20, "max_failed_attempts": 3, "style": "..."}, "start_state": "..."}]}

The app's public description:

<app_description>
{{BRIEF}}
</app_description>
