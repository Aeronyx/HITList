import Foundation

/// A change to a description that a key or a button asks for: `replacement` takes the place of `range`, and the selection goes to
/// `selection` (UTF-16, in the text as it is afterwards). One step to undo.
public struct NotesEdit: Hashable, Sendable {
    public var range: NSRange
    public var replacement: NotesText
    public var selection: NSRange

    public init(range: NSRange, replacement: NotesText, selection: NSRange) {
        self.range = range
        self.replacement = replacement
        self.selection = selection
    }
}

/// A list's kind.
public enum NotesList: Hashable, Sendable { case bullet, number }

/// What the keys and the buttons of a description do, without a text view: each answers with the change to make, or nil for "do what a
/// text view does by itself" (round 44, brief 231 has the rules; the views of brief 232 ask here).
public enum NotesEditing {
    /// Return: splits a list's item and goes on with the list; on an empty item one level out, and at the first level the marker goes.
    public static func returnKey(in notes: NotesText, selection: NSRange) -> NotesEdit? { nil }

    /// Tab and Shift-Tab (`outward`) on a list's lines.
    public static func tab(in notes: NotesText, selection: NSRange, outward: Bool) -> NotesEdit? { nil }

    /// Backspace at the start of an item's words.
    public static func backspace(in notes: NotesText, selection: NSRange) -> NotesEdit? { nil }

    /// `character` as it is typed at `selection`: a space after a lone "-", "*" or "1." makes a list, a closing `**` makes bold.
    public static func typed(_ character: String, in notes: NotesText, selection: NSRange) -> NotesEdit? { nil }

    /// The lines of the selection become a list of `kind`, or plain lines when they all are one already.
    public static func toggle(_ kind: NotesList, in notes: NotesText, selection: NSRange) -> NotesEdit? { nil }

    /// The selection gets `style`, or loses it when all of it has it. Nil for an empty selection: the view keeps the style for what is typed next.
    public static func toggle(_ style: NotesStyle, in notes: NotesText, selection: NSRange) -> NotesEdit? { nil }

    /// Where the selection may be: never inside a list line's marker. `from` is where the caret was, so ← from an item's first letter
    /// goes to the end of the line above.
    public static func clamped(_ selection: NSRange, in notes: NotesText, from: NSRange?) -> NSRange { selection }

    /// The style and the list of what is typed at `selection` (all of a selection has it).
    public static func style(at selection: NSRange, in notes: NotesText) -> NotesStyle { [] }
    public static func list(at selection: NSRange, in notes: NotesText) -> NotesList? { nil }
}
