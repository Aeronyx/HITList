import XCTest
import SwiftUI
import SwiftData
@testable import HITList

#if os(macOS)
import AppKit

/// Pictures of the whole Mac app, drawn by the test host itself into bitmaps: no window is captured, so macOS asks
/// nothing (since macOS 27 a capture raises a question on George's screen). On demand:
///
///     TEST_RUNNER_HITLIST_MAC_PICTURES=1 xcodebuild test … -only-testing:HITListTests/MacPicturesTests
///
/// Glass and blur are drawn flat; everything else (places, sizes, words, colours) is the app's own.
@MainActor
final class MacPicturesTests: XCTestCase {
    private var container: ModelContainer!
    private var window: NSWindow!

    override func setUp() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["HITLIST_MAC_PICTURES"] != nil, "on demand")
        container = ModelContainerFactory.preview()
        for model in try container.mainContext.fetch(FetchDescriptor<TaskItem>()) { container.mainContext.delete(model) }
        for model in try container.mainContext.fetch(FetchDescriptor<Project>()) { container.mainContext.delete(model) }
        try container.mainContext.save()
        TaskActions.seedDemoDataIfRequested(in: container.mainContext, arguments: ["-seedDemoData"], storeName: "demo")
    }

    override func tearDown() async throws {
        window?.contentViewController = nil
        window?.orderOut(nil)
        window?.close()
        window = nil
        container = nil
    }

    private func spin(_ seconds: TimeInterval) async { try? await Task.sleep(for: .seconds(seconds)) }

    private func open<V: View>(_ view: V, size: NSSize) async {
        window?.contentViewController = nil
        window?.close()
        let controller = NSHostingController(rootView: view.preferredColorScheme(.dark).tint(Theme.accent).font(HITType.body)
            .modelContainer(container))
        controller.sceneBridgingOptions = [.toolbars, .title]
        controller.sizingOptions = []
        window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -6000, y: 200), size: size),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(Theme.background) // the app's scene gives its window this (`containerBackground`)
        window.contentViewController = controller
        window.setFrame(NSRect(origin: NSPoint(x: -6000, y: 200), size: size), display: true)
        window.makeKeyAndOrderFront(nil)
        await spin(1.2)
        window.setFrame(NSRect(origin: NSPoint(x: -6000, y: 200), size: size), display: true)
        await spin(0.3)
    }

    private func picture(_ name: String) throws {
        let frame = try XCTUnwrap(window.contentView?.superview ?? window.contentView)
        frame.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(frame.bitmapImageRepForCachingDisplay(in: frame.bounds))
        frame.cacheDisplay(in: frame.bounds, to: rep)
        let attachment = XCTAttachment(data: try XCTUnwrap(rep.representation(using: .png, properties: [:])), uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The whole window: the lists behind the cards, the editor and the toasts. (Its sidebar's list is left white: the
    /// system does not draw a sidebar in a window that was never shown.)
    func testPicturesOfTheCards() async throws {
        await open(ContentView(), size: NSSize(width: 1120, height: 740))
        let popouts = try XCTUnwrap(PopoutController.live.last)
        popouts.openQuickAdd(.inbox)
        await spin(0.9)
        try picture("mac quick add")
        let first = try XCTUnwrap(try container.mainContext.fetch(FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\.title)])).first { !$0.isCompleted })
        popouts.showAdded(.task(first.id), to: "Groceries")
        await spin(0.6)
        try picture("mac added toast over the panel")
        popouts.closeQuickAdd()
        await spin(0.6)
        try picture("mac added toast alone")
        popouts.open(first)
        await spin(1)
        try picture("mac editor")
        popouts.closeAll()
        await spin(0.4)
        _ = popouts.move(first, to: Date().addingTimeInterval(3 * 86_400), in: container.mainContext)
        await spin(0.6)
        try picture("mac moved toast")
    }

    /// Each screen as the detail column shows it.
    func testPicturesOfTheScreens() async throws {
        let groups = try container.mainContext.fetch(FetchDescriptor<Project>(sortBy: [SortDescriptor(\.name)]))
        var screens: [(String, SidebarItem)] = [("inbox", .inbox), ("today", .today), ("upcoming", .upcoming), ("flipboard", .flipboard),
                                                ("search", .search), ("completed", .completed), ("shared", .sharedTasks)]
        if let group = groups.first { screens.append(("group", .project(group.id))) }
        for (name, item) in screens {
            await open(NavigationStack { ListScreen(item: item) }.environment(PopoutController()), size: NSSize(width: 880, height: 700))
            try picture("mac screen \(name)")
        }
    }
}
#endif
