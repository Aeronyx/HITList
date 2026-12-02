# 209: the location question waits, and a new device says its tasks are on their way

Read `dev/briefs/COMMON.md` first (the two sections at its top, the Round 33 block, the Round 38 block and record, the
Round 39 block), then the review that found these, in the notes folder (`round-39/reviews-1.0/stranger.md`: items 2,
4, 6 and 7 and "Everything else found"), and the files it names: `HITList/Services/Weather/LaunchLocationQuestion.swift`,
`CompanionWeather.swift`, `HITList/HITListApp.swift` (where the weather starts), the empty states in
`HITList/Views/TaskListView.swift` and `Views/Inbox/InboxZeroView.swift`, `HITList/Services/NotificationScheduler.swift`
(`shouldAskAtFirstReminder`, `performReschedule`).

HITList asks for approximate location two seconds after its first screen, to dress the pixel companion for the
weather, before a new person has typed anything or met the companion. Asked about it, George answered (2026-12-02):
"Location indeed should be asked after the first task or at least after a moment." The app stays an app for his
friends for now (no App Store), so this brief is the handful of first-run faults a friend on a new device meets.

## What to mend

1. **The location question comes after the first task.** On a first launch nothing is asked. The question is put
   once, a moment after the person has added their first task on this device (or on a device that already holds
   tasks: at the first quiet moment after the lists are drawn, never in the first seconds), and never while a card,
   a sheet or a tip is up. Settings → Extras → Weather asks as now. A device that was asked before is not asked
   again. Read what `-askLocationAtLaunch YES` and the Debug rules do today and keep a way for a UI test and the
   supervisor to see the question's moment without the system dialog (the decision is a pure function: test that).
2. **A device that is still receiving its tasks says so** (review 4): while this store has not finished its first
   import (the mirror's first import or the engine's first fetch: find what each already publishes), an empty Today,
   Inbox or Upcoming says "Bringing your tasks from iCloud. This can take a minute." in place of the all-clear, and
   goes back to the ordinary words when the import ends or when iCloud is off or signed out. No timer: it follows
   the state.
3. **A restored phone asks once for notifications** (review 6): settings restored from another device say reminders
   are on while this device was never asked. When reminders are on, the system has not been asked on this device,
   and the app is in front, ask once, at the moment the app would otherwise have asked for a first reminder (never
   at launch). Prove it with the scheduler's fake centre; never the real one.
4. **Empty screens on the iPhone say what to do first** (review 7): while the store holds no task at all, Today's
   empty state has the second line the iPad and Mac already show ("Tap + and type a task, like ‘Call mom tomorrow
   5pm’."); the Inbox does not congratulate a person who has done nothing ("Nothing here yet"); an empty saved
   filter says "No task matches this filter." rather than suggesting a task that would not match it.
5. **Browse does not call the Inbox the "Default Group"** (review 9): "Dated tasks, and tasks with no Group".

## What you may not change

- When the notification question is asked for a person's first own reminder; the reminders' default (George has not
  said whether a timed task should remind by default: write what it would take in your report and leave it).
- `HITList/Services/LocalCacheReset.swift` and the sync status sentences (brief 201), the row swipes and menus (196),
  list speed (193: keep your edits to `TaskListView.swift` and `InboxView.swift` inside the empty states and name
  the lines), `Services/Sync*`, `Services/SyncEngine/`.

## Ownership

`HITList/Services/Weather/LaunchLocationQuestion.swift` and where it is called; the empty states named above;
`HITList/Views/Tabs/BrowseView.swift` (the one subtitle); the one ask in `NotificationScheduler.swift`; their tests.
Nothing in `dev/`, `CHANGELOG.md`, `WhatsNew.swift`.

## Done

- Failing tests first; green: core, Mac and iPhone suites; `FirstRunUITests`, `CompanionsUITests` and the tips'
  classes to their last test (a first run with no question at launch must still show its tips in order).
- Pictures in `round-39/209/` in the notes folder, dark, an iPhone 16 simulator: the first launch with nothing
  asked, the empty Today with its second line, the "Bringing your tasks" state, the Inbox empty.
- Your report: what a person will see, in words George could paste into release notes; each choice of yours he might
  reverse; the table COMMON asks for.
