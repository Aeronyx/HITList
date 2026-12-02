#if os(macOS)
import SwiftUI

/// Cards a person types in that live in a screen's own state rather than in `PopoutController`: the Flipboard's switch
/// and Switchboard cards (review 1 of brief 186, item 3). Each says while it is open (`countsAsOpenCard`), so the app's
/// question "is a card open?" (`AppUpdateRules.anyCardOpen`) counts it and Update and Restart does not end the app over
/// it. Nothing is kept; one id per screen, gone when its view goes.
@MainActor
enum OpenInlineCards {
    /// Observed (round 3): a view that asks redraws when a card opens or closes.
    @MainActor @Observable
    final class Registry {
        fileprivate(set) var open: Set<UUID> = []
    }

    static let registry = Registry()

    static var isAnyOpen: Bool { !registry.open.isEmpty }

    /// Tests: forget every card (a failure part-way never leaves "open" for later tests).
    static func reset() {
        if !registry.open.isEmpty { registry.open = [] }
    }

    /// Written only when it changes, so the views that read it are told only then.
    static func set(_ id: UUID, open isOpen: Bool) {
        if isOpen, !registry.open.contains(id) { registry.open.insert(id) }
        if !isOpen, registry.open.contains(id) { registry.open.remove(id) }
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
