# Round 40: 0.9.23 (2026-12-03)

## What George asked

2026-12-03, about 11:30, after `scripts/release.sh --version 0.9.22 --quick` stopped at its preflight on the Mac he
had updated that morning to macOS 27.2.1 (`HighlightFieldTests.testThePointerIsTheHandAcrossEveryBoxAndTheIBeamElsewhere`
and `MacScreenPillTests.testThePillIsTheSameOnEveryScreen`; nothing was built or uploaded):

> I'll tell you how bringing over my completed tasks goes once we fix this release. Completed tasks should only be
> visible when sought out by the user; I largely only use completed tasks to search for prior information. I rarely
> even open the Completed tasks page in Todoist, I just search for information in a completed task/description using
> the search bar and a max of 2-3 completed tasks will appear directly below the search bar (one of which is always
> what I'm looking for) and if not there's a button to head to the full Completed tasks page to perform a more
> rigorous search if needed.

His answers to the five questions 0.9.22's hand-over left open:

> - No unlocks needed for Siri.
> - Makes sense. No need to remind every time if it's left overdue.
> - Reminders/Notifications should be on by default if accepted, but normal tasks should not trigger reminders, only
>   tasks with actual "!" reminders attached.
> - Yes, always ask/confirm before outright deleting a task.
> - Yes, an small undo popup/button for task moves/completions would be good.

> I'm also now wondering if we should simply force migration to the new sync engine. I want to make it as easy as
> possible for my friends, and I'd prefer not to have them break anything while migrating. Is it easier for me to
> walk them through it or just to force a migration after they update?
>
> Please prepare build 0.9.23 with small fixes and changes based on my feedback and the testing feedback. No need to
> run advanced full testing suites again unless they're directly related to these changes.

His friends are all on iOS and macOS 26 or 27, mostly 27.

## The release's failure, mended by the supervisor before the briefs

Both tests failed because of macOS 27, which this Mac had never run. One was the app's fault.

- **The toolbar's pill and "+" sat 4 pt nearer the window's edge on some visits to a screen than on others.** The
  toolbar's last item pads its trailing side to stand 8 pt from the edge (`TrailingEdgeInset`: 0 on macOS 26, 4 on
  27.2.1). The padding came from a measurement at the item's own layout; on 27 the toolbar places the item after
  that. Read through Accessibility in a running Debug app: 5 of 19 visits wrong before, none of 28 after. The reader
  now measures again whenever a view above it moves (`EdgeReader`, `ToolbarPill.swift`).
- `MacScreenPillTests` expected every item to be as wide as its content, true of the last item only on 26: it now
  says where the pill and the "+" are drawn and that the last of them is 8 pt from the edge.
- `HighlightFieldTests`: macOS 27 leaves a view's tracking areas until its window is next displayed, and the test's
  window is off every screen. The test asks for them as AppKit does.

## The briefs

| Brief | What | Why |
|---|---|---|
| 212 | Search shows at most three completed tasks and a row to the rest; Completed has a search field | his words on completed tasks, the day before he imports five thousand |
| 213 | Delete always asks, once; the setting goes; a move from a row shows a toast with Undo | his fourth and fifth answers |
| 214 | Only a task's own reminder notifies; reminders are on once the person says yes; "Tasks with a time" is a switch, off for everyone new | his third answer |
| 215 | "every third day", "a week from Friday", "21 days from today" | the three wrong readings 0.9.22 left |

Nothing to build for his first two answers: Siri asks for no unlock (the patch that asked is dropped), and a
repeating task reminds for the occurrence it is on.

## Decided by the supervisor, his to reverse

- **Search lists the open matches first, then the three completed ones.** His words put them "directly below the
  search bar"; with open tasks first they are, whenever few open tasks match, and a task app's search is for open
  tasks first. One line to turn round.
- **Friends who already get a notification for every task with a time keep it**: "Tasks with a time" starts on where
  notifications were on, off everywhere else. A reminder that silently stops is worse than one switch for George to
  turn off.
- **The Inbox review's Delete and a checklist line's delete stay as they are** (the first has its own Undo).
- **Not in this build**: the editor's title losing keys at a machine's typing speed on a real iPhone (it needs his
  phone to prove a mend); ⌘Q with a card open on the Mac; the sync's whole comparison per inserting save.
