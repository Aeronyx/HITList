# 232. Descriptions: the editor (round 44)

George's words: `ROUND-44.md`, the point on "Descriptions": "should function as full mini-text editors with bolding, bullet points, underlines, smart spacing, etc. I just tried to press
return/enter to start a newline on macOS and all it did was highlight the whole box." The report `descriptions` is the design; you build its sections 2, 3 and 4. Brief 231 writes the rules behind
`HITListCore/Sources/HITListCore/Notes/` at the same time: call them by the names that stand there (empty for now). When its commits are on the branch your prompt names, merge it and prove the whole.

1. **`NotesField`** (`Views/Popouts/NotesField/`): a native text view on each platform that shows words, never marks: bold, italic, underline, strikethrough, code, links, bullets and numbers with hanging
   indents, five levels. **Return makes a line**, on the Mac too; ⌘Return confirms the card, Esc closes it as before. Lists go on by themselves, end on an empty item, Tab and Shift-Tab change the
   level. It grows to 12 lines (quick add 5), then scrolls inside. The caret goes under the finger or the mouse; nothing jumps when the keyboard or the focus changes.
2. **Undo first**: prove on a simulator that UIKit's own typing and our edits undo and redo each state exactly, before anything is built on it. If not: whole states, as the report says.
3. **The formatting buttons** stand at the start of the card's last line (`footLeading` in quick add, the footer of the editor and of a shared task's): B, I, U · bullets, numbers · outdent, indent,
   only while the description has the keyboard, so nothing moves. In quick add on the Mac and iPad that line exists while the description is open (`QuickAddPopout.foot`). HITList's own look, 36 × 44 pt on the
   iPhone, 28 on the Mac, on = accent on accent at 18%.
4. **Shortcuts**: ⌘B ⌘I ⌘U, ⇧⌘X, ⇧⌘7, ⇧⌘8, in the table of Settings too; the iPhone's edit menu has the four styles.
5. **Paste**: styled text keeps bold, italic, underline, links and lists; Markdown is read; ⌥⇧⌘V the letters alone. Never HTML's importer.
6. **The hosts**: `TaskPopout`, `SharedTaskPopout`, `QuickAddPopout`. A description nobody typed in is never written back; another device's edit, a save in the background, Discard, and the limit of 100,000
   characters behave as before.
7. **Links** open by a click or tap while the field is not being written in.

Reuse what the title's views learned (`TextAgreement`, focus reports, `CaretTaps`): copy the pattern, do not change the title's classes. VoiceOver reads the words and the markers. Pictures: the
Mac's editor and quick add, an iPhone 16, the smallest iPhone and an iPad, with a description that has everything in it, resting and being written in.
