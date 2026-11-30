# 181: one banner once, and no reminder for a switch that is not due

Read `dev/briefs/COMMON.md` first (the two sections at its top, the Round 33 block, the Round 37 block, the Round 36
record), then `dev/briefs/ROUND-36.md`, and the review you are answering: `round-37/review/notifications.md` in the
notes folder. It found two faults, both in rules round 36 added, and everything else it walked held (tasks stored by
0.9.17 keep their meaning; no question is asked from the background; identifiers match on both platforms). Mend the
two and leave the rest as it is.

## What must be true

1. **A reminder at the task's own time rings once** (finding 1). Round 36 made a reminder moment that falls on the
   due-time reminder's moment go out as that one request ("Call mom 5pm !5pm", "Standup every weekday at 9am !9am",
   Later on the hour of a timed task). The dropped moment's own ledger key is never recorded. At the first plan made
   after the due time (the app comes forward, an import, any save) the due candidate is spent and gone, so the
   moment is no longer "the same as the due one", passes the late rule as a reminder set before its time and missed
   by less than the grace, and rings: a second banner, ten minutes after the first, on each device. Afterwards: a
   moment the due request stood in for is known to have gone out. The same on the arrival path (`onArrival`'s
   `normalKeys`): a late capture whose offset moment and clock moment are the same minute rings once.
   The test that would have caught it plans twice: an hour before, then ten minutes after with the first plan's
   ledger keys, and expects nothing. Write it first, for each of the three typed forms above and for the arrival.
2. **A switch flipped while overdue keeps no reminder for today** (finding 2). The rule that a repeating task's own
   reminder is kept "when it is still to come on or after the next occurrence's day" is decided inside
   `TaskActions.toggleCompletion`, from the date the roll-over gives; a charged flip then moves the date on to
   `dueAfterFlip` (`FlipboardRules.apply`). A daily switch due Monday, flipped on Wednesday morning with "!8pm" typed
   that day: the roll-over lands on Wednesday, the reminder is kept, the flip moves the switch to Thursday, and at
   8 PM a banner goes out for a switch that is green. Afterwards the rule is asked once, of the date the switch
   really has when the flip is over. Undo puts back what was there (`RollOver`, `Flipboard.RowFlip`): hold that.

## What you may not change

- What 0.9.18 decided and its tests pin: an explicit 0 is "at the time of the task" and wins over Settings → Default
  reminder; a late capture's reminder goes off on arrival, once; completing a repeating task keeps a reminder still to
  come on or after the next occurrence's day; a clock reminder on a repeating task is one moment and is not moved to
  each occurrence (left open in `ROUND-36.md`, and not this brief).
- Nothing asks for notifications from the background or on a launch nobody is looking at.
- The identifiers (`<uuid>`, `<uuid>.reminder`) and the ledger's form: a device that updates from 0.9.19 with requests
  pending must not ring twice or lose one. Say in your report what the first plan after the update does with a ledger
  0.9.19 wrote.

## Ownership

`HITList/Services/NotificationScheduler.swift`, `HITList/Services/Notifications/**`, `HITList/Services/TaskActions.swift`
(the roll-over's reminder rule only), `HITList/Views/Flipboard/FlipboardRules.swift` (`apply` and what it calls), and
the tests `NotificationPlanTests`, `ReminderDateTests`, `FlipboardTests`. Nothing else under `Views/Flipboard/` (brief
182 is there), nothing in the parser (180), nothing in `dev/`, `CHANGELOG.md` or `WhatsNew.swift`.

## Done

- The failing tests first (item 1's two-pass plans, item 2's flip), then green: core, Mac and iPhone suites.
- For item 1, the sequence walked with real times in your report: what is pending in the system's centre, what the
  ledger holds, after each pass.
- Your report: the two items, each with its failing-first test; the update from 0.9.19's ledger; every change a
  person will notice, one line each; and the table COMMON asks for, for **every** rule in `NotificationPlan.make`
  round 36 added or changed, not only the two here ("would a test fail today if this rule were broken?").
