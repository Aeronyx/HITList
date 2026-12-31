# 241. The Mac's lists scroll like a Mac app (round 45)

George: "Scrolling around lists on macOS is quite buggy; it stutters when moving upwards and downwards quickly, jumps around at times, causes lag, and makes it easy to scroll too far past
the bottom point where it quickly corrects itself after a second or two of being overextended. It needs extensive work." They have several hundred open tasks and a MacBook with a 120 Hz screen.

**Measure first, then choose.** Build the harness before you change anything, commit it, and put its numbers into your report before and after. On a store of 600 and of 3,000 open tasks of
mixed heights (one and two lines, descriptions, chips), Inbox, Today and a Group, an optimized build (`-O`), fast up and down with made-up trackpad events, momentum included:
- main-thread time per scroll event and per frame (median, 99th percentile, worst), how many rows are built, how many bodies run and why (`xctrace` records without asking: templates
  "SwiftUI", "Time Profiler", "Animation Hitches");
- every movement of the list that no event asked for (a jump);
- the height of the content at the start against the height once every row has been seen, and how far beyond the true end one can scroll and for how long.

**Suspects.** The `List` is an `NSTableView` with automatic row heights: rows not built yet count with a guess, so the content is taller than it is, shrinks once its rows are seen, and moves
what is on the screen. Hover during a scroll: every row that passes under the mouse draws its tools in and out. `ListPlaceKeeper` putting a place right for up to two seconds after opening.
The cost of `TaskRow` itself. The row's room of 80 pt under "Add task".

**What it must be**
1. No frame over 8.3 ms of main-thread work in the 99th percentile on this Mac, none over 25 ms.
2. No movement nobody asked for, in either direction, at any speed.
3. The end is the end: the content's height is right from the start (within one row on 3,000), the rubber band behaves as in Mail or Finder, the scroller's thumb does not change its size.
4. A scroll begun on one page never moves the next one, and a page opens at its place without being seen to move.

**How is yours to decide**: exact row heights handed to the table, a cheaper row, no hover until the list rests, or, if the numbers say that `List` cannot do it, a table of our own
(`NSTableView`, heights computed, rows hosted) for the Mac alone. That last one is allowed and expected if it is what it takes. Whatever you choose, everything the list does today still
works and still has its tests: selection, arrow keys and shortcuts, drag, sorting by hand, hover and its two tools, trackpad swipes, menus, the "Add task" row and its card, completions leaving
together, kept places, "overdue above", VoiceOver, day headers, rows arriving from another device. No pixel of a row at rest changes; the iPhone and iPad are not touched.

Commit in steps that each build and each make a number better. The tests `Rev219TrackpadTests.testAFlickOverTheToastIsWhatItIsWithoutOne` and
`Rev219WholeAppTests.testAScrollWhoseFirstReportSlipsSidewaysIsStillTheLists` fail in one whole run of three and pass alone ("the harness scrolls the list": 1 pt instead of 161): they are yours,
and may well be this same fault. Others at work near you: 244 (`HITHover`, the cursor), 247b (sorting by hand, `TaskDrag`).
