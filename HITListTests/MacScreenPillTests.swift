import XCTest
import SwiftUI
import SwiftData
@testable import HITList

#if os(macOS)
import AppKit

/// Brief 184: the Mac toolbar's pill is the same on every screen. Each screen the sidebar opens (the four tabs, Upcoming
/// in both layouts, Search, a Group, Shared Tasks, a label, a saved filter, Completed) is hosted in a window of its own
/// with its toolbar, as the app's detail column hosts it, and the toolbar item that holds the bolt and the pill is
/// measured: the same size on every screen, and the same distance from the window's edge wherever the "+" follows it
/// (and wherever it does not). Upcoming's Layout button made its item 128.5 pt against every other screen's 95.
///
/// Round 40: the toolbar's last item pads its own trailing side to stand 26.7.1's 8 pt from the window's edge
/// (`TrailingEdgeInset`: nothing on macOS 26, 4 pt on 27.2.1, where the system's own inset is 4), so the item that holds
/// the pill is that much wider where no "+" follows it. On macOS 27 that padding was measured before the toolbar had
/// placed the item and came out 0 on some windows and 4 on others, in this test and in the app: the test now says
/// where the pill is drawn (its content, from the item's leading edge) and that the last item, the pill's or the
/// "+"'s, is drawn 8 pt from the edge.
@MainActor
final class MacScreenPillTests: XCTestCase {
    private struct Bar: CustomStringConvertible {
        let screen: String
        /// The bolt-and-pill item's frame in the window.
        let item: CGRect
        /// From the item's trailing edge to the window's.
        let trailingGap: CGFloat
        /// The "+"'s item where one follows it, and from its trailing edge to the window's.
        let plus: CGRect?
        let plusGap: CGFloat?

        var hasPlus: Bool { plus != nil }

        var description: String {
            String(format: "%@: item x %.1f w %.1f h %.1f, %.1f from the edge%@", screen, item.minX, item.width,
                   item.height, trailingGap,
                   plus.map { String(format: ", then the + (w %.1f, %.1f from the edge)", $0.width, plusGap ?? 0) } ?? ", last")
        }
    }

    private var container: ModelContainer!

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
    }

    override func tearDown() async throws {
        AppGroup.defaults.removeObject(forKey: UpcomingLayout.key)
        container = nil
    }

    func testThePillIsTheSameOnEveryScreen() throws {
        let context = container.mainContext
        let group = Project(name: "Work", colorHex: "#5E81F4", sortOrder: 0)
        let label = TaskLabel(name: "waiting")
        let filter = SavedFilter(name: "Focus", query: "p1", colorHex: "#E5484D", sortOrder: 0)
        context.insert(group)
        context.insert(label)
        context.insert(filter)
        try context.save()

        var bars: [Bar] = []
        let screens: [(String, SidebarItem)] = [
            ("inbox", .inbox), ("today", .today), ("upcoming", .upcoming), ("flipboard", .flipboard),
            ("search", .search), ("group", .project(group.id)), ("shared-tasks", .sharedTasks),
            ("label", .label(label.id)), ("filter", .filter(filter.id)), ("completed", .completed),
        ]
        AppGroup.defaults.set(UpcomingLayout.tasks.rawValue, forKey: UpcomingLayout.key)
        for (name, item) in screens {
            bars.append(try measure(item, name))
        }
        AppGroup.defaults.set(UpcomingLayout.week.rawValue, forKey: UpcomingLayout.key)
        bars.append(try measure(.upcoming, "upcoming-week"))
        print(bars.map(\.description).joined(separator: "\n"))

        // The bolt, its gap and a pill of two controls, on every screen; the last item, and only the last, wider by
        // the padding that puts what it draws 8 pt from the window's edge.
        let expected = SyncBolt.frame.width + ToolbarPillMetrics.boltSpacing + ToolbarPill<EmptyView>.width(controls: 2)
            + 2 * ToolbarPillMetrics.outerMargin
        for bar in bars {
            let ownPadding = bar.hasPlus ? 0 : TrailingEdgeInset.padding(gap: bar.trailingGap, current: 0)
            XCTAssertEqual(bar.item.width, expected + ownPadding, accuracy: 0.5, "\(bar): the bolt and a pill of two controls")
            XCTAssertEqual(bar.item.height, ToolbarPillMetrics.height, accuracy: 0.5, "\(bar)")
            if let plus = bar.plus, let plusGap = bar.plusGap {
                XCTAssertEqual(plus.width, ToolbarAddButton.size.width + TrailingEdgeInset.padding(gap: plusGap, current: 0),
                               accuracy: 0.5, "\(bar): the + and its padding")
                XCTAssertEqual(plusGap + plus.width - ToolbarAddButton.size.width, TrailingEdgeInset.target, accuracy: 0.5,
                               "\(bar): the + is drawn 8 pt from the edge")
            } else {
                XCTAssertEqual(bar.trailingGap + bar.item.width - expected, TrailingEdgeInset.target, accuracy: 0.5,
                               "\(bar): the last item is drawn 8 pt from the edge")
            }
        }
        // The same distance from the edge: with the "+" after it, and as the last item.
        for hasPlus in [true, false] {
            let same = bars.filter { $0.hasPlus == hasPlus }
            guard let first = same.first else { continue }
            for bar in same.dropFirst() {
                XCTAssertEqual(bar.trailingGap, first.trailingGap, accuracy: 0.5, "\(bar) against \(first)")
                XCTAssertEqual(bar.item.minY, first.item.minY, accuracy: 0.5, "\(bar) against \(first)")
            }
        }
        XCTAssertTrue(bars.contains { $0.hasPlus }, "a screen with the +")
    }

    /// `item` in a window of its own, its toolbar bridged as the app's window bridges it.
    private func measure(_ item: SidebarItem, _ name: String) throws -> Bar {
        // The detail column's size in a window of the app's: the screen fills it, whatever it would ask for alone.
        let root = NavigationStack { ListScreen(item: item) }
            .frame(width: 1000, height: 640)
            .environment(PopoutController())
            .modelContainer(container)
        let controller = NSHostingController(rootView: root)
        controller.sceneBridgingOptions = [.toolbars, .title]
        // The window stays the size it is given, as the app's does, rather than the screen's ideal size.
        controller.sizingOptions = []
        let window = NSWindow(contentViewController: controller)
        window.styleMask = [.titled, .closable, .resizable]
        window.isReleasedWhenClosed = false
        window.setFrame(NSRect(x: -4000, y: -4000, width: 1000, height: 700), display: true)
        // Off every screen, never ordered in: nothing shows on the Mac's display.
        window.setFrameOrigin(NSPoint(x: -4000, y: -4000))
        defer { window.close() }
        // A screen may ask its window for another size as it first lays out: it is set back, and the toolbar settles.
        for _ in 0..<2 {
            settle(window)
            window.setFrame(NSRect(x: -4000, y: -4000, width: 1000, height: 700), display: true)
        }
        settle(window)

        // Measured in the toolbar's own view, which keeps the width it was laid out at (an offscreen window that never
        // draws may report another size of its own).
        let itemViews = (window.toolbar?.items ?? []).compactMap(\.view)
        let bar = try XCTUnwrap(itemViews.first.flatMap(toolbarView), "\(name): the toolbar's view")
        let views = itemViews.map { $0.convert($0.bounds, to: bar) }.filter { $0.width > 0 }
        let pills = views.filter { abs($0.height - ToolbarPillMetrics.height) < 0.5 && $0.width > ToolbarPillMetrics.width }
        XCTAssertEqual(pills.count, 1, "\(name): one item with the bolt and the pill among \(views)")
        let pill = try XCTUnwrap(pills.first, name)
        let plus = views.first { $0.minX >= pill.maxX - 0.5 && $0 != pill }
        return Bar(screen: name, item: pill, trailingGap: bar.bounds.width - pill.maxX, plus: plus,
                   plusGap: plus.map { bar.bounds.width - $0.maxX })
    }

    /// Until the toolbar has its items and they have stood where they are for a quarter of a second; 0.8 s at the most, as it
    /// waited every time before round 44.
    private func settle(_ window: NSWindow) {
        var places: [NSRect] = [], still = 0.0, spent = 0.0
        while spent < 0.8, still < 0.25 {
            EventLoop.wait(0.05)
            spent += 0.05
            let items = (window.toolbar?.items ?? []).compactMap(\.view).map { $0.convert($0.bounds, to: nil) }
            let now = items + [window.frame]
            still = now == places && !items.isEmpty ? still + 0.05 : 0
            places = now
        }
    }

    /// The outermost toolbar view above an item's view.
    private func toolbarView(_ view: NSView) -> NSView? {
        var found: NSView?
        var next = view.superview
        while let candidate = next {
            if String(describing: type(of: candidate)).contains("Toolbar") { found = candidate }
            next = candidate.superview
        }
        return found
    }
}
#endif
