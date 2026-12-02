# 196: the row's calendar fits everywhere, and a switch's row offers no reschedule

Read `dev/briefs/COMMON.md` first (the two sections at its top, the Round 33 block, the Round 38 block and record, the
Round 39 block), then `dev/briefs/183-row-swipes-and-calendar.md`, the review that found these, in the notes folder
(`round-39/reviews-1.0/rows-and-pill.md`: read it whole, it has the lines), and the files it names:
`HITList/Views/Upcoming/TaskRescheduling.swift` (`PickDatePopover`, `RescheduleMenu`, the 150 ms wait),
`HITList/Views/Popouts/Pickers/PickerPresenter.swift` (`PickerPopoverCard`: the fitting the editor's calendar has had
since briefs 107, 114 and 173), `PickerPlacement.swift`, `HITCalendar.swift`, `HITTokens.swift`, `HITList/Views/TaskRow.swift`,
the shared rows' file, `taskRowSwipes`, and core's `FlipboardSwitch.swift` with `HITList/Views/Flipboard/FlipboardRules.swift`.

0.9.21 put a calendar on every task row (long press → Reschedule → Pick Date…) and one swipe modifier on every list.
A review a day after the release, by a reader who was told to leave the iPhone 16 in portrait at default sizes,
found three faults. George uses this build as his real task system.

## What to mend

1. **The row's calendar fits wherever the editor's does.** `PickDatePopover` is a fixed 360 pt with no Dynamic Type
   cap, no width limit and no scroll: at the largest text sizes the day numbers become "…", on an iPhone in landscape
   and on the Duo's outer display it is taller or wider than the room. Give it exactly what `PickerPopoverCard` gives
   the editor's cards (the size cap `HITType.controlSizeCap`, a width of at most the screen's less the floors, the
   short layout and scrolling inside the card when the room above or below the row is short), by sharing that
   code, not copying it. Prove it with the picture tests or UI tests the editor's cards already have for those three
   briefs, pointed at a row: the largest accessibility size, an iPhone 16 simulator in landscape, the Duo's outer
   display upright and on its side (`dev/briefs/COMMON.md`'s Round 21 and 22 blocks say how the Duo is stood in for).
2. **A Flipboard switch's row offers no way to move its date.** A red switch that opted in to being listed in Today
   can be swiped to Tomorrow or rescheduled from its menu; `TaskActions.reschedule` then moves its due date and the
   switch reads as green with no flip recorded or counted. For a row whose task is a switch (`Flipboard.isMember`, or
   whatever the lists already use to draw its glyph): no Tomorrow swipe, no Reschedule menu; Priority, Add to
   Calendar and Delete stay if they make sense for a switch (say what each does to one, from the code, and leave out
   any that harms it). Tests for the swipe actions and the menu's items on such a row, and for an ordinary row
   unchanged.
3. **Pick Date… cannot stick.** The menu's choice waits a fixed 150 ms for the menu to close before presenting the
   popover; if the popover does not show, the flag stays set and choosing Pick Date… again does nothing for that row.
   Make the flag honest (cleared when the popover is not presented or is dismissed by any road), keep the wait or
   replace it with something that does not depend on a device's speed if the system offers one, and say how you
   proved the popover opens on a slow simulator (a run under load) and from a long-press menu with its lifted
   preview on an iPad simulator.
4. **A calendar asked for from inside a popover** (Upcoming's Week layout → Overdue, which is a popover on iPad and
   Mac → a row → Pick Date…): find out on an iPad simulator and the Debug Mac app what happens, and make it one of:
   the calendar shows over the list, or the list closes and the calendar shows on the row beneath. Never nothing.

## What you may not change

- What a swipe or a menu does on an ordinary task's row; the rule that a swipe's Delete always asks and a menu's
  follows the setting (George's to reverse, not yours); `TaskActions`; anything under `Services/`.
- `HITList/Views/TaskListView.swift` beyond the lines that attach swipes and menus to a switch's row (brief 193 is
  mending that file's speed: name your lines in the report).

## Ownership

`HITList/Views/Upcoming/TaskRescheduling.swift`, `HITList/Views/TaskRow.swift`, the shared rows' file, the swipe
modifier's file, `HITList/Views/Popouts/Pickers/PickerPresenter.swift` and `PickerPlacement.swift` (only to share
the fitting), their tests and UI classes. Nothing in `dev/`, `CHANGELOG.md`, `WhatsNew.swift`.

## Done

- Failing tests first; green: core, Mac and iPhone suites; `RowSwipeUITests`, `CardInsetsUITests`, the pickers' UI
  classes, the Flipboard's, `FirstRunUITests` and `ScreenPillUITests` to their last test.
- Pictures in `round-39/196/` in the notes folder, dark: the row's calendar at the largest text size, in landscape, on
  the Duo's outer display, on an iPad simulator and the Mac; a switch's row swiped and its menu open.
- Your report: what a person will see, in words George could paste into release notes; each choice of yours he might
  reverse; the table COMMON asks for.
