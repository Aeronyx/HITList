import Foundation

/// The words of a title that an edit covers without changing them.
///
/// An edit is known by the text before and after it: what both begin with and end with, and one changed stretch between.
/// A keyboard's stretch can hold words the person never typed. Autocorrection gives the word before the caret its capital
/// as the next space is typed ("Dinner friday" → "Dinner Friday "), it mends an earlier word while a letter is typed
/// further on, and a rewrite of the line covers all of it. Taken for typing, the "Friday" of a title saved weeks ago lit
/// up as a date while the person was adding a name after it (brief 220; George, 2026-12-26: "Make sure that editing a task
/// doesn't retrigger Quick Add dates that were already in the task text").
public enum EditedWords {
    /// One such word: where it was and where it is, in UTF-8 offsets.
    public struct Pair: Equatable, Sendable {
        public var old: Range<Int>
        public var new: Range<Int>

        public init(old: Range<Int>, new: Range<Int>) {
            self.old = old
            self.new = new
        }
    }

    /// The words of the changed stretch that stand in both texts, in order: the same but for capitals, accents and the
    /// punctuation at their end. `prefix` and `suffix` are how many UTF-8 bytes the two texts share at each end; a word
    /// wholly inside either is not listed (it did not change, and its place is known).
    ///
    /// None for a title pasted or typed over another, which is a new one though a word of the old one ("tomorrow") happens to be
    /// in it. The keyboard's own changes are told from that by any one of these: they are at least half of the stretch before
    /// and after; every letter of the stretch is the one that was there ("friday withana" → "Friday with Ana"); or only the last
    /// word of it is another, near enough to be the keyboard's correction of it ("wihtana" → "with Ana", not "about" → "at 5pm"),
    /// and words of the title stand outside it.
    public static func unchanged(from old: [UInt8], to new: [UInt8], prefix: Int, suffix: Int) -> [Pair] {
        let before = words(of: old, outside: prefix, old.count - suffix)
        let after = words(of: new, outside: prefix, new.count - suffix)
        guard !before.isEmpty, !after.isEmpty, before.count * after.count <= 250_000 else { return [] }
        // The longest run of the same words in the same order.
        var best = Array(repeating: Array(repeating: 0, count: after.count + 1), count: before.count + 1)
        for i in before.indices.reversed() {
            for j in after.indices.reversed() {
                best[i][j] = before[i].key == after[j].key ? best[i + 1][j + 1] + 1 : max(best[i + 1][j], best[i][j + 1])
            }
        }
        var pairs: [Pair] = []
        var i = 0, j = 0
        while i < before.count, j < after.count {
            if before[i].key == after[j].key, best[i][j] == best[i + 1][j + 1] + 1 {
                pairs.append(Pair(old: before[i].range, new: after[j].range))
                i += 1
                j += 1
            } else if best[i + 1][j] >= best[i][j + 1] {
                i += 1
            } else {
                j += 1
            }
        }
        if 2 * pairs.count >= before.count, 2 * pairs.count >= after.count { return pairs }
        if letters(before) == letters(after) { return pairs }
        let isInPlace = words(of: old, outside: 0, old.count).count > before.count
        guard isInPlace, let last = pairs.last, pairs.count == before.count - 1, last.old == before[pairs.count - 1].range,
              let wrong = before.last, let next = after.firstIndex(where: { $0.range == last.new }).map({ $0 + 1 }), next < after.count
        else { return [] }
        let right = letters(Array(after[next...]))
        return isNear(Array(wrong.key), Array(right)) ? pairs : []
    }

    /// Whether a third of the letters at most, or two, have to change to make one the other.
    private static func isNear(_ a: [Character], _ b: [Character]) -> Bool {
        guard a.count <= 60, b.count <= 60 else { return false }
        var row = Array(0...b.count)
        for i in 1...max(a.count, 1) where !a.isEmpty {
            var corner = row[0]
            row[0] = i
            for j in 1...max(b.count, 1) where !b.isEmpty {
                let above = row[j]
                row[j] = min(above + 1, row[j - 1] + 1, corner + (a[i - 1] == b[j - 1] ? 0 : 1))
                corner = above
            }
        }
        return row[b.count] <= max(2, a.count / 3)
    }

    private static func letters(_ words: [(range: Range<Int>, key: String)]) -> String { words.map(\.key).joined() }

    /// The same text byte for byte. `==` calls "é" and "e" with an accent after it one, and every place kept in bytes behind the
    /// letter would be a byte off.
    public static func isSame(_ a: String, _ b: String) -> Bool { a.utf8.elementsEqual(b.utf8) }

    static func isSpace(_ byte: UInt8) -> Bool { byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D }

    /// Whether `bytes[range]` is nothing but space (an empty range is).
    public static func isBlank(_ bytes: [UInt8], _ range: Range<Int>) -> Bool {
        range.lowerBound >= 0 && range.upperBound <= bytes.count && bytes[range].allSatisfy(isSpace)
    }

    /// Commas and stops the keyboard sets after a word it corrects; "!" and the marks quick add reads are not among them.
    private static let trailing: Set<UInt8> = Set(",.;:?)".utf8)

    /// The words that do not lie wholly before `start` or wholly after `end`, without the punctuation at their end.
    private static func words(of bytes: [UInt8], outside start: Int, _ end: Int) -> [(range: Range<Int>, key: String)] {
        var found: [(Range<Int>, String)] = []
        var i = 0
        while i < bytes.count {
            guard !isSpace(bytes[i]) else { i += 1; continue }
            var j = i
            while j < bytes.count, !isSpace(bytes[j]) { j += 1 }
            var upper = j
            while upper > i + 1, trailing.contains(bytes[upper - 1]) { upper -= 1 }
            if upper > start, i < end {
                let word = String(decoding: bytes[i..<upper], as: UTF8.self)
                found.append((i..<upper, word.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)))
            }
            i = j
        }
        return found
    }
}
