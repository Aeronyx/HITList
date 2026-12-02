# 183: a swipe carried through does the thing, and the row's menu has a calendar

Read `dev/briefs/COMMON.md` first (the two sections at its top, the Round 33 block, the Round 38 block, the Round 37
record), then `HITList/Support/DesignSystem/README.md`, `HITList/Views/TaskRow.swift` whole,
`HITList/Views/Upcoming/TaskRescheduling.swift` whole, and the row functions of `TaskListView.swift`,
`Inbox/InboxView.swift` and `Upcoming/UpcomingView.swift`.

George, 2026-12-01, on 0.9.20 on his iPhone 16:

> Swiping far enough left on a task should move it without an extra button press, and same thing for far enough right
> to delete (except a confirmation prompt/box should pop up to confirm deletions).

> For the attached screenshot, when editing/rescheduling a task on iOS after a long press: instead of "Remove Date" it
> should simply have a calendar option/popout where you can select a new date.

(The screenshot: Today, a long press on a task, the menu's Reschedule opened: Today, Tomorrow, Next Week, Remove Date.)

## What is there now

- Every task row in a list has two swipes (`TaskListView.taskRow`, `InboxView.row`, `UpcomingView.row`, and the three
  `sharedRow`s): on the trailing side a red Delete that goes through `popouts.requestDelete` (the question, when
  Settings → General → Confirm before deleting is on, which is the default); on the leading side an orange Tomorrow
  (Upcoming has Pick Date beside it). None of them passes `allowsFullSwipe`, whose default is true, so a swipe carried
  through should already run the first action. On George's phone it does not: he has to press the button.
- **Which side does what stays as it is.** His sentence names the directions the other way round from the app, and
  from his own words in two earlier rounds ("you also can't swipe left to delete", Browse's Groups, brief 73; "swipe
  right for Today, left to delete", Review Inbox, brief 60). The supervisor reads it as: the move (Tomorrow) and the
  delete each happen by themselves when the swipe is carried far enough; delete asks first. Left deletes, right moves
  to tomorrow, as now. Do not swap them.
- `TaskRow`'s own `.contextMenu` has Priority, Reschedule (Today, Tomorrow, Next Week, Remove Date), Add to Calendar,
  Delete. Upcoming gives its rows a menu of its own (`rowMenu`: the quick dates, Pick Date…, Remove Date, Priority…)
  and a calendar popover (`PickDatePopover`, the app's own calendar, which has its own way to remove the date).

## What to build

1. **Find out what a swipe carried through does today, before changing anything.** On an iOS 27 simulator of your
   own, with the demo data: a UI test that drags a row by screen coordinates from one side of the row to the other, both
   ways, slowly and fast, on Today, Inbox, Upcoming and a Group pushed from Browse, and says what happened (the action
   ran, the button was only revealed, the row did not move, a tab or a back gesture took it). Write what you found at
   the top of your report. If the simulator runs the action and only his finger does not, say so plainly: the
   supervisor runs your test on his iPhone 16 afterwards, so write it to run there too (its own data, no system
   question, nothing that needs a permission).
2. **Make it so**: a swipe carried through on the leading side moves the task to tomorrow with no press; carried
   through on the trailing side it asks to delete (the same question the button asks, through `requestDelete`, never a
   second kind of dialog) and deletes on its yes. A short swipe still shows the buttons, and they still work. The row
   comes back to rest when the question is cancelled. A shared task's row behaves the same where the person may write.
   Whatever stood in the way (a gesture of ours, an option, a container), take that out rather than building a swipe
   of our own: the system's swipe is the one to keep.
3. **The question on a swipe**: with Confirm before deleting off, a tap on Delete deletes at once, as now. A swipe
   carried through is the easiest delete to make by accident, and `TaskActions.delete` has no undo in a list: on a
   full swipe the question is asked even when the setting is off, if the two can be told apart; if they cannot, leave
   the setting in charge and say so in your report.
4. **Reschedule ends in a calendar**: in the row's menu, on every list and both platforms, Reschedule holds Today,
   Tomorrow, Next Week and **Pick Date…** in place of Remove Date. Pick Date… opens the app's own calendar
   (`PickDatePopover`) on that row, as Upcoming's does today: the task's day ringed, a tap on a day moves the task
   there, and the calendar's own control removes the date. One menu for a task row everywhere: Upcoming's `rowMenu` and
   `TaskRow`'s menu say the same things in the same order (keep what only Upcoming needs if anything truly is), and
   Remove Date is in neither. A shared task's row gets the same where it may be written.
5. **What moving does stays one thing**: every path here goes through `TaskActions.reschedule` (or the shared store's
   `reschedule`) and then has reminders planned again the way Inbox's swipe already does; look at each call site and
   make them agree (Today's swipe does not reschedule reminders today, Inbox's does: find out which is right, with
   brief 181's `settleReminder` in mind, and make it one rule).

Decide what this brief does not say the way the app already decided it elsewhere, and list each such choice in your
report as George's to reverse.

## What you may not change

- Which side a swipe is on, its colours and its words.
- `.screenChrome { … }` calls, `layoutMenu` and anything else about the top-right controls: brief 184 edits those
  regions of `UpcomingView.swift`, `TaskListView.swift` and `InboxView.swift` at this moment. Stay inside the row
  functions, the row menus and the state they need.
- The models, `TaskActions.reschedule`'s meaning, anything under `Services/`.

## Ownership

`HITList/Views/TaskRow.swift`, `HITList/Views/Upcoming/TaskRescheduling.swift`; in `HITList/Views/TaskListView.swift`,
`HITList/Views/Inbox/InboxView.swift` and `HITList/Views/Upcoming/UpcomingView.swift` the functions that build a row,
its swipes, its menu and its calendar popover (and the state those need); the shared task rows' file;
`HITList/Views/Popouts/PopoutController.swift` (the Delete section only) and the delete question's view if item 3 needs
it; tests of your own (`RowSwipeUITests`, a unit test file of your own) and the existing tests that open the row's
menu or swipe a row. Nothing in `dev/`, `CHANGELOG.md`, `WhatsNew.swift`.

## Done

- Failing tests first (item 1's is the first), then green: core, Mac and iPhone suites; your UI class and every
  existing UI class that swipes a row or opens its menu (`grep -l swipe HITListUITests`), to their last test.
- Pictures in `round-38/183/` in the notes folder, an iPhone 16 simulator, dark, demo data: the row half swiped each
  way, the delete question after a full swipe, the menu with Reschedule open, the calendar open on a row in Today and
  in Upcoming; the Mac's menu and calendar on a row (`scripts/window-shot.sh`). Read each for the floors (12 pt from
  text to a card's border, 8 pt label to chip, 6 pt between controls) before you send it.
- Your report: what a person will see, in words George could paste into release notes; what item 1 found; each choice
  of yours he might reverse; the table COMMON asks for.
