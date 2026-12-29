import Foundation

/// A stored description for whoever only shows it: a row's line, search, Spotlight, a calendar event (round 44, brief 231).
public enum TaskNotes {
    /// The words without Markdown's marks; a list's lines keep "• " and their numbers. Text without a mark is given back as it is.
    public static func plain(_ markdown: String) -> String {
        guard mayHoldMarks(markdown) else { return markdown }
        let reader = NotesReader(markdown)
        var out: [UInt16] = []
        out.reserveCapacity(reader.units.count + 16)
        for (line, source) in zip(reader.shown.lines, reader.sources) {
            if let marker = line.marker {
                out += [UInt16](repeating: NotesUnit.space, count: 4 * marker.level)
                out += Array((marker.number.map { "\($0). " } ?? "• ").utf16)
            }
            out += reader.shown.units[line.wordRange]
            out += reader.units[source.ending]
        }
        return String(decoding: out, as: UTF16.self)
    }

    /// Whether there is anything to read: most descriptions are plain, and search asks this of every task at every key.
    static func mayHoldMarks(_ markdown: String) -> Bool {
        var text = markdown
        return text.withUTF8 { bytes in
            var isAtStart = true
            for byte in bytes {
                switch byte {
                case 0x2A, 0x5F, 0x7E, 0x60, 0x5B, 0x5D, 0x3C, 0x5C: return true // * _ ~ ` [ ] < \
                case 0x0A, 0x0D: isAtStart = true
                case 0x20, 0x09: break
                case 0x2D, 0x2B, 0x30...0x39, 0xC2, 0xE2: // - + a digit, and the first bytes of a no-break space and of •
                    if isAtStart { return true }
                default: isAtStart = false
                }
            }
            return false
        }
    }

    /// The first line with words in it, without marks and without a list's marker; nil when there is none. Reads no further than it must:
    /// every row of a list asks for it.
    public static func firstLine(of markdown: String) -> String? {
        let units = markdown.utf16
        var at = units.startIndex
        var bare: String?
        while let first = units[at...].firstIndex(where: { !NotesUnit.isLineEnd($0) && !NotesUnit.isSpace($0) }) {
            var line: [UInt16] = []
            at = first
            while at < units.endIndex, line.count <= longestLine, !NotesUnit.isLineEnd(units[at]) {
                line.append(units[at])
                at = units.index(after: at)
            }
            // Longer than any row: cut between two characters, not in one.
            if line.count > longestLine { line = Array(String(decoding: line, as: UTF16.self).dropLast().utf16) }
            let block = NotesBlock(line, 0..<line.count)
            var shown = NotesShown()
            if NotesFence(line, 0..<line.count) == nil {
                NotesInline.read(line, block.words..<line.count, start: block.words, into: &shown, firstSpan: 0)
            }
            let words = shown.notes.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !words.isEmpty, !isRule(words) { return words }
            if bare == nil, !block.isItem { bare = String(decoding: line, as: UTF16.self).trimmingCharacters(in: .whitespacesAndNewlines) }
            // Nothing to show in as much of it as was read.
            at = units[at...].firstIndex(where: NotesUnit.isLineEnd) ?? units.endIndex
        }
        // Nothing but "---": better than a row that hides that there is something.
        return bare
    }

    /// More than a row shows on the widest Mac, and than anybody wants read out for one row.
    private static let longestLine = 600

    /// "---", "***": a line across the page.
    private static func isRule(_ words: String) -> Bool {
        guard let mark = words.first, "-*_".contains(mark) else { return false }
        return words.allSatisfy { $0 == mark || $0 == " " } && words.count >= 3
    }

    /// What is saved of a description, and what was typed at its end and is not: blank space and empty items of a list. The editor puts
    /// `tail` back when a save in the background finds the person still typing.
    public static func savedParts(_ markdown: String) -> (kept: String, tail: String) {
        let units = Array(markdown.utf16)
        var lines: [Range<Int>] = []
        units.eachLine { line, _ in lines.append(line) }
        var end = 0
        while let line = lines.popLast() {
            // Neither a blank line nor an item without words.
            let words = NotesBlock(units, line).words..<line.upperBound
            guard let last = units[words].lastIndex(where: { !NotesUnit.isSpace($0) }) else { continue }
            end = last + 1
            break
        }
        // Blank lines at the start go too, and what sets the first words in, unless they are a list's: the lines under it are set in from
        // where it stands.
        var start = 0
        while start < end, NotesUnit.isBlank(units[start]) || NotesUnit.isLineEnd(units[start]) { start += 1 }
        let firstLine = units[..<start].lastIndex(where: NotesUnit.isLineEnd).map { $0 + 1 } ?? 0
        if NotesBlock(units, firstLine..<end).isItem { start = firstLine }
        return (String(decoding: units[start..<end], as: UTF16.self), String(decoding: units[end...], as: UTF16.self))
    }
}
