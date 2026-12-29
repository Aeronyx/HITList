import Foundation

/// The UTF-16 units a description's marks are made of, and what the letters beside a mark say about it. Units and not characters: the
/// text views count so, "\r\n" is two, and a mark is found without asking Unicode about every letter of 20,000 at each key.
enum NotesUnit {
    static var tab: UInt16 { 0x09 }
    static var newline: UInt16 { 0x0A }
    static var carriageReturn: UInt16 { 0x0D }
    static var space: UInt16 { 0x20 }
    static var hash: UInt16 { 0x23 }
    static var openParenthesis: UInt16 { 0x28 }
    static var closeParenthesis: UInt16 { 0x29 }
    static var star: UInt16 { 0x2A }
    static var plus: UInt16 { 0x2B }
    static var dash: UInt16 { 0x2D }
    static var dot: UInt16 { 0x2E }
    static var slash: UInt16 { 0x2F }
    static var colon: UInt16 { 0x3A }
    static var less: UInt16 { 0x3C }
    static var greater: UInt16 { 0x3E }
    static var openBracket: UInt16 { 0x5B }
    static var backslash: UInt16 { 0x5C }
    static var closeBracket: UInt16 { 0x5D }
    static var underscore: UInt16 { 0x5F }
    static var tick: UInt16 { 0x60 }
    static var tilde: UInt16 { 0x7E }
    static var noBreakSpace: UInt16 { 0xA0 }
    static var bullet: UInt16 { 0x2022 }
    static var paragraphSeparator: UInt16 { 0x2029 }

    /// What stands between a marker and its words, or sets a line in.
    static func isBlank(_ unit: UInt16) -> Bool { unit == space || unit == tab || unit == noBreakSpace }

    static func isDigit(_ unit: UInt16) -> Bool { unit >= 0x30 && unit <= 0x39 }

    /// White space as a mark sees it: `**` before one opens nothing, after one it closes nothing.
    static func isSpace(_ unit: UInt16) -> Bool {
        if unit < 0x80 { return unit <= 0x20 }
        return unit == noBreakSpace || unit == 0x85 || unit == 0x1680 || (unit >= 0x2000 && unit <= 0x200B) || unit == 0x2028
            || unit == paragraphSeparator || unit == 0x202F || unit == 0x205F || unit == 0x3000
    }

    /// A letter or a digit: `_` beside one is part of a word. Half of an emoji is none.
    static func isWord(_ unit: UInt16) -> Bool {
        if unit < 0x80 { return isDigit(unit) || (unit | 0x20 >= 0x61 && unit | 0x20 <= 0x7A) }
        guard let properties = Unicode.Scalar(unit)?.properties else { return false }
        return properties.isAlphabetic || properties.numericType != nil
    }

    /// The marks a backslash takes the meaning from anywhere in a line.
    static func isMark(_ unit: UInt16) -> Bool {
        unit == star || unit == underscore || unit == tilde || unit == tick || unit == openBracket || unit == closeBracket || unit == less
    }

    /// Whether a line needs reading at `unit`: a mark, a backslash, or the colon of an address.
    static func isOfInterest(_ unit: UInt16) -> Bool {
        unit < 0x80 && unit >= 0x3A && (isMark(unit) || unit == backslash || unit == colon) || unit == star
    }

    static func isLineEnd(_ unit: UInt16) -> Bool { unit == newline || unit == carriageReturn || unit == paragraphSeparator }

    static func lowercased(_ unit: UInt16) -> UInt16 { unit >= 0x41 && unit <= 0x5A ? unit | 0x20 : unit }
}

extension Array where Element == UInt16 {
    /// Where each line begins and ends, without its ending; the next begins after it. A text always has one line, if an empty one.
    func eachLine(_ body: (_ line: Range<Int>, _ next: Int) -> Void) {
        var start = 0, i = 0
        while i < count {
            let unit = self[i]
            guard NotesUnit.isLineEnd(unit) else { i += 1; continue }
            let next = unit == NotesUnit.carriageReturn && i + 1 < count && self[i + 1] == NotesUnit.newline ? i + 2 : i + 1
            body(start..<i, next)
            start = next
            i = next
        }
        body(start..<count, count)
    }
}

/// The marker of a list's line: its level from 0, and its number; a bullet has none.
struct NotesMarker: Hashable {
    var level: Int
    var number: Int?

    /// As it stands in `NotesText.text`.
    var units: [UInt16] {
        var out = [UInt16](repeating: NotesUnit.tab, count: level)
        if let number { out += Array("\(number).".utf16) } else { out.append(NotesUnit.bullet) }
        out.append(NotesUnit.tab)
        return out
    }

    static let highestNumber = 999

    /// The marker the shown `line` begins with, and where its words begin.
    static func shown(in units: [UInt16], _ line: Range<Int>) -> (marker: NotesMarker, words: Int)? {
        var i = line.lowerBound
        while i < line.upperBound, units[i] == NotesUnit.tab { i += 1 }
        let level = Swift.min(i - line.lowerBound, NotesText.deepestLevel)
        guard i < line.upperBound else { return nil }
        var number: Int?
        if units[i] == NotesUnit.bullet {
            i += 1
        } else {
            let first = i
            var value = 0
            while i < line.upperBound, i - first < 4, NotesUnit.isDigit(units[i]) {
                value = value * 10 + Int(units[i] - 0x30)
                i += 1
            }
            guard i > first, i - first < 4, i < line.upperBound, units[i] == NotesUnit.dot else { return nil }
            number = value
            i += 1
        }
        guard i < line.upperBound, units[i] == NotesUnit.tab else { return nil }
        return (NotesMarker(level: level, number: number), i + 1)
    }
}

/// `NotesText` taken apart into lines, which is how every rule about lists looks at it. The offsets are those of the text it was made of.
struct NotesShown {
    struct Line {
        /// Without its ending.
        var range: Range<Int>
        /// Where its words begin, after the marker.
        var words: Int
        var marker: NotesMarker?
        /// Which of `spans` are its own.
        var spans: Range<Int>

        var wordRange: Range<Int> { words..<range.upperBound }
    }

    var units: [UInt16] = []
    /// In order, none across a line's end or over a marker, and two that touch differ.
    var spans: [NotesSpan] = []
    var lines: [Line] = []

    init() {}

    init(_ notes: NotesText) {
        units = Array(notes.text.utf16)
        units.eachLine { line, _ in lines.append(Line(range: line, words: line.lowerBound, spans: 0..<0)) }
        let given = Self.inOrder(notes.spans)
        var next = 0
        for index in lines.indices {
            let line = lines[index].range
            while next < given.count, given[next].range.upperBound <= line.lowerBound { next += 1 }
            if next == given.count || !given[next].isCode(over: line), let found = NotesMarker.shown(in: units, line) {
                lines[index].marker = found.marker
                lines[index].words = found.words
            }
            let first = spans.count
            var from = lines[index].words, k = next
            while k < given.count, given[k].range.location < line.upperBound {
                let end = min(given[k].range.upperBound, line.upperBound)
                add(max(given[k].range.location, from)..<max(end, from, given[k].range.location), given[k].style, given[k].link, after: first)
                from = max(from, end)
                k += 1
            }
            lines[index].spans = first..<spans.count
        }
    }

    private static func inOrder(_ spans: [NotesSpan]) -> [NotesSpan] {
        for (a, b) in zip(spans, spans.dropFirst()) where b.range.location < a.range.location {
            return spans.sorted { $0.range.location < $1.range.location }
        }
        return spans
    }

    /// Adds a style or a link over `range`: to the last span when it only goes on, never to one before `first`, which is another line's.
    mutating func add(_ range: Range<Int>, _ style: NotesStyle, _ link: String?, after first: Int) {
        guard !range.isEmpty, !style.isEmpty || link != nil else { return }
        if spans.count > first, let last = spans.last, last.range.upperBound == range.lowerBound, last.style == style, last.link == link {
            spans[spans.count - 1].range.length += range.count
        } else {
            spans.append(NotesSpan(range: NSRange(range), style: style, link: link))
        }
    }

    var notes: NotesText { NotesText(text: String(decoding: units, as: UTF16.self), spans: spans) }

    /// The line `location` is in; a line's end belongs to it.
    func line(at location: Int) -> Int {
        var low = 0, high = lines.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if lines[middle].range.lowerBound <= location { low = middle } else { high = middle - 1 }
        }
        return low
    }
}

extension NotesSpan {
    /// Whether it makes all of `line` code, as between two ``` lines: that is shown as it was typed, and "1.\t" at its start is no marker.
    func isCode(over line: Range<Int>) -> Bool {
        style == .code && link == nil && range.location <= line.lowerBound && range.upperBound >= line.upperBound
    }
}
