import SwiftUI
#if os(macOS)
import AppKit
#endif

/// A key that goes down in the window while a card that is a menu is open (the Mac).
enum PickerKey: Equatable {
    case up, down, left, right
    /// Return, Enter or the space bar.
    case pick
    case letter(Character)

    #if os(macOS)
    static let escape: UInt16 = 53, tab: UInt16 = 48

    /// Nil for a key that means nothing to a menu (a function key, a digit's sign).
    init?(_ event: NSEvent) {
        switch event.keyCode {
        case 126: self = .up
        case 125: self = .down
        case 123: self = .left
        case 124: self = .right
        case 36, 76, 49: self = .pick
        default:
            guard let letter = event.charactersIgnoringModifiers?.lowercased().first, letter.isLetter else { return nil }
            self = .letter(letter)
        }
    }

    /// Whether a text field in the card has more right to it: what is typed, and what moves its caret.
    static func isWriting(_ event: NSEvent) -> Bool { ![126, 125, 36, 76].contains(event.keyCode) }
    #endif
}

/// The window's keys while a card is open on the Mac (briefs 97 and 242). The picker layer sees every key before the window does
/// (`PickerLayerHost`). Escape closes the card, unless a step inside it has an Escape of its own. A card that is a menu, as the date menu
/// is, takes the other keys too: the title it was opened from keeps its caret and hears nothing until the menu has gone, as under any menu
/// of the Mac's. Nil on iPhone and iPad.
@MainActor final class PickerKeys {
    /// What Escape does instead of closing the card: a step goes back.
    var escape: (() -> Void)?
    /// Gives the card the keyboard itself, for a step that is written in (the time).
    var takeKeyboard: () -> Void = {}

    private var takers: [(id: AnyHashable, press: (PickerKey) -> Bool)] = []

    /// `press` gets the keys, and says whether it made something of one. The latest step to come has them: the one before it may take a
    /// moment to go.
    func take(by id: AnyHashable, _ press: @escaping (PickerKey) -> Bool) {
        if let index = takers.firstIndex(where: { $0.id == id }) { takers[index].press = press } else { takers.append((id, press)) }
    }

    func release(by id: AnyHashable) { takers.removeAll { $0.id == id } }

    /// The card is a menu: no plain key goes past it.
    var isMenu: Bool { !takers.isEmpty }

    @discardableResult
    func press(_ key: PickerKey) -> Bool { takers.last?.press(key) ?? false }

    func forget() {
        escape = nil
        takers = []
    }
}

extension EnvironmentValues {
    /// The open card's keys (the Mac's picker layer); nil on iPhone and iPad.
    @Entry var pickerKeys: PickerKeys?
    /// The card is a sheet from the bottom of an iPhone, which has the height: the card says how tall it is (`PickerCardHeightKey`).
    @Entry var pickerIsSheet = false
}
