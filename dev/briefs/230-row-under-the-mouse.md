# 230. A row under the mouse: a handle, two buttons, drag, and sorting by hand (round 44)

George's words: `ROUND-44.md`, second point. The report `row-hover-drag` is the design (its option A, both parts); what is decided here wins.

**Part 1, what George described** (Mac only; no pixel of the iPhone or iPad changes, and no pixel of a Mac row at rest):
1. Under the mouse a row shows six dots at its left, outside the checkbox, and at its top right a pencil (Edit) and a calendar (Reschedule, the row's own calendar). They fade in and out
   (`HITMotion.quick`); nothing moves and no title is cut that was whole. In every list made of rows: Inbox, Today, Groups, labels, filters, Search, Show completed (no handle there).
2. Hover goes through `hitHover` (`HITHover.swift`; brief 229 is writing what is behind it), never `onHover`. One row at a time. A list with the mouse in it is not drawn again, nor
   is any other row; SwiftUI still counts the rows (`PageBuildingTests`).
3. A drag of the row: onto Inbox, Today or a Group in the sidebar it moves the task there, with the toast that has Undo; a Group's or a day's target lights only where the drop would change
   something. Upcoming's cards can go to the sidebar too.
4. **In a sorted list the row flies back, and a toast says why**: "Can't move: this list is sorted by priority" (or "by Group", "by date"), in the app's toast, five seconds. In the Inbox and a
   Group its action is "Sort by hand", which switches; elsewhere "OK".

**Part 2, sorting by hand** ("an ability that other users might want"): `ListSort.manual`, titled "By hand", for the Inbox and a Group's own list (not Today, a label, a filter: their rows
come from everywhere), by `TaskItem.sortOrder`, which every device already syncs and only sub-tasks use. **No model change.** Choosing it moves nothing; a drag writes as few numbers as it can
(`ManualOrder` in core). A Group's own list gets the sort menu for it (Date as now, By hand), kept per Group on the device. On the iPhone and iPad: offer "By hand" there too if a long
press and drag moves a row (`onMove`) beside the row's menu and swipes, proven in a simulator by a screen test; if it does not, leave it to the Mac and say so. VoiceOver: "Move up" and
"Move down" in a list sorted by hand. What Claude is told ("no order of tasks set by hand") becomes true again: a person can sort by hand, Claude can neither read nor set it.

Commit part 1 whole before you begin part 2. `Deduplicator.repairSubtasks` clears a freed sub-task's number. A drag may never complete, delete, or drop a label or a repeat without asking
(a move into Shared Tasks is not taken as a drop). Any probe of your own must not start a real drag session of the system's, nor open a window on the screen for longer than a hosted test
does. Others change these files too: `TaskRow` (231 the description's line, 236 a menu item), `InboxView` and `TaskListView` (228, 233), `SidebarView` (229, 233), `PopoutHost` and `PopoutController`
(228, 229, 237): small changes, one place each.
