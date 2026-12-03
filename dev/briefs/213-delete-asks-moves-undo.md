# 213: Delete always asks, and a move from a row can be undone

Read `dev/briefs/COMMON.md` first (the two sections at its top, the Round 39 record, the Round 40 block), then
`HITList/Views/Popouts/PopoutController.swift` (`asksBeforeDeleting`, `requestDelete`, `requestSwipeDelete`, lines 229
to 247; `showToast`, `listToast`), `PopoutHost.swift` (the dialog, lines 211 to 218; the toast, 137 to 144 and
`.completionToast` at 877), `HITList/Views/Delight/CompletionToast.swift`, `Views/TaskRow.swift` (`deleteFromMenu`,
`move(to:)`, the swipe buttons), `Views/Upcoming/TaskRescheduling.swift`, `Views/Upcoming/UpcomingView.swift` (`move`,
`drop`), the swipe and toast lines of `Views/TaskListView.swift` (653, 729 to 786) and `Views/Inbox/InboxView.swift`,
and `TaskActions.reschedule` (`TaskActions.swift` 367 to 385).

George, 2026-12-03, answering two questions the supervisor put to him:

> Yes, always ask/confirm before outright deleting a task.
>
> Yes, an small undo popup/button for task moves/completions would be good.

The questions were: "On the Mac, Delete in a row's right-click menu deletes at once, with no undo, unless Confirm
before deleting is on. Should it always ask, as the swipe does?" and "Moving a task from its row (a swipe to Tomorrow,
Reschedule, a drop on a day) can't be undone. Do you want an Undo for moves?"

## Part 1: Delete always asks, once

Today `requestDelete` asks only when the setting "Confirm before deleting" is on (off by default), and
`requestSwipeDelete` always asks.

1. **Every Delete of a task asks first, with the dialog there is**: a row's menu (the Mac's right-click, the iPhone's
   long press), a shared task's row menu, a Flipboard switch's menu, the task card's "…" menu and the shared card's.
2. **Once.** The card's Delete shows a dialog of its own and then calls `requestDelete`, which today asks a second time
   when the setting is on. After this brief nothing asks twice: list every path with what it asked before and asks now.
3. **The setting goes**: the row "Confirm before deleting" leaves Settings → General on both platforms, and its key
   (`pref.confirmDelete`) is read nowhere. Leave a stored value where it lies. `SettingsTidyTests` and any test that
   pins the row change on purpose.
4. **The dialog says what is true.** "This can't be undone." is true of a task. A Flipboard switch's delete shows a
   toast with Undo: keep the toast, and make that dialog's words true.
5. **Unchanged, and named in your report with what each does**: the swipe (asks, as now); the Inbox review's Delete
   (its own toast, and the delete waits five seconds); deleting a line of a card's checklist.
6. On the Mac the dialog takes Return and Escape as the swipe's does today; say which button is the default.

## Part 2: a move from a row shows a toast with Undo

No move has an undo today. Completions do: `CompletionToast`, "message · Undo", five seconds, ⌘Z on the Mac while it
shows, a swipe dismisses it; beside the "+" on the iPhone (`PopoutController.listToast`), bottom trailing on the Mac
and the iPad.

1. **Every move of a task's date made outside its card shows that toast**: "Moved to Tomorrow · Undo". The day is
   said as the row would say it (Today, Tomorrow, a weekday inside the coming week, otherwise the date; `DueFormatter`).
   The moves: the swipe to Tomorrow; Reschedule's Today, Tomorrow and Next week; Pick Date… and the row's calendar; a
   drop on a day in Upcoming (the list's headers, the Week layout, the board); Upcoming's own swipe and Pick Date.
   A shared task's move (`sharedRows.reschedule`) if the same toast reaches it without new machinery; if not, say so
   and leave it.
2. **Undo puts back exactly what the move changed.** List every stored field `TaskActions.reschedule` writes (the
   date, whether there is a time, and whatever else: a reminder's date, a repeat's anchor), and prove with a test that
   compares every stored field of the task before the move with after the undo, leaving out only the modification
   stamps. A task with a time, a repeating task, a task with a reminder of its own, a task with no date before.
3. **One toast at a time**, as completions are today: a new move or completion replaces the toast that is showing, and
   the earlier action can no longer be undone from a toast. The same task moved twice, then Undo: back to where the
   second move found it.
4. **Undo of a move that no longer applies does nothing and says nothing**: the task was deleted or completed
   meanwhile, or its date was changed again by something else (its card, a sync) after the move.
5. **A Flipboard switch has no move** (brief 196, `TaskRescheduling.movesDate`): no toast. A move that changes nothing
   (Tomorrow on a task already due tomorrow): no toast.
6. **The card's own date controls** (its chips, ⌘← and ⌘→) show no toast: the card shows the date.
7. VoiceOver hears it as it hears the completion toast. ⌘Z on the Mac undoes the move while the toast shows.
8. Completion toasts stay as they are. Search's rows are brief 212's.

## Yours, and not

Yours: `Views/Popouts/PopoutController.swift` and `PopoutHost.swift` (the delete question and the toast),
`Views/Popouts/TaskPopout.swift` (its Delete only), `Views/Delight/CompletionToast.swift`, `Views/TaskRow.swift`,
`Views/Upcoming/TaskRescheduling.swift`, the move, drop and toast lines of `Views/Upcoming/UpcomingView.swift`,
`Views/TaskListView.swift` and `Views/Inbox/InboxView.swift` (212 has the Completed list's query and field in
`TaskListView.swift`: keep to your lines and name them), the delete lines of `Views/Flipboard/FlipboardView.swift` and
of the shared rows and card, `Views/Settings/GeneralSettingsSection.swift` and the two `confirmDelete` lines of
`SettingsPreferences.swift` (214 may add a line to that file), `TaskActions.reschedule` and an inverse beside it.

Not yours: `Views/Search/**` and the search half of `BrowseView.swift` (212), `Services/Notifications/**` and
`RemindersSettingsSection.swift` (214), core's parser (215), the models, `Services/Sync*`.

## Proof

- A failing test first for the row menu's Delete, the double ask, and the move's undo.
- Tests on an in-memory store for item 2's four tasks and items 3 to 5.
- UI tests on an iPhone 16 simulator: long press → Delete asks and Cancel keeps the task; swipe to Tomorrow shows the
  toast and Undo puts the task back under Today; a second move replaces the toast.
- The Mac: hosted tests (the right-click path through `TaskRow.deleteFromMenu`, ⌘Z while the toast shows). No screen
  captures (the Round 40 block says why).
- Pictures on the iPhone 16 simulator: the toast after a swipe to Tomorrow, the delete question from a row's menu,
  Settings → General without the row. Look at each before you report it.
