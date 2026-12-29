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
    /// Whether words that come now are the item's above them: nothing blank came between.
    private var isInItem = false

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
        isInItem = true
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

    /// A line that is no item, as it is shown. After a blank one the list goes on, the counting of "1. 1." does not. A line that is set in
    /// is part of the item above, and so are words right under it, wherever they begin (Markdown's lazy lines): what is under that item
    /// stays there. Any other line ends the list.
    mutating func pass(_ line: NotesBlock) {
        if line.isBlank || (line.column == 0 && isInItem) {
            shown = .init(repeating: -1)
            written = .init(repeating: -1)
        } else if line.column == 0 {
            self = NotesListState()
        }
        isInItem = depth > 0 && !line.isBlank
    }
}

/// Where the items of a shown text can stand, whatever happened to the lines above them: one whose parent is gone moves out, and those
/// beside it and under it move with it, so that no brother becomes a child. In a text that is as it should be nothing moves.
struct NotesLevels {
    /// The levels, as they are shown, of the last item and of those it is under.
    private var open: [Int] = []
    private var isInItem = false

    /// How many levels are open.
    var depth: Int { open.count }

    /// An item that is shown on `level`; answers with the one it stands on.
    mutating func item(_ level: Int) -> Int {
        while let last = open.last, last >= level { open.removeLast() }
        open.append(level)
        isInItem = true
        return open.count - 1
    }

    /// A line that is no item, as `NotesListState` has it.
    mutating func pass(_ line: NotesBlock) {
        if !line.isBlank, line.column == 0, !isInItem { open = [] }
        isInItem = depth > 0 && !line.isBlank
    }
}
