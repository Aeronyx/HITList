import Foundation

/// Which Switchboards are folded away to their headers on this device (brief 182, George 2026-11-30: "the only
/// Switchboard you can minimize is the Ungrouped one, which is annoying"). Like Ungrouped's fold (brief 126,
/// `FlipboardView.ungroupedFoldedKey`) it is the device's, never the model's: nothing synced, no schema. Kept in
/// `AppGroup.defaults` as the folded boards' ids, sorted and joined by commas, so `@AppStorage` holds it as a string.
/// A board not in it is open: a new board starts open. A board that goes takes its fold with it
/// (`Flipboard.deleteSwitchboard` here, `keeping` for one deleted on another device).
struct SwitchboardFolds: Equatable {
    static let key = "flipboard.foldedSwitchboards"
    private(set) var ids: Set<UUID>

    init(_ ids: Set<UUID> = []) { self.ids = ids }

    /// What is stored; anything that isn't a board's id is passed over.
    init(stored: String) {
        ids = Set(stored.split(separator: ",").compactMap { UUID(uuidString: $0.trimmingCharacters(in: .whitespaces)) })
    }

    var stored: String { ids.map(\.uuidString).sorted().joined(separator: ",") }

    func isFolded(_ board: UUID) -> Bool { ids.contains(board) }

    func setting(_ board: UUID, folded: Bool) -> SwitchboardFolds {
        var next = self
        if folded { next.ids.insert(board) } else { next.ids.remove(board) }
        return next
    }

    /// Only the folds of the boards still there.
    func keeping(_ boards: some Sequence<UUID>) -> SwitchboardFolds {
        SwitchboardFolds(ids.intersection(boards))
    }

    static func load(from defaults: UserDefaults = AppGroup.defaults) -> SwitchboardFolds {
        SwitchboardFolds(stored: defaults.string(forKey: key) ?? "")
    }

    /// Nothing folded leaves nothing behind.
    static func save(_ folds: SwitchboardFolds, to defaults: UserDefaults = AppGroup.defaults) {
        if folds.ids.isEmpty {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(folds.stored, forKey: key)
        }
    }

    /// A deleted board's fold goes with it.
    static func forget(_ board: UUID, in defaults: UserDefaults = AppGroup.defaults) {
        let folds = load(from: defaults)
        guard folds.isFolded(board) else { return }
        save(folds.setting(board, folded: false), to: defaults)
    }

    /// What happens to a board, as the Ungrouped header decided it: whatever needs the row opens it.
    enum Event {
        /// Its chevron, or the rest of its header's line.
        case toggle
        /// A tap on one of its lights: open, the row at that switch.
        case lightTapped
        /// Add Switch… from its menu, or anything else that opens a switch's card on it.
        case switchCardOpened
        /// A switch saved from a card onto it (a loose one opens Ungrouped the same way).
        case switchLanded
        /// A switch dragged onto it: it stays as it was, its new light shows the switch arrived.
        case switchDropped
        /// Its own card (Edit…, Delete…, its name): in the header's place, the fold as it was.
        case boardCardOpened
    }

    static func folded(after event: Event, wasFolded: Bool) -> Bool {
        switch event {
        case .toggle: !wasFolded
        case .lightTapped, .switchCardOpened, .switchLanded: false
        case .switchDropped, .boardCardOpened: wasFolded
        }
    }
}
