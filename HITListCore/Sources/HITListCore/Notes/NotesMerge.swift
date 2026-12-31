import Foundation

extension TaskNotes {
    /// `edited`, what a person made of `opened`, together with `stored`, what another device or Claude made of it meanwhile (review 247).
    /// Line by line: what either added or changed is there, what either took away is not. Of a line both changed both stand, the person's first.
    public static func merged(_ edited: String, with stored: String, from opened: String) -> String {
        guard stored != opened else { return edited }
        guard edited != opened else { return stored }
        return NotesMerge(edited, stored, from: opened).text
    }
}

private struct NotesMerge {
    /// Two are the same when their words are: the last line has no end, and gets one when another comes after it.
    struct Line: Equatable {
        var words: [UInt16]
        var ending: [UInt16]

        static func == (a: Line, b: Line) -> Bool { a.words == b.words }
    }

    /// What became of a text's lines.
    struct Change {
        /// The lines that are new, by the old line they stand before; the last ones after them all.
        var added: [[Line]]
        var isGone: [Bool]

        init(from old: [Line], to new: [Line]) {
            added = Array(repeating: [], count: old.count + 1)
            isGone = Array(repeating: false, count: old.count)
            var isNew = Array(repeating: false, count: new.count)
            for change in new.difference(from: old) {
                switch change {
                case .remove(let place, _, _): isGone[place] = true
                case .insert(let place, _, _): isNew[place] = true
                }
            }
            var place = 0
            for (index, line) in new.enumerated() {
                if isNew[index] { added[place].append(line); continue }
                while isGone[place] { place += 1 }
                place += 1
            }
        }
    }

    let text: String

    init(_ edited: String, _ stored: String, from opened: String) {
        let old = Self.lines(opened), edited = Self.lines(edited), stored = Self.lines(stored)
        let mine = Change(from: old, to: edited), theirs = Change(from: old, to: stored)
        var out: [Line] = []
        for place in 0...old.count {
            out += mine.added[place]
            out += theirs.added[place].filter { !mine.added[place].contains($0) }
            if place < old.count, !mine.isGone[place], !theirs.isGone[place] { out.append(old[place]) }
        }
        let ending = (edited + old + stored).first { !$0.ending.isEmpty }?.ending ?? [NotesUnit.newline]
        var units: [UInt16] = []
        for (index, line) in out.enumerated() {
            units += line.words
            if index < out.count - 1 { units += line.ending.isEmpty ? ending : line.ending }
        }
        text = String(decoding: units, as: UTF16.self)
    }

    private static func lines(_ text: String) -> [Line] {
        let units = Array(text.utf16)
        var lines: [Line] = []
        // No text is no line, not an empty one.
        if !units.isEmpty { units.eachLine { line, next in lines.append(Line(words: Array(units[line]), ending: Array(units[line.upperBound..<next]))) } }
        return lines
    }
}
