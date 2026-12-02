# 193: the Mac's window closes at once, and a store ten times the size stays quick

Read `dev/briefs/COMMON.md` first (the two sections at its top, the Round 33 block, the Round 38 block and record, the
Round 39 block, and the Round 34 record's entry on speed), then `dev/SUPERVISOR.md` section 3's rule on what costs
nothing at rest, `HITList/Support/MacWindowKeeper.swift`, `HITList/HITListApp.swift` (the scene-phase hook),
`HITList/Services/ResponseProbe.swift` (round 34's autopilot: how speed is measured here),
`HITList/Services/CloudSyncMonitor.swift` (`sceneChanged`), `HITList/Views/TaskListView.swift`, `ListCache.swift`,
`SidebarCountsModel.swift`, core's `TaskOrdering.swift`, and `TaskActions.seedSyncLoadIfRequested`.

George, 2026-12-02, the day he imported his Todoist account into 0.9.21 and began to live in it:

> The Mac app lags for a moment on close/when I press the red X.

and, the same day: "I would also like to import all of my completed tasks for bookkeeping's sake" (4,396 of them;
brief 188 builds it). His store went from some sixty tasks to several hundred this morning and will hold about five
thousand after that import. Nobody has measured HITList at that size on anything but an Inbox of 1,500 open tasks.
This brief is two measurements and whatever they ask for.

## Part one: the red X

On the Mac the red button does not close the window: `MacWindowKeeper` puts it away (`orderOut`) so a Dock click
brings it back at once, and SwiftUI then reports the scene as in the background, which runs the scene-phase hook and
whatever else listens. Somewhere between the click and the window leaving the screen the main thread is busy.

1. **Find it by measurement, not by reading.** A Release build (signed, on a side store, iCloud off) with the store
   at three sizes: about what he has now (600 tasks, 30 Groups, 40 labels, a few switches, some repeats and
   reminders), that plus 4,400 completed tasks, and 10,000 tasks. Close the window the way the red button does
   (`performClose` from a probe step is the same road as the click: add a Mac step to the autopilot, or drive the
   button with `scripts/window-drive.sh`), many times, and record how long the main thread is held between the
   click and the window being off screen, and what it is doing (`sample <pid>`, or `xctrace` attached to the
   process: whose frames). Then the same on the tree as it is at the `v0.9.20` tag, which he did not complain of,
   with the same stores: is this new in 0.9.21, or is it the store's size?
2. **His own Mac's log may be read** for HITList's own lines round the times the scene went to the background
   (`/usr/bin/log show --info --last 12h --predicate 'subsystem == "com.trammells.hitlist"'`): what ran, and for how
   long. Never start, stop or touch `/Applications/HITList.app`; never read the app group's folder from a shell.
   With iCloud off your build runs neither sync engine: if the log says the time is spent in something that only
   runs with iCloud on, say so with the lines, and find its cost another way (a hosted test that times that work on
   a store of each size).
3. **Mend the cause.** The window leaves the screen before anything else happens; what must happen when the app goes
   to the background (a save, a flush, the log's line) still happens, after the window is gone or off the main
   thread. Nothing that protects data is dropped or reordered against a save to buy speed. If the cause lies under
   `Services/Sync*` or `Services/SyncEngine/`, do not change it: write the finding and the smallest diff in
   `round-39/193/` in the notes folder and say so at the top of your report; the supervisor decides.
4. The same for **bringing the window back** (a Dock click, ⌘Tab): measure it at the three sizes, mend it if it is
   held.
5. A test holds the mend where a test can (the order of what happens on close; that nothing proportional to the
   store's size runs on the main thread there), and the probe's numbers before and after go in your report.

## Part two: a store of five thousand, most of it completed

6. **A seed for it**: a Debug launch argument beside `-seedSyncLoad` that fills an empty side store with a store
   shaped like his after the import: N open tasks spread over Groups, labels, dates, times, repeats and reminders,
   and M completed tasks with completion moments spread over eight years, some in each Group, some in none (say
   `-seedGrownStore 600,4400`). Side stores only, once, as the others are. A Release build can then open a store a
   Debug build seeded.
7. **Measure on the Mac and on an iPhone 16 simulator, Release, at the three sizes** (and say plainly that a
   simulator is faster than his phone; the supervisor runs the same probe on his iPhone at the end, so the
   autopilot's steps and its output file must work on a device): launch to the first list drawn; each tab or sidebar
   row opened (Inbox, Today, Upcoming in both layouts, Browse, a Group, a label, a saved filter, the Flipboard);
   **the Completed list** opened and scrolled to its end; **Show completed switched on** in the Inbox and in a
   Group; a search typed letter by letter in Browse; quick add saved; a task completed and undone; the sidebar's
   counts; the widgets' snapshot written; the daily backup written; Spotlight's index kept; memory at rest. For the
   own sync engine, which your builds do not run: time, in a hosted test on a store of each size, the work it does
   when the app comes forward and when a change is saved (read what `cameForward` and a save reach), and report the
   numbers; change nothing there.
8. **Mend what the numbers ask for, largest first**, where the fault is ours and the mend is plain: a list that
   fetches every completed task to show the first screenful, a sort that reads the store at every comparison (see
   how `TaskOrdering.sorted` reads each task's place once), a count that walks every task on every change, work on
   the main thread that could wait. The round-34 record says what was tried and taken back (keeping visited tabs
   alive): do not try it again. A list must show the same rows in the same order as before your change: a test
   compares the two on random stores.
9. **Say what you did not mend and what it costs**, as a table George can read: with 4,400 completed tasks in the
   store, each thing in item 7, before the import and after, on the Mac and on the simulator. The supervisor tells
   him from that table whether to import them. One thing to settle in words: with **Show completed** on, a list
   shows every completed task it ever held, so after the import the Inbox would hold thousands of struck-through
   rows. Measure it, say what a person sees, and propose in one paragraph what Show completed should show (do not
   change what it shows: that is George's to decide).

## What you may not change

- `Services/Sync*`, `Services/SyncEngine/`, core's `Sync/` (measure; write diffs in the notes folder).
- What any list shows or the order it shows it in (brief 194 changes the order in core: `TaskOrdering.swift`,
  `GroupedOrdering.swift` and `FilterQuery.swift`'s sort are its files; if a mend of yours belongs there, write the
  diff in the notes folder and say so).
- `HITList/Services/Import/**` and `HITList/Views/Import/**` (brief 188's), the companions, the intents.
- The models and the schema (no new field, no index that changes the store's shape).

## Ownership

`HITList/Support/MacWindowKeeper.swift`; the scene-phase hook in `HITList/HITListApp.swift`;
`HITList/Services/ResponseProbe.swift` and the autopilot's hooks; the seeding function beside `seedSyncLoad` in
`TaskActions.swift` (that function only); and, for item 8, the app-side list code the measurement names
(`HITList/Views/TaskListView.swift`, `ListCache.swift`, `SidebarCountsModel.swift`, `Views/Search/**`,
`Views/Inbox/InboxView.swift`, the snapshot and backup writers) outside what the other briefs own. Before the first
edit of a file not named here, check the Round 39 block's list of owners. Tests of your own. Nothing in `dev/`,
`CHANGELOG.md`, `WhatsNew.swift`.

## Done

- Failing tests first where there is logic; green: core, Mac and iPhone suites; the UI classes that open the lists
  you touched, and `FirstRunUITests`, to their last test.
- The numbers: the red X before and after at three sizes, on 0.9.20's tree and on yours; the table of item 9.
  Method beside each (how many runs, the median and the worst).
- The Mac at rest after your change: 0.0% CPU between a companion's moves; no timer armed with nothing pending.
- Pictures in `round-39/193/` in the notes folder: the Completed list on the grown store on an iPhone 16 simulator
  and on the Mac; the Inbox with Show completed on.
- Your report: the cause of the lag in two sentences and how you know; what changed, in words George could paste
  into release notes; the table; what you did not mend; the paragraph on Show completed; each choice of yours he
  might reverse; the table COMMON asks for.
