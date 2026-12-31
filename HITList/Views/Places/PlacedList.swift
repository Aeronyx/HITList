import SwiftUI
#if os(iOS)
import UIKit
typealias PlacePlatformView = UIView
typealias PlacePlatformScroll = UIScrollView
#else
import AppKit
typealias PlacePlatformView = NSView
typealias PlacePlatformScroll = NSScrollView
#endif

/// A section as a list draws it: whether a header stands over it, and the names of its rows, in order.
struct PlaceSection: Equatable {
    let id: String
    var hasHeader = true
    let rows: [String]
}

/// A row of a list, or a section's header (`row` nil).
struct PlaceRow: Equatable {
    let section: Int
    let row: Int?
}

/// The scroll view behind a `List` or a `ScrollView`, as `ListPlaceView` needs it: a collection view or a table underneath, whose
/// sections and rows are the ones the page names (`draws`), or else a plain scroll view.
///
/// SwiftUI's own ways were measured in round 44 on iOS 27 and macOS 27: `ScrollPosition`, `scrollPosition(id:)` and
/// `defaultScrollAnchor` do nothing to a `List`; `ScrollViewReader.scrollTo` knows a row's top, middle and end but no place in
/// between on iOS, and lands hundreds of points off on the Mac at a launch.
///
/// Heights are measured down the content: `top` is where the content meets the upper edge of what can be seen, under the bars; 0 is
/// the page's very top.
@MainActor
final class PlacedList {
    /// Something moved the content, or changed how much there is of it.
    var onMove: () -> Void = {}
    var onResize: () -> Void = {}

    private let scroll: PlacePlatformScroll

    /// The one drawn over `view`, its background, in the page `view` belongs to: never another page's, which may still be fading out.
    static func over(_ view: PlacePlatformView, hasRows: Bool) -> PlacedList? {
        var below = view
        while let parent = below.superview {
            if let index = parent.subviews.firstIndex(of: below),
               let found = first(in: parent.subviews[(index + 1)...], hasRows: hasRows) { return PlacedList(found) }
            if isAWholePage(parent) { return nil }
            below = parent
        }
        return nil
    }

    /// The outermost scroll view among `views`.
    private static func first(in views: some Sequence<PlacePlatformView>, hasRows: Bool) -> PlacePlatformScroll? {
        var level = Array(views)
        while !level.isEmpty {
            for case let scroll as PlacePlatformScroll in level where drawsRows(scroll) == hasRows { return scroll }
            level = level.flatMap(\.subviews)
        }
        return nil
    }

    #if os(iOS)
    private var rows: UICollectionView? { scroll as? UICollectionView }
    private var watches: [NSKeyValueObservation] = []
    private static func drawsRows(_ scroll: UIScrollView) -> Bool { scroll is UICollectionView }
    private static func isAWholePage(_ view: UIView) -> Bool { view.next is UIViewController }

    private init(_ scroll: UIScrollView) {
        self.scroll = scroll
        watches = [
            scroll.observe(\.contentOffset) { [weak self] _, _ in
                MainActor.assumeIsolated {
                    self?.onMove()
                    self?.bringTitleOutAtTheTop()
                }
            },
            scroll.observe(\.contentSize) { [weak self] _, _ in MainActor.assumeIsolated { self?.onResize() } },
        ]
    }

    var isInWindow: Bool { scroll.window != nil && scroll.bounds.height > 0 }
    /// Under a finger, or still gliding from one.
    var isTouched: Bool { scroll.isTracking || scroll.isDragging || scroll.isDecelerating }
    /// A row is lit: its task is open.
    var hasSelection: Bool { !(rows?.indexPathsForSelectedItems ?? []).isEmpty }
    var height: CGFloat { scroll.bounds.height }

    /// What the bars cover at the top: more with the large title in full.
    var bars: CGFloat { scroll.adjustedContentInset.top }

    var top: CGFloat {
        get { scroll.contentOffset.y + bars }
        set { scroll.contentOffset.y = newValue - bars }
    }

    /// As far down as the content goes.
    var lowestTop: CGFloat {
        let insets = scroll.adjustedContentInset
        return max(0, scroll.contentSize.height + insets.top + insets.bottom - scroll.bounds.height)
    }

    func draws(_ sections: [PlaceSection]) -> Bool {
        guard let rows, rows.numberOfSections == sections.count else { return false }
        return sections.indices.allSatisfy { rows.numberOfItems(inSection: $0) == sections[$0].rows.count }
    }

    /// Where a row begins; a header where it stands when it isn't held at the top of the screen, which is what the layout says of it then.
    func y(of place: PlaceRow, in sections: [PlaceSection]) -> CGFloat? {
        guard let rows else { return nil }
        if let row = place.row { return rows.layoutAttributesForItem(at: IndexPath(item: row, section: place.section))?.frame.minY }
        let header = rows.layoutAttributesForSupplementaryElement(ofKind: UICollectionView.elementKindSectionHeader,
                                                                  at: IndexPath(item: 0, section: place.section))?.frame
        guard !sections[place.section].rows.isEmpty,
              let first = rows.layoutAttributesForItem(at: IndexPath(item: 0, section: place.section))?.frame else { return header?.minY }
        return first.minY - (header?.height ?? 0)
    }

    /// Roughly to a row, as far as its place can be told before anything is built, so that the rows around it are built and not those at
    /// the top of the page first. (Not by `scrollToItem`: the collection view goes back to that row later, at the next change of a list
    /// that no finger has scrolled since.)
    func approach(_ place: PlaceRow, in sections: [PlaceSection]) {
        if let y = y(of: place, in: sections) { top = y }
    }

    /// The rows in sight, partly too, the uppermost first, and where each begins.
    func rowsInSight(of sections: [PlaceSection]) -> [(id: String, y: CGFloat)] {
        guard let rows else { return [] }
        let top = top
        return rows.indexPathsForVisibleItems.sorted().compactMap { path in
            // Of a list in the middle of a change some of what is in sight may be of the rows before it.
            guard sections.indices.contains(path.section), sections[path.section].rows.indices.contains(path.item),
                  let frame = rows.layoutAttributesForItem(at: path)?.frame, frame.maxY > top + 1 else { return nil }
            return (sections[path.section].rows[path.item], frame.minY)
        }
    }

    func layOut() { scroll.layoutIfNeeded() }
    /// The title takes the size that goes with where the page is now: `bars`.
    func layOutBars() { page?.navigationController?.view.layoutIfNeeded() }
    func still(_ work: () -> Void) { UIView.performWithoutAnimation(work) }

    func goToTop() { if top > 0.5 { bringTitleOut() } }

    /// Scrolls there, where the bars will cover so much (`bars`).
    func glide(to top: CGFloat, under bars: CGFloat) {
        isOnItsWayToTheTop = top == 0
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: top - bars), animated: true)
    }

    private var page: UIViewController? {
        sequence(first: scroll as UIResponder, next: \.next).lazy.compactMap { $0 as? UIViewController }.first
    }

    private var isOnItsWayToTheTop = false

    /// A page scrolled down has the small title, and its rows end their way up under that: only then does the large one come out. (Sent
    /// farther up than the rows go, they come to rest somewhere else, as the bar grows on the way.)
    private func bringTitleOutAtTheTop() {
        guard isOnItsWayToTheTop else { return }
        if scroll.isTracking { isOnItsWayToTheTop = false }
        guard isOnItsWayToTheTop, top <= 0.5 else { return }
        isOnItsWayToTheTop = false
        DispatchQueue.main.async { [self] in
            MainActor.assumeIsolated {
                guard top <= 0.5, !scroll.isTracking else { return }
                UIView.animate(withDuration: HITMotion.Role.enter.arrival, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) { self.bringTitleOut() }
            }
        }
    }

    /// Pulled down farther than it goes, as by a finger, a page shows its large title in full.
    private func bringTitleOut() {
        scroll.contentOffset.y = -bars - 200
        layOutBars()
        scroll.contentOffset.y = -bars
    }

    static var reducesMotion: Bool { UIAccessibility.isReduceMotionEnabled }
    #else
    private var table: NSTableView? { scroll.documentView as? NSTableView }
    private var clip: NSClipView { scroll.contentView }
    private static func drawsRows(_ scroll: NSScrollView) -> Bool { scroll.documentView is NSTableView }
    private static func isAWholePage(_ view: NSView) -> Bool { view.nextResponder is NSViewController }
    /// Between the first and the last event of a scroll by the trackpad.
    private(set) var isTouched = false
    private let observers = ListCacheTokens()

    private init(_ scroll: NSScrollView) {
        self.scroll = scroll
        scroll.contentView.postsBoundsChangedNotifications = true
        scroll.documentView?.postsFrameChangedNotifications = true
        // While our own table changes its rows it moves the list itself, and says when it is through.
        observe(NSView.boundsDidChangeNotification, of: scroll.contentView) { if !$0.isInChange { $0.onMove() } }
        observe(NSView.frameDidChangeNotification, of: scroll.documentView) { if !$0.isInChange { $0.onResize() } }
        observe(TaskTableScrollView.hasChanged, of: scroll) { $0.onResize() }
        observe(NSScrollView.willStartLiveScrollNotification, of: scroll) { $0.isTouched = true }
        observe(NSScrollView.didEndLiveScrollNotification, of: scroll) { $0.isTouched = false }
    }

    private func observe(_ name: Notification.Name, of object: AnyObject?, _ work: @escaping @MainActor (PlacedList) -> Void) {
        observers.list.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { if let self { work(self) } }
        })
    }

    private var isInChange: Bool { (scroll as? TaskTableScrollView)?.isInChange ?? false }

    var isInWindow: Bool { scroll.window != nil && clip.bounds.height > 0 }
    var hasSelection: Bool { (table?.numberOfSelectedRows ?? 0) > 0 }
    var height: CGFloat { clip.bounds.height }

    var bars: CGFloat { scroll.contentInsets.top }

    var top: CGFloat {
        get { clip.bounds.minY + bars }
        set {
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: newValue - bars))
            scroll.reflectScrolledClipView(clip)
        }
    }

    var lowestTop: CGFloat {
        var end = clip.bounds
        end.origin.y = scroll.documentView?.frame.height ?? 0
        return max(0, clip.constrainBoundsRect(end).minY + bars)
    }

    /// A header is a row of the table like any other. A section without one has an empty row in its place in the system's list (macOS 27), or
    /// none; in ours (`TaskTable`) it has one unless it is the first. The number of rows tells (`draws`).
    private enum EmptyHeaders { case rows, gaps, nothing }
    private var emptyHeaders = EmptyHeaders.rows
    private func headerRows(_ index: Int, of sections: [PlaceSection]) -> Int {
        sections[index].hasHeader || emptyHeaders == .rows || (emptyHeaders == .gaps && index > 0) ? 1 : 0
    }

    private func index(of place: PlaceRow, in sections: [PlaceSection]) -> Int {
        let before = (0..<place.section).reduce(0) { $0 + sections[$1].rows.count + headerRows($1, of: sections) }
        return before + (place.row.map { $0 + headerRows(place.section, of: sections) } ?? 0)
    }

    func draws(_ sections: [PlaceSection]) -> Bool {
        guard let table else { return false }
        switch table.numberOfRows - sections.reduce(0, { $0 + $1.rows.count }) {
        case sections.count: emptyHeaders = .rows
        case sections.count - (sections.first?.hasHeader == false ? 1 : 0): emptyHeaders = .gaps
        case sections.count(where: \.hasHeader): emptyHeaders = .nothing
        default: return false
        }
        return true
    }

    func y(of place: PlaceRow, in sections: [PlaceSection]) -> CGFloat? {
        let index = index(of: place, in: sections)
        guard let table, index < table.numberOfRows else { return nil }
        return table.rect(ofRow: index).minY
    }

    /// The table knows where a row is before it has built it.
    func approach(_ place: PlaceRow, in sections: [PlaceSection]) {}

    func rowsInSight(of sections: [PlaceSection]) -> [(id: String, y: CGFloat)] {
        guard let table else { return [] }
        let top = top, inSight = table.rows(in: clip.bounds)
        var index = 0
        var found: [(id: String, y: CGFloat)] = []
        for (number, section) in sections.enumerated() {
            index += headerRows(number, of: sections)
            for row in section.rows {
                defer { index += 1 }
                guard inSight.contains(index) else { continue }
                let frame = table.rect(ofRow: index)
                if frame.maxY > top + 1 { found.append((row, frame.minY)) }
            }
        }
        return found
    }

    func layOut() { scroll.layoutSubtreeIfNeeded() }
    func layOutBars() {}
    func still(_ work: () -> Void) { NSAnimationContext.runAnimationGroup { $0.duration = 0; work() } }
    func goToTop() { if top > 0.5 { top = 0 } }

    func glide(to top: CGFloat, under bars: CGFloat) {
        let place = NSPoint(x: clip.bounds.minX, y: top - bars)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            clip.animator().setBoundsOrigin(place)
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                if let self { self.scroll.reflectScrolledClipView(self.clip) }
            }
        }
    }

    static var reducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    #endif
}
