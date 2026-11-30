import SwiftUI

/// Which Switchboards are folded away to their headers on this device (brief 182, George 2026-11-30: "the only
/// Switchboard you can minimize is the Ungrouped one, which is annoying"). Like Ungrouped's fold (brief 126,
/// `FlipboardView.ungroupedFoldedKey`) it is the device's, never the model's: nothing synced, no schema. Kept in
/// `AppGroup.defaults` as the folded boards' ids, sorted and joined by commas, so `@AppStorage` holds it as a string.
/// A board not in it is open: a new board starts open. Only a board deleted on this device takes its fold with it
/// (`Flipboard.deleteSwitchboard`): a fold is never forgotten for a board the Flipboard can't see (an empty store after
/// Reset local cache, the in-memory fallback, a move between syncs), so a board that comes back with its id is folded
/// as it was left, and an id nobody sees again costs a few bytes (review 182, finding 1).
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
    }

    static func folded(after event: Event, wasFolded: Bool) -> Bool {
        switch event {
        case .toggle: !wasFolded
        case .lightTapped, .switchCardOpened, .switchLanded: false
        case .switchDropped: wasFolded
        }
    }
}


extension SwitchboardFolds {
    /// Whether a board's panel shows folded: folded, unless a switch's card is open on it here. Two Mac windows (or an
    /// iPad's two scenes) share the fold, so a board folded in one while a card is open on it in the other stays open
    /// there until the card closes (review 182, finding 8).
    static func showsFolded(isFolded: Bool, switchCardOnBoard: Bool) -> Bool { isFolded && !switchCardOnBoard }

    /// Whether a tap on a board's header (anywhere but its name and its lights) folds it: only with no card open on the
    /// Flipboard (a click then is a click away, as it always was), and never while the board's own card stands in the
    /// header's place.
    static func headerFolds(anyCardOpen: Bool, boardCardInHeader: Bool) -> Bool { !anyCardOpen && !boardCardInHeader }

    /// The rows' scroll requests kept while their boards show open: a row's request goes with the row, however the board
    /// came to show folded (its chevron, another window, a card closing on a board folded elsewhere), so a board opened
    /// by its chevron later starts at its first switch (review 182, second review).
    static func rowRequests<Request>(_ requests: [UUID: Request], openBoards: Set<UUID>) -> [UUID: Request] {
        requests.filter { openBoards.contains($0.key) }
    }
}

/// A Switchboard header's first line (review 182, finding 3): the name, hugging its words, then the fold (its 6 pt gap
/// and the chevron) taking the rest of the line at the name's full height. Its ideal width is the name's and the
/// fold's own, so `BoardHeaderLayout` gives the lights the room 0.9.19 gave them less the chevron and its gap. A name
/// too long for the line wraps where it did in 0.9.19 but for the chevron and its gap: the header behind the chevron
/// folds too, so the fold keeps no reserve of its own (review 182, second review).
struct SwitchboardTitleLayout: Layout {
    struct Arrangement: Equatable {
        var name: CGRect
        var fold: CGRect
        var size: CGSize
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let arrangement = arrange(width: bounds.width, subviews: subviews)
        for (subview, frame) in zip(subviews, [arrangement.name, arrangement.fold]) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), anchor: .topLeading,
                          proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }

    private func arrange(width: CGFloat?, subviews: Subviews) -> Arrangement {
        guard subviews.count >= 2 else { return Arrangement(name: .zero, fold: .zero, size: .zero) }
        let name = subviews[0]
        return Self.arrange(width: width, nameIdeal: name.sizeThatFits(.unspecified),
                            name: { name.sizeThatFits(ProposedViewSize(width: $0, height: nil)) },
                            fold: subviews[1].sizeThatFits(.unspecified))
    }

    /// The arithmetic, from the name's ideal size, what it answers when offered a width, and the fold's ideal size.
    /// `width` nil: the ideal line. Pure, so tests pin it.
    static func arrange(width: CGFloat?, nameIdeal: CGSize, name: (CGFloat) -> CGSize, fold: CGSize) -> Arrangement {
        guard let width else {
            let height = max(nameIdeal.height, fold.height)
            return Arrangement(name: CGRect(origin: .zero, size: CGSize(width: nameIdeal.width, height: height)),
                               fold: CGRect(x: nameIdeal.width, y: 0, width: fold.width, height: height),
                               size: CGSize(width: nameIdeal.width + fold.width, height: height))
        }
        let nameSize = nameIdeal.width + fold.width <= width ? nameIdeal : name(max(0, width - fold.width))
        let height = max(nameSize.height, fold.height)
        let nameWidth = min(nameSize.width, width)
        return Arrangement(name: CGRect(x: 0, y: 0, width: nameWidth, height: nameSize.height),
                           fold: CGRect(x: nameWidth, y: 0, width: max(0, width - nameWidth), height: height),
                           size: CGSize(width: width, height: height))
    }
}
