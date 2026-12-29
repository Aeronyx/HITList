# 229. What is covered is not hovered (round 44)

George's words: `ROUND-44.md`, fifth point: a sidebar row lit under the open quick-add card. The report `hover-through` is the design (its option A) and is taken whole:
`HITHover.swift` with `hitHover`, `HoverGround`, `HoverCovers`, `hoverCovered(by:)`, `hoverWindow()`, `hoverCoversWhileHovered()`.

**Already on the branch**: `HITHover.swift` with `hitHover(perform:)` as a plain `onHover`, listed for the widgets' and the share extension's targets; brief 230 calls it in new
rows. Keep that call as it is (`in:` gets a default).

1. The modifier and the grounds, as designed: only a control that has the mouse reads whether it is covered; raising a cover draws no more than what was lit.
2. The layers: `PopoutHost`'s content, the picker layer (the whole window), the reminder list (only while the mouse is on it), toasts and tips, the calendar event's card, sheets and dialogs
   (one observer per window), and a sheet's own ground (`slateSheet`, `EditorSheet`).
3. The 27 places: `.onHover {` becomes `.hitHover {`, nothing else in them. The toolbar's two are `in: .toolbar`: under a panel the toolbar is not dimmed and works, so it lights.
4. The title's cursor (`HighlightTextView+macOS`) asks what lies over it.
5. The iPad with a pointer gets the same by itself; the iPhone nothing.

Leave help tags alone (whether they show under a cover could not be found out without George's screen): say so in your report. `ReminderList`'s `onContinuousHover` stays, and is the source
test's one exception. The test that greps the sources must run where the sources can be read (the iPhone's run, or GitHub's unsigned one). `MadeUpMouse` gets the move that every
tracking area hears; the old one stays. Prove George's own case with the real sidebar and the real card, seen to fail before.
