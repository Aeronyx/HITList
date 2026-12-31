#if os(macOS)
import AppKit
import SwiftUI
import SwiftData
import XCTest
import HITListCore
@testable import HITList

/// A page of the Mac with a list on it, drawn into a picture (round 45, brief 241): one way for the system's list and for ours, so that the
/// two can be laid over each other.
@MainActor
final class MacListPage {
    let window: NSWindow
    let popouts: PopoutController
    private var root: NSView { window.contentView! }

    init(_ view: some View, in container: ModelContainer, popouts: PopoutController, size: NSSize = NSSize(width: 820, height: 640)) {
        self.popouts = popouts
        window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -6000, y: 200), size: size), styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(Theme.background)
        let host = NSHostingController(rootView: view.environment(popouts).modelContainer(container).preferredColorScheme(.dark).tint(Theme.accent).font(HITType.body))
        host.sizingOptions = []
        window.contentViewController = host
        window.setFrame(NSRect(origin: NSPoint(x: -6000, y: 200), size: size), display: true)
        window.orderFrontRegardless()
        EventLoop.wait(0.6)
    }

    func close() {
        window.contentViewController = nil
        window.orderOut(nil)
        window.close()
        EventLoop.wait(0.05)
    }

    static func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    var table: NSTableView { Self.all(root).compactMap { $0 as? NSTableView }.max { $0.numberOfRows < $1.numberOfRows }! }
    var scroll: NSScrollView { table.enclosingScrollView! }

    /// To the very end, wherever that is once its rows have been seen.
    func goToTheEnd() {
        for _ in 0..<12 {
            let length = table.frame.height
            go(to: length + scroll.contentInsets.top + scroll.contentInsets.bottom - scroll.contentView.bounds.height)
            if table.frame.height == length { break }
        }
    }

    func go(to top: CGFloat) {
        let clip = scroll.contentView
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: top - scroll.contentInsets.top))
        scroll.reflectScrolledClipView(clip)
        EventLoop.wait(0.4)
    }

    /// The window as its layers have it, at two pixels a point: the pixels that go to the screen, but for glass and blur.
    func picture() -> CGImage? { Self.picture(of: window) }

    static func picture(of window: NSWindow) -> CGImage? {
        guard let root = window.contentView else { return nil }
        root.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
        guard let layer = root.layer else { return nil }
        let size = root.bounds.size
        guard let context = CGContext(data: nil, width: Int(size.width * 2), height: Int(size.height * 2), bitsPerComponent: 8, bytesPerRow: Int(size.width * 2) * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: 2, y: 2)
        context.setFillColor(NSColor(Theme.background).cgColor)
        context.fill(CGRect(origin: .zero, size: size))
        if layer.isGeometryFlipped || root.isFlipped {
            context.translateBy(x: 0, y: size.height)
            context.scaleBy(x: 1, y: -1)
        }
        layer.render(in: context)
        return context.makeImage()
    }
}

/// Ours over the system's (`TaskTableRecord.usesTheSystemsList`): George's rows are what they were, to the pixel.
@MainActor
final class TaskTableLooksTests: XCTestCase {
    private var container: ModelContainer!
    private static var kept: [ModelContainer] = []
    private let defaults = UserDefaults(suiteName: "TaskTableLooksTests")!

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        PagePlaces.shared = PagePlaces(defaults: defaults, forgets: true)
        forget()
    }

    override func tearDown() async throws {
        TaskTableRecord.usesTheSystemsList = false
        forget()
        if let container { Self.kept.append(container) }
    }

    private func forget() {
        for key in [Preferences.todaySort, Preferences.inboxSort, Preferences.compactRows] { AppGroup.defaults.removeObject(forKey: key) }
    }

    private func keep(_ image: CGImage?, _ name: String) {
        guard let image, let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return XCTFail(name) }
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testOursIsTheSystemsToThePixel() throws {
        try XCTSkipUnless(NSScreen.main?.backingScaleFactor == 2, "compared on a screen of two pixels a point, where rows are ink")
        let group = try MacScrollStage.fill(container.mainContext, with: 60, inOneGroup: false)
        // One right under a header in the lists that have them, and one among others.
        let urgent = try container.mainContext.fetch(FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\.createdAt)])).filter { $0.parent == nil && $0.priority == 1 }
        let first = try XCTUnwrap(urgent.first { $0.title.hasPrefix("Call year read Sunday") }), other = try XCTUnwrap(urgent.first { $0 !== first })
        for index in 0..<6 {
            let done = TaskItem(title: "Order number \(index) of the filters")
            (done.isCompleted, done.completedAt) = (true, Date())
            container.mainContext.insert(done)
        }
        try container.mainContext.save()
        let search = SidebarSearch()
        for (name, item, sort, compact) in [("inbox", SidebarItem.inbox, "", false), ("inbox by group", .inbox, "group", false), ("inbox compact", .inbox, "", true),
                                            ("today", .today, "", false), ("today by group", .today, "group", false), ("group", .project(group.id), "", false),
                                            ("search for a word", .search, "order", false), ("search for a filter", .search, "today", false)] {
            search.text = item == .search ? sort : ""
            if item != .search { AppGroup.defaults.set(sort, forKey: item == .today ? Preferences.todaySort : Preferences.inboxSort) }
            AppGroup.defaults.set(compact, forKey: Preferences.compactRows)
            var pictures: [String: [CGImage]] = [:], heights: [[CGFloat]] = []
            for system in [true, false] {
                TaskTableRecord.usesTheSystemsList = system
                PagePlaces.shared = PagePlaces(defaults: defaults, forgets: true)
                TaskTableRecord.corrections = []
                let popouts = PopoutController(draftDefaults: defaults, center: NotificationCenter(), sharedRows: SharedRows(store: { nil }))
                let page = MacListPage(NavigationStack { ListScreen(item: item) }.environment(\.sidebarSearch, search), in: container, popouts: popouts)
                func look(_ state: String) { page.picture().map { pictures["\(name) \(state)", default: []].append($0) } }
                page.go(to: 0)
                look("at the top")
                heights.append((0..<page.table.numberOfRows).map { page.table.rect(ofRow: $0).height }.filter { $0 > 0 })
                page.go(to: 433)
                look("scrolled")
                popouts.selectedTask = other
                page.go(to: 0)
                look("another chosen")
                popouts.selectedTask = first
                page.go(to: 0)
                look("chosen")
                // As it is while the list has the keys, in a window that is in front.
                page.table.enumerateAvailableRowViews { view, _ in view.isEmphasized = true }
                look("chosen, with the keys")
                // Last: a jump back up from there leaves the system's list with the last section's header at its top.
                page.goToTheEnd()
                look("at the end")
                page.close()
                XCTAssertEqual(TaskTableRecord.corrections, [], "\(name): every height was right before its row was built")
            }
            for (state, pair) in pictures.sorted(by: { $0.key < $1.key }) where pair.count == 2 {
                // Over and under a floating header the system's list let the rows show through; ours does not.
                let floats = (state.hasSuffix("scrolled") || state.hasSuffix("at the end")) && (item != .inbox || name == "inbox by group")
                let (place, pixels, most) = PixelDifference.between(pair[0], pair[1], below: floats ? (name == "today by group" ? 128 : 98) : 0)
                if pixels > 0 { keep(pair[0], "\(state) system"); keep(pair[1], "\(state) ours") }
                XCTAssertEqual(pixels, 0, "\(state): they differ in \(place), by up to \(most) of 255")
            }
            let shown = min(8, heights[0].count)
            XCTAssertEqual(Array(heights[0].prefix(shown)), Array(heights[1].prefix(shown)), "\(name): the first rows' heights")
        }
    }
}
#endif
