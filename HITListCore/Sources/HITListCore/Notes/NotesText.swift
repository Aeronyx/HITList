import Foundation

/// How a stretch of a description looks.
public struct NotesStyle: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let bold = NotesStyle(rawValue: 1)
    public static let italic = NotesStyle(rawValue: 2)
    public static let underline = NotesStyle(rawValue: 4)
    public static let strikethrough = NotesStyle(rawValue: 8)
    public static let code = NotesStyle(rawValue: 16)
}

/// A stretch of `NotesText.text` with a style, a link, or both. Never empty, never across a line's end; two never overlap.
public struct NotesSpan: Hashable, Sendable {
    /// UTF-16, as the text views count.
    public var range: NSRange
    public var style: NotesStyle
    /// The address a link opens.
    public var link: String?

    public init(range: NSRange, style: NotesStyle = [], link: String? = nil) {
        self.range = range
        self.style = style
        self.link = link
    }
}

/// A description as it is shown and written in: the words, without Markdown's marks, and what is styled (round 44, brief 231).
///
/// What is stored stays the one string it always was, as Markdown, so a description needs no new field, syncs as before and reads in
/// Todoist, Claude and an older HITList. A list's line begins with its level in tabs and its marker, as characters of the text:
/// `"\t" × level + "•\t"` or `"\t" × level + "3.\t"`.
public struct NotesText: Hashable, Sendable {
    public var text: String
    /// In the order of the text.
    public var spans: [NotesSpan]

    public init(text: String = "", spans: [NotesSpan] = []) {
        self.text = text
        self.spans = spans
    }

    /// The deepest level of a list's line; the first is 0.
    public static let deepestLevel = 4

    /// Reads what is stored. Lenient: what is no Markdown is words.
    public init(markdown: String) {
        // The contract alone: brief 231 writes the reader.
        self.init(text: markdown)
    }

    /// What to store, given what was stored: every line that has not changed since keeps its own bytes, so a description nobody touched
    /// is never rewritten.
    public func markdown(over original: String) -> String {
        // The contract alone: brief 231 writes the writer.
        text
    }
}
