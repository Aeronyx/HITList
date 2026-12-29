# 228. The "Add task" row, its card, and how a list moves (round 44)

George's words: `ROUND-44.md`, first point. The reader's report `list-add-motion` is the design; what is decided here wins.

**Already on the branch** (the round's groundwork): `QuickAddPopout.Metrics`. On the Mac and the iPad the chips, × and the pill share one line: the card in a list
is to be 87 pt tall and the ⌘N panel 97; the iPhone's docked card 151 (169 until 1.0.2), the board's 127. `foot` is one `AnyLayout`, two lines while the
description is open. Do not restructure it: briefs 232 (the description and `footLeading`), 235 (a sound in `save`) and 237 (the pill, the "+" menu) work in
the same file. Your part of it: the heights, the spacing, `withAnimation` round the two creates in `save()`.

1. **Heights** proven by tests within a point, in the four forms, with a two-line title, an error line, and Discard asking; pictures of each.
2. **Room**: `ListMetrics.addRowRoom` = 80 pt under the last row on the Mac (`safeAreaPadding(.bottom)`; `contentMargins` does nothing on a Mac `List`), on the list itself, by a
   value and never an `if` round the list. Not on Completed. The iPhone and iPad keep theirs.
3. **The card in view**: `InlineCardInView`, an AppKit helper behind the inline card, moves the list by what is missing and no more, after an open, an add, a
   growth of the card or Discard asking; never against the person's own scrolling, nothing at rest. Opening at the foot moves nothing at all (today SwiftUI slides
   the list by up to 11 pt: put it back). Closing ends where the list can stay.
4. **Adding**: the new row slides in (`HITMotion.enter`) on every platform. At the foot of a long list the card stands still and the rows above it rise by one; in a
   short list the card goes down by one row and nothing else moves. Nothing else may scroll.
5. **Completing**, on both platforms and in the three lists: the gap closes while the row fades, in one movement (`CompletionMotion.gap`, 0.22 s, begun 80 ms into the
   fade); tasks checked quickly one after another leave together, once the last one's strike has been seen (at most 1.5 s after the first tap), so nothing moves
   under the finger that is on its way to the next box. One completion alone keeps its 380 ms. One shared helper in place of the three copies of `finishCompletion`.
   Undo, a second tap, Show completed, Reduce Motion and a repeat that rolls on keep working as they do.
6. **The last task completed** leaves an open inline card where it is, with its text.
7. **The completion toast** never lies on the open inline card (`keepsClear`).
8. **Upcoming's board**: a column has room for its card under the Add button (64 pt) and moves only when the card does not fit.

Film or measure frame by frame what moves (the report's scratch programs show how); numbers in your report. The iPhone in a simulator: an add, three quick
completions, one Undo. Files that others change too: `TaskListView`, `InboxView`, `UpcomingView` (233 puts a keeper behind the list, 230 drag and hover on it): keep your
changes small and in one place each.
