# 247. The reviews 1.0.3 went out without (round 45)

`ROUND-44.md`, "Owed". 1.0.3 is what George and their friends use since yesterday, so a fault here is one they can meet now. Three reviewers, one part each. **Find what loses or changes a person's words, tasks or order; prove it with a failing test; then mend it
yourself with the smallest change** (there is no builder any more). A fault you can't prove goes into the report, not into the code. Style, names and tidiness are not wanted. Stop when two fresh ideas in a row find nothing.

- **247a, the description's editor** (briefs 231 and 232; `Views/Popouts/NotesField/`, core `Notes/`): Undo's whole states; the save on the way to the background, when the card closes, when the app is quit, when the save fails; an edit from another device while one
  writes; a shared task's description; 100,000 letters; dictation, Japanese and other marked text, autocorrection; paste of rich text, tables, images, a file; what an old description of plain text, of Todoist's Markdown or with odd line ends becomes when it is opened and
  closed without a change (**not one byte may change**); bold and lists nested, broken, half deleted; the same description edited by Claude at the same time.
- **247b, sorting by hand and dragging** (brief 230; `HandSort`, `TaskDrag`, `TaskRowTools`, core `ManualOrder`): it writes `sortOrder`, which syncs. Two devices sorting at once, a sort during an import or a sync's arrival, Undo after either, the numbers of 4,000 tasks and after
  1,000 moves, a sub-task freed or nested, a Group deleted under a drag, a drop on a Group, a day or the Inbox that would drop a label, a repeat, a time or a reminder; a task in a filter; Move up and down by VoiceOver.
- **247c, the rest**: what the supervisor mended alone (`PopoutController.update`, `SpeechListener.leave`, `LiveTaskCenter.tidy` and `replaced`, the tip's cover, `PhoneStack.browseStep`); kept places and Today's opening (brief 233); Siri's shapes of iOS 27 (brief 238: a task said to
  Siri twice, a wrong date, a Group that does not exist, a delete); adding and completing in a list (brief 228); the Lock Screen's task and the refresh in the background (brief 236).

Others at work: 241 rebuilds how the Mac's lists scroll, 242 the date menu, 243 the iPhone's bar, 244 moves the description's buttons and mends the cursor. Keep your mends small and in the files of your part.
