# 185: a time said in words is a time

Read `dev/briefs/COMMON.md` first (the two sections at its top, the Round 33 block, the Round 38 block, the Round 37
record: its quick-add entry says what round 37 settled), then `dev/SUPERVISOR.md` section 7 for rounds 36 and 37 (the
hour rule, "tonight at 12", "!at 5pm"), then core's `DateExpression.swift`, `QuickAddParser.swift`,
`QuickAddParser+Reminders.swift` and `SpokenTask.swift` whole, and `HITList/Views/Help/QuickAddGuide.swift`.

George, 2026-12-01, on 0.9.20:

> I said "tomorrow at four" to my Stream ring and it got the "Tomorrow" part but it didn't give the task a time, it
> just wrote "at four".

His ring hands HITList a transcript; `SpokenTask` tidies it and the quick-add parser reads it as of when it was said.
Speech writes small numbers as words. The parser reads "at 4" and has never read "at four". Nobody is at a keyboard
to fix a capture: **a wrong time on a task that had none is worse than a time missed.**

## What to build

1. **An hour in words reads exactly as its digits do.** "at four" is "at 4", "at four thirty" is "at 4:30", "at four
   fifteen", "at four oh five", "at four forty-five" and "at four forty five", "at twelve thirty", "four pm", "four
   p.m.", "four o'clock", "at four in the afternoon" (if "at 4 in the afternoon" is read today; if not, say so and
   leave both), "half past four", "quarter past four", "quarter to five". Hours one to twelve; minutes in words. The
   rule to test, for every form and every sentence you try: the reading with the words equals the reading with the
   digits in their place (the due day and time, whether it has a time, the title, the reminder, the repeat), at
   several times of day. Everything round 37 settled about an open hour then holds for words without being written
   twice.
2. **In the parser, not only for the ring**: typed quick add, Siri's phrase and the ring's capture all read it, the
   highlight covers the words as typed, and a tap on the highlight makes them plain words again, as with any other
   phrase. A reminder's time reads the same forms ("remind me at four", "!at four thirty") wherever its digits are
   read.
3. **What may stand after the word, so a name is never a time.** A number word is an hour only where it cannot be the
   start of a name or a count: "Dinner at Five Guys", "Stay at Four Seasons tomorrow", "Meet at Six Flags", "at one
   point", "at one time", "two at a time", "look at three options", "at ten percent", "be at one with it", "Chapter
   four", "pick four numbers" stay as they are, whatever their capitals (speech may write "five guys"). Work the rule
   out from a corpus, not from this list: what follows the hour is the end of the text, a mark, a minute, "o'clock",
   am or pm, a part of the day, a day or date the parser reads, another phrase the parser reads (a priority, a
   Group, a label, a reminder, a repeat), or one of a short list of joining words you can defend ("with", "for",
   "about", "to", "and"…) and only then. A capital on a number word in the middle of a sentence is a name. Where the
   rule misses a real time ("at four sharp"), list the miss in your report; do not widen the rule to catch it at
   the price of a name.
4. **Bare forms**: a number word with nothing that makes it a time ("four", "see four people") is never read. One
   with am, pm or o'clock after it is read without "at".
5. **The ring's line, end to end**: a test that takes the capture as Stream sends it ("Task, call the dentist
   tomorrow at four.") through `SpokenTask` and the parser as `StreamInbox` does, and gets "Call the dentist", due
   tomorrow at the hour "at 4" gives. And the same for Siri's phrase if it has a path of its own.
6. **What else speech says that typing does not**: take every example in the Quick Add guide, say it aloud in your
   head, write what a transcript would hold (numbers under ten in words, "p one", "priority one", "every two weeks",
   "in an hour", "in half an hour", "the fifth", "december first"), and run each. Mend the ones that are about a
   time of day. List the others in your report with what they read as today: they are the next round's, not
   yours.
7. **The guide**: one line in the Quick Add guide where times are, if it fits the page as it is (`QuickAddGuideTests`
   parses every example and checks every claim). No new section.

## Proof

- **A corpus, old beside new** (round 36's lesson; the tools are in the notes folder under `round-37/corpus/`): at
  least 500 lines, half of them the titles people type and half the sentences people say to a ring, with every
  number word from one to twelve in places that are and are not times, at four times of day. Every line that reads
  differently from 0.9.20 is listed in your report, and every one of them holds a time said in words. No other line
  moves.
- Failing tests first: George's sentence is the first.

## What you may not change

- What digits read as. No reading of a typed line that 0.9.20 reads may change.
- `StreamInbox` and anything under `HITList/Services/Inbox/`, the relay, `Todoist*.swift` (brief 187 is in those;
  `TodoistDateReader` calls the parser, so run core's Todoist tests and say if a reading of theirs moved).

## Ownership

Core's `DateExpression.swift`, `QuickAddParser*.swift`, `ReminderSuggestions.swift`, `SpokenTask.swift` and their
tests (`QuickAddParserTests`, `DateExpressionTests`, `ReminderWordsTests`, `TokenDisablingTests`, `SpokenTaskTests`,
new files of your own); `HITList/Views/Help/QuickAddGuide.swift` and `QuickAddGuideTests`. Nothing under
`HITList/Views/Popouts/`, nothing in `dev/`, `CHANGELOG.md`, `WhatsNew.swift`.

## Done

- Green: core, Mac and iPhone suites; `ReminderListUITests` and the quick-add UI classes to their last test (the
  highlight over "at four" in the card, a tap that turns it back).
- A picture in `round-38/185/` of the quick-add card on an iPhone 16 simulator with "Call mom tomorrow at four
  thirty" typed, the phrase lit; and the guide's page if you added its line.
- Your report: what a person will see, in words George could paste into release notes; the corpus's numbers and the
  list of lines that moved; item 6's list; the misses of item 3; each choice of yours he might reverse; the table
  COMMON asks for.
