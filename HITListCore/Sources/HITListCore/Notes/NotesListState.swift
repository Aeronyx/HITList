/// What the lines above make of a stored line: the level its indentation means, and its number.
///
/// Small and without a list in it: the writer copies it for every line it tries.
struct NotesListState: Equatable {
    /// How many levels are open.
    private(set) var depth = 0
    /// In which column the marker of each open level stands.
    private var columns = SIMD8<Int32>(repeating: 0)
    /// The number last shown and last written at each level, while nothing stood between; -1 for none.
    private var shown = SIMD8<Int32>(repeating: -1)
    private var written = SIMD8<Int32>(repeating: -1)

    /// Markdown sets a line in by two spaces or more to put it under the one above; one is a slip of the hand.
    private static let step: Int32 = 2

    func column(of level: Int) -> Int { Int(columns[level]) }

    /// A list's line in `column`: where it belongs. A number is the one written, but in "1. 1. 1.", which Markdown counts through.
    mutating func item(column: Int, number: Int?) -> NotesMarker {
        let column = Int32(clamping: column)
        while depth > 1, column < columns[depth - 2] + Self.step { close() }
        if depth == 0 || (column >= columns[depth - 1] + Self.step && depth <= NotesText.deepestLevel) { depth += 1 }
        let level = depth - 1
        columns[level] = column
        guard let number else {
            shown[level] = -1
            written[level] = -1
            return NotesMarker(level: level, number: nil)
        }
        var value = Int32(number)
        if shown[level] >= 0, value <= shown[level], value >= written[level] {
            value = min(shown[level] + 1, Int32(NotesMarker.highestNumber))
        }
        shown[level] = value
        written[level] = Int32(number)
        return NotesMarker(level: level, number: Int(value))
    }

    private mutating func close() {
        depth -= 1
        columns[depth] = 0
        shown[depth] = -1
        written[depth] = -1
    }

    /// A blank line: the list goes on after it, the counting of "1. 1." does not.
    mutating func blank() {
        shown = .init(repeating: -1)
        written = .init(repeating: -1)
    }

    /// Any other line ends the list, unless it is set in, which makes it part of the item above.
    mutating func plain(column: Int) {
        if column == 0 { self = NotesListState() }
    }
}
