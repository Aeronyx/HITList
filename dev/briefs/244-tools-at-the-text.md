# 244. The description's tools at the description; the stuck I-beam; @private (round 45)

George: "The description editing/markup tools are great, but oddly placed far below the text box that they relate to." "Sometimes my mouse cursor is an I-beam when it should be an arrow and won't revert." "Give the @private label a different
highlight or some other distinguisher so the user knows it's understood when typed."

**1. The tools.** `NotesFormatBar` stands in the card's last line today. It moves to the description's own box: the box's lower edge, inside its border, on both platforms and in all three cards (quick add, the editor, a shared task). Only while the
description is written in; coming and going it moves nothing outside the box by more than its own height, calmly, and never the line one is typing in. Where the box reaches below the keyboard or the window, the tools stay at the lower edge of
what one can see of it. A thin line between text and tools. All seven buttons without scrolling at an iPhone 16's width; 44 pt to press on a phone, 28 on the Mac. A press on one never ends the writing. The card's last line keeps the pill and is
otherwise as it was before 1.0.3.

**2. The I-beam.** Find out why before you mend. Suspects: a text view that goes away (a card closed by Return, Escape, a click beside it) while the mouse rests on it, so nobody says "arrow" again; a text field or an I-beam rect that still counts under a
card, menu or tip that covers it (brief 229 mended this for hover, not for the cursor); `cursorUpdate`/`mouseMoved` in `HighlightTextView+macOS` and `NotesTextView+macOS` setting the I-beam by hand; `pointerStyle(.horizontalText)` left on when its view is
taken out. The rule to hold, with tests for every card, menu, tip, sheet and page that has text: **the cursor is what stands under the mouse now**, at once when something appears, goes, scrolls or is covered, also when the mouse does not move, and never
an I-beam where one can't type. Best in one place (as `hitHover` is for hover), not one patch for each view.

**3. @private.** Typed in quick add, in the editor's title or with several tasks, the label that hides a task from Claude (`ClaudeAccess`: its name can be another one in Settings, and there is the mode where a label shows instead of hides) looks different
from every other label the moment it is complete: a color of its own with a small lock drawn before it, or the like, in the text and on its chip, with "Hidden from Claude" where there is room (the chip, its tooltip, VoiceOver). Only when it does what it
says: with Claude integration off, or in the mode where the label has no meaning, it is a label like any other. The suggestion list marks it in the same way. A row in a list shows the lock too if it can without a new line.

Also yours: `HoverCoverTests.testAFloatingTipCoversWhatItLiesOnUntilItIsClosed` passes only on a second try in a whole run ("quickAddSyntax is not left over the window"): a real fault or a bad test, mended.

Others near you: 242 (the date's part of `TaskPopout` and `QuickAddPopout`), 247a (loses words in the editor, on purpose), 241 (the Mac's list).
