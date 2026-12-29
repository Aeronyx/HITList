import SwiftUI
import SwiftData
import XCTest
@testable import HITList
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// A page of the app in a window, its list read as the platform draws it, for `ListPlaceKeeperTests`: the rows' places come from the
/// collection view or the table themselves, never from the keeper that is tested.
@MainActor
final class PlaceStage {
    @MainActor @Observable
    final class Shown { var item: SidebarItem = .today }

    private struct Host: View {
        let shown: Shown
        var body: some View {
            #if os(macOS)
            NavigationStack { ListScreen(item: shown.item) } // the detail column: one screen from list to list
            #else
            ZStack { NavigationStack { ListScreen(item: shown.item) }.id(shown.item) } // a tab: a page of its own
            #endif
        }
    }

    /// A section of a list: which one it is (the iPhone counts them), and how many headers, its own among them, and rows of other
    /// sections stand above its first row (the Mac's table counts those).
    struct Section {
        let index: Int
        let headers: Int
        let rowsBefore: Int
    }

    /// The uppermost row in sight, and how far under the top of the page it begins. Not so many points down the page: those above it that
    /// were never on the screen are as tall as the list guesses.
    struct First: Equatable {
        let path: IndexPath
        let drop: CGFloat
    }

    let popouts = PopoutController()
    private let shown = Shown()
    private let container: ModelContainer
    #if os(macOS)
    private var window: NSWindow?
    #else
    private var window: UIWindow?
    #endif
    private var observer: CFRunLoopObserver?

    init(_ container: ModelContainer) { self.container = container }

    /// The page the keeper calls the one on show.
    var keeper: ListPlaceView? { PagePlaces.shared.live }

    func show(_ item: SidebarItem) {
        shown.item = item
        if window == nil { open(Host(shown: shown).environment(popouts).modelContainer(container)) }
    }

    func open(_ view: some View) {
        #if os(macOS)
        let controller = NSHostingController(rootView: view.frame(width: 900, height: 640))
        controller.sizingOptions = []
        let window = NSWindow(contentViewController: controller)
        window.styleMask = [.titled, .closable, .resizable]
        window.isReleasedWhenClosed = false
        window.setFrame(NSRect(x: -4000, y: -4000, width: 900, height: 700), display: true)
        window.setFrameOrigin(NSPoint(x: -4000, y: -4000))
        window.orderFrontRegardless()
        self.window = window
        #else
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return XCTFail("no scene") }
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        window.layoutIfNeeded()
        self.window = window
        #endif
    }

    func close() {
        if let observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
        observer = nil
        #if os(macOS)
        window?.contentViewController = nil
        window?.close()
        #else
        window?.isHidden = true
        window?.rootViewController = nil
        #endif
        window = nil
    }

    func wait(_ seconds: TimeInterval) {
        #if os(macOS)
        EventLoop.wait(seconds)
        #else
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        #endif
    }

    /// Waits for something, ten seconds at most.
    func wait(until isSo: () -> Bool) {
        for _ in 0..<200 where !isSo() { wait(0.05) }
    }

    /// What `read` says after each frame has been handed to the screen, for as long as `work` and then `seconds` take.
    func everyFrame(for seconds: TimeInterval, _ read: @escaping @MainActor () -> CGFloat?, during work: () -> Void) -> [CGFloat] {
        var said: [CGFloat] = []
        // After Core Animation's own observer (order 2,000,000), which commits what was laid out in this turn of the loop.
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 2_000_001) { _, _ in
            MainActor.assumeIsolated { if let value = read() { said.append(value) } }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        self.observer = observer
        work()
        wait(seconds)
        CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes)
        self.observer = nil
        return said
    }

    // MARK: - A page without rows

    #if os(macOS)
    /// The tallest scroll view that is no list's: the Flipboard's tiles, the Week layout's hours.
    private var page: NSScrollView? {
        window?.contentView.map(all)?.compactMap { $0 as? NSScrollView }.filter { !($0.documentView is NSTableView) }
            .max { $0.frame.height * ($0.documentView?.frame.height ?? 0) < $1.frame.height * ($1.documentView?.frame.height ?? 0) }
    }
    var pageTop: CGFloat? { page.map { $0.contentView.bounds.minY + $0.contentInsets.top } }
    func scrollPage(to top: CGFloat) {
        guard let page else { return }
        page.contentView.scroll(to: NSPoint(x: 0, y: top - page.contentInsets.top))
        page.reflectScrolledClipView(page.contentView)
    }
    #else
    private var pages: [UIScrollView] { window.map(all)?.compactMap { $0 as? UIScrollView }.filter { !($0 is UICollectionView) } ?? [] }
    /// The tallest scroll view that is no list's: the Flipboard's tiles, the Week layout's hours.
    private var page: UIScrollView? { pages.max { $0.bounds.height * $0.contentSize.height < $1.bounds.height * $1.contentSize.height } }
    var pageTop: CGFloat? { page.map { $0.contentOffset.y + $0.adjustedContentInset.top } }
    func scrollPage(to top: CGFloat) { if let page { page.contentOffset.y = top - page.adjustedContentInset.top } }

    /// Upcoming's week strip: how far along it is, and the year it can show.
    var strip: (at: CGFloat, length: CGFloat)? {
        pages.max { $0.contentSize.width < $1.contentSize.width }.map { ($0.contentOffset.x, $0.contentSize.width) }
    }
    #endif

    // MARK: - The list

    #if os(macOS)
    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }

    var table: NSTableView? { window?.contentView.map(all)?.compactMap { $0 as? NSTableView }.first }
    private var scroll: NSScrollView? { table?.enclosingScrollView }

    /// How far down the page is scrolled: 0 at its top.
    var top: CGFloat { scroll.map { $0.contentView.bounds.minY + $0.contentInsets.top } ?? .nan }
    var lowestTop: CGFloat {
        guard let scroll, let table else { return .nan }
        return max(0, table.frame.height + scroll.contentInsets.bottom + scroll.contentInsets.top - scroll.contentView.bounds.height)
    }
    var rowCounts: [Int] { table.map { [$0.numberOfRows] } ?? [] }

    func scrollTo(_ top: CGFloat) {
        guard let scroll else { return }
        scroll.contentView.scroll(to: NSPoint(x: 0, y: top - scroll.contentInsets.top))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    /// How far under the top of the page a row stands.
    func drop(row: Int, of section: Section) -> CGFloat? {
        let index = section.rowsBefore + section.headers + row
        guard let table, table.numberOfRows > index else { return nil }
        return table.rect(ofRow: index).minY - top
    }

    func drop(headerOf section: Section) -> CGFloat? { drop(row: -1, of: section) }

    var first: First? {
        guard let table, let clip = scroll?.contentView else { return nil }
        let rows = table.rows(in: clip.bounds), top = top
        return (rows.lowerBound..<rows.upperBound).first { table.rect(ofRow: $0).maxY > top + 1 }
            .map { First(path: [0, $0], drop: table.rect(ofRow: $0).minY - top) }
    }
    #else
    private func all(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(all) }

    /// The page on show's: the last, where one that leaves is still there.
    var list: UICollectionView? { window.map(all)?.compactMap { $0 as? UICollectionView }.last }

    var top: CGFloat { list.map { $0.contentOffset.y + $0.adjustedContentInset.top } ?? .nan }
    var lowestTop: CGFloat {
        list.map { max(0, $0.contentSize.height + $0.adjustedContentInset.top + $0.adjustedContentInset.bottom - $0.bounds.height) } ?? .nan
    }
    var rowCounts: [Int] { list.map { list in (0..<list.numberOfSections).map(list.numberOfItems(inSection:)) } ?? [] }

    func scrollTo(_ top: CGFloat) {
        guard let list else { return }
        list.contentOffset.y = top - list.adjustedContentInset.top
        list.layoutIfNeeded()
    }

    func drop(row: Int, of section: Section) -> CGFloat? {
        guard let list, list.numberOfSections > section.index, list.numberOfItems(inSection: section.index) > row else { return nil }
        return list.layoutAttributesForItem(at: IndexPath(item: row, section: section.index)).map { $0.frame.minY - top }
    }

    /// Where the header stands by itself, not where it is held at the top of the screen: right above its first row.
    func drop(headerOf section: Section) -> CGFloat? {
        guard let list, list.numberOfSections > section.index,
              let header = list.collectionViewLayout.layoutAttributesForSupplementaryView(ofKind: UICollectionView.elementKindSectionHeader,
                                                                                          at: IndexPath(item: 0, section: section.index))
        else { return nil }
        return drop(row: 0, of: section).map { $0 - header.frame.height } ?? header.frame.minY - top
    }

    var first: First? {
        guard let list else { return nil }
        let top = top
        return list.indexPathsForVisibleItems.sorted().lazy.compactMap { path in
            list.layoutAttributesForItem(at: path).flatMap { $0.frame.maxY > top + 1 ? First(path: path, drop: $0.frame.minY - top) : nil }
        }.first
    }

    /// The bar's height: with the large title in it, or without.
    var barHeight: CGFloat { window.map(all)?.compactMap { $0 as? UINavigationBar }.last?.frame.height ?? 0 }
    #endif
}
