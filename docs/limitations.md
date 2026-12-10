# Known limitations

Written by the author, from iterations 11–14. Every entry says what happens,
how it was found, and what it means when you read a result. Line references
are to the engine in the commit that last changed this page; run counts are
real sessions against KeepTaste, not tests, except in "The web driver", whose
one real session ran on the Plant Diary demo.

A reviewer's short version: the engine is good at catching a persona that
*gave up on work it actually finished*, and unproven at catching the opposite.
How much it finds at all has been measured once, on six planted defects:
3 of the 4 that somebody reached. The ledger has closed once: two fixes
confirmed by a later session.

## The outcome check

### `verified` barely discriminates

Across iterations 11–14, 2 of 22 checked runs came out `met`, and both are the
same persona in the same session (Kuba, 2026-11-14). 7 of the 10 runs in that
session are `partly`. The judge reaches for `partly` whenever a need needs an
inference, including runs where everything the persona was asked for is in the
app. Read `partly` as "not obviously missing", not as "half done", and read
`outcome.json`'s per-need notes rather than the single word.

### `met` can rest on one need while the others are never checked

The verdict counts only needs the judge could decide. Needs it marks
`unverifiable` — anything the app's end state cannot show — drop out of the
arithmetic entirely: `met` is "nothing came out `not_met`, `partly` or failed"
(`engine/lib/verify.sh:444`). The clean run in
`sample/` is exactly this case: Kuba's first need is `met`, his second ("see
straight away whether the app wants an account") is `unverifiable`, and the run
is `met`. That is defensible but easy to over-read. A `met` run is a claim
about the needs in `outcome.json` with a verdict, and about nothing else.

### The judge is unstable at the `partly` / `not_met` edge

Two runs with identical `state-new.md` — an empty shopping list named
"Tomorrow" — came out `not_met` and `partly` (`jamal-fridge-rush`, iteration
13). The `overclaimed` flag is defined across that edge, so the instability is
not cosmetic: the same end state can flag a persona as wrong or not.

### `overclaimed` has never fired on a real contradiction

The first rule flagged 2 of 2 runs falsely (iteration 11). The rule since then
flagged 0 of 20 real runs across iterations 12–14, and none of the 20 should
have been flagged. In the session of 2026-11-20 it fired once, and that was
false too ([`sample/loop/`](../sample/loop/README.md)). Daniel saved his loaf
and marked it "to try". The example config's state read takes the first screen
of All recipes, ordered by last change, and a recipe marked "to try" sorts
after the rest, so the read never reached it. His `state.md` is identical to
`state-before.md`, and the judge saw no recipe. A screenshot shows it under
the To try filter. The rule did what it should with what it was given. The
state read is what failed, and the fix belongs in the config's
`capture_state`; it has not been made. So nothing yet shows the rule can fire
on a real contradiction, and the one real alarm had to be overturned by
hand. Only the selftest covers the positive case. The opposite direction has
fired for real: `underclaimed` caught Kuba twice in the 2026-11-14 session, where the
recipe was saved correctly and he left unable to confirm it. Until an
overclaim is caught in a real session, treat "no overclaim" as "not detected",
not as "did not happen". The rule changed again with the claims read from the
persona's report ([outcome-check.md](outcome-check.md)): a belief written in
the report now counts in any outcome, not only after `done`. Counts of
`overclaimed` and `underclaimed` before and after that change are not
comparable.

### An underclaim on one need is flagged per need only with claims from the report

With the claims read from the report (`claims_source: "report"`),
`underclaimed` in `summary.json` is per need: one `met` need the report
disclaims (`claimed: false`) is enough, and `outcome.json` counts them in
`needs_underclaimed` (`verify.sh:437`, `:456`). Runs whose claims are the
judge's keep the whole-run rule: the run must be `met` (`verify.sh:452`),
so one need `met` with `claimed: false` next to one that is `partly` still
comes out `consistent` there. In both cases the funnel flags the need itself:
`flags: ["underclaimed"]` in the run's `funnel.json`, and a line under
"Underclaimed needs" in the session's `funnel.md`. `--compare` and the history
still count runs by `self_report`, not needs.

### `underclaimed` is read off the report only when the claims come from it

With the claims read from the report, `underclaimed` is what the persona wrote:
a `met` need its "how it went" part calls a failure or doubts. A persona that
runs out of turns with everything in place and says nothing about a need is
not flagged for it (silence is `claimed: null`). The clean run in `sample/`
predates this: it ended on its turn limit (`outcome: limit`), his tenth and
last action was a tap on the list that held the recipe, and the run stopped
before he saw it. His report says he could not tell whether the save had
worked, which the claims call would read as `claimed: false` (claims.md
counts doubt as false; not yet measured on a real report).

When the claims are the judge's (`claims_source: "judge"`: no "how it went"
part, an unusable answer, or a run from before this change), the old rule
stands: "the run did not end in `done`, and the state says `met`"
(`verify.sh:452`). It does not read the report, so a persona that runs out of
turns with everything in place is flagged exactly like one that gives up in
doubt, and the judge, given how the run ended and not the report, marks such a
need `claimed: true`. Read `underclaimed` there as "stopped short of saying
done", and open `report.md` for whether the persona doubted the result.

### What the persona believes is a second model reading one paragraph

`claimed` comes from a short tool-free call, haiku by default
(`MODEL_CLAIMS`), that reads only the report's "how it went" part: not the
reason given with `done`, not the think-aloud, not the app. Its quotes
(`claimed_quote`) are not checked against the text by the engine, so a made-up
quote passes. A sentence about the whole session ("nothing worked") covers
every need it plainly covers, including one the persona never named. A failed
call, or an answer the engine rejects, falls back to the judge's claims with
only a log line and `claims_source: "judge"` to show it. A config whose
`report.md` override uses another first heading than `Jak poszło` or
`How it went` must set `CLAIMS_SECTION`, or every run falls back. How well
haiku reads short Polish text for this has not been measured.

## The rig

### The two state reads ran at different font scales — fixed

Until this fix the app was read before the run under the device's own profile
and after it under the persona's, because the profile went on between the two
reads. `ui_collect` drops any line it already saw on an earlier screen
(`engine/lib/driver-android.sh:437`), so whether a repeated heading survives depends on
the layout, which depends on the font scale. Result: a line in `state-new.md`
that the persona never wrote (`marek-60-sekund`, iteration 12, both runs).

Both reads now run under the persona's profile (`read_before`,
`engine/lib/persona-loop.sh:59`), at the price of one more cold start per run.
Checked on the emulator on 2026-11-18, on the demo library, with the model
replaced by a stand-in that ends each run on its first turn, so that nothing
but the two reads can put a line in `state-new.md`. At font scale 1.3 both
runs gave an empty `state-new.md`; at 1.0, two of three did. The third lost
its first read to the problem in
[the entry below](#a-state-read-can-tap-the-wrong-thing), not to the font
scale: 134 lines came out as new. The two runs in
`sample/` were read before the fix. Kuba ran at the device's 1.0, so his are
unaffected; Sophie ran at 1.1, and every line in her `state-new.md` belongs to
the recipe and the cookbook she made.

### The device profile did not survive a killed session — fixed

Until this fix the restore ran on INT and TERM only, and the "previous" value
was read off the device at the start of each run. A session killed another way
left the persona's font scale on the device, and the next run took it for the
device's own. A leftover scale of 1.3 cost 6 of 10 runs in iteration 12,
because the example's demo reset taps fixed coordinates.

The device's own values are now kept in a file, `runs/.device-profile-<serial>`,
while a persona's are on. They are put back after each run, on any exit a
shell can trap (`device_exit_traps`, `engine/lib/device.sh:118`), and, after a
`kill -9` or a host that went down, at the start of the next session before
anything touches the app (`engine/run.sh:227`). A run never overwrites a file it
finds, because what the device shows at that point is a persona's.

The selftest covers the file rule and the traps against a stand-in `adb`,
including a TERM in the middle of a run, and each of its 8 cases was checked by
breaking the code it guards and watching it fail. On the emulator on
2026-11-18, a run at 1.3 was killed in the middle of a turn with `kill -9` on
its whole process group, so no trap ran. The device stayed at 1.3 and the file
held the device's own `1.0 no`. The next session reported the leftover, put
1.0 back before it touched the app, removed the file, passed the demo reset,
and read an empty `state-new.md`.

### Corrupted typing is only partly caught

Two mechanisms produced corrupted text. One is fixed: `adb shell` drained the
text itself from stdin, so everything after the first line vanished, and a
persona gave up over "the app cuts my text off" (`driver-android.sh:493`, now
`</dev/null` on every call). The other is mitigated, not removed: injected at
full speed, a loaded emulator drops characters inside a React Native
`TextInput` while the keyboard composes, so the engine types one word per
device call with a pause (`driver-android.sh:462-500`) and flags a turn that
averages more than `TYPE_CALL_SECONDS` a call as `slow_typing`
(`verify.sh:41`).

After every typing turn, in both typing modes, the engine now also reads the
focused field back from the UI dump (`driver-android.sh:563-657`). That
catches what lands in the field: a field that does not hold the sent text is
a `typing_mismatch` (`verify.sh:35`), whatever the pace, and the persona is
told on that turn that it may be the rig. It cannot see everything. Lines that
went past an Enter that submitted the field or moved focus on, a password
field, and a dump that failed are `unknown`, and `slow_typing` still applies
to them. A field the app itself reformats or cuts (a `maxLength`, trimming,
forced capitals) also reads as a `typing_mismatch`, so an app behaviour can be
marked `rig?`; the synthesis is told that the same cut in other runs is the
app's doing. And a persona who types exactly the text of the field's hint
(the placeholder) gets a false mismatch: an empty field reports its hint as
its text, so a text equal to the hint is read as an empty field.

Three caveats on the `slow_typing` flag. The threshold sits between two
observations — ten long texts at up to 4.6 s a call arrived whole, one at
5.8 s did not — and is not calibrated. Corruption from any other cause is
caught only when the read-back sees it. And it cannot be applied to old runs:
`steps/timing.tsv` written before `beddf90` holds no per-turn call count, so
re-verifying such a run reports the turn as a `stall` instead. The
counter-example in `sample/` is one of those runs; its `README.md` works the
case through.

### Typing through the IME

`ANDROID_TYPING=ime` sends each line through ADBKeyBoard as one commit, so it
types faster than a person: on the emulator a 12-line Polish ingredient list
(189 characters) took 25.0 s through the IME, read-back included, and 46.4 s
with keys, most of the IME's time being the engine's own pauses around each
Enter. The persona's budget is turns, not time, and committing text is how an
on-screen keyboard delivers it; the time of each turn stays in
`steps/timing.tsv` (`act`, `chars`). The clipboard is not used to paste the
text, because it would overwrite the clipboard a persona may have been given
(`clipboard_set`).

The system keyboard is device state. The engine switches to ADBKeyBoard only
around a type action and back right after it, on any exit a shell can trap,
and at the start of the next session after a `kill -9`; ADBKeyBoard stays
enabled, not selected. One difference between the modes stays visible: after
the switch back, the phone shows its own on-screen keyboard (on the emulator,
whose hardware keyboard had kept it hidden before, it covered the lower part
of the screen and moved the form's Save button from y≈2240 to y≈1420), so in
`ime` mode the screenshot after a type action shows that keyboard, as a
person who just typed would see it. With `keys` the same emulator shows none.
The engine does not hide it.

What was checked, on one emulator (API 37) and one React Native form, through
the engine's `perform_action` with no model:

- A 55-character title with Polish letters, an em dash, `&`, double quotes,
  `$HOME`, backticks and a trailing `-n` was read back `ok` (3.6 s with the
  read-back). The 12-line list above was read back `ok` in both modes (keys
  ASCII-folded). A 1300-character single line went in as 3 commits and was
  read back `ok` in 5.9 s; the dump held the whole field, over 3000
  characters by then. The stored recipe kept every Polish letter and the
  line structure.
- After every type action the device's own keyboard was back and no state
  file was left. A `kill -9` in the middle of typing left ADBKeyBoard
  selected and the state file in place; the next start warned and switched
  back. A TERM switched back at once (exit 143).
- A numeric field that keeps only 4 characters turned "15 minut" into
  "15 m" in both modes, and the turn came out a `typing_mismatch` with
  `[rig]`: the false incident the read-back cannot tell from a rig fault,
  seen on a real form.
- ADBKeyBoard's APK at the root of its repository (version 2.0) dropped every
  commit on an emulator with a hardware keyboard; the `v2.5-dev` release
  worked (see
  [writing-a-config.md](writing-a-config.md#typing-on-android-android_typing)).

The first whole session with `ime` (6 personas) lost whole commits in 3 of
its runs: the field read back empty, or without the first line of a list,
and the read-back marked each turn a `typing_mismatch`, so the needs lost
there were counted under `rig?`, not against the app. On the emulator the
cause reproduced without a model: after a few idle seconds, the moment after
the switch the keyboard is selected but not yet bound to the field
(`dumpsys input_method`: `mBoundToMethod=false`), and a commit sent then is
dropped with no error (2 of 3 after an 8 s pause; none without the pause).
The engine now waits for the binding as well as the selection, where the
dump reports it; with that, 6 of 6 commits after an idle pause arrived, and
the next whole session (6 personas, 11 type actions, Polish letters
included) read every one back `ok`, with no run tainted.

`keys` stays the default.

### A state read can tap the wrong thing

The example config reads the app the way a user would: it taps recipe cards,
cookbook tiles, list rows and Back, and never a control that changes data. One
of the eleven reads taken on 2026-11-18 came back with a recipe's action menu
(Edit, Delete, Cancel) and the system share sheet in it instead of the recipe.
It ran while another job on the same host was copying 14 GB, and the ten
taken on an idle host were clean, so load is the likely cause; a tap that
registers late can land as a long press. Nothing was deleted, but a read that
can open a menu with Delete in it could change what it reads. Nothing flags it:
it shows up only as a burst of lines in `state-new.md` that nobody wrote. Keep
the host otherwise idle during a session, and when `state-new.md` is longer
than what the persona did, read it against `state-before.md`.

### Skipped runs are counted in the funnel, not in the reports

A run that fails to start leaves no report. `funnel.md` lists skipped runs in
its stage table as `skipped`, and the synthesis reads `funnel.md`, but nothing
makes the synthesis repeat that count: whether it says the study covers 9 runs
rather than 10 is up to the model. Check `funnel.md` or `summary.json`.

## The funnel

### `need_no` is the persona's own label

Which need a step served is what the persona said in that turn's `need_no`, not
something the engine sees on the screen. A persona that keeps the number of the
need it started with while it is already doing something else moves the
stretches, and with them `loss.at`, `loss.left_at` and `switched`. A value
outside 0..N is stored as `null` and the step belongs to no need, so a persona
that labels badly shows up as a long `unknown_steps` list in `funnel.json`. How
often the labels are wrong has not been measured.

### `loss.left_at` is where the person moved on, not proof of the cause

`loss.at` is the last screenshot labelled with the need. `loss.left_at` is the
next screenshot with a step file, the screen the last action led to. In the
first real session read with the funnel, the one `switched` loss that met a
planted defect met it on that next screen, so `left_at` exists. It says where,
not why: the cause can be on either screen, so open both. With no `left_at`
(the run ended inside the need, a trailing goodbye labelled 0 included) the
decision was made on `at`.

### Slow typing or a typing mismatch in another need's stretch is not caught

A `slow_typing` or `typing_mismatch` incident inside any stretch of a need
marks that need's loss `rig?` (`slow_typing`, `typing_mismatch`): letters
typed for the need may be lost, and the judge may have read the corrupted
text as the app's fault. Only the need whose stretch holds the turn is marked.
When a persona types text for one need in another need's stretch (the labels
say which need a step served, not which need the text ends up in), the
corrupted text is not caught, and that loss still counts as the app's. A
`stall` only counts at the loss itself.

### Claims of needs never worked on are ignored, and some losses are `unknown`

The judge marks a need nobody mentioned as `claimed: true`, so the funnel
ignores `claimed` for a need no step was labelled with: it is `not_started`,
lost `never_started`. A claim the persona really made without a labelled step
is lost with it.

The judge also says `claimed: true` for every need of a run that ended
`limit` or `error`: the persona declared nothing there, and the judge's rule
for a need the person said nothing about is to call it claimed. In a real
session that made a persona who said "I'm giving up on this one" and then ran
out of turns on the next need look as if she believed both done. When the
claims are the judge's, the funnel therefore sets `claimed` to `null` for every
need of such a run: none is `claimed` or lost `believed_done`, a need worked on
is lost `switched` or `limit` (or `error`), and a `met` one is `confirmed`
without the `underclaimed` flag. With the claims read from the report they
stand in such a run too, so a belief the persona voiced in its report now
counts; one voiced only in the think-aloud before the turns ran out is still
lost.

`unknown` is the honest answer where the run did not record enough:

- A run with no `need_no` in any step file (`tracked: false`): one recorded
  before the funnel, or a new one that ended before any valid reply. Every
  need that is neither `met` nor claimed is stage `unknown`, lost how
  `unknown` at no screenshot, whatever the judge's verdict on it (`partly`,
  `not_met`, `unverifiable`, or none at all); a claimed one that is `partly` or
  `not_met` is lost `believed_done`, also at no screenshot.
- A claim the judge could not check (`verdict: unverifiable`): stage
  `claimed`, lost how `unknown`.
- A run that ended `done` inside the need's stretch with no judge: nothing
  says whether the person believed it, so it is lost how `unknown`.

`funnel.md` says how many of the app's losses are `unknown` next to their
total.

### Friction is the persona's word, keyed by a guessed title

`friction` is the persona's own label, like `need_no`; how often it is right
has not been measured. The screen it is counted under is a guess too:

- The title is the top-most text near the top of the screen. That is not
  always a title: a screen whose top line is a toolbar button is keyed by
  that button, and a sheet opened over a screen keys as the screen below
  while its title stays higher.
- Screens whose title is text the person typed (a list or a book it named)
  keep that name, so they do not merge with each other.
- The same screen in two languages is two rows unless `screens.json` names
  it.
- Typed text is matched with Polish letters folded and other non-ASCII
  dropped; a field the app reformats beyond case and punctuation is not
  recognised as typed.
- A defect that is the absence of something (no confirmation after saving)
  is felt on the next screen, so the friction lands there: read the
  persona's words ("after <action> on <screen>") and `loss.left_at`.
- `rig?` covers a suspect step and the step right after slow or mismatched
  typing; a persona that keeps complaining later in the run about letters
  the rig lost counts as the app's friction.
- The system's own screens (a share sheet, a file picker) are rows of their
  own.

Measured once, on the first real session read with the funnel (six
personas). That session predates the field, so the 41 friction steps were
labelled by hand from the think-aloud; this checks the grouping, not how
well a persona labels. The new-recipe form led with 3 personas, 3 runs, 14
steps and 2 more `rig?` (the steps after slow typing), once `screens.json`
joined its Polish and English titles; without it the form was two rows (2
personas and 1). The recipe list came second with 3 personas and 10 steps.
Three of the 13 rows were not titles: a recipe screen keyed by its text-size
button (`A−`, 2 personas), the home screen keyed by the app's name in its
header, and the system file picker keyed by the device's name. Five rows
were books or lists keyed by their names.

## The web driver

`PLATFORM=web` has run one real session: the Plant Diary demo on 2026-11-22,
two hand-written personas, 21 turns
([examples/web-demo/](../examples/web-demo/README.md#cost)). The entries below
come from that session where they say so, and otherwise from the driver's
tests and reviews.

### Font scale is a zoom

Android's font scale enlarges text alone. The browser has no such setting, so
the driver narrows the CSS viewport by the scale (412 px / 1.3 = 317 px) and
scales the page back up to the same screenshot width. Everything grows, images
and spacing included, and the page lays out as it would on a narrower screen.
A finding at a large font scale on the web is a finding at that zoom.

### What the browser shows outside the page is given in words

Message boxes (alert, confirm, prompt), the native pickers some fields open
(select lists, date, time, colour) and the file chooser are not on the
screenshot. The turn prompt describes them, the persona answers with `type`,
`enter` or `back`, and the action log marks the turn `[rig]`. A picker is set
by typing its value in a fixed form; a file chooser lists the files it offers
by name, and the persona picks one by typing its name. A finished download is
told in words too, with its name and size. In the first real session a
persona reported that the date "had to be typed in a specific format"; the
synthesis threw that out as an artifact, and since then the note tells the
persona the form is the rig's, not the app's. Iframes are not in the
persona's hints either.

### The video is of the page the persona started on

One file, of that page: a tab the app opens is not in it, and a profile or
locale change during the recording ends it (the engine's order avoids that).
Until 2026-11-22 a phone run's video showed the page shrunk into one corner of
a grey frame, because the frames come at the CSS viewport's size and are never
scaled up. Found by looking at the first real session's video; fixed, with a
test on the frame size.

### Navigation and tabs are handled without telling the persona

Navigation to another origin than `APP_URL`'s (and `WEB_ALLOWED_ORIGINS`) is
refused, through a link, a redirect or a popup, and the persona is told when a
link it tapped was blocked. A tab adopted or closed at screenshot time, and a
late redirect taken back, are not announced: the persona sees only the next
screen. A tab left on `about:blank` with content written into it is closed at
the second check. Routing turns off the HTTP cache, and a navigation a service
worker answers is caught only after it happened.

### What a fresh browser context does and does not carry

Every run starts in a fresh browser context, so the app starts as a fresh
install. A profile or locale change inside a run carries cookies,
`localStorage` and IndexedDB over, but not Cache Storage or service-worker
registrations. `beforeunload` prompts are accepted and permission prompts
denied. A file upload offers only the files the config put there with
`gallery_add`, by name, one per pick; the input's `accept` filter is not
applied, so the persona may be offered a file a real picker would hide.
Dragging a file onto a drop area is not possible. A download is saved and
told, but the persona cannot open it.
A long press does not fire `contextmenu` in headless Chromium. Typing one
character at a time splits an emoji made of several code points into those
code points, and the text arrives the same.

### Erasing text is a web action only

Until 2026-11-25 no persona could erase a character. In a session on a real
web app one tapped into a title field, which put the cursor mid-word, and then
typed "\b" to erase. The driver typed the raw control characters into the
title, and the persona gave up. On the web, `delete` now presses Backspace up
to 200 times in the focused field, and a "\b" in typed text is a Backspace.
The Android rig has neither: a persona there still cannot erase, and a
finding about a field that "cannot be cleared" needs checking by hand.

### Only macOS has run a session

The web path needs no `sips`, and CI runs the driver's tests, the demo's
check and the free live config check (`check-config.sh --live`) on ubuntu.
Every real session ran on macOS, though. A paid session on Linux needs the
`claude` CLI signed in there; nobody has run one. On Linux the
driver's watchdog and its check that a pid is still its own have been tested
only by CI, never in a session.

## The personas

### A persona can be told it has a recipe the library does not hold

The generator knows a start state only from the config's one-line description
(`STATE_DESC_demo`: "several cookbooks with a dozen or so recipes"), not what
is in it. In the seeded session of 2026-11-18 all three personas who started on
the demo library were given a need about a recipe they "already have" —
goulash, gingerbread, pierogi — and the library holds none of them (checked
against each run's `state-before.md`). All three spent turns searching for
it; for Oliver it was the whole run.

A run like that measures how the app handles a missing recipe, not the task the
persona was written for, and its `not_met` says nothing about the task. Read a
`demo` persona's needs against `state-before.md` before you read its outcome.
The fix is in the config, not the engine: a state description that names what
the library holds. KeepTaste's config has had one since 2026-11-20 (four
cookbooks, 14 recipes, which of them have photos;
[Maleckidd/KeepTaste#27](https://github.com/Maleckidd/KeepTaste/pull/27)). The
one session since reused the personas of 2026-11-14 (`--personas-file`), so
the generator has not been run with the list, and whether it keeps to it is
unmeasured. The engine still cannot check a need against the start state; a
config without such a list has the same problem.

### Under a CLI login, the persona also gets the CLI's own context

With no `ANTHROPIC_API_KEY`, persona calls run on the CLI's login, and the CLI
adds its own context note to the call even with `--tools ""`,
`--setting-sources ""` and a replaced system prompt: the account's e-mail
address, the working directory and its git status, the platform, the shell,
the OS version, the model name and the date. The seeded session's isolation
probe mentions it in its own answer ([`isolation.md`](../sample/seeded/isolation.md),
"an automatic context note with the user's account email"), and a direct probe
with the engine's persona flags on 2026-11-20 (CLI 2.1.326) listed those
kinds of item. Found by reading that answer and re-asking; the values were
not printed.

None of it is the app's source, so the isolation check passes and the canary
stays unread. Since 2026-12-10 the account's e-mail address and name are kept
out: every call runs with `HOME` set to a fresh directory from `claude_home`
(`engine/lib/common.sh`), which holds `~/.claude.json` reduced to the
account's ids and a link to the stored login (the Keychain on macOS, the
credentials file on Linux). A direct probe that day, under the CLI login,
found no e-mail address and no name; the isolation check now asks the probe
for account details and fails if it reports any. The rest of the note stays:
the persona still knows it runs in a temporary directory on a Mac, with the
model name and the date. Only macOS was tried; the Linux path is untested.
Whether `--bare`, used when `ANTHROPIC_API_KEY` is set, drops the rest has
not been checked.

### A persona can be told something is on the clipboard when it is not

The generator writes each persona's materials, and it can say where they are:
Kuba's recipe comes as a message "copied to the clipboard". The engine can
fill the clipboard (`clipboard_set`, `engine/lib/driver-android.sh:116`), but only a
config's setup calls it, and the example's normal study does not. In the
session of 2026-11-20, Kuba's second run tried to paste, found the field
empty and gave up (`not_met`). On 2026-11-14 he hit the same empty field and
typed the recipe instead. Nothing flags it: the run is not `tainted`. Found by
reading the run against `persona.json`.

Read a `not_met` run that involves pasting against the persona's
`materials`. Either the config puts on the clipboard what the materials say,
or the materials must not claim it.

## The expert pass

### Its report is written from its notes, not from the screenshots

The expert sees one screenshot per turn, like a persona. Its report comes
after the walk, from the text of its turn notes, as a persona's does. A
missing control it saw and did not write down in `surprise` is not in the
report. The prompt asks it to write every problem and every missing element
on each screen there, naming the screen. It does, but the report does not
always carry a note through: in the one real run (below) the expert wrote
down the missing add button on a collection screen, and the report built its
findings from the other problems in the same note and left that one out.
So `expert.md` ends with every turn note of the walk, and a problem the
findings lost is still there for a reader; the expert's seeded score counts
it as noticed, not reported. Nothing checks that every problem in the notes
reached a finding. The screenshots it cites are checked to exist, not to
show what it says.

### Its hypotheses rest on the personas' labels

A loss hypothesis is where the persona's own `need_no` labels put the loss,
and a friction hypothesis is where the persona said `friction` and the engine
guessed the screen's title ([the funnel](#the-funnel)). A wrong label sends
the expert to the wrong screen, and a defect nobody lost a need on or felt as
friction gets no hypothesis: only the expert's own walk can find it.

### The heuristics are generic

The prompt gives a generic checklist of usability heuristics and platform
conventions, by category: labels, layout, consistency, errors, empty states,
user control, entry points into the screen's core tasks, and system status
after an action. No item is more specific than its neighbours, so that the
checklist does not point the expert at one kind of defect. The expert knows
nothing of the app beyond the store listing, the personas' needs and the
hypotheses. What the app's own conventions are, it guesses from the screens.

### A later synthesis can read `expert.md`

The expert pass runs after the synthesis, and the synthesis snapshot
(`SYNTHESIS_SCOPE`) leaves its files out. A `--synthesize-only` re-run with
repository access, though, reads the session directory, and `expert.md` is
in it. A re-synthesis of a session with an expert pass is then not the
personas' alone.

## What has not been measured

### The expert pass has run twice

Both on 2026-12-05, with `--expert-only` on seeded KeepTaste sessions, on
Sonnet, every verdict on the planted defects checked by hand against the
expert's screenshots.

| Session | Limit | Hypotheses | Confirmed / refuted / unclear | Findings | Expert | Personas (6 runs) |
|---|---|---|---|---|---|---|
| third (persona recall 2/3) | 80, used 76 | 21 (10 losses, 11 friction screens) | 16 / 3 / 2 | 29 | about $5.90 | about $2.06 |
| first (persona recall 3/4) | 40, used 40 | 12 (12 losses; the session's funnel predates friction) | 1 / 3 / 8 | 22 | about $2.03 | about $3.49 |

On the planted defects:

- Third session: the expert reported 3 of the 5 it could reach. It reported
  save with no confirmation and the vague import label, which the personas
  had reported too. It also reported the vague validation message, which no
  persona had reached. The missing add button on a collection screen it only
  noticed: the turn note has it, and the report did not turn it into a
  finding (above).
- First session: it reported all 3 it reached: save with no confirmation,
  the vague import label, and the missing add button. The personas had
  missed the add button in that session, too.
- Across both sessions it reported the add button once and noticed it once.
  It never reached the vaguely named export action or search with no results.

With 40 turns the walk ran out before the hypotheses were done. Eight of the
twelve stayed `unclear`, and the expert said so for each one rather than
calling it refuted. Half the turns cost about a third. The findings from its
own walk kept coming, but the funnel's causes mostly went unchecked.

Two runs on one manifest. How often its `confirmed` verdicts hold up in
general, and how much of the recall comes from the checklist rather than the
hypotheses, are open.

### Recall rests on one session and four defects

One seeded session has been run (2026-11-18, six personas, one run each). Of
six planted defects, two were never reached, three of the remaining four were
reported, and one was walked past: recall 0.75, every verdict checked by hand
([`sample/seeded/`](../sample/seeded/README.md)). Without the defect that
overlaps a problem the normal build already has, 2 of 3.

That is a small number on a small base. One defect either way moves it by 25
points, and the one `missed` is a defect nobody had a reason to run into: the
personas were inside a cookbook, but none wanted to add a recipe from there.
One of the three hits was found partly because the personas were wrong about
the library ([the entry above](#a-persona-can-be-told-it-has-a-recipe-the-library-does-not-hold)).
It answers "do the personas catch planted problems at all" with a yes. It does
not answer what fraction of an app's real problems a session finds, and it
says nothing about false alarms.

### The ledger has closed once

Two P1 findings from the session of 2026-11-14 were fixed in the app and
marked `fixed`. The session of 2026-11-20 ran the same five personas on the
fixed build, and the engine moved both to `verified`
([`sample/loop/`](../sample/loop/README.md)). Each verdict was checked by hand
against the screenshots: the fixed behaviour is on screen in three runs for
F-010 and in two for F-025. `fixed` → `regressed` has not happened on a real
session, and is covered by the selftest only.

Two things weaken the transition as a signal. First, `not_reproduced` is the
synthesis's judgment, a model's. Second, in the same session four findings
nobody had fixed (F-009, F-024, F-014, F-008) did not come back either. One
session's silence is the same weak signal whether or not a fix went in. What
makes these two stronger is that the screenshots show the new behaviour, not
only the old problem missing. And a fix can hold and still leave a problem:
F-036, new in that session, is about the same switch F-025 moved.

### Whether `loss.at` and `loss.left_at` land on the right screen

One seeded session (6 personas, one run each, 6 planted defects) is the only
measurement so far. 4 of the planted defects were reached. Read by hand, a
need was lost on one of them: a `switched` loss whose `loss.at` was the screen
before the defect, and whose `loss.left_at` is the defect's screen. Counted
with `loss.left_at`, a second one joins it: a `believed_done` loss whose next
screen is the one the missing save confirmation should have been on. So 1 of
4 by `loss.at` and a reader, 2 of 4 by `loss.left_at`. Of the other two, one
was noticed and worked around and the other was on a screen nobody needed to
act on, so no need was lost on either. Four
defects and one session is far too little to call this a hit rate; it says the
next screen is worth opening, not how often it is the right one.

### The persona model was compared twice

On 2026-12-06 the web demo's seeded build ran with three persona models,
everything else fixed: the same three generated personas (`--personas-file`),
three runs each, `--max-steps 20`, the judge and the synthesis on Opus 5.5,
claims on Haiku 5.5. One session per model, nine runs each:

| | Haiku 5.5 | Sonnet 5.5 | Opus 5.5 |
|---|---|---|---|
| declared done | 6 | 9 | 8 |
| verified met / partly / not_met | 5 / 4 / 0 | 6 / 3 / 0 | 3 / 5 / 0 (8 judged) |
| gave up | 3 | 0 | 0 |
| overclaimed / underclaimed | 0 / 3 | 0 / 2 | 0 / 2 |
| turns per run, mean | 7.3 | 8.1 | 7.6 |
| persona runs, cost | $0.26 | $1.27 | $2.29 |
| session, all calls | $1.59 | $2.46 | $3.50 |
| seeded recall (session) | 3 / 3 | 3 / 3 | 3 / 3 |
| runs reporting each planted defect (S1 / S2 / S3) | 4 / 6 / 1 | 6 / 5 / 1 | 5 / 3 / 3 |

What it showed, and what it did not:

- **More `met` is not a better persona.** The low-tech persona tapped the
  big misleading button that one planted defect (S3) is about on Opus in three
  runs of three, then reported it; on Sonnet it found the right control every
  time and never met the trap, on Haiku once. A more capable model plays a
  less capable person as more capable than written, and then misses what that
  person would trip on. `verified` measures the app's end state, not how
  faithfully a persona was played.
- **Haiku gives up.** Three of its nine runs ended in `give_up` on tasks the
  other two models finished, so its findings lean towards "could not do it".
- **Recall did not separate them.** Three easy defects were each reported in
  every session; the per-run counts above come from the seeded scorer, which
  was not consistent between runs that voiced the same complaint in similar
  words.
- **Report language.** Three of Sonnet's nine reports were written in Polish,
  the language of the fixed headings, by English-speaking personas; the report
  prompt now says the headings are markers and the text stays in the
  persona's language. The same nine Sonnet runs repeated with that prompt
  wrote no Polish report, all with the four headings intact.
- One judge call failed under the subscription's usage limit, so Opus has
  eight judged runs. Nine runs per model and one app: a difference of one or
  two runs is noise.

The second comparison, the same day, asked whether personas with limits
in what they perceive or know, not only low-tech ones, need the more capable
model. Four hand-written personas, three runs each on Sonnet 5.5 and on Opus
5.5, set per persona with the `"model"` field: three of medium tech (one who
taps only what words describe, one who cannot read small text without his
glasses, one who expects to open a plant first, as in her paper calendar) and
the low-tech persona from the first comparison. Everything else as above,
without a synthesis. A third model call, Opus 5.5 with no tools, rated each
run blind (runs shuffled, model removed): every turn where the persona did
what its description says it would not ("violation"), every turn where a
described trait drove a choice a skilled user would not make ("faithful"),
and 1–5 overall.

| | Sonnet 5.5 | Opus 5.5 |
|---|---|---|
| declared done / verified met | 12 / 12 | 10 / 6 |
| violations, all runs | 14 | 1 |
| faithful turns, all runs | 24 | 46 |
| fidelity, mean of 1–5 | 3.6 | 4.8 |
| runs reporting S1 / S2 / S3 | 6 / 11 / 3 | 4 / 12 / 6 |
| seeded recall (session) | 3 / 3 | 3 / 3 |
| session, all calls | $2.12 | $5.60 |
| seconds per run, mean | 71 | 116 |

Eleven of Sonnet's fourteen violations are one behaviour: tapping the
unlabelled water-drop icon although the description rules it out. Twice the
persona said so itself ("I'd expect to open the plant first, but the drop
seems the quick way") and tapped it anyway. On Opus the persona without his
glasses and the paper-calendar persona, in three runs of three each, opened
the plant, found nothing to record a watering, and changed the date by hand:
the symptom planted defect S2 describes, acted out rather than only
mentioned. On Sonnet that happened in one run of those six. The low-tech persona fell into S3 in three runs of three on Opus
again, and in none on Sonnet. The persona who taps only described things kept
to that on both models: on Sonnet she read Help, which named the icon.

So a lower `verified` came with the more faithful personas, for the second
time: the app's flaws stopped them where a skilled user gets through. The
difference was where a description forbids the quick path; it did not show
for a persona whose traits a skilled user shares. The personas were written by
someone who knew the planted defects, so their traits fit them; both models
got the same ones. One app, three runs per persona and model, and the rater
is a model, so read the counts as a direction, not a measure.

A persona can have its own model (`"model"` in `personas.json`), and
`MODEL_PERSONA_LOW_TECH` puts every low-tech persona on another one
([usage.md](usage.md#models-and-budgets)).

### No calibration against real users

`examples/keeptaste/config/calibration/real-testers.md` holds template lines. Simulated personas
are not users, and nothing here measures whether anyone wants the app. Findings
from a session are hypotheses about usability, at the resolution of what a
model can see in a screenshot.

## What a session records

### A session records the model alias, not the model

The config names models by alias: `MODEL_PERSONA=sonnet`,
`MODEL_GENERATOR=opus`, `MODEL_SYNTHESIS=opus`, `MODEL_CLAIMS=haiku`
(`engine/templates/config.sh:117-124`), and by default the judge and the scorer
inherit them. The CLI resolves an alias to whatever model it points at that day, and
the CLI is whichever `claude` is on `PATH`, else the newest copy bundled with
the desktop app (`engine/lib/common.sh:271`). The session's `summary.json`
records `session`, `app`, `version`, `engine` and `runs`
(`engine/run.sh:405`): the engine commit, but no CLI version. Each run there
records its persona's model as the config or the persona named it (`model`),
an alias stays an alias. `isolation.md` names the persona alias and the CLI
version, and the raw
transcripts a session keeps (`*.jsonl`) open with the resolved model, but the
engine reads neither back, and `sample/` publishes no transcripts. Found by
reading the code against a kept session.

A published number cannot be tied to the model that produced it, and two
sessions months apart may be comparing two models, not two builds.

### Nothing records whether the isolation check ran

`engine/run.sh --skip-isolation` skips step 2 (`engine/run.sh:91`, `:257`),
and `summary.json` has no field for it. The engine logs to the terminal only,
so the one trace of the check is the session's `isolation/` directory. Found
by reading the code.

"Isolation passed" can be shown only for a session that kept `isolation/`. A
session published without it cannot be told apart from one that never ran
the check; read the claim against that session's own `isolation/isolation.md`.

## Coverage of the code itself

The selftest has 90 cases and needs no device and no model. Besides the
logic that decides, it runs whole persona runs end to end
(`engine/selftest.sh:2273`): `run_persona` as a session calls it, with `adb` and
`sips` replaced on `PATH`, the CLI replaced by a script that answers each turn
from a queue, and the config's hooks as shell functions. That covers what the
loop itself enforces — the patience cap, refused gestures, coordinates off the
screen, invalid replies, a failed reset, the order of the state reads and the
profile, the evidence rule on the report — and each of those cases was checked
by breaking the code it guards. Two more cases check that the four model-call
paths in `engine/lib/common.sh`, the synthesis included, start with
`CLAUDE_CODE_DISABLE_CLAUDE_MDS=1`, `CLAUDE_CODE_DISABLE_AUTO_MEMORY=1` and
`--setting-sources ""`; they show that a stand-in CLI is handed them, not that
the real CLI honours them.

What it cannot cover is what a real device does: how fast `adb input` really
types, a UI dump that fails mid-transition, the screen recorder, the emulator
dropping characters under load. The stand-in answers the same way every time.
Those, and every config's own hooks, are exercised only by real sessions,
which cost money and need an emulator. The selftest is written against the
system bash 3.2 on macOS; CI also runs it on Linux (bash 5, GNU tools), where
it passed on the first run and now fails the build like the macOS job.

Two import fixtures fetch live third-party pages
(`examples/keeptaste/config-import/clipboard/url-ok.txt`,
`url-microdata.txt`). When a site changes or goes away, the case changes with
it.

## Cost, time and platform

The 10-run session of 2026-11-14 cost **$6.61**: $4.10 the runs themselves,
$2.51 the persona generator and the synthesis. It wrote 1.6 GB, almost all of
it `video.webm`. The 10-run session of 2026-11-20 reused those personas and
cost **$6.68**: $3.74 the runs, $2.94 the synthesis. It took 2 h 58 min of
wall clock with the host awake, 2 h 3 min of it in the runs.

Wall-clock time is not the same as work. That session needed about 2 h of
model time and took 14.5 h, because the host's lid was closed for the night and
`caffeinate` does not hold a closed lid: one run alone recorded 12 h across ten
stalls. On the demo library the state reads dominate a healthy run — in the
`sample/` counter-example, setup and the first read took 460 s of a 996 s run.

The web demo's seeded session of 2026-11-22 cost **$1.02** and took 4 min 44 s:
$0.35 the two runs (21 turns), $0.57 the synthesis, $0.10 the seeded scoring
and the isolation probes.

On Android, macOS only for a session (`sips`, and `caffeinate` where present),
and video needs an emulator. On the web, see
[Only macOS has run a session](#only-macos-has-run-a-session).

### Runs are sequential, on one device

A session drives one device (`ANDROID_SERIAL`) and runs one persona run at a
time, each persona's runs in turn (`engine/run.sh:326-331`); nothing in
`engine/` runs two at once, and a second emulator does not help. Wall-clock
time grows linearly with personas × runs: the defaults (`PERSONA_COUNT=5`,
`RUNS_PER_PERSONA=2`) are ten runs back to back, and a single run in the
`sample/` counter-example took 996 s.

Separate web sessions can run side by side: each has its own browser context
(two separate emulators have not been tried). On a subscription
login, three web sessions at once and their syntheses hit the CLI's 5-hour
usage limit on 2026-12-06; the calls that failed were the synthesis, the
seeded scoring and one judge call. The runs were kept, and
`--synthesize-only <session>` and `--score-only <session> --seeded <file>`
redid only the failed steps after the limit reset.

### Every model call goes through one vendor's CLI

All model calls go through Anthropic's `claude` CLI, in one wrapper
(`claude_cli`, `engine/lib/common.sh:275`), and lean on its flags:
`--tools ""`, `--setting-sources ""`, `--max-budget-usd`, stream-json in and
out. The isolation is built from those flags. There is no other provider and
no API client. The CLI has to be authenticated for a non-interactive process
(`ANTHROPIC_API_KEY`, or a `claude setup-token` login; see
[Requirements](how-it-works.md#requirements)), and the copy bundled with the
desktop app is not logged in on its own. A change in the CLI's flags or in how
it logs in can stop a session or change what a call sees.
