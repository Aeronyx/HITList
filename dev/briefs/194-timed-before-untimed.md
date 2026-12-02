# 194: a task with a time comes before the day's tasks without one

Read `dev/briefs/COMMON.md` first (the two sections at its top, the Round 33 block, the Round 38 block and record, the
Round 39 block), then core's `TaskOrdering.swift`, `GroupedOrdering.swift`, `FilterQuery.swift` (`defaultSort`, and
the sort its language offers), `UpcomingDays.swift`, `DayAnchor.swift`, `FlipboardSwitch.swift` (`listed`), and
every place the app puts tasks in order (`grep -rn 'dueOrderKey\|priorityThenDue\|defaultSort\|TaskOrdering.sorted'`):
`HITList/Views/TaskListView.swift`, `Inbox/InboxView.swift`, `Upcoming/UpcomingSchedule.swift`,
`Services/Intents/TaskEntity.swift` and `TodayTasksIntent.swift`, the widgets' content, the Claude tools.

George, 2026-12-02:

> Timed tasks should have slight list priority over untimed tasks, e.g. a recurring task at 1pm today with p3 should
> appear above other untimed tasks on the same day/on the Today page. Same goes for tasks within other priority
> groups.

## What is there now

`TaskOrdering.dueOrderKey` (brief 82, round 19) puts a date with no time at the start of its day, so within a
priority the day's untimed tasks come first and its timed ones after, by time. He wants the other way round.

## The rule

The supervisor's reading of his words, which he was told and did not correct: **priority still leads.** Inside one
priority, days come in order as now (an untimed task due yesterday is still above a timed one due today). **Inside
one priority and one day: the tasks with a time first, by time; then the day's tasks without a time**; then, as now,
the order they were added in and the title. Undated tasks last, as now.

1. **One rule, in core, read by every list.** Where a list is ordered by priority and then date (the Inbox, Today's
   two sections, Upcoming's days in both layouts, sections sorted by Group or by Date, a shared list), his example
   holds: a p3 task at 13:00 today is above every untimed p3 task of today and below today's p2 tasks. Where a list
   is ordered by date and then priority (`FilterQuery.defaultSort`: a Group's or a label's or a saved filter's day
   sections), the same within-day rule in that order's terms: inside a day, the timed tasks by time, then the
   untimed ones by priority.
2. **A day is a day in the device's calendar** (brief 82: a day stored at 10:00 UTC, and an older build's local
   midnight, are both "that day, no time"). A timed task at 23:59 is still before that day's untimed tasks, and an
   untimed task is never pushed into the next day's rows: compare by the day, then timed before untimed, then the
   time, not by a made-up moment at the day's end. Prove it across a daylight-saving change and in two time zones.
3. **A red Flipboard switch listed as today's** is listed without a time unless it has one: say what it has and
   where it falls now.
4. **Every place that orders tasks reads the same rule**: find each (the grep above, the widgets, Siri's and
   Shortcuts' lists in `TaskEntity.swift` line 63 and `TodayTasksIntent`, the Claude tools, the Mac's lists, any
   `sorted { }` over due dates in the app) and make it call core rather than repeat it; list each place in your
   report with what it did before and does now. A place that orders by something else on purpose (the Completed
   list by completion, a search's open-then-completed) stays, and is named as such.
5. `OrderKey` reads each task's place once (round 34: sorting by the tasks themselves cost 0.4 s on his phone): keep
   that. A test holds `sorted` equal to the pairwise rule on random lists, as now.
6. **Earlier tests that say the opposite** (brief 82's "comes before the day's timed tasks", and any picture test or
   UI test that pins a list's order) change on purpose: list each in your report with its old and new expectation.
   A test that fails for any other reason is a regression.
7. **Words a person reads** about order (the Quick Add guide, Settings, a section's header, the README) say the new
   rule where they say anything.
8. Nothing stored changes: this is how lists are drawn, not what a task holds. A completion that animates in place,
   a task dragged or rescheduled, and a row that has just been added still land where the new order puts them.

## What you may not change

- Which tasks a list holds, its sections, or the Completed list's order.
- `HITList/Views/TaskListView.swift` beyond a line that must call core differently (brief 193 measures and mends that
  file's speed: keep your change there to the smallest edit and name the lines).
- The models; anything under `Services/Sync*` or `Services/SyncEngine/`.

## Ownership

Core's `TaskOrdering.swift`, `GroupedOrdering.swift`, `UpcomingDays.swift`, the sorting in `FilterQuery.swift`, and
their tests; the ordering lines of `HITList/Services/Intents/TaskEntity.swift` and `TodayTasksIntent.swift`,
`Views/Upcoming/UpcomingSchedule.swift`, the widgets' content and the Claude tools' lists; the words of item 7 in
`HITList/Views/Help/QuickAddGuide.swift` and Settings if they speak of order; app tests of the lists' order. Nothing
in `dev/`, `CHANGELOG.md`, `WhatsNew.swift`, `README.md` (write the README's sentence in your report).

## Done

- Failing tests first: his example is the first (a p3 task repeating daily at 13:00 and three untimed p3 tasks of
  today, on Today and in the Inbox), then one per rule above; then green: core, Mac and iPhone suites; the UI
  classes that read a list's order, and the widget's tests, to their last test.
- Pictures in `round-39/194/` in the notes folder, dark, an iPhone 16 simulator and the Mac, the same seeded tasks
  before and after: Today, the Inbox, a day of Upcoming, a Group.
- Your report: the rule in one sentence George could paste into release notes; every place that orders tasks (item
  4); every earlier test changed (item 6); each choice of yours he might reverse (the first: priority leads; say
  what the one-line change would be if he meant a timed task above every untimed one of the day whatever its
  priority); the table COMMON asks for.
