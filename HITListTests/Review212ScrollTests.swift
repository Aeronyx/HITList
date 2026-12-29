import XCTest
import SwiftUI
import SwiftData
@testable import HITList

#if os(macOS)
import AppKit

/// Review of brief 212, second reading (A1): a list scrolled part way, a visit to Completed (or to a Group, the control)
/// and back. Prints the clip view's offset and insets before and after, so the same test can run on master and on the
/// branch. Hosted off every screen, as `CompletedFieldHostedTests` is.
@MainActor
final class Review212ScrollTests: XCTestCase {
    @MainActor @Observable
    final class Pick {
        var item: SidebarItem = .today
    }

    private struct Host: View {
        let pick: Pick
        var body: some View { NavigationStack { ListScreen(item: pick.item) } }
    }

    private var container: ModelContainer!
    private var window: NSWindow?

    override func setUp() async throws { container = ModelContainerFactory.preview() }

    override func tearDown() async throws {
        window?.close()
        window = nil
        container = nil
    }

    private func run(_ seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    private func host(_ pick: Pick) -> NSWindow {
        let root = Host(pick: pick)
            .frame(width: 900, height: 640)
            .environment(PopoutController())
            .modelContainer(container)
        let controller = NSHostingController(rootView: root)
        controller.sizingOptions = []
        let window = NSWindow(contentViewController: controller)
        window.styleMask = [.titled, .closable, .resizable]
        window.isReleasedWhenClosed = false
        window.setFrame(NSRect(x: -4000, y: -4000, width: 900, height: 700), display: true)
        window.setFrameOrigin(NSPoint(x: -4000, y: -4000))
        window.makeKeyAndOrderFront(nil)
        self.window = window
        run(1.0)
        return window
    }

    private func listScrollView(in window: NSWindow) -> NSScrollView? {
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        return all(window.contentView!).compactMap { $0 as? NSScrollView }
            .max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
    }

    /// The first row in sight, and how much of it is above the top.
    private func rowAtTheTop(of scroll: NSScrollView?) -> (row: Int, above: CGFloat)? {
        guard let scroll, let table = scroll.documentView as? NSTableView else { return nil }
        let top = scroll.contentView.bounds.minY + scroll.contentInsets.top
        let rows = table.rows(in: scroll.contentView.bounds) // not by a point: there is the day's header, held at the top
        return (rows.lowerBound..<rows.upperBound).first { table.rect(ofRow: $0).maxY > top + 1 }.map { ($0, top - table.rect(ofRow: $0).minY) }
    }

    private func describe(_ scroll: NSScrollView?) -> String {
        guard let scroll else { return "no scroll view" }
        return String(format: "offset %.1f insetTop %.1f frameY %.1f frameH %.1f docH %.1f",
                      scroll.contentView.bounds.origin.y, scroll.contentInsets.top, scroll.frame.origin.y,
                      scroll.frame.height, scroll.documentView?.frame.height ?? -1)
    }

    private func seed() throws -> Project {
        let context = container.mainContext
        let today = Calendar.current.startOfDay(for: Date())
        let group = Project(name: "Review group")
        context.insert(group)
        for n in 0..<60 { context.insert(TaskItem(title: "Today task \(n)", dueDate: today)) }
        for n in 0..<60 { context.insert(TaskItem(title: "Group task \(n)", project: group)) }
        for n in 0..<60 {
            let done = TaskItem(title: "Done before \(n)")
            done.isCompleted = true
            done.completedAt = Date().addingTimeInterval(-3_600 - Double(n))
            context.insert(done)
        }
        try context.save()
        return group
    }

    private func visit(_ other: SidebarItem, label: String) throws {
        let pick = Pick()
        let window = host(pick)
        let scroll = try XCTUnwrap(listScrollView(in: window))
        print("REV212-SCROLL \(label) at rest: \(describe(scroll))")
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 300))
        scroll.reflectScrolledClipView(scroll.contentView)
        run(0.3)
        let before = try XCTUnwrap(rowAtTheTop(of: scroll))
        print("REV212-SCROLL \(label) scrolled: \(describe(scroll))")
        pick.item = other
        run(0.8)
        print("REV212-SCROLL \(label) in the other list: \(describe(listScrollView(in: window)))")
        pick.item = .today
        run(0.8)
        let after = listScrollView(in: window)
        print("REV212-SCROLL \(label) back in Today: \(describe(after)) same view \(after === scroll)")
        // By the row, not in points: the table guesses the heights of the rows above anew. A visit to Completed moved Today until
        // round 44, as the rows changed under it; now each list has its own place.
        let now = try XCTUnwrap(rowAtTheTop(of: after))
        XCTAssertEqual(now.row, before.row, "\(label): Today at the row it was")
        XCTAssertEqual(now.above, before.above, accuracy: 0.5, "\(label): and as far into it")
    }

    func testTodayCompletedToday() throws {
        _ = try seed()
        try visit(.completed, label: "via Completed")
    }

    func testTodayGroupToday() throws {
        let group = try seed()
        try visit(.project(group.id), label: "via a Group")
    }
}
#endif
