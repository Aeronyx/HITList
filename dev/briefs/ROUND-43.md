# Round 43: a failed save on iOS and macOS 26, and the iPhone's bottom bar (2026-12-28, night)

## What George asked

After 1.0.1 was on both their devices, to the question whether to mend what GitHub's macOS 26 had found:

> Yes, please fix it for 1.0.2. Also, on mobile, moving between pages using the bottom bar is quite slow/unreactive; could you try and
> fix that too please? And then please give me one final concise actionable round of instructions to reset/import my current tasks, connect
> Duet, and finally complete my official transfer.

The supervisor did it alone: two faults, each found by measuring, in code that hangs together.

## A failed save (`HITList/Services/TakeBack.swift`)

Before iOS and macOS 27 the first fetch after a save that failed is not of what there is: it still brings what a `rollback()` took back, and a new
row that waits to be saved comes twice. The fetch after it is right. So a task Claude could not add was still there, and reading a Group made
with it ended the app (`ClaudeSavingTests`, GitHub's run of 1.0.1).

This Mac has no 26, so a program of 300 lines (ten kinds of change, a store that refuses writes, each try a process of its own) ran on GitHub's
machine from a temporary branch, half a minute a time: 18 ways of taking a change back, of which those with a fetch after the rollback were
right for all ten, and no other for any. `takeBack()` deletes the new rows by hand, rolls back, and fetches each kind of row once. It
stands in for `rollback()` everywhere on the main context: Claude's tools, the profile, the first filters, merging duplicates, the pass over
the dates, merging rows that share an id. `TakeBackTests` has the ten on the app's own models.

**A temporary branch is the way to ask macOS 26 something**: `probe/…` with a workflow of its own that runs one thing (`on: push: branches:
['probe/**']`), deleted when it has answered. It costs a minute where a run of the whole suite costs forty.

## The bottom bar

The third time George said it (rounds 33 and 34 before). Their list had grown to some five thousand tasks that afternoon.

**What a finger sees**, from films of a Release build on an iPhone 16 simulator with 150 open and 4,800 completed tasks, a mark drawn as
each tap is made (medians of eight taps, two films of each):

| | 1.0.1 | 1.0.2 |
|---|---|---|
| The bar answers | 193 to 200 ms | 0 to 4 ms |
| The page is mostly there | 340 to 355 ms | 232 to 238 ms |
| Everything has settled | 502 to 522 ms | 318 to 323 ms |
| The main thread's work for one switch | 312 to 474 ms | 204 to 214 ms |

What it was, and what was done:

1. **Nothing moved until the page was built.** The island and the page changed together, and building a page holds the main thread for a tenth
   of a second and more. `MobileShell` now has the tab *chosen* (the island's) and the tab *on show*: the island is drawn first, and the
   page is built in the frame after (`NextFrame`; two ticks, as the first can come before the island is drawn). The pill is a UIKit view moved by
   Core Animation (`IslandPill`), so it goes on moving meanwhile. The icons change in the first frame: a SwiftUI animation begun there stood still.
2. **Pages were drawn over and over.** Inbox, Upcoming and the Flipboard held a `Binding` to the task on show. SwiftUI can't tell that a
   binding to something outside a view has not changed, so each step of the page's coming up drew it again with its rows, and the page
   being left once or twice more: Upcoming's 25 rows 92 times, the Flipboard's 8 switches 40 times. They ask `PopoutController` now.
3. **Every row of a list was built, not the dozen on screen.** SwiftUI's own log says of which lists it can't count the rows
   (`-LogForEachSlowPath YES`): with a menu and swipes on a row, a branch or a pop-up beside them on the outside is enough. `TaskRowBox`
   holds those inside, and a list with nothing shared in it is given its rows as tasks (`ListRowsForEach`). For the Mac too.
4. **Work for nobody**: a switch's clock worked out some thirty times a drawing (`FlipSwitchTile.Reading`: once), VoiceOver's sentence for each row
   with VoiceOver off, the sounds loaded before the first page was drawn, the toolbar's environment value never the same twice.

The pages at rest are the same to the pixel (compared on the simulator, all four), but for the anti-aliased edge of the pill (13 of 255 at most).

**Tried and dropped, the second time**: keeping the pages of the other tabs. A page out of the window still draws itself again on every save,
however it is put away (nine ways tried in a small app: out of the window, hidden, in a hidden window, of no size, its layout switched off);
saves took two to three times as long. Do not try it a third time without a way to tell SwiftUI to leave a view be.

`PageBuildingTests` holds 2 and 3: no page may hold a `Binding` to something outside it, and SwiftUI must be able to count the rows of every list.
The probe has a `runs` line now (when the main thread was busy after a step), which says more than `frame` does.

## Decided by the supervisor (George's to reverse)

- The icons of the bar change at once; until 1.0.1 the new one filled on the pill's spring and the old one let go in 0.1 s.
- The new page fades in over 0.16 s, quick at first (0.2 s, slow at both ends, until 1.0.1).

## Left open

- A page's first opening after a launch is slower than the next ones: the system's fonts, symbols and the store's first reading.
- Where there is any shared task, the lists that can show one (Inbox, Today, Upcoming) still build every row: a choice between two kinds of row
  can't be counted. One row view for both kinds would mend it.
- Everything here was measured on a simulator on George's Mac. Not measured: their iPhone, with iCloud at work.

## The review

One reviewer, told to break it, read the whole change and found three things, none that loses anything: a card opened in the two frames between
a tap and its page was closed again (what is open closes with the tap now); a section that lost its only shared row had all its others made anew
(whether rows can be yours alone goes by whether there is any shared task at all); the branch for the bar column lay outside a row's calendar, so a Duo
turned on its side could lose an open one. And two tests that proved less than they said.

## Proof

On the final code (the commit before the merge) unless it says otherwise:

- **The Mac's suite**, in six parts at once: 3,592 tests, 0 failures, 16 skipped, before the review's mends; whole and from the main folder after the
  merge: 3,593 tests, 15 skipped, one failure that passed alone (below).
- **The iPhone's suite** on a simulator: 3,390 tests, 0 failures, 11 skipped, before the review's mends; the classes they touch again after them.
- **macOS 26.7.3 on GitHub**, in the whole suite: the run of the merge, 52246876637 (its first try got no machine and tested nothing).
- **Screen tests** on two iPhone 16, an iPhone 17 and a folded iPhone Duo: rows and their swipes, tabs, shared tasks, the Flipboard and its Switchboards,
  the Week layout, sorting, Show completed, search, insets, the Duo's column: 87 tests, 13 skipped (they are run by hand). Two failed for their own
  sake: `ScreenPillUITests` fixed the layout by a launch argument, which beats what the menu writes, and passed only while the page was drawn
  for nothing (argument taken out, ten of ten since); `UpcomingWeekUITests.testWeekPictures` drags the hours into view and misses now and then,
  on 1.0.1 as well (one of two).
- **The failure**: `PickerTests.testTheMouseTakesARowOnlyOnceItMoves`, with the person at the trackpad. SwiftUI did not hear of the made-up mouse's
  move. Not found again in some hundred runs alone: not with mouse events of others in the queue, nor with the app held up for a second, nor
  under another window, nor with the real mouse lying over the window. The app hears of a real mouse at every point it passes; the test
  moves up to three times now. That a mouse at rest takes no row is as strict as before.
- **Pictures**: the four pages on the iPhone 16 and on the folded Duo, six on the Mac, laid over 1.0.1's: no pixel differs but the pill's edge.
- Four simulators at once were too many for this Mac: tests failed because the app could not start. Two or three.
