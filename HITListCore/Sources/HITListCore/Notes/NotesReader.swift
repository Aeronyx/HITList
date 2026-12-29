import Foundation

/// Reads a stored description, line by line (round 44, brief 231).
///
/// Foundation's own Markdown parser is no help here: it joins lines, takes the stars out of "5*3*2", knows no `<u>`, and does not say where
/// in the text a line stood, without which a line nobody changed could not be written back as it was.
struct NotesReader {
    /// A line as it is stored.
    struct Source {
        /// Without its ending.
        var range: Range<Int>
        var ending: Range<Int>
        /// Where its words begin, after the marker.
        var words: Int
        /// How far it is set in.
        var column: Int
        /// Its number, as written.
        var number: Int?
        /// One of the ``` lines of a block of code, or a line in it: its words are its bytes.
        var isFenced = false
    }

    let units: [UInt16]
    /// A line for each of `shown.lines`.
    private(set) var sources: [Source] = []
    private(set) var shown = NotesShown()

    init(_ markdown: String) {
        units = Array(markdown.utf16)
        shown.units.reserveCapacity(units.count)
        var ranges: [(line: Range<Int>, next: Int)] = []
        units.eachLine { ranges.append(($0, $1)) }
        sources.reserveCapacity(ranges.count)
        shown.lines.reserveCapacity(ranges.count)

        let fences = NotesFence.all(in: units, ranges.map(\.line))
        var state = NotesListState()
        var index = 0
        while index < ranges.count {
            if let end = fences[index] {
                state.plain(column: NotesBlock(units, ranges[index].line).column)
                for k in index...end { addCode(ranges[k].line, next: ranges[k].next, isEdge: k == index || k == end) }
                index = end + 1
            } else {
                add(ranges[index].line, next: ranges[index].next, state: &state)
                index += 1
            }
        }
    }

    private mutating func add(_ line: Range<Int>, next: Int, state: inout NotesListState) {
        let block = NotesBlock(units, line)
        let marker = block.pass(&state)
        begin(line, next: next, block: block, marker: marker)
        NotesInline.read(units, block.words..<line.upperBound, start: max(block.first, block.words), into: &shown,
                         firstSpan: shown.lines[shown.lines.count - 1].spans.lowerBound)
        finish()
    }

    private mutating func addCode(_ line: Range<Int>, next: Int, isEdge: Bool) {
        begin(line, next: next, block: nil, marker: nil)
        let at = shown.units.count
        shown.units.append(contentsOf: units[line])
        if !isEdge { shown.add(at..<shown.units.count, .code, nil, after: shown.spans.count) }
        sources[sources.count - 1].isFenced = true
        finish()
    }

    private mutating func begin(_ line: Range<Int>, next: Int, block: NotesBlock?, marker: NotesMarker?) {
        if !shown.lines.isEmpty { shown.units.append(NotesUnit.newline) }
        sources.append(Source(range: line, ending: line.upperBound..<next, words: block?.words ?? line.lowerBound,
                              column: block?.column ?? 0, number: block?.number))
        let start = shown.units.count
        if let marker { shown.units.append(contentsOf: marker.units) }
        shown.lines.append(NotesShown.Line(range: start..<start, words: shown.units.count, marker: marker,
                                           spans: shown.spans.count..<shown.spans.count))
    }

    private mutating func finish() {
        let last = shown.lines.count - 1
        shown.lines[last].range = shown.lines[last].range.lowerBound..<shown.units.count
        shown.lines[last].spans = shown.lines[last].spans.lowerBound..<shown.spans.count
    }
}

/// What a stored line is before its words are read: how far it is set in, and a list's marker.
struct NotesBlock {
    /// The first unit that is no blank; the line's end when there is none.
    let first: Int
    /// A tab counts as four.
    let column: Int
    /// Where the words begin: after a marker and its blanks, else at the line's start.
    private(set) var words: Int
    private(set) var isItem = false
    private(set) var number: Int?
    private let isBlank: Bool

    init(_ units: [UInt16], _ line: Range<Int>) {
        var i = line.lowerBound, column = 0
        while i < line.upperBound, NotesUnit.isBlank(units[i]) {
            column += units[i] == NotesUnit.tab ? 4 : 1
            i += 1
        }
        first = i
        self.column = column
        words = line.lowerBound
        isBlank = i == line.upperBound
        guard !isBlank, let end = Self.marker(units, i, line.upperBound, number: &number) else { return }
        isItem = true
        words = end
        while words < line.upperBound, NotesUnit.isBlank(units[words]) { words += 1 }
    }

    /// Where the marker at `i` ends; nil when the line begins with none. A blank must follow it, so a lone "-" is a dash, and it has at
    /// most three digits, so "2026. A year" is a sentence.
    private static func marker(_ units: [UInt16], _ i: Int, _ end: Int, number: inout Int?) -> Int? {
        var k = i
        switch units[i] {
        case NotesUnit.dash, NotesUnit.star:
            if isRule(units, i, end) { return nil }
            k += 1
        case NotesUnit.plus, NotesUnit.bullet: k += 1
        default:
            var value = 0
            while k < end, k - i < 4, NotesUnit.isDigit(units[k]) {
                value = value * 10 + Int(units[k] - 0x30)
                k += 1
            }
            guard k > i, k - i < 4, k < end, units[k] == NotesUnit.dot || units[k] == NotesUnit.closeParenthesis else { return nil }
            k += 1
            guard k < end, NotesUnit.isBlank(units[k]) else { return nil }
            number = value
            return k
        }
        return k < end && NotesUnit.isBlank(units[k]) ? k : nil
    }

    /// "* * *" and "- - -" are a line across the page, not a list of dashes.
    private static func isRule(_ units: [UInt16], _ i: Int, _ end: Int) -> Bool {
        var count = 0
        for unit in units[i..<end] {
            if unit == units[i] { count += 1 } else if !NotesUnit.isBlank(unit) { return false }
        }
        return count >= 3
    }

    /// Tells `state` of the line; a list's gets its marker back.
    func pass(_ state: inout NotesListState) -> NotesMarker? {
        if isItem { return state.item(column: column, number: number) }
        if isBlank { state.blank() } else { state.plain(column: column) }
        return nil
    }
}

/// The ``` lines round a block of code.
struct NotesFence {
    /// How many ticks it has.
    let ticks: Int
    /// Nothing follows the ticks, so it can end a block as well as begin one.
    let canClose: Bool

    init?(_ units: [UInt16], _ line: Range<Int>) {
        var i = line.lowerBound
        while i < line.upperBound, NotesUnit.isBlank(units[i]) { i += 1 }
        let first = i
        while i < line.upperBound, units[i] == NotesUnit.tick { i += 1 }
        guard i - first >= 3, !units[i..<line.upperBound].contains(NotesUnit.tick) else { return nil }
        ticks = i - first
        canClose = units[i..<line.upperBound].allSatisfy(NotesUnit.isBlank)
    }

    /// The blocks of code among `lines`: the line that begins each, and the one that ends it. Ticks that nothing ends are words.
    static func all(in units: [UInt16], _ lines: [Range<Int>]) -> [Int: Int] {
        var found: [(line: Int, fence: NotesFence)] = []
        for (index, line) in lines.enumerated() {
            if let fence = NotesFence(units, line) { found.append((index, fence)) }
        }
        var blocks: [Int: Int] = [:]
        var i = 0
        // So many ticks or more are not ended by anything further on.
        var unended = Int.max
        while i < found.count {
            let ticks = found[i].fence.ticks
            if ticks < unended, let end = found[(i + 1)...].firstIndex(where: { $0.fence.canClose && $0.fence.ticks >= ticks }) {
                blocks[found[i].line] = found[end].line
                i = end + 1
            } else {
                unended = min(unended, ticks)
                i += 1
            }
        }
        return blocks
    }
}
