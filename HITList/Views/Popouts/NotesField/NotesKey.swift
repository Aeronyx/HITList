import SwiftUI
import HITListCore

/// The keys of a description (round 44, brief 232), each with its line in the table of Settings (`HITShortcuts`), where its keys are
/// written once. Return, Backspace and what is typed are the text's own (`NotesEditor`).
enum NotesKey: String, CaseIterable {
    case bold, italic, underline, strikethrough, bullets, numbers, indent, outdent, pasteLetters, confirm

    var shortcut: HITShortcut {
        switch self {
        case .bold: HITShortcuts.notesBold
        case .italic: HITShortcuts.notesItalic
        case .underline: HITShortcuts.notesUnderline
        case .strikethrough: HITShortcuts.notesStrikethrough
        case .bullets: HITShortcuts.notesBullets
        case .numbers: HITShortcuts.notesNumbers
        case .indent: HITShortcuts.notesIndent
        case .outdent: HITShortcuts.notesOutdent
        case .pasteLetters: HITShortcuts.notesPasteLetters
        case .confirm: HITShortcuts.notesConfirm
        }
    }

    /// "Bold (⌘B)", for the pointer resting on a button.
    var help: String { shortcut.title + (shortcut.shortcut.map { " (\(HITShortcuts.symbols($0)))" } ?? "") }

    #if os(iOS)
    var input: String { shortcut.shortcut.map { String($0.key.character) } ?? "" }

    var modifiers: UIKeyModifierFlags {
        let modifiers = shortcut.shortcut?.modifiers ?? []
        var flags: UIKeyModifierFlags = []
        if modifiers.contains(.command) { flags.insert(.command) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        if modifiers.contains(.option) { flags.insert(.alternate) }
        return flags
    }
    #else
    /// The key an event presses, if it is one of these. The digits by their place on the keyboard: with Shift they type "&" and "*", and
    /// on a French one they are typed with Shift alone.
    static func pressed(_ event: NSEvent) -> NotesKey? {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        return allCases.first { key in
            guard let shortcut = key.shortcut.shortcut, flags == key.flags(shortcut.modifiers) else { return false }
            switch shortcut.key {
            case "7": return event.keyCode == 26
            case "8": return event.keyCode == 28
            case .return: return HighlightNSTextView.returnKeys.contains(event.keyCode)
            case .tab: return event.keyCode == 48
            default: return event.charactersIgnoringModifiers?.lowercased() == String(shortcut.key.character)
            }
        }
    }

    private func flags(_ modifiers: EventModifiers) -> NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers.contains(.command) { flags.insert(.command) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        if modifiers.contains(.option) { flags.insert(.option) }
        return flags
    }
    #endif
}
