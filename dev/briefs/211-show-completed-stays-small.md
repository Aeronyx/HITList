# 211: Show completed stays small when thousands are done

For the builder of brief 193, on the same branch, after its five commits. Read `dev/briefs/COMMON.md`'s Round 39
block again for the ownership list (this brief's line is new) and your own report's section "Show completed".

George is about to bring 4,396 completed tasks from Todoist (brief 188, "for bookkeeping's sake"). Brief 193
measured what Show completed does with them: a list shows every completed task it ever held, sorted among the open
ones, so the Inbox opens on struck-through tasks from 2018 with his open tasks under thousands of rows; switching
it on takes 1.5 s at 4,400, and switching it off after scrolling through them froze the Mac app for half a minute
(149 s at 8,800 on 0.9.21's code). That cannot ship in the build he imports into.

Your report proposed the last seven days in a section of their own. The ruling is smaller, so that nothing changes
for anyone who has not got thousands: **the same rows in the same places as today, but only a list's most recently
completed tasks, and a way to the rest.**

## What to build

1. **With Show completed on, a list shows its open tasks as now and, among them exactly where 0.9.21 puts them,
   its 100 most recently completed tasks** (by the moment of completion, newest first; ties by id; a completed
   task with no completion moment counts as the oldest). A list that holds 100 or fewer completed tasks shows
   every one of them: row for row what 0.9.21 shows. One number, in one place, with a test that names it.
2. **When a list holds more than that, its last row says so and leads on**: one quiet row at the foot of the list
   (not a task row: no checkbox, no swipe, no menu, nothing a drag can pick up), in the app's plain voice, saying
   that these are the 100 most recently completed and that older ones are in Completed; a tap or click opens
   Completed (which pages since brief 193). No count of the older ones: counting them is the cost this brief
   removes. VoiceOver reads it as a button with the same words.
3. **Every list that has the switch**: Today, the Inbox (each of its sorts), a Group, a label, a saved filter, and
   whatever else `showCompleted` reaches (name each in your report, with what the switch added there in 0.9.21 and
   what it adds now). A saved filter whose own words ask for completed tasks is the person's query and is not cut.
   Shared Tasks' rows are not this brief's.
4. **Nothing proportional to the store on the way**: the fetch brings the completed rows a list can show and no
   more where the list's membership can be said to the store (the Inbox, Today, a Group); where it cannot (a label
   or a filter read in memory), say what it costs at 4,400 and 8,800 and why that is the least it can be. Switching
   the switch on, off, and off after scrolling to the foot, each under a second of main-thread work on the grown
   stores, measured with your `store` plan before and after, interleaved as you did the close.
5. **The words** follow the hand-over rule on spacing (12 pt from a screen or card edge, 8 pt from another
   element), in the list's own type.

## What you may not change

- What a list shows with the switch off; what Completed shows; the order of rows (brief 194's); a row's looks,
  menu or swipes (brief 196's); the empty-state words (brief 209's: its edits to `TaskListView.swift` are the two
  empty branches near lines 459 to 486 and `emptyList`: keep clear of them).
- Core's sorts and `FilterQuery` beyond a line that must be called differently (name it).

## Ownership

`HITList/Views/TaskListView.swift`, `Views/Inbox/InboxView.swift`, `Views/CompletedPaging.swift`, a new file for
the row and the rule if you want one, and their tests (`GrownStoreListTests`, `ListSamenessTests`). Nothing in
`dev/`, `CHANGELOG.md`, `WhatsNew.swift`.

## Done

- Failing tests first: at or under the number, every list row for row as with the rule switched off (your
  `-completedPagingOff` way of holding old against new is the model), on your three random grown stores; over it,
  exactly the 100 most recently completed, ties and missing moments included, and the foot row present; one more
  task completed moves the window by one; a task taken back from completed is an open row again.
- Green: core, Mac and iPhone suites; the UI classes that open lists (`HITListUITests`, `BrowseUITests`) to their
  last test, with one new UI test that turns the switch on in the Inbox of a seeded grown store, reads an open
  task at the top, finds the foot row and lands in Completed.
- Pictures in the notes folder's `round-39/211/`, dark: the Mac's Inbox and a Group on the 4,400 store with the
  switch on (his open tasks in sight, the foot row), the same on an iPhone 16 simulator, and a small store with the
  switch on, unchanged from 0.9.21.
- Your report: what a person will see, in words George could paste into release notes; the table of old against
  new at 600, 4,400 and 8,800; each choice of yours he might reverse (the number above all); the table COMMON asks
  for. One report for this brief; the reviewer of 193 reads both.
