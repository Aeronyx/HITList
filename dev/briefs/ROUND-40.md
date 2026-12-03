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

## How it went

Four Opus builders in worktrees, started together; each reviewed by one Opus reviewer told to break it, in a
worktree of its own, resumed with the diff alone after every fix until it said ship. A reviewer's failing tests went
to the builder by commit and came back passing unweakened. Merged as reviewed, in the order they finished: 215, 214,
213, 212. The generated project file was the only conflict.

| Brief | Readings | What the reviewer found, and what was done |
|---|---|---|
| 215 phrases | 3 | First: an ordinal count before "of" or "in" is a place ("every second week of the month"); "a day from Friday off", "for 10 days from Monday", "PTO 3 days from Monday" are how long, not how far; the digit path lacked brief 195's guards. Ruled: days from a weekday stay words, weeks and months are read; "for" before and "off" after refuse; a refusal reads as 0.9.21. Second: four guards too wide ("every third day in the morning", "Table for 2 a week from Friday", "!1d" before a span, "starting in March"). Third: ship. An ordinal in digits before "day" keeps Todoist's meaning (its help page: "every 15th day" is an absolute date), so the importer is untouched. |
| 214 reminders | 4 | First: a repeat's own "!9am" rang once and never again; the card showed a chip chosen that set nothing; switching "Tasks with a time" on rang a rung moment; a timed switch never asked the first-reminder question; four untrue sentences. Second: the fix for the first (carry the moment over at completion) made "In 1 hour" on a repeat a daily reminder for good; Undo did not restore the offset. Ruled: the conversion happens at save, where the parser says a clock was typed (`RepeatClockReminder`). Third: a clock already past today was still saved as a moment. Fourth: ship. |
| 213 Delete and Undo | 3 | First: Undo of "No date" on a shared task lost its time; ⌘Z in a text field undid the move; the toast ate a swipe on the row it covers; the calendar's notice drew over it. The supervisor ruled an Undo-only pill with touches passing through. Second: ship, with pictures of what that ruling meant (a tap on the words opened the card beneath). The ruling was reversed: George's rule is that the toast is entirely clickable. Third: ship. |
| 212 search and Completed | 3 | The supervisor first sent the builder back for wrapping every list in a container, asking for an if/else. First reading: that if/else threw away the list's state on the Mac and iPad, where one view is reused (a completion's toast lost on the way to Completed); stale words handed to Completed; Undo of a reopened repeat left its checklist unticked; a thousand pasted words broke the query. Second: one tap on the row pushed Completed twice (a link inside a selectable list). Third: ship, with two small findings the supervisor mended after the merge (a second quick tap could still open Completed twice; words handed to a Completed that never opened were left for the next one). |

Decided along the way, beyond "Decided by the supervisor" above: a timed Flipboard switch reminds at its time
whatever "Tasks with a time" says (its card cannot set a reminder); a clock reminder typed on a timed repeat is stored
as an offset; search's word list is each word once, at most 32; Completed's large title collapses and its field
stays pinned.

## Proof on the merged tree

On master at `f96e240b` (all four briefs merged, and the supervisor's two small mends to search's hand-off), on
macOS 27.2.1 with Xcode 27.2, 2026-12-03 from 16:28 to 17:54:

| What | Result |
|---|---|
| `scripts/test.sh core macos ios`, as the release's preflight runs the first two | core 1,530 tests (4 skipped), the Mac 3,094 (7 skipped), the iPhone simulator 2,948 (5 skipped): no failure |
| The UI classes the round touched, on an iPhone 16 simulator: `RowSwipeUITests`, `SearchCompletedUITests`, `CompletedScrollUITests`, `Review212HandoffUITests`, `Review212SecondUITests`, `Rev213ToastUITests`, `ScreenPillUITests`, `CardInsetsUITests`, `ScreenInsetsUITests`, `SettingsTidyUITests`, `EditorReminderPhraseUITests`, and the Flipboard's opt-in test | 54 tests, 5 skipped by design, none failed |
| The toolbar's mend, read through Accessibility in a running Debug app on macOS 27.2.1 | 28 visits to five screens, every one in place (5 of 19 were not, before) |
| Each brief's own proof | in its builder's and reviewer's reports: the reviewers' corpora for 215 (919 titles at twelve moments, old beside new), the pixel comparison of Today and a Group against the tree before the round for 212, every stored field before a move and after its Undo for 213, the six earlier states of the carry-over for 214 |

Not run, on his word ("no need to run advanced full testing suites again unless they're directly related to these
changes"): the whole UI suite (262 tests on 0.9.22's tree the night before), anything on his iPhone, an archive and
export (proved on 0.9.22's tree; nothing in targets, signing or entitlements changed since). **No model and no
record changed since 0.9.21**: no schema to deploy.

## Left open

- **Nothing of this round ran on his iPhone**, and no picture was taken of the Mac app (macOS 27's screen-capture
  question is his to answer). The whole Mac app has never been photographed on macOS 27.
- **A toast covers the row beside the "+" for five seconds**: a swipe that starts on it puts it away and the next
  swipe moves the row. A toast that takes a tap anywhere and lets a swipe through needs UIKit's gesture machinery
  (a tap recognizer the list's recognizers wait on): a brief of its own.
- **A clock reminder stored on a repeating task before 0.9.23** (his Todoist import may hold some) rings once more
  and is cleared; with "Tasks with a time" off nothing takes its place. A one-time rewrite of stored tasks was not
  done: two reviewers, as for any stored-data rewrite.
- **Reminders, small**: a "Later today…" pick at exactly a repeat's own minute becomes a daily ring at the task's
  time; an offset saved across a clock-change hour is an hour off on other days; a clock typed beside an existing
  offset in the editor stays a one-off; switching "Tasks with a time" on sends the overdue banner for a timed task
  due in the last hour.
- **Search**: a word that is a filter's own ("today", "may", "p1", "#Work") is a filter, as on master, so search
  cannot find it as text in old tasks (Completed's field can); words after the 32nd are dropped silently; the
  decomposed-Hangul difference between the store and memory; rows blur in the bar's glass above Completed's field.
- **The parser**: "a week from Friday" typed on a Friday is the Friday after next; a mark on the unit lets a place
  through ("every second week. In March"); digit pairs read the second number; live typing shows a repeat before the
  word that refuses it; "in a week from today", number words past brief 195's, and typed "for 10 days from today"
  against said "for ten days from today" are 0.9.21's own readings.
- **At XXXL (below the accessibility sizes) a long completion toast loses its title**, as on 0.9.21.
- Everything `ROUND-39.md` left open, except the three phrases: the friends' move's rehearsal, the sync told
  "everything" by every inserting save, the Mac's ⌘Q with a card open, the editor's title at a machine's speed.
- The reviewers' last tests that pin something left on purpose are on their branches and were not merged; the
  branches were deleted at clean-up after their commits were noted in the notes folder.

## Lessons

In `dev/SUPERVISOR.md` section 4, "Lessons from round 40": an operating system update is a release event; a test that
fails on a new system may be telling the truth about the app; read the running app through Accessibility when
captures are not to be had; check a ruling against George's recorded decisions and against how the code holds its
state before sending it; the same reviewer resumed with the diff alone converges; count the week before a wave and
after it.
