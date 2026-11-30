# 180: five readings that got worse or stayed wrong: "tonight at 1", the caret in a lit reminder, "!at 5pm", a colon, "remind me tomorrow to"

Read `dev/briefs/COMMON.md` first (the two sections at its top, the Round 33 block, the Round 37 block, the Round 36
record), then `dev/briefs/ROUND-36.md` (the hour rule, and what two reviews already settled), `dev/SUPERVISOR.md`
section 7 for the decided rules of quick add, and the review you are answering: `round-37/review/parser.md` in the
notes folder. Its corpus is in `round-37/corpus/` there (512 titles, the runner's `main.swift`, and how old and new
were built side by side).

Round 36's change to the parser was a clear gain: of 512 realistic titles read at four times of day, 244 changed and
10 got worse. Those ten, and two old gaps the same reading found, are this brief. Every other reading stays exactly
as it is: the hour rule was reviewed twice and each of its cases is pinned.

## What must be true

1. **The caret inside a reminder that already reads whole never offers another** (finding 1). With the caret moved
   back into a lit reminder, the list narrows by the letters between the "!" and the caret, and a pick replaces the
   whole phrase: "Call mom 5pm !1| hour before" shows "10 minutes before" first, and Return on the Mac (or a tap on
   the first row) writes it. "!In| 15 minutes" becomes "In 5 minutes". With the caret right after the "!" of a whole
   phrase, every row shows and the pick replaces the "!" alone: "!At time of task 1 hour before". Afterwards: where
   the caret stands in, or directly before the first letter of, a reminder that reads whole as typed, the list is
   that reminder's own row or closed (as it is today for a whole code such as "!30m"), Return on the Mac leaves the
   text as typed, and a tap on that row changes nothing. A reminder being edited (no longer whole) narrows by what
   is there, as now. "Call !|mom", a "!" typed in front of a word that is no reminder, keeps today's behaviour. The
   same on the iPhone, the iPad and the Mac, in quick add and in the editor's title: one function decides it.
2. **"Tonight at 1" to "tonight at 4" is the night to come** (finding 2): 1:00 to 4:00 AM, the next one after now
   (tomorrow's date unless it is typed after midnight and before that hour), never the afternoon. "Call mom tonight
   at 1" typed at 9 PM is 1:00 AM tomorrow; "Remind me tonight at 1 to sleep" typed at 1 PM is a task "Sleep" due
   then with its reminder at the time, not a line left as a title. "Tonight at 5" to "at 11" stay the evening; "every
   night at 1" stays 1:00 AM. Nothing else in the hour rule moves.
3. **"!at 5pm" sets the task's time when nothing else does** (finding 3; the supervisor's ruling). 0.9.17 read "Call
   mom !at 5pm" as due at 5 PM, reminded at the time; 0.9.18 reads it as a task with no date and a reminder moment at
   5 PM, and its notes said the codes still work as typed. Afterwards: "!at <time>" in a text that gives the task no
   other time reads exactly as "remind me at <time>" does (due at that time, the reminder at the time, an explicit
   0): "Pay rent !at 9am tomorrow" is due tomorrow at 9:00; "Standup !at 9:30 every weekday" repeats at 9:30 and
   reminds at each. Where the text has a time of its own ("Dinner 7pm !at 6:30pm"), "!at <time>" is the reminder's
   own moment, as now. A clock with no "at" ("!4pm", and what the list's Later row writes) stays a reminder moment on
   a task with no date, as now. The test that pins "!at 4pm" as a moment says why it was written: read its commit
   first, and say in your report if that reason argues against this ruling.
4. **A colon or a comma inside a sentence stays** (finding 4): "Reminders: in 10 minutes check oven" keeps its colon.
   Punctuation is taken from the word before a phrase only where the phrase ends the text or its clause.
5. **"Remind me tomorrow to call Sam" is "Call Sam", due tomorrow** (finding 5, an old gap that Siri and the ring now
   meet daily): a day between "remind me" and "to" reads as the same words in the other order do ("Remind me to call
   Sam tomorrow"), and "Call mom, remind me tonight" leaves "Call mom". The words never leave a task without a title
   (round 36's rule).

## The corpus is the proof

Build old (`v0.9.19`) and new (your branch) side by side as the reviewer did (`git archive` of each tree's
`HITListCore` into a folder of your own, the two runner packages from `round-37/corpus/`), run all 512 titles at the
four times on both days, in quick add's mode and the editor's, and diff. Add at least sixty titles of your own around
the five items (hours 12 and 0 with "tonight", "tonight" with am and pm typed, a reminder phrase in every position,
punctuation of every kind before every kind of phrase, days and dates between "remind me" and "to"). **Every reading
that differs from 0.9.19's is listed in your report under one of: fixed as this brief asks; changed and better;
changed and worse.** The last list is empty when you report. Put the diff in your notes folder.

## Ownership

Core's `QuickAddParser*.swift`, `DateExpression.swift`, `ReminderSuggestions.swift`, `SpokenTask.swift`;
`HITList/Views/Popouts/**`; `HITList/Views/Help/QuickAddGuide.swift`; and the tests COMMON's Round 37 block lists for
you. Not `TaskActions.swift` or anything under `Services/Notifications/` (brief 181's), nothing under
`Services/Inbox/` (179's), nothing in `dev/`, `CHANGELOG.md` or `WhatsNew.swift`.

## Done

- A failing test first for each of the five, then green: core, Mac and iPhone suites, `ReminderListUITests`.
- Item 1 seen running: a UI test on an iPhone simulator that moves the caret into a lit reminder and taps the row,
  and the Mac's Return driven in your own Debug Mac app on a side store (`scripts/window-drive.sh`) or by a hosted
  test of the text view's key handling, whichever shows the key itself being handled.
- The corpus diff, with nothing worse.
- Your report: the five items, each with its failing-first test; every change a person will notice, one line each,
  in words George could paste into release notes; what you chose where this brief left a choice; and the table
  COMMON asks for.
