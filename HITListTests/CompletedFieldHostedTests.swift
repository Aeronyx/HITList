import XCTest
import SwiftUI
import SwiftData
@testable import HITList

#if os(macOS)
import AppKit

/// Review of brief 212 on the Mac, where the detail column keeps one list screen from list to list (`ListScreen`, a
/// `TaskListView` for Today, Completed, the Groups, the labels and the filters). A1: Completed's field must not change the
/// list's structure, or moving to Completed and back throws the list's state away: the toast with its Undo, its
/// animations, its cache and its scroll. C4: words handed over by "All N completed matches" bring the keyboard to
/// Completed's own field.
///
/// The screen is hosted in a window of its own, off every screen (ordered in there and made key, as `HighlightFieldTests`
/// does: nothing shows on the Mac's display), and read through its accessibility elements and its views.
@MainActor
final class CompletedFieldHostedTests: XCTestCase {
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

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        CompletedSearchHandoff.forget()
    }

    override func tearDown() async throws {
        window?.close()
        window = nil
        container = nil
        CompletedSearchHandoff.forget()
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

    /// Every accessibility element under `element`, depth first.
    private func elements(under element: Any, depth: Int = 0) -> [any NSAccessibilityProtocol] {
        guard depth < 40, let object = element as? any NSAccessibilityProtocol else { return [] }
        let children = (object.accessibilityChildren() ?? []) as [Any]
        return [object] + children.flatMap { elements(under: $0, depth: depth + 1) }
    }

    private func labels(in window: NSWindow) -> [String] {
        elements(under: window.contentView as Any).compactMap { $0.accessibilityLabel() }
    }

    /// The list's scroll view: the largest one in the window.
    private func listScrollView(in window: NSWindow) -> NSScrollView? {
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        return all(window.contentView!).compactMap { $0 as? NSScrollView }
            .max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
    }

    /// Every view under `view`, depth first.
    private func views(under view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }

    /// A1. Today, then Completed, then Today again in the one detail screen: the list is the same list throughout (the
    /// same table), so everything the list holds (`TaskListContent`'s state: the toast and its Undo, the completion
    /// animator, the cache, the scroll) is the same too. A list rebuilt for Completed is a new table.
    ///
    /// The toast itself is not read here: a hosted SwiftUI screen gives a test in this process no accessibility elements
    /// (`accessibilityChildren()` is empty), so its checkbox cannot be pressed nor its toast found.
    func testTheListAndItsStateSurviveAVisitToCompleted() throws {
        let context = container.mainContext
        let today = Calendar.current.startOfDay(for: Date())
        for n in 0..<60 {
            context.insert(TaskItem(title: "Today task \(n)", dueDate: today))
        }
        for n in 0..<60 {
            let done = TaskItem(title: "Done before \(n)")
            done.isCompleted = true
            done.completedAt = Date().addingTimeInterval(-3_600 - Double(n))
            context.insert(done)
        }
        try context.save()

        let pick = Pick()
        let window = host(pick)
        let scroll = try XCTUnwrap(listScrollView(in: window), "Today's list")
        let table = views(under: scroll).first { $0 is NSTableView }
        XCTAssertNotNil(table)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 300))
        scroll.reflectScrolledClipView(scroll.contentView)
        run(0.3)
        let offset = scroll.contentView.bounds.origin.y

        pick.item = .completed
        run(0.8)
        let inCompleted = try XCTUnwrap(listScrollView(in: window), "Completed's list")
        XCTAssertTrue(inCompleted === scroll, "Completed shows the same list, not a new one")
        pick.item = .today
        run(0.8)
        let after = try XCTUnwrap(listScrollView(in: window), "Today's list again")
        let tableAfter = views(under: after).first { $0 is NSTableView }
        print("REV212-A1 same scroll view \(after === scroll), same table \(tableAfter === table), offset before \(offset), after \(after.contentView.bounds.origin.y)")
        XCTAssertTrue(after === scroll, "Today's list is the list it was")
        XCTAssertTrue(tableAfter === table, "the same table")
    }

    /// Second review, C1: Completed scrolled down goes back to its top when its words change, typed or handed over.
    func testCompletedGoesToItsTopWhenItsWordsChange() throws {
        let context = container.mainContext
        let today = Calendar.current.startOfDay(for: Date())
        for n in 0..<60 { context.insert(TaskItem(title: "Today task \(n)", dueDate: today)) }
        for n in 0..<80 {
            let done = TaskItem(title: "Done before \(n)")
            done.isCompleted = true
            done.completedAt = Date().addingTimeInterval(-3_600 - Double(n) * 60)
            context.insert(done)
        }
        try context.save()

        let pick = Pick()
        let window = host(pick)
        func scrollDown() throws -> NSScrollView {
            let scroll = try XCTUnwrap(listScrollView(in: window))
            scroll.contentView.scroll(to: NSPoint(x: 0, y: 900))
            scroll.reflectScrolledClipView(scroll.contentView)
            run(0.3)
            XCTAssertGreaterThan(scroll.contentView.bounds.origin.y, 800, "scrolled down")
            return scroll
        }
        func top(_ scroll: NSScrollView) -> CGFloat { scroll.contentView.bounds.origin.y + scroll.contentInsets.top }

        // Handed over: Today scrolled down, then Completed with words.
        _ = try scrollDown()
        CompletedSearchHandoff.hand("Done", focus: true)
        pick.item = .completed
        run(1.0)
        let handed = try XCTUnwrap(listScrollView(in: window))
        print("REV212-C1 handed: offset \(handed.contentView.bounds.origin.y) inset \(handed.contentInsets.top)")
        XCTAssertLessThanOrEqual(top(handed), 12, "Completed at its top with the words handed over (its newest row first; the list's own top margin may be above it)")

        // Typed: scrolled down, then a word added in the field (which has the keyboard).
        let scroll = try scrollDown()
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView, "Completed's field has the keyboard")
        editor.insertText(" before", replacementRange: NSRange(location: editor.string.count, length: 0))
        run(1.0)
        print("REV212-C1 typed '\(editor.string)': offset \(scroll.contentView.bounds.origin.y) inset \(scroll.contentInsets.top)")
        XCTAssertEqual(editor.string, "Done before")
        XCTAssertLessThanOrEqual(top(scroll), 12, "Completed at its top after the words changed")
    }

    /// C4: the words handed over by the sidebar's row bring the keyboard to Completed's field.
    func testHandedWordsBringTheKeyboardToCompletedsField() throws {
        let pick = Pick()
        let window = host(pick)
        CompletedSearchHandoff.hand("passport", focus: true)
        pick.item = .completed
        run(1.0)
        let responder = window.firstResponder
        // A text field that has the keyboard edits through the window's field editor, which holds its text. The only text
        // field in this window is Completed's.
        let editor = responder as? NSTextView
        print("REV212-C4 key window \(window.isKeyWindow), first responder \(type(of: responder as Any)), its text \(editor?.string ?? "-")")
        XCTAssertEqual(editor?.string, "passport", "Completed's field holds the words and is the first responder")
        XCTAssertTrue(editor?.isFieldEditor == true)
    }
}
#endif
