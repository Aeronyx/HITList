#if os(macOS)
import SwiftUI

/// Cards a person types in that live in a screen's own state rather than in `PopoutController`: the Flipboard's switch
/// and Switchboard cards (review 1 of brief 186, item 3), and Settings → Data's Todoist cards and import (brief 197).
/// Each says while it is open (`countsAsOpenCard`), so the app's question "is a card open?"
/// (`AppUpdateRules.anyCardOpen`) counts it and Update and Restart does not end the app over it. Nothing is kept.
///
/// Two ways in:
/// - `countsAsOpenCard(_:)`: one id per screen, open while its view says so, gone when its view goes.
/// - `countsAsOpenCard(while:_:)`: an owner that may outlive its view (an import runs on after its page is left),
///   held weakly and counted while it is alive and its own question says so. Its view's going does not forget it; the
///   owner's going does.
@MainActor
enum OpenInlineCards {
    /// An owner and its question, held weakly.
    struct Held {
        weak var owner: AnyObject?
        let holds: @MainActor (AnyObject) -> Bool

        var isOpen: Bool { owner.map(holds) ?? false }
    }

    /// Observed (round 3): a view that asks redraws when a card opens or closes, and (brief 197) when a held owner's
    /// answer changes, since asking reads the owner's own observed state.
    @MainActor @Observable
    final class Registry {
        fileprivate(set) var open: Set<UUID> = []
        fileprivate(set) var held: [ObjectIdentifier: Held] = [:]
    }

    static let registry = Registry()

    static var isAnyOpen: Bool {
        !registry.open.isEmpty || registry.held.values.contains { $0.isOpen }
    }

    /// Tests: forget every card (a failure part-way never leaves "open" for later tests).
    static func reset() {
        if !registry.open.isEmpty { registry.open = [] }
        if !registry.held.isEmpty { registry.held = [:] }
    }

    /// Written only when it changes, so the views that read it are told only then.
    static func set(_ id: UUID, open isOpen: Bool) {
        if isOpen, !registry.open.contains(id) { registry.open.insert(id) }
        if !isOpen, registry.open.contains(id) { registry.open.remove(id) }
    }

    /// Counts `owner` as an open card whenever `holds` says so, for as long as it lives. Asking again for the same owner
    /// changes nothing; owners that are gone are forgotten here (never while the question is asked).
    static func hold<Owner: AnyObject>(_ owner: Owner, while holds: @escaping @MainActor (Owner) -> Bool) {
        let key = ObjectIdentifier(owner)
        if let existing = registry.held[key], existing.owner === owner { return }
        var next = registry.held.filter { $0.value.owner != nil }
        next[key] = Held(owner: owner, holds: { ($0 as? Owner).map(holds) ?? false })
        registry.held = next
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

private struct HoldsAsOpenCard<Owner: AnyObject>: ViewModifier {
    let owner: Owner
    let holds: @MainActor (Owner) -> Bool

    func body(content: Content) -> some View {
        content.onAppear { OpenInlineCards.hold(owner, while: holds) }
    }
}

extension View {
    /// Says while this screen has a card open that a person may be typing in (`OpenInlineCards`).
    func countsAsOpenCard(_ isOpen: Bool) -> some View { modifier(CountsAsOpenCard(isOpen: isOpen)) }

    /// Says while `owner` holds something a relaunch would lose, for as long as `owner` lives, also after this view
    /// goes (a running import). `holds` asks the owner itself; it must not capture it.
    func countsAsOpenCard<Owner: AnyObject>(while owner: Owner, _ holds: @escaping @MainActor (Owner) -> Bool) -> some View {
        modifier(HoldsAsOpenCard(owner: owner, holds: holds))
    }
}

extension TodoistImportModel {
    /// What Update and Restart must not relaunch over (brief 197, F3): the token's card open (a pasted token is in
    /// memory only), the import's preview, a read of the account, an import between its batches. Settings → Data's
    /// `ExportImportGroup` counts it with `.countsAsOpenCard(while: todoist) { $0.wouldLoseOnRestart }`.
    var wouldLoseOnRestart: Bool { showToken || plan != nil || isBusy }
}
#endif
