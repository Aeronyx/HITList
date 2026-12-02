#if os(macOS)
import SwiftUI

/// Cards a person types in that live in a screen's own state rather than in `PopoutController`: the Flipboard's switch
/// and Switchboard cards (review 1 of brief 186, item 3). Each says while it is open (`countsAsOpenCard`), so the app's
/// question "is a card open?" (`AppUpdateRules.anyCardOpen`) counts it and Update and Restart does not end the app over
/// it. Nothing is kept; one id per screen, gone when its view goes.
@MainActor
enum OpenInlineCards {
    private static var open: Set<UUID> = []

    static var isAnyOpen: Bool { !open.isEmpty }

    static func set(_ id: UUID, open isOpen: Bool) {
        if isOpen { open.insert(id) } else { open.remove(id) }
    }
}

private struct CountsAsOpenCard: ViewModifier {
    let isOpen: Bool
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onChange(of: isOpen, initial: true) { _, open in OpenInlineCards.set(id, open: open) }
            .onDisappear { OpenInlineCards.set(id, open: false) }
    }
}

extension View {
    /// Says while this screen has a card open that a person may be typing in (`OpenInlineCards`).
    func countsAsOpenCard(_ isOpen: Bool) -> some View { modifier(CountsAsOpenCard(isOpen: isOpen)) }
}
#endif
