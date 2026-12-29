#if os(macOS)
import AppKit
import SwiftUI

/// Behind the "Add task" of a list or of a day on Upcoming's board, on the Mac: moves the list where the open card needs it, by what is
/// missing and no more, and never otherwise (round 44; George: "the task box pops up hidden beneath the bottom until you scroll", "a bit
/// too jumpy when adding/completing tasks").
///
/// It acts when its place in the list changes, in the same moment, so the list and what moves in it are drawn as one: no timer, nothing
/// at rest, nothing while the person scrolls.
struct InlineCardInView: NSViewRepresentable {
    enum Place: Equatable {
        /// `room`: what the row has under the card (`InlineAddRow.room`).
        case list(room: CGFloat)
        case boardColumn
    }
    let place: Place
    let isOpen: Bool

    func makeNSView(context: Context) -> InlineCardKeeper { place == .boardColumn ? ColumnCardKeeper() : ListCardKeeper() }

    func updateNSView(_ keeper: InlineCardKeeper, context: Context) {
        if case .list(let room) = place { keeper.room = room }
        keeper.isOpen = isOpen
        keeper.reducesMotion = context.environment.accessibilityReduceMotion
    }
}

class InlineCardKeeper: NSView {
    fileprivate(set) var isOpen = false
    fileprivate(set) var reducesMotion = false
    fileprivate(set) var room: CGFloat = 0
    /// Where it is in the list, as last seen here.
    fileprivate var place: NSRect = .zero
    fileprivate var isScrolling = false
    /// The view that the list moves, with this one in it.
    fileprivate weak var carrier: NSView?
    private var observers: [NSObjectProtocol] = []

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        carrier = nil
        guard window != nil, let list = enclosingScrollView, let carrier = findCarrier() else { return }
        self.carrier = carrier
        place = currentPlace(in: list)
        isScrolling = false
        carrier.postsFrameChangedNotifications = true
        observe(NSView.frameDidChangeNotification, of: carrier) { keeper in
            guard let list = keeper.enclosingScrollView else { return }
            let before = keeper.place
            keeper.place = keeper.currentPlace(in: list)
            keeper.moved(from: before, in: list)
        }
        observe(NSScrollView.willStartLiveScrollNotification, of: list) { $0.isScrolling = true }
        observe(NSScrollView.didEndLiveScrollNotification, of: list) { $0.isScrolling = false }
    }

    private func observe(_ name: Notification.Name, of object: NSView, _ act: @escaping @MainActor (InlineCardKeeper) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { if let self { act(self) } }
        })
    }

    private func currentPlace(in list: NSScrollView) -> NSRect {
        guard let carrier, let document = list.documentView else { return .zero }
        return carrier.convert(carrier.bounds, to: document)
    }

    fileprivate func findCarrier() -> NSView? { superview }
    fileprivate func moved(from before: NSRect, in list: NSScrollView) {}

    fileprivate func scroll(_ list: NSScrollView, to y: CGFloat) {
        list.contentView.scroll(to: NSPoint(x: list.contentView.bounds.minX, y: y))
        list.reflectScrolledClipView(list.contentView)
    }
}

/// In a list. AppKit puts the rows of a changed list in their new places at once and has Core Animation draw their way there. It does
/// nothing for a card at the foot, which each added task pushed one row further out of the window; and when a row goes from the foot of
/// a list it takes the list's length back step by step, on a clock of its own, so that the rows that should have stood still trembled by
/// up to 3 pt. Here the list is given its final place in the same moment as its rows, once, and is drawn on its way there with the rows'
/// own animation. The two cancel out for all that stands still, to the pixel, at any speed.
private final class ListCardKeeper: InlineCardKeeper {
    /// Between the row's foot and the window's when the card stands `HITSpacing.l` clear of it: `InlineAddRow` has 13 pt and its room
    /// under the card.
    private var margin: CGFloat { HITSpacing.l - 13 - room }
    /// What the list has under its last row, once a change of its rows has told.
    private var foot: CGFloat?

    override func findCarrier() -> NSView? {
        var view = superview
        while let current = view, !(current is NSTableRowView) { view = current.superview }
        return view
    }

    override func moved(from before: NSRect, in list: NSScrollView) {
        guard let row = carrier, let table = list.documentView as? NSTableView, table.numberOfRows > 0 else { return }
        let clip = list.contentView, now = clip.bounds.minY, height = clip.bounds.height
        let lastRow = table.rect(ofRow: table.numberOfRows - 1).maxY
        let moved = place.minY - before.minY
        // While rows go, the list is as long as it was before, and then shrinks step by step.
        if moved >= 0 || foot == nil { foot = max(0, table.frame.height - lastRow + min(0, moved)) }
        guard !isScrolling, before.height > 0 else { return }
        let end = max(-list.contentInsets.top, lastRow + (foot ?? 0) + list.contentInsets.bottom - height)

        // The rows' own way to their new places. Without one they are there already, and so is the list.
        let rows = moved == 0 ? nil : row.layer?.animation(forKey: "position") as? CABasicAnimation
        if moved != 0, rows == nil { return }

        var next = min(now, end)
        if isOpen, before.minY < now + height {
            /// What the window has under the card, before and after.
            let had = now + height - margin - before.maxY, left = now + height - margin - place.maxY
            if left < 0, moved > 0 || place.height > before.height {
                // A task added above a card that has no room to go down: the card stands still and the rows above it rise. A card that
                // has grown takes what it is short of. Its title never goes over the top.
                next = max(now, min(now + max(-left, moved), end, place.minY - list.contentInsets.top))
            } else if moved < 0, had < -moved {
                // And back: one completed above a card at the window's foot, the card stands still and the rows above it come down.
                next = max(-list.contentInsets.top, min(next, now + moved))
            }
        }
        if next != now {
            // In its place at once: the table changes its rows inside an animation, which the list would take part in twice.
            NSAnimationContext.beginGrouping()
            NSAnimationContext.current.duration = 0
            NSAnimationContext.current.allowsImplicitAnimation = false
            scroll(list, to: next)
            NSAnimationContext.endGrouping()
        }

        let seen = clip.layer?.presentation()?.bounds.minY ?? next
        // A card that has closed at the foot took its height from the list, which AppKit moved back at once: that much is drawn too.
        let closed = max(0, before.height - place.height)
        guard abs(seen - next) > 0.5, next != now || abs(seen - next) <= closed + 0.5 else { return }
        let way = CABasicAnimation(keyPath: "bounds.origin.y")
        if let rows {
            way.duration = rows.duration
            way.timingFunction = rows.timingFunction
        } else {
            guard !reducesMotion else { return }
            way.duration = HITMotion.Role.enter.arrival
            way.timingFunction = CAMediaTimingFunction(name: .easeOut)
        }
        way.isAdditive = true
        way.fromValue = seen - next
        way.toValue = 0
        way.fillMode = .backwards
        clip.layer?.add(way, forKey: "inlineCardInView")
    }
}

/// In a column of the board, which SwiftUI moves itself, a little at every frame: the column goes along by what the card is short of at
/// that frame. (Asked to scroll there on an animation of its own, it began a frame or two late, and the card went down and up again.)
private final class ColumnCardKeeper: InlineCardKeeper {
    override func moved(from before: NSRect, in list: NSScrollView) {
        let seen = list.contentView.bounds
        guard isOpen, !isScrolling, before.height > 0, place.minY > before.minY || place.height > before.height, before.minY < seen.maxY else { return }
        let next = min(seen.minY + place.maxY + UpcomingBoard.addCardMargin - seen.maxY, place.minY)
        if next > seen.minY { scroll(list, to: next) }
    }
}
#endif
