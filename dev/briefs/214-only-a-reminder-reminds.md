# 214: only a task's own reminder notifies, and reminders are on once you say yes

Read `dev/briefs/COMMON.md` first (the two sections at its top, the Round 39 record, the Round 40 block), then
`HITList/Services/Notifications/NotificationScheduler.swift` (`enabledKey`, `requestPermission`,
`askAtFirstReminderIfNeeded` at 92 to 109, `askOnRestoredDeviceIfNeeded`, `whileAsking`, `performReschedule` at 484 to
488), `NotificationPlan.swift` (`make`, `Item.withDefaultOffset`), `HITList/Support/Preferences.swift` (the default
reminder, `pref.defaultReminderOffsetMinutes`), `Views/Settings/RemindersSettingsSection.swift`, and
`HITListTests/NotificationPlanTests.swift`.

George, 2026-12-03, answering "A task with a time does not remind until Reminders is switched on in Settings. Should
timed tasks remind by default?":

> Reminders/Notifications should be on by default if accepted, but normal tasks should not trigger reminders, only
> tasks with actual "!" reminders attached.

## What is there now

`notifications.enabled` is off until someone switches on "Notify at due time" or says yes when the first reminder asks
(`askAtFirstReminderIfNeeded` sets it to what they answered). Once it is on, **every open task with a time** gets a
notification at its time (or the "Default reminder" setting's minutes before it), and a task's own reminder
(`reminderOffsetMinutes`, where 0 is "at the time of the task"; `reminderDate`) gets one too.

## The rule

1. **A task notifies only for a reminder of its own**: `reminderOffsetMinutes` (0 included) or `reminderDate`. A task
   with a time and no reminder of its own does not notify. That is the default for everyone new.
2. **Reminders are on once the person has said yes to notifications.** The first reminder asks, as since 0.9.16; a
   yes is all it takes, with nothing to switch on in Settings. Where the system's permission is already granted and
   the person has never switched reminders off, they are on. A no, or the switch turned off by hand, is kept.
   Nothing is asked at launch (brief 209); every ask still goes through `NotificationScheduler.whileAsking`.
3. **Settings → Reminders says it in two switches.**
   - The switch that is there ("Notify at due time / Only tasks with a time") becomes the page's master switch,
     "Reminders", with words that say what it does now: a task with a reminder notifies you.
   - A second switch under it, off by default: "Tasks with a time", which also reminds at the time of every task that
     has one. "Default reminder" (at due time, 5 to 60 minutes before) applies to those tasks, sits under that switch
     and is only offered while it is on. A task's own reminder wins over the default, as today.
   Word both in the page's voice, with the footers true. The Mac's page and the iPhone's read the same.
4. **Nobody who already gets a notification for a timed task loses it by updating.** On a device where
   `notifications.enabled` is on when 0.9.23 first runs, "Tasks with a time" starts **on**, once (a key of its own
   says the carry-over ran); everywhere else it starts off. George will switch his own off. Prove each earlier state:
   on by the Settings switch; on by a yes to the first reminder; off by hand; never chosen with the system's
   permission granted; never chosen with it not yet asked; denied.
5. **The first launch on 0.9.23 leaves no stale request**: with "Tasks with a time" off, a pending request for a
   timed task with no reminder of its own is gone after the first reschedule. Say how you know (the plan is rebuilt
   whole, or what removes it).
6. **A Flipboard switch with a time** is a task with a time: say what it notifies today and make it follow the same
   two switches. `testAnUntimedSwitchNeverReminds` stays true.
7. **The morning summary and the badge are untouched**, and so is what a notification's buttons do.
8. **Words a person reads elsewhere** that say a timed task reminds you (the Quick Add guide's lines on reminders,
   `Views/Help/QuickAddGuide.swift`; a tip; the "If reminders don't arrive" row) say the new rule. Name each line you
   changed. The What's New line is the supervisor's.

## Yours, and not

Yours: `HITList/Services/Notifications/**`, `Views/Settings/RemindersSettingsSection.swift`, the reminder keys in
`Support/Preferences.swift` (and one line in `Views/Settings/SettingsPreferences.swift` if a key belongs there: 213
removes two other lines of that file), the reminder lines of `Views/Help/QuickAddGuide.swift` (215 may change one
example of a date there: keep to the reminder lines), `NotificationPlanTests`, `ReminderDateTests`, the reminder
tests of `SettingsTests` and `AppGroupTests`.

Not yours: the models (nothing stored on a task changes), core's parser, `TaskRow.swift`, the popouts, search.

## Proof

- A failing test first: a timed task with no reminder of its own gets no request with reminders on.
- The plan, tested for: timed with no reminder, second switch off and on (with a default of 0 and of 15); a task's own
  offset with the second switch off; a `reminderDate`; the master off; a completed task; item 4's six earlier states;
  item 5; item 6.
- A hosted test owns none of the device's state (`ModelContainerFactory.ownsDeviceState`): the fakes that are there,
  never the real notification centre, and never a permission question on this Mac or a simulator you did not make.
- Pictures on the iPhone 16 simulator: Settings → Reminders with the second switch off and on. Look at each before
  you report it. The Mac's page by a hosted test of its rows, no screen captures (the Round 40 block says why).
