import Foundation

/// A change to a description that a key or a button asks for: `replacement` takes the place of `range`, and the selection goes to
/// `selection` (UTF-16, in the text as it is afterwards). One step to undo, a list's new numbers included.
public struct NotesEdit: Hashable, Sendable {
    public var range: NSRange
    public var replacement: NotesText
    public var selection: NSRange
    /// The style of what is typed next, where it is not that of the letter before the caret: after a closing `**` plain, not bold.
    public var typing: NotesStyle?

    public init(range: NSRange, replacement: NotesText, selection: NSRange, typing: NotesStyle? = nil) {
        self.range = range
        self.replacement = replacement
        self.selection = selection
        self.typing = typing
    }

    /// The key is used up and nothing changes: Tab on an item that is as deep as it can be. Nothing to undo.
    public var changesNothing: Bool { range.length == 0 && replacement.text.isEmpty }
}

/// A list's kind.
public enum NotesList: Hashable, Sendable { case bullet, number }

/// What the keys and the buttons of a description do, without a text view: each answers with the change to make, or nil for "do what a
/// text view does by itself" (round 44, brief 231 has the rules; the views of brief 232 ask here).
///
/// An edit keeps the lists under it right: the numbers after it go on from it, and no item is more than one level deeper than the one
/// above it. An item takes the items under it along.
public enum NotesEditing {
    // MARK: - Keys

    /// Return: splits a list's item and goes on with the list; on an empty item one level out, and at the first level the marker goes.
    public static func returnKey(in notes: NotesText, selection: NSRange) -> NotesEdit? {
        let text = NotesDraft(notes)
        let (first, last) = text.touched(by: selection)
        guard text.lines[first...last].contains(where: { $0.marker != nil }) else {
            // A blank line between an item and the words right under it can end the list.
            return NotesLineAt.isNestedItemNext(notes, after: selection.upperBound) ? replacing(selection, with: NotesText(text: "\n"), in: notes) : nil
        }
        let line = text.joined(selection)
        if selection.length == 0, line.marker != nil, line.isBlank {
            return text.moved(first...first, outward: true, leavesList: true, selection)
        }
        guard let marker = line.marker else {
            return text.edit(first...last, [line.part(0..<line.offset), line.part(line.offset..<line.units.count)], caret: (1, 0))
        }
        var next = line.part(line.offset..<line.units.count).trimmed()
        next.marker = marker
        next.number = .next
        return text.edit(first...last, [line.part(0..<line.offset), next], caret: (1, 0))
    }

    /// Tab and Shift-Tab (`outward`) on a list's lines: one level in or out, with the items under them. Outside a list nil; where it can
    /// go no further an edit that `changesNothing`.
    public static func tab(in notes: NotesText, selection: NSRange, outward: Bool) -> NotesEdit? {
        let text = NotesDraft(notes)
        let (first, last) = text.lines(of: selection)
        guard text.lines[first...last].contains(where: { $0.marker != nil }) else { return nil }
        return text.moved(first...last, outward: outward, selection)
    }

    /// Backspace at the start of an item's words: one level out, and at the first level the marker goes. With a selection that touches a
    /// list, as `replacing`.
    public static func backspace(in notes: NotesText, selection: NSRange) -> NotesEdit? {
        if selection.length > 0 { return replacing(selection, with: NotesText(), in: notes) }
        guard let line = NotesLineAt(notes, selection.location), line.marker != nil, selection.location <= line.wordsStart else { return nil }
        let text = NotesDraft(notes)
        let index = text.line(at: selection.location)
        return text.moved(index...index, outward: true, leavesList: true, selection)
    }

    /// `content` in the place of `range`: a paste, a cut, a line deleted by any key, as they must be where there is a list. Nil when the text
    /// view does it right by itself: inside one line, or where no list is touched.
    ///
    /// What is left of the last line joins the first without its marker, lines pasted into an item become items, and the numbers go on.
    /// Words that end a list, as on the second of two blank lines in it, move the items under them out that were under one above.
    public static func replacing(_ range: NSRange, with content: NotesText, in notes: NotesText) -> NotesEdit? {
        // Most often a letter or two inside a line.
        if !content.text.utf16.contains(where: { NotesUnit.isLineEnd($0) || $0 == NotesUnit.tab }),
           let line = NotesLineAt(notes, range.location), range.location >= line.wordsStart, range.upperBound <= line.end {
            guard line.marker == nil, beginsSentence(line, range, content),
                  NotesLineAt.isNestedItemNext(notes, after: range.upperBound) else { return nil }
        }
        let text = NotesDraft(notes)
        let (first, last) = text.touched(by: range)
        var pasted = NotesDraft(content).lines
        let isInList = text.lines[first...last].contains { $0.marker != nil } || pasted.contains { $0.marker != nil }
        guard isInList || (NotesLineAt.isNestedItemNext(notes, after: range.upperBound) && !text.isInCode(first)) else { return nil }
        // An item's marker alone goes (⌘⌫ at its words): that is Backspace.
        if content.text.isEmpty, first == last, text.lines[first].marker != nil, range.length > 0, range.upperBound == text.shown.lines[first].words {
            return text.moved(first...first, outward: true, leavesList: true, NSRange(location: range.upperBound, length: 0))
        }

        let line = text.joined(range)
        if line.marker != nil {
            // Copied from a line's end to a line's end, or a file's last line: no item more for that.
            if pasted.count > 1, pasted[pasted.count - 1].isEmpty, line.offset == line.units.count { pasted.removeLast() }
            let isPlain = pasted.allSatisfy { $0.marker == nil }
            let shift = line.marker!.level - (pasted.first { $0.marker != nil }?.marker?.level ?? 0)
            for index in pasted.indices {
                if isPlain, pasted.count > 1, index > 0, !pasted[index].isEmpty || index == pasted.count - 1 {
                    pasted[index] = pasted[index].trimmed()
                    pasted[index].marker = line.marker
                    pasted[index].number = .next
                } else if let level = pasted[index].marker?.level {
                    pasted[index].marker!.level = min(max(level + shift, 0), NotesText.deepestLevel)
                    if pasted[index].marker!.level == line.marker!.level { pasted[index].number = .next }
                }
            }
        }
        var lines = pasted
        lines[0] = line.part(0..<line.offset).joined(with: pasted[0])
        if line.marker == nil, line.offset == 0 {
            lines[0].marker = pasted[0].marker
            lines[0].number = pasted[0].number
        }
        let caret = (lines.count - 1, lines[lines.count - 1].units.count)
        lines[lines.count - 1] = lines[lines.count - 1].joined(with: line.part(line.offset..<line.units.count))
        let edit = text.edit(first...last, lines, caret: caret)
        return isInList || edit.range.upperBound > text.shown.lines[last].range.upperBound ? edit : nil
    }

    /// Whether `line`, which is no item, was none of words and is one with `content` in it: what a list above it may end at. A lone "-" or
    /// "1." may yet become an item.
    private static func beginsSentence(_ line: NotesLineAt, _ range: NSRange, _ content: NotesText) -> Bool {
        func isSentence(_ units: [UInt16]) -> Bool {
            guard let first = units.first, !NotesUnit.isBlank(first) else { return false }
            return marker(typedAs: units) == nil && marker(typedAs: units + [NotesUnit.dot]) == nil
        }
        guard !isSentence(line.units) else { return false }
        var after = line.units
        after.replaceSubrange(range.location - line.start..<range.upperBound - line.start, with: content.text.utf16)
        return isSentence(after)
    }

    /// `character` as it is typed at `selection`: a space after a lone "-", "*" or "1." makes a list, a closing `**`, `*`, `~~` or `` ` `` a
    /// style, the last ")" of `[words](address)` a link. Any other, and one over a selection, as `replacing`.
    ///
    /// The change is one to the text without the character; `afterTyping` makes it one to the text with it.
    public static func typed(_ character: String, in notes: NotesText, selection: NSRange) -> NotesEdit? {
        if selection.length == 0 {
            if let edit = meaning(of: character, in: notes, at: selection) { return edit }
            guard let line = NotesLineAt(notes, selection.location), line.marker == nil else { return nil }
        }
        return replacing(selection, with: NotesText(text: character), in: notes)
    }

    private static func meaning(of character: String, in notes: NotesText, at selection: NSRange) -> NotesEdit? {
        guard character.utf16.count == 1, let unit = character.utf16.first,
              [NotesUnit.space, NotesUnit.star, NotesUnit.tilde, NotesUnit.tick, NotesUnit.closeParenthesis].contains(unit),
              let line = NotesLineAt(notes, selection.location), selection.location >= line.wordsStart else { return nil }
        // Asked before the whole text is taken apart: nearly every space ends a word, not a "-".
        let before = Array(line.units[(line.wordsStart - line.start)..<(selection.location - line.start)])
        if unit == NotesUnit.space {
            guard line.marker == nil, let marker = Self.marker(typedAs: before) else { return nil }
            return startedList(marker, in: NotesDraft(notes), before: before, at: selection.location)
        }
        guard let closed = closedMark(unit, after: before) else { return nil }
        let text = NotesDraft(notes)
        let index = text.line(at: selection.location)
        guard !text.isInCode(index) else { return nil }
        var words = text.lines[index]
        // Marks in code are letters.
        guard (closed.open.lowerBound..<closed.open.upperBound).allSatisfy({ !words.styles[$0].contains(.code) }),
              closed.words.upperBound == before.count || !words.styles[closed.words.upperBound].contains(.code) else { return nil }
        let typing = closed.open.lowerBound > 0 ? words.styles[closed.open.lowerBound - 1] : []
        for i in closed.words {
            words.styles[i].formUnion(closed.style)
            if let link = closed.link { words.links[i] = link }
        }
        words = words.part(0..<closed.open.lowerBound).joined(with: words.part(closed.words))
            .joined(with: words.part(before.count..<words.units.count))
        words.offset = closed.open.lowerBound + closed.words.count
        var edit = text.edit(index...index, [words], caret: (0, words.offset))
        edit.typing = typing
        return edit
    }

    /// `edit`, which `typed` answered with, as a change to the text in which `character` already stands at `selection`. For a text view that
    /// lets the character in first, as a step of its own: Undo then gives back what was typed, and it stays text.
    public static func afterTyping(_ character: String, in notes: NotesText, selection: NSRange, _ edit: NotesEdit) -> NotesEdit {
        let typed = NotesShown(notes.replacing(selection, with: NotesText(text: character)))
        var whole = edit
        whole.range = NSRange(location: 0, length: typed.units.count)
        whole.replacement = notes.applying(edit)
        return NotesDraft.smallest(whole, of: typed)
    }

    // MARK: - Buttons

    /// The lines of the selection become a list of `kind`, or plain lines when they all are one already.
    public static func toggle(_ kind: NotesList, in notes: NotesText, selection: NSRange) -> NotesEdit? {
        let text = NotesDraft(notes)
        let (first, last) = text.lines(of: selection)
        // Blank lines between the lines of a selection stay what they are.
        let chosen = (first...last).filter { first == last || text.lines[$0].marker != nil || !text.lines[$0].isBlank }
        guard !chosen.isEmpty else { return nil }
        if chosen.allSatisfy({ text.lines[$0].marker?.kind == kind }) {
            return text.edit(first...last, (first...last).map { index in
                var line = text.lines[index]
                line.marker = nil
                return line
            }, selection)
        }
        return text.edit(first...last, (first...last).map { index in
            var line = text.lines[index]
            guard chosen.contains(index), line.marker?.kind != kind else { return line }
            if line.marker == nil { line = line.trimmed() }
            line.marker = NotesMarker(level: line.marker?.level ?? 0, number: kind == .number ? 1 : nil)
            line.number = .start
            return line
        }, selection)
    }

    /// The selection gets `style`, or loses it when all of it has it. Nil for an empty selection: the view keeps the style for what is typed next.
    public static func toggle(_ style: NotesStyle, in notes: NotesText, selection: NSRange) -> NotesEdit? {
        guard selection.length > 0 else { return nil }
        let text = NotesDraft(notes)
        let (first, last) = text.lines(of: selection)
        var lines = Array(text.lines[first...last])
        let ranges = (first...last).map { text.words(of: $0, in: selection) }
        var isThere = true, hasLetters = false
        for (line, range) in zip(lines, ranges) {
            for i in range where !NotesUnit.isSpace(line.units[i]) {
                hasLetters = true
                isThere = isThere && line.styles[i].isSuperset(of: style)
            }
        }
        guard hasLetters else { return nil }
        for (index, range) in ranges.enumerated() {
            for i in range { if isThere { lines[index].styles[i].subtract(style) } else { lines[index].styles[i].formUnion(style) } }
        }
        return text.edit(first...last, lines, selection)
    }

    // MARK: - The selection

    /// Where the selection may be: never inside a list line's marker. `from` is where it was, so ← from an item's first letter goes to the end
    /// of the line above, and Shift-→ from a line's end takes in the next item.
    public static func clamped(_ selection: NSRange, in notes: NotesText, from: NSRange?) -> NSRange {
        guard selection.length > 0 else {
            return NSRange(location: clamped(selection.location, in: notes, from: from?.location, isEnd: false), length: 0)
        }
        let start = clamped(selection.location, in: notes, from: from?.location, isEnd: false)
        let end = clamped(selection.upperBound, in: notes, from: from?.upperBound, isEnd: true)
        return NSRange(location: start, length: max(0, end - start))
    }

    private static func clamped(_ location: Int, in notes: NotesText, from: Int?, isEnd: Bool) -> Int {
        guard let line = NotesLineAt(notes, location), line.marker != nil, location < line.wordsStart else { return location }
        guard line.start > 0 else { return line.wordsStart }
        // One step to the left of the words, and one to the right of the line above.
        if from == line.wordsStart, location == line.wordsStart - 1 { return line.start - 1 }
        if from == line.start - 1, location == line.start { return line.wordsStart }
        // A paragraph chosen by three clicks ends where the next begins.
        return isEnd && location == line.start ? line.start - 1 : line.wordsStart
    }

    /// The style of what is typed at `selection` (all of a selection has it).
    public static func style(at selection: NSRange, in notes: NotesText) -> NotesStyle {
        guard selection.length > 0 else {
            guard let line = NotesLineAt(notes, selection.location) else { return [] }
            // As the letter before it; at the start of the words as the first one.
            let at = selection.location > line.wordsStart ? selection.location - 1 : line.wordsStart
            return at < line.end ? notes.spans.first { NSLocationInRange(at, $0.range) }?.style ?? [] : []
        }
        let text = NotesDraft(notes)
        let (first, last) = text.lines(of: selection)
        var style: NotesStyle?
        for index in first...last {
            for i in text.words(of: index, in: selection) where !NotesUnit.isSpace(text.lines[index].units[i]) {
                style = style.map { $0.intersection(text.lines[index].styles[i]) } ?? text.lines[index].styles[i]
            }
        }
        return style ?? []
    }

    /// The kind of list `selection` is in: that of all its lines, blank ones aside.
    public static func list(at selection: NSRange, in notes: NotesText) -> NotesList? {
        guard selection.length > 0 else { return NotesLineAt(notes, selection.location)?.marker?.kind }
        let text = NotesDraft(notes)
        let (first, last) = text.lines(of: selection)
        var kind: NotesList?
        for line in text.lines[first...last] where line.marker != nil || !line.isBlank {
            guard let its = line.marker?.kind, kind == nil || kind == its else { return nil }
            kind = its
        }
        return kind
    }

    // MARK: - Typed marks

    /// The marker of a line that is only "-", "*", "+", "•", "1." or "1)" yet.
    private static func marker(typedAs words: [UInt16]) -> NotesMarker? {
        let blanks = words.prefix(while: NotesUnit.isBlank).count
        guard words.count > blanks, words.count - blanks <= 4 else { return nil }
        let block = NotesBlock(words + [NotesUnit.space], 0..<words.count + 1)
        guard block.isItem, block.words == words.count + 1 else { return nil }
        // Set in by hand it is a level down, if there is one.
        return NotesMarker(level: min((block.column + 2) / 4, NotesText.deepestLevel), number: block.number)
    }

    private static func startedList(_ marker: NotesMarker, in text: NotesDraft, before: [UInt16], at location: Int) -> NotesEdit? {
        let index = text.line(at: location)
        guard !text.isInCode(index) else { return nil }
        var line = text.lines[index].part(before.count..<text.lines[index].units.count).trimmed()
        line.marker = marker
        line.number = .own
        return text.edit(index...index, [line], caret: (0, 0))
    }

    private struct Closed {
        /// The opening marks, and the words between them and the closing ones.
        var open: Range<Int>
        var words: Range<Int>
        var style: NotesStyle = []
        var link: String?
    }

    /// What `unit`, typed after `words`, closes. Stricter than reading: the opening mark stands at the start of a word, so that
    /// "2*milk, 3*bread" stays what was typed.
    private static func closedMark(_ unit: UInt16, after words: [UInt16]) -> Closed? {
        if unit == NotesUnit.closeParenthesis { return closedLink(words) }
        // How many of the closing marks stand there already.
        var end = words.count
        while end > 0, words[end - 1] == unit { end -= 1 }
        let count = words.count - end + 1
        let style: NotesStyle
        switch (unit, count) {
        case (NotesUnit.star, 1): style = .italic
        case (NotesUnit.star, 2): style = .bold
        case (NotesUnit.star, 3): style = [.bold, .italic]
        case (NotesUnit.tilde, 2): style = .strikethrough
        case (NotesUnit.tick, 1): style = .code
        default: return nil
        }
        guard end > 0, !NotesUnit.isSpace(words[end - 1]) else { return nil }
        // The nearest marks that open; other ones than these are still to be closed themselves.
        var i = end - 1
        while i >= 0 {
            guard words[i] == unit else { i -= 1; continue }
            let last = i
            while i >= 0, words[i] == unit { i -= 1 }
            let opens = (i < 0 || !NotesUnit.isWord(words[i]) && words[i] != NotesUnit.backslash) && !NotesUnit.isSpace(words[last + 1])
            guard opens else { continue }
            return last - i == count ? Closed(open: i + 1..<last + 1, words: last + 1..<end, style: style) : nil
        }
        return nil
    }

    private static func closedLink(_ words: [UInt16]) -> Closed? {
        var i = words.count - 1
        while i > 0, !(words[i] == NotesUnit.openParenthesis && words[i - 1] == NotesUnit.closeBracket) { i -= 1 }
        let whole = words + [NotesUnit.closeParenthesis]
        guard i > 0, let found = NotesInline.address(in: whole, at: i + 1, end: whole.count), found.end == whole.count else { return nil }
        let end = i - 1
        var depth = 0
        i = end - 1
        while i >= 0 {
            if words[i] == NotesUnit.closeBracket { depth += 1 }
            if words[i] == NotesUnit.openBracket {
                if depth == 0 { return end > i + 1 ? Closed(open: i..<i + 1, words: i + 1..<end, link: found.address) : nil }
                depth -= 1
            }
            i -= 1
        }
        return nil
    }
}

extension NotesMarker {
    var kind: NotesList { number == nil ? .bullet : .number }
}
