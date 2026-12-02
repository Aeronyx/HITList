# 195: what else speech says that typing does not

Read `dev/briefs/COMMON.md` first (the two sections at its top, the Round 33 block, the Round 38 block and record, the
Round 39 block), then `dev/briefs/185-times-said-in-words.md` and `dev/briefs/ROUND-38.md` (what round 38 built and
what it left: "Speech still not read"), core's `QuickAddParser+SpokenTimes.swift` (its header is the rule),
`QuickAddParser.swift`, `DateExpression.swift`, `QuickAddParser+Reminders.swift`, `QuickAddParser+Repeats.swift`,
`SpokenTask.swift`, and how the Stream ring's words become a task (`HITList/Services/Inbox/StreamInbox.swift`, the
road from a capture to `TaskActions.create`).

George speaks tasks to a ring on his finger and, from this round, to Siri; nobody is at a keyboard to mend a capture.
Round 38 taught the parser hours and counts said in words ("tomorrow at four", "every two weeks") by swapping the
words for the digits that say the same before the parser reads, keeping the words as typed for the highlight and the
title. Its own report listed what speech still writes that the parser does not read. This brief is that list, by the
same method and under the same law: **a wrong date on a task is worse than a date missed.**

## What to build

1. **A day of the month said as an ordinal in words**, wherever its digits are read today: "December twentieth",
   "the twentieth of December", "on the fifth", "March third", "the twenty-first", "January first at nine". The rule
   to test, for every form and sentence you try: the reading with the words equals the reading with the digits in
   their place (the day, the time, whether it has a time, the title, the reminder, the repeat), at several times of
   day and on dates near a month's and a year's end. First find out exactly which digit forms are read today ("Dec
   20", "December 20th", "the 20th", "20 December", "on the 5th") and promise words only for those.
2. **A priority said aloud**: "p one" to "p four", "priority two", "priority one" (said to be read already: check)
   where "p1" is read today, and nowhere else.
3. **A span said in words where its digits are read**: "two weeks from now", "in three days", "a week from Friday",
   "in an hour", "in half an hour", "an hour from now" (say which of the digit forms exist; add no new meaning, only
   the words for meanings there are).
4. **A bare hour that opens a sentence**: "Four o'clock dentist tomorrow", "Four thirty pm call the bank". Round 38
   reads these inside a sentence and left the opening position alone because a capital number word may be a name;
   work out from a corpus when the opening one is a time (o'clock, am or pm, or a minute after it make it one; a bare
   "Four" never is).
5. **What a name is.** An ordinal or a number word is a date, a priority or a span only where it cannot be part of a
   name or a count: "First Republic statement", "Third Street parking", "Fifth Avenue errand", "the third man",
   "Twentieth Century Fox box set", "second opinion appointment", "first aid kit", "p one hundred test", "the first
   of many", "one on one with Sam", "May the fourth party" (is that a date? decide, and say), "the second coming" all
   stay as they are. Where the rule misses a real date ("the twentieth, call mom"), list the miss in your report;
   do not widen the rule to catch it at the price of a name.
6. **A spoken title begins with a capital after the parser has taken its words out**, on the ring's road: "Task,
   tomorrow call mom" must give "Call mom", not "call mom" (brief 189's review found it; that brief mends Siri's
   road in `IntentActions`, you mend the ring's in `StreamInbox`: one line, where the title is made, and a test).
   A typed title is never recapitalised.
7. **The Quick Add guide**: one example where dates are, if it fits the page as it is (`QuickAddGuideTests` parses
   every example and checks every claim). No new section.

## Proof

- **Corpora, old beside new** (the tools and fifteen corpora are in the notes folder under `round-38/185/corpus/`;
  the method is `git archive` of each tree into a throwaway package that depends on each `HITListCore` by path):
  add at least 400 lines of your own (half typed titles, half sentences said to a ring), with every ordinal from
  first to thirty-first and every number word in places that are and are not dates, priorities and spans, at four
  times of day and on the 28th to the 31st. Every line that reads differently from 0.9.21 is listed in your report,
  and every one of them holds a form this brief names. **No typed line that 0.9.21 reads may move.**
- Core's Todoist table (240 repeat words, each one's next two dates pinned) does not move by a row.
- Failing tests first; each list in your code has a test naming every member.

## What you may not change

- What digits read as. `SpokenTask.swift` (brief 189 is in it this round: if you need a change there, write the diff
  in your report). `HITList/Services/Intents/**`. `Todoist*.swift`. `TaskOrdering.swift` and the sorts (brief 194).
- In `StreamInbox.swift`, only the one place the title is made (item 6).

## Ownership

Core's `DateExpression.swift`, `QuickAddParser*.swift` (not `SpokenTask.swift`), `ReminderSuggestions.swift` and their
tests; `HITList/Views/Help/QuickAddGuide.swift` and `QuickAddGuideTests`; the one line of
`HITList/Services/Inbox/StreamInbox.swift` and its test. Nothing in `dev/`, `CHANGELOG.md`, `WhatsNew.swift`.

## Done

- Green: core, Mac and iPhone suites; the quick-add UI classes and `ReminderListUITests` to their last test.
- Your report: what a person will hear themselves say and see come out, in words George could paste into release
  notes; the corpus's numbers and the list of lines that moved; the misses of item 5; each choice of yours he might
  reverse; the table COMMON asks for. The supervisor decides at the merge whether this goes into 0.9.22 or waits a
  build: make each numbered item its own commit so one can be left out.
