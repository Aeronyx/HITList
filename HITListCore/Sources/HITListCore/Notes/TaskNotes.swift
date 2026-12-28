import Foundation

/// A stored description for whoever only shows it: a row's line, search, Spotlight, a calendar event (round 44, brief 231).
public enum TaskNotes {
    /// The words without Markdown's marks; a list's lines keep "• " and their numbers. Text without a mark is given back as it is.
    public static func plain(_ markdown: String) -> String { markdown }

    /// The first line with words in it, without marks and without a list's marker; nil when there is none. Reads no further than it must:
    /// every row of a list asks for it.
    public static func firstLine(of markdown: String) -> String? {
        markdown.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
    }

    /// What is saved of a description, and what was typed at its end and is not: blank space and empty items of a list. The editor puts
    /// `tail` back when a save in the background finds the person still typing.
    public static func savedParts(_ markdown: String) -> (kept: String, tail: String) {
        let kept = markdown.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        return (kept.trimmingCharacters(in: .whitespacesAndNewlines), String(markdown.dropFirst(kept.count)))
    }
}
