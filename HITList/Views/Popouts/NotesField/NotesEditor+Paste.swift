import Foundation
import HITListCore

/// Words that come and go whole: copy, cut, paste, drop (round 44, brief 232).
extension NotesEditor {
    /// The words of `range` with their styles. Over several lines the first keeps its marker, though no selection can begin in one.
    func notes(in range: NSRange) -> NotesText {
        var range = range
        let first = stack.line(at: range.location)
        if range.location == first.words.location, NSMaxRange(range) > NSMaxRange(first.words) {
            range = NSRange(location: first.range.location, length: NSMaxRange(range) - first.range.location)
        }
        let whole = notes.text.utf16.count
        return notes.replacing(NSRange(location: NSMaxRange(range), length: whole - NSMaxRange(range)), with: NotesText())
            .replacing(NSRange(location: 0, length: range.location), with: NotesText())
    }

    // MARK: Smart spacing

    private static let words = CharacterSet.alphanumerics
    private static let closing = CharacterSet(charactersIn: ".,;:!?)”’")

    private func letter(at place: Int) -> Unicode.Scalar? {
        let text = notes.text as NSString
        return place >= 0 && place < text.length ? Unicode.Scalar(text.character(at: place)) : nil
    }

    private func isWord(at place: Int) -> Bool { letter(at: place).map(Self.words.contains) ?? false }

    /// `range` is one word or several, none cut: what a double click chooses.
    func isWholeWords(_ range: NSRange) -> Bool {
        range.length > 0 && isWord(at: range.location) && isWord(at: NSMaxRange(range) - 1)
            && !isWord(at: range.location - 1) && !isWord(at: NSMaxRange(range))
            && NSMaxRange(range) <= NSMaxRange(stack.line(at: range.location).words)
    }

    /// The selection as a cut takes it: whole words go with the space that would be one too many.
    var cutRange: NSRange {
        let range = view?.selection ?? NSRange(location: 0, length: 0)
        guard isWholeWords(range) else { return range }
        let line = stack.line(at: range.location).words
        let after = letter(at: NSMaxRange(range)), endsLine = NSMaxRange(range) == NSMaxRange(line)
        if range.location > line.location, letter(at: range.location - 1) == " ", endsLine || after == " " || after.map(Self.closing.contains) == true {
            return NSRange(location: range.location - 1, length: range.length + 1)
        }
        return range.location == line.location && after == " " ? NSRange(location: range.location, length: range.length + 1) : range
    }

    /// Whole words pasted beside others get the space between them.
    func spaced(_ new: NotesText) -> NotesText {
        guard let selection = view?.selection, !new.text.contains(where: \.isNewline) else { return new }
        var new = new
        if isWord(at: NSMaxRange(selection)) { new.text += " " }
        if isWord(at: selection.location - 1) || letter(at: selection.location - 1).map(Self.closing.contains) == true {
            new = NotesText(text: " ").replacing(NSRange(location: 1, length: 0), with: new)
        }
        return new
    }

    /// What a cut leaves.
    func cut() {
        view?.selection = cutRange
        insert(NotesText())
    }

    // MARK: In and out

    /// Puts `new` in the place of the selection, as one step: lines pasted into an item become items, and the numbers go on.
    func insert(_ new: NotesText, typing next: NotesStyle? = nil) {
        guard let view, !view.isComposing else { return }
        let selection = view.selection
        guard selection.length > 0 || !new.text.isEmpty else { return }
        let end = NSRange(location: selection.location + new.text.utf16.count, length: 0)
        apply(NotesEditing.replacing(selection, with: new, in: notes) ?? NotesEdit(range: selection, replacement: new, selection: end), typing: next)
    }

    /// The words of `range` dragged to `place`: one step, whichever comes first in the text.
    func move(_ range: NSRange, to place: Int, copies: Bool) {
        guard let view, !view.isComposing, range.length > 0, copies || place <= range.location || place >= NSMaxRange(range) else { return }
        let words = notes(in: range)
        func remove() {
            guard !copies else { return }
            view.selection = range
            insert(NotesText())
        }
        func put() {
            view.selection = NSRange(location: place, length: 0)
            insert(words)
        }
        history.undoManager.beginUndoGrouping()
        // The one further on first: what is before it stands where it stood.
        if place <= range.location { remove(); put() } else {
            put()
            let caret = view.selection.location, length = notes.text.utf16.count
            remove()
            view.selection = NSRange(location: copies ? caret : caret + notes.text.utf16.count - length, length: 0)
        }
        history.undoManager.endUndoGrouping()
    }

    /// Puts letters in the place of the selection exactly as they are, in the style of what is typed there.
    func insertLetters(_ letters: String) {
        insert(self.letters(letters.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"), style: typing), typing: typing)
    }
}
