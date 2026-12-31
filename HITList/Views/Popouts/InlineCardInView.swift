#if os(macOS)
import AppKit
import SwiftUI

/// Behind the "Add task" of a day on Upcoming's board, on the Mac: moves the day's column where the open card needs it, by what is missing
/// and no more, and never otherwise (round 44; George: "the task box pops up hidden beneath the bottom until you scroll", "a bit too
/// jumpy when adding/completing tasks"). In a list the table does it itself (`TaskTableController.stand`).
///
/// It acts when its place in the column changes, in the same moment, so the column and what moves in it are drawn as one: no timer,
/// nothing at rest, nothing while the person scrolls. SwiftUI moves the column's cards itself, a little at every frame, and the column goes
/// along by what the card is short of at that frame. (Asked to scroll there on an animation of its own, it began a frame or two late, and
/// the card went down and up again.)
struct InlineCardInView: NSViewRepresentable {
    let isOpen: Bool

    func makeNSView(context: Context) -> InlineCardKeeper { InlineCardKeeper() }
    func updateNSView(_ keeper: InlineCardKeeper, context: Context) { keeper.isOpen = isOpen }
}

final class InlineCardKeeper: NSView {
    fileprivate var isOpen = false
    /// Where it is in the column, as last seen here.
    private var place: NSRect = .zero
    private var isScrolling = false
    private var observers: [NSObjectProtocol] = []

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        guard window != nil, let list = enclosingScrollView, let carrier = superview else { return }
        place = currentPlace(in: list)
        isScrolling = false
        carrier.postsFrameChangedNotifications = true
        observe(NSView.frameDidChangeNotification, of: carrier) { $0.moved() }
        observe(NSScrollView.willStartLiveScrollNotification, of: list) { $0.isScrolling = true }
        observe(NSScrollView.didEndLiveScrollNotification, of: list) { $0.isScrolling = false }
    }

    private func observe(_ name: Notification.Name, of object: NSView, _ act: @escaping @MainActor (InlineCardKeeper) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { if let self { act(self) } }
        })
    }

    private func currentPlace(in list: NSScrollView) -> NSRect {
        guard let carrier = superview, let document = list.documentView else { return .zero }
        return carrier.convert(carrier.bounds, to: document)
    }

    private func moved() {
        guard let list = enclosingScrollView else { return }
        let before = place, seen = list.contentView.bounds
        place = currentPlace(in: list)
        guard isOpen, !isScrolling, before.height > 0, place.minY > before.minY || place.height > before.height, before.minY < seen.maxY else { return }
        let next = min(seen.minY + place.maxY + UpcomingBoard.addCardMargin - seen.maxY, place.minY)
        guard next > seen.minY else { return }
        list.contentView.scroll(to: NSPoint(x: seen.minX, y: next))
        list.reflectScrolledClipView(list.contentView)
    }
}
#endif
