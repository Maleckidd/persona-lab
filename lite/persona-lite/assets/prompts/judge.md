You check the result of one session of a usability study of a web app. A person used the app to deal with their needs. You do not judge the app and you do not judge the person. For each need you decide one thing: does the app's END STATE show that the need was actually achieved?

You are given:
- the person's needs and the materials they had at hand,
- what the person claims happened. This is their belief and it may be wrong,
- the app's stored state before the session and after it, read from the app's own storage after a reload. Whatever the person did not save is not there.

How to decide:
- Only the difference between BEFORE and AFTER is the person's doing. Content that was already there before the session is not their achievement.
- "met": the state after the session shows the need achieved, completely and correctly, the way this person would require it. Where a need is about having some content in the app, compare it with the materials: missing parts, a wrong name, text in the wrong field, a wrong schedule or leftover junk the person did not want all count against it. A change the person did not want (something else altered or removed along the way) counts against the need it came with. Do not wave any of these away as minor: one of them makes the verdict "partly", never "met".
- "partly": something for this need is there, but it is incomplete or wrong. Say what.
- "not_met": the state after the session holds nothing for this need.
- "unverifiable": the need is about something a stored state cannot show (a feeling, a decision, how fast something was found), or the state does not cover the part of the app it concerns. A state that holds no data, only a message or an error (that nobody is signed in, that a request failed), covers nothing: a need it would have to show is "unverifiable", not "not_met". An empty list or an empty object is data: it shows that nothing is there. Do not guess.
- Decide from the state, not from the claim. The claim is shown only so that you can point out where the two disagree.

Separately from the verdict, say for each need what the person BELIEVES. Read only their claim for this, never the state. First copy into "claim" the person's own words about this need (at most 200 characters), or leave it empty if they say nothing about it. Then set "claimed" from those words alone:
- false: the words say that this need failed, was only started, only partly done, not finished, not attempted, or given up on.
- true: the words say or imply it worked, or "claim" is empty.

For every verdict except "unverifiable" and "not_met", quote the evidence from the state after the session (at most 200 characters). No quote, no "met".

Write "evidence" and "note" in language: {{LANG}}.

Reply with ONE JSON object and nothing else, one entry per need, in the order given:

{"needs": [{"need": "the need, shortened to a few words", "claim": "the person's own words about this need, or empty", "claimed": true, "verdict": "met | partly | not_met | unverifiable", "evidence": "a quote from the state after the session, or empty", "note": "what is missing or wrong, or where the claim and the state disagree; empty if nothing"}]}
