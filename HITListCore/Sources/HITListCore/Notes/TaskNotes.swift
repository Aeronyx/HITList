import Foundation

/// A stored description for whoever only shows it: a row's line, search, Spotlight, a calendar event (round 44, brief 231).
public enum TaskNotes {
    /// What becomes of the address behind a link's words.
    public enum Addresses: Sendable {
        /// It goes: the words are what a description shows.
        case gone
        /// "the plan (https://a.example)", for a place that knows no links, like an event's notes.
        case beside
        /// "[the plan](https://a.example)", for one that makes something of it.
        case marked
    }

    /// The words without Markdown's marks; a list's lines keep "• " and their numbers. Text without a mark is given back as it is.
    public static func plain(_ markdown: String, addresses: Addresses = .gone) -> String {
        mayHoldMarks(markdown) ? plain(NotesReader(markdown), addresses) : markdown
    }

    private static func plain(_ reader: NotesReader, _ addresses: Addresses) -> String {
        var out: [UInt16] = []
        out.reserveCapacity(reader.units.count + 16)
        for (line, source) in zip(reader.shown.lines, reader.sources) {
            if let marker = line.marker {
                out += [UInt16](repeating: NotesUnit.space, count: 4 * marker.level)
                out += Array((marker.number.map { "\($0). " } ?? "• ").utf16)
            }
            var at = line.words
            if addresses != .gone {
                for link in links(of: line, in: reader.shown) {
                    out += reader.shown.units[at..<link.words.lowerBound]
                    if addresses == .marked { out.append(NotesUnit.openBracket) }
                    out += reader.shown.units[link.words]
                    let behind = addresses == .marked ? "](\(link.address))" : " (\(link.address))"
                    out += Array(behind.utf16)
                    at = link.words.upperBound
                }
            }
            out += reader.shown.units[at..<line.range.upperBound]
            out += reader.units[source.ending]
        }
        return String(decoding: out, as: UTF16.self)
    }

    /// What search and filters look through: the words as they are shown, so that a phrase with a bold word in it is found, and after them
    /// the addresses behind the links.
    public static func searchable(_ markdown: String) -> String {
        guard mayHoldMarks(markdown) else { return markdown }
        let reader = NotesReader(markdown), shown = reader.shown
        var parts = [plain(reader, .gone)]
        for line in shown.lines { parts += links(of: line, in: shown).map(\.address) }
        return parts.joined(separator: "\n")
    }

    /// The links of a line whose words are not their address.
    private static func links(of line: NotesShown.Line, in shown: NotesShown) -> [(words: Range<Int>, address: String)] {
        var links: [(words: Range<Int>, address: String)] = []
        for span in shown.spans[line.spans] {
            guard let address = span.link else { continue }
            // One link may be several spans: a word of it is bold.
            if let last = links.last, last.address == address, last.words.upperBound == span.range.lowerBound {
                links[links.count - 1].words = last.words.lowerBound..<span.range.upperBound
            } else {
                links.append((span.range.lowerBound..<span.range.upperBound, address))
            }
        }
        return links.filter { !shown.units[$0.words].elementsEqual($0.address.utf16) }
    }

    /// A line of a description for a view that shows it and no more.
    public struct Line: Hashable, Sendable {
        /// "•" or "3."; nil for a plain line.
        public var marker: String?
        /// A list's level, from 0.
        public var level: Int
        public var words: NotesText
    }

    /// The first `count` lines with words in them, and the blank ones between: as much as a card shows of a description.
    public static func lines(of markdown: String, atMost count: Int) -> [Line] {
        var end = markdown.startIndex, left = count, isBlank = true, length = 0
        // A line may be a page long: no card shows more of it.
        while end < markdown.endIndex, left > 0, length < 400 * count {
            let character = markdown[end]
            if character.isNewline {
                if !isBlank { left -= 1 }
                isBlank = true
            } else if !character.isWhitespace {
                isBlank = false
            }
            length += 1
            end = markdown.index(after: end)
        }
        var piece = String(markdown[..<end])
        // A block of code that goes on after the cut ends with it: without its last ``` it would be read as words with marks.
        let fence = end < markdown.endIndex ? openFence(at: piece, in: markdown) : nil
        if let fence { piece += "\n" + fence }
        let shown = NotesShown(NotesText(markdown: piece))
        var lines = shown.lines.dropLast(fence == nil ? 0 : 1).map { line in
            Line(marker: line.marker.map { $0.number.map { "\($0)." } ?? "•" }, level: line.marker?.level ?? 0,
                 words: NotesText(text: String(decoding: shown.units[line.wordRange], as: UTF16.self), spans: shown.spans[line.spans].map {
                     NotesSpan(range: NSRange(location: $0.range.location - line.words, length: $0.range.length), style: $0.style, link: $0.link)
                 }))
        }
        while lines.last?.words.text.allSatisfy(\.isWhitespace) == true { lines.removeLast() }
        while lines.first?.words.text.allSatisfy(\.isWhitespace) == true { lines.removeFirst() }
        return lines
    }

    /// The ``` that end the block of code in which `piece`, the beginning of `markdown`, breaks off; nil when it breaks off in none.
    private static func openFence(at piece: String, in markdown: String) -> String? {
        guard piece.contains("```") else { return nil }
        let units = Array(markdown.utf16)
        var lines: [Range<Int>] = []
        units.eachLine { line, _ in lines.append(line) }
        let cut = piece.utf16.count
        for (first, last) in NotesFence.all(in: units, lines) where lines[first].upperBound < cut && cut <= lines[last].upperBound {
            return NotesFence(units, lines[first]).map { String(repeating: "`", count: $0.ticks) }
        }
        return nil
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
        /// How many ticks began the block of code the line is in, and from how many on nothing further down ends one.
        var code: Int?, unended = Int.max
        while let first = units[at...].firstIndex(where: { !NotesUnit.isSpace($0) }) {
            var line: [UInt16] = []
            at = first
            while at < units.endIndex, line.count <= longestLine, !endsRow(units[at]) {
                line.append(units[at])
                at = units.index(after: at)
            }
            // Longer than any row: cut between two characters, not in one.
            if line.count > longestLine { line = Array(String(decoding: line, as: UTF16.self).dropLast().utf16) }
            let block = NotesBlock(line, 0..<line.count), fence = NotesFence(line, 0..<line.count)
            var shown = NotesShown()
            if let ticks = code, !(fence.map { $0.canClose && $0.ticks >= ticks } ?? false) {
                shown.units = line
            } else if let fence {
                let begins = code == nil && fence.ticks < unended && isEnded(fence, in: units[at...])
                if code == nil, !begins { unended = min(unended, fence.ticks) }
                code = begins ? fence.ticks : nil
            } else {
                NotesInline.read(line, block.words..<line.count, start: block.words, into: &shown, firstSpan: 0)
            }
            let words = shown.notes.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !words.isEmpty, !isRule(words) { return words }
            if bare == nil, !block.isItem { bare = String(decoding: line, as: UTF16.self).trimmingCharacters(in: .whitespacesAndNewlines) }
            // Nothing to show in as much of it as was read.
            at = units[at...].firstIndex(where: endsRow) ?? units.endIndex
        }
        // Nothing but "---": better than a row that hides that there is something.
        return bare
    }

    /// Whether a block of code that begins with `fence` has its end in `rest`. As far as anybody looks for a row: one that long is taken for code.
    private static func isEnded(_ fence: NotesFence, in rest: Substring.UTF16View) -> Bool {
        var line: [UInt16] = [], count = 0
        for unit in rest {
            count += 1
            if count > 10 * longestLine { return true }
            guard NotesUnit.isLineEnd(unit) else { line.append(unit); continue }
            if let end = NotesFence(line, 0..<line.count), end.canClose, end.ticks >= fence.ticks { return true }
            line = []
        }
        return NotesFence(line, 0..<line.count).map { $0.canClose && $0.ticks >= fence.ticks } ?? false
    }

    /// Whether a row goes no further: at a line's end, or at a break inside a line (⌃⏎ makes one), which is none to Markdown.
    private static func endsRow(_ unit: UInt16) -> Bool {
        NotesUnit.isLineEnd(unit) || unit == 0x2028 || unit == 0x85 || unit == 0x0B || unit == 0x0C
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
