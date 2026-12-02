# 198: the app can prove it owns its backups and reminders, and a backup never follows the wrong account

Read `dev/briefs/COMMON.md` first (the two sections at its top, the Round 33 block, the Round 38 block and record, the
Round 39 block), then the review that found these, in the notes folder
(`round-39/reviews-1.0/device-state.md`: read it whole, it has the lines, a table of every kind of process, and the
evidence from the real app's log), `git show 4af24e84` and `git show 3296c25d`, and whole:
`HITList/Models/ModelContainerFactory.swift`, `HITList/Services/LocalBackup.swift`, `HITList/Services/AccountSwitch*.swift`,
`HITList/Services/NotificationScheduler.swift` (`bootstrap`, `reschedule`, `clearForAccountChange`).

Round 38 added `ModelContainerFactory.ownsDeviceState`: a process that hosts tests owns none of the device's
reminders, badge or backups. It shipped unreviewed in 0.9.21, which George now uses as his real task system. A review
a day later found it right in every real process, and found what is missing around it. If any of this is wrong in
the direction of "the real app no longer does it", a person has no daily backup and nothing on screen says so: this
brief is small and every line of it is about a person's only copy of their tasks.

## What to mend

1. **The real-app direction is proved** (review 1). `ownsDeviceState` becomes a pure function of the store being the
   main one and the process's environment, with the property reading the real values, and three tests (the main
   store and an empty environment owns; the main store with the test variable does not; a side store does not).
   And every launch that owns the device's state says so once, positively, in the app's log (the launch line or a
   notice beside it), so a missing line in a person's sync log is evidence. No task title, no path that names a
   person.
2. **A backup being written at the moment the iCloud account changes never lands in the new account's folder**
   (review 2, a race older than round 38): `runIfDue` writes on a detached task, `setAside` runs on the main actor;
   a write in flight can arrive after the move and mark the day done. Close it the smallest way the review names (a
   generation the write captures and checks on completion) or a better one you can prove; a write that finds the
   account changed under it must not record success, must leave no file of the old account's tasks in the new
   account's folder, and must say what it did in the log. A test drives the two in the bad order with a write you
   can hold open.
3. **A file `setAside` could not move is counted and said** (review 3): a name already taken in the set-aside folder
   leaves the file where it is, by design; it is in no count and no log line today. Count it and log it at error
   level. Nothing is renamed, overwritten or deleted.
4. **The log says what happened, not what a test pretended** (review 5): `clearForAccountChange` writes "Account
   changed: … cleared" even when handed a test's own centre, so a test run writes the very line the guard exists to
   prevent into the app's log. Say "(a test's centre)" or do not log there; the real centre's line stays as it is.
5. **Comments that now contradict the code** (review 4) in `LocalBackup.swift` and `NotificationScheduler.swift`. The
   one in `HITList/Services/Import/TodoistImportBackup.swift` is in brief 188's folder this round: write it as a
   diff in your report.

## What you may not change

- What a real app does and when: the daily backup, the backup before a move or an import, the reminder plan, the
  badge, the set-aside at an account change are exactly as in 0.9.21 except for the race of item 2. A test compares
  nothing less than that: for each duty, a real-app configuration still does it.
- `Services/Sync*`, `Services/SyncEngine/`, the models, `HITList/Services/Import/**` (brief 188's).
- The speed of the backup writer (brief 193 measures the backup on a store of 5,000 and may mend how it is written:
  keep your change to `LocalBackup.swift` to the race, the count and the comments, and name your lines).
- Never call `LocalBackup.run`, `NotificationScheduler.reschedule` or a real documents folder from a hosted test: the
  Round 38 record says how tests pass their own folders and centres.

## Ownership

`HITList/Models/ModelContainerFactory.swift` (`ownsDeviceState` only), `HITList/Services/LocalBackup.swift`,
`AccountSwitch*.swift`, the two log lines in `NotificationScheduler.swift`, and their tests. Nothing in `dev/`,
`CHANGELOG.md`, `WhatsNew.swift`.

## Done

- Failing tests first; green: core, Mac and iPhone suites.
- Your report: anything that could lose, hide or misplace a backup at the top; what changed per commit; item 5's
  diff; the log lines' exact words; each choice of yours George might reverse; the table COMMON asks for. A reviewer
  whose only job is to lose a backup will read it.
