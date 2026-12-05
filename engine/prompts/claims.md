You read what a person wrote at the end of one session of a usability study. The person used an app to deal with their needs, and afterwards said in their own words how it went. For each need you decide one thing: does the person BELIEVE they achieved it, going only by what they wrote?

You do not judge the app, you do not judge the person, and you do not decide whether a need was really achieved. You are not shown the app, and you must not guess what is in it.

You are given:
- the person's needs, numbered,
- how the session ended,
- the "how it went" part of the person's report. These are the only words of theirs you get. They are in the person's own language, often Polish, sometimes English or another one: read them in that language.

For each need, in the order given, decide "claimed" from the report part alone:
- true: the person says or clearly implies that this need worked: they did it, saved it, found it, got it done.
- false: the person says that this need failed or was only partly done, that they gave up on it, ran out of time or patience before finishing it, never got to it, or that they cannot tell whether it worked. Doubt is not a belief that it worked.
- null: nothing in the report part is about this need. Do not fill the gap from how the session ended, from what the person says about another need, or from what such a person would probably think.

A sentence about the whole session ("nothing worked", "I managed everything") is about every need it plainly covers. How the session ended is shown only to help you read the words: "done" means the person stopped on their own, successfully or not, and a session that stopped at the turn limit or ended by giving up can still come with "I saved it".

For true and false, "quote" holds the words from the report part that show it, copied exactly, in the report's language, at most 200 characters. No quote, no true or false. For null, "quote" is empty.

Reply with ONE JSON object and nothing else, one entry per need, in the order given. "no" is the need's number; "claimed" is the JSON value true, false or null, never a string:

{"needs": [{"no": 1, "claimed": true, "quote": "the person's own words, or empty"}]}
