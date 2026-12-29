import Foundation

/// Several lines pasted into quick add's title, read as a task each (round 44, brief 237). Until 1.0.2 they made one long title.
///
/// What a list's lines begin with in another app goes: a bullet or a number, then a check box. A box that is ticked there is a thing
/// done, so its line is left out and only counted. The rest of a line is untouched: it is read as if it had been typed in the card.
public struct PastedTasks: Hashable, Sendable {
    /// The tasks in the order of the text, none of them blank.
    public let lines: [String]
    /// How many lines were ticked, and are left out.
    public let ticked: Int

    /// Nil when there is nothing to choose: a single line, or only ticked ones. Such a text goes into the title as it is.
    public init?(_ text: String) {
        var lines: [String] = [], ticked = 0
        for line in text.split(whereSeparator: \.isNewline) {
            switch Self.read(line) {
            case .task(let words)?: lines.append(words)
            case .ticked?: ticked += 1
            case nil: break
            }
        }
        guard !lines.isEmpty, lines.count + ticked > 1 else { return nil }
        self.lines = lines
        self.ticked = ticked
    }

    enum Line: Equatable {
        case task(String)
        case ticked
    }

    /// Nil for a line without words: blank, a marker with nothing after it, a rule ("---").
    static func read(_ line: Substring) -> Line? {
        let (words, isTicked) = droppingBox(droppingMarker(trimmed(line)))
        guard words.contains(where: { !$0.isWhitespace && !ruleMarks.contains($0) }) else { return nil }
        return isTicked ? .ticked : .task(String(words))
    }

    // MARK: What a line begins with

    /// Bullets that are nothing else: no space is needed after them.
    private static let bullets: Set<Character> = ["•", "◦", "‣", "⁃", "▪", "▫", "●", "○", "∙"]
    /// Marks that are bullets only with a space after them ("- Milk"; not "-5 degrees", "*important*", "+1 for dinner").
    private static let dashes: Set<Character> = ["-", "–", "—", "*", "+", "·"]
    private static let ruleMarks: Set<Character> = ["-", "–", "—", "*", "_", "=", "~", "•"]
    /// Check boxes drawn as one character, by their first scalar: a style may follow it ("✔︎", "✔️").
    private static let emptyBoxes: Set<Unicode.Scalar> = ["☐", "□", "◻", "⬜", "❏", "❑"]
    private static let tickedBoxes: Set<Unicode.Scalar> = ["☑", "☒", "✓", "✔", "✅"]

    /// One bullet or one number ("3.", "3)", "(3)") with a space after it.
    private static func droppingMarker(_ line: Substring) -> Substring {
        guard let first = line.first else { return line }
        if bullets.contains(first) { return trimmed(line.dropFirst()) }
        if dashes.contains(first) { return afterMark(line.dropFirst()) ?? line }
        var rest = line
        let isBracketed = first == "("
        if isBracketed { rest = rest.dropFirst() }
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        // Up to three digits: "2027. " is a year at the end of a sentence.
        guard (1...3).contains(digits.count) else { return line }
        rest = rest.dropFirst(digits.count)
        guard let end = rest.first, end == ")" || (end == "." && !isBracketed) else { return line }
        return afterMark(rest.dropFirst()) ?? line
    }

    /// One check box: "[ ]", "[x]" or a drawn one.
    private static func droppingBox(_ line: Substring) -> (words: Substring, isTicked: Bool) {
        guard let scalar = line.unicodeScalars.first else { return (line, false) }
        if emptyBoxes.contains(scalar) { return (trimmed(line.dropFirst()), false) }
        if tickedBoxes.contains(scalar) { return (trimmed(line.dropFirst()), true) }
        guard line.first == "[", let end = line.firstIndex(of: "]") else { return (line, false) }
        let mark = trimmed(line[line.index(after: line.startIndex)..<end])
        // "[Draft] letter to the school" and "[link](https://…)" are words.
        guard mark.isEmpty || ["x", "X", "✓", "✔"].contains(String(mark)),
              let words = afterMark(line[line.index(after: end)...]) else { return (line, false) }
        return (words, !mark.isEmpty)
    }

    /// What follows a mark, when a space or the line's end does.
    private static func afterMark(_ rest: Substring) -> Substring? {
        guard let next = rest.first else { return rest }
        return next.isWhitespace ? trimmed(rest) : nil
    }

    /// Without spaces at either end, and without the invisible characters some apps copy with a line (a byte order mark, a zero-width
    /// space, the place of a picture in a note).
    private static func trimmed(_ text: Substring) -> Substring {
        func isBlank(_ character: Character) -> Bool {
            character.isWhitespace || character.unicodeScalars.allSatisfy { ["\u{FEFF}", "\u{200B}", "\u{FFFC}"].contains($0) }
        }
        guard let start = text.firstIndex(where: { !isBlank($0) }), let end = text.lastIndex(where: { !isBlank($0) }) else { return "" }
        return text[start...end]
    }
}
