# 208: completing an overdue repeat puts it on its next future date

Read `dev/briefs/COMMON.md` first (the two sections at its top, the Round 33 block, the Round 38 block and record, the
Round 39 block), then the review that found this, in the notes folder
(`round-39/reviews-1.0/import-as-released.md`, finding 1, with its table), core's `RecurrenceRule.swift` whole
(`nextDueDate`, `cycleStart`, the header's rules), `DayAnchor.swift`, `HITList/Services/TaskActions.swift`
(`toggleCompletion`, `settleReminder`, `undo`, `setRecurrence`, `syncRepeatTime`), the widgets' completion road
(`WidgetCompletionCenter`), `HITList/Services/Intents/TaskEntity.swift` (`CompleteTaskIntent`), and
`dev/SUPERVISOR.md` section 7 for every decision on repeats (monthly repeats keep the original day; a repeat typed
at a past time starts at its next occurrence; a postponed occurrence).

George moved his whole Todoist account into HITList on 2026-12-02 and lives in it. A review of that import a day on
found that the two apps part when an overdue repeating task is completed: HITList puts the next one on the first
occurrence **on or after today**, Todoist on the first one **in the future**. So a daily task due two days ago comes
straight back as due today, and a timed one lands on a time that has already passed. Asked which he wants, George
answered (2026-12-02): "Yes, please do Todoist's way of putting the repeating task on the next future date."

## The rule

When a repeating task is completed, its next occurrence is the first one after the occurrence it was on that is
also **after today** (a date with no time) or **after now** (a date with a time).

| Repeat, the task's date | Completed | 0.9.21 gives | Now |
|---|---|---|---|
| every day, Mon 30 Nov | Wed 2 Dec 10:00 | Wed 2 Dec | Thu 3 Dec |
| every day at 9am, Tue 1 Dec 09:00 | Wed 2 Dec 10:00 | Wed 2 Dec 09:00 (past) | Thu 3 Dec 09:00 |
| every day at 9am, Tue 1 Dec 09:00 | Wed 2 Dec 08:00 | Wed 2 Dec 09:00 | Wed 2 Dec 09:00 (still ahead: unchanged) |
| every monday, Mon 30 Nov | Mon 7 Dec 08:00 | Mon 7 Dec | Mon 14 Dec |
| every weekday, Fri 4 Dec | Mon 7 Dec | Mon 7 Dec | Tue 8 Dec |
| every 2 weeks, Wed 18 Nov | Wed 2 Dec | Wed 2 Dec | Wed 16 Dec |
| every weekday at 9, Fri 27 Nov 09:00 | Wed 2 Dec 10:00 | Wed 2 Dec 09:00 | Thu 3 Dec 09:00 |

Each row is a test, by name, at the times given, in New York and in a zone east of Greenwich, with one row across a
daylight-saving change.

1. **Not overdue, nothing changes**: a task completed on or before its own day or time goes to its next occurrence
   exactly as in 0.9.21 (completed early, it advances one occurrence from its own date, not from today). A test
   holds every such case equal to 0.9.21 over a few thousand random rules, dates and completion moments (old core
   beside new: `git archive` of the `v0.9.21` tag into a throwaway package, as the parser's corpora do).
2. **"Today" is the device's day** (`DayAnchor`: a day stored at 10:00 UTC, and an older build's local midnight, are
   both that day). "Now" is the moment of completion that `toggleCompletion` is given.
3. **Monthly and yearly repeats keep their day** (the 31st, the last day, 29 February): skipping ahead never drifts
   the anchor. The rule's own cycle (every 2 weeks, every 3 days, every other Monday) stays on its cycle: the next
   date is a later member of the same series, never "today plus the interval".
4. **Every road that completes a task** reads the one rule: the list's tap, the card, a swipe if there is one, the
   notification's Complete, the widget's check, Siri's and Shortcuts' Complete, Claude's `complete_task`, a sub-task
   that closes its parent. Find each and say so. **Undo** puts back exactly what was there (date, time, reminder,
   sub-tasks' ticks), as now.
5. **The reminder follows** (`settleReminder`): after the skip, an offset reminder is planned for the new occurrence
   and a moment of its own behaves as it does today; nothing rings for an occurrence that was skipped. Say what
   happens to a reminder moment that lay between the old date and the new.
6. **Flipboard switches are not tasks here**: a flip has its own rule (`FlipboardRules`). Prove no switch's next due
   moves by this change (the Flipboard's tests untouched and green), or say exactly where a switch goes through
   `nextDueDate` and what you did.
7. **Core's Todoist table** (240 repeat words, each one's next two dates pinned from a fixed day) does not move by a
   row: it pins the series, not the roll-over. If a row moves, stop and say which.
8. **Words**: where the app or the Quick Add guide says what completing a repeat does, they say the new rule.

## What you may not change

- How a repeat is typed, parsed or shown; what a rule's series is; the Todoist import (`Todoist*.swift`,
  `HITList/Services/Import/**`: brief 188); the sorts (brief 194); the quick-add parser (brief 195).
- The models. Nothing stored changes shape.

## Ownership

Core's `RecurrenceRule.swift` (the roll-over function and what it needs) and its tests;
`HITList/Services/TaskActions.swift` (`toggleCompletion` and `settleReminder` only: brief 193 has the seeding
function in that file); tests of the completion roads. Nothing in `dev/`, `CHANGELOG.md`, `WhatsNew.swift`.

## Done

- Failing tests first (the table's rows); green: core, Mac and iPhone suites; the UI classes that complete a
  repeating task, and the widget's completion tests, to their last test.
- Your report: the rule in one sentence George could paste into release notes; every road of item 4; item 5's
  answer; the count of random cases held equal to 0.9.21; each choice of yours he might reverse; the table COMMON
  asks for. A reviewer told to find a repeat that lands on the wrong day will read it.
