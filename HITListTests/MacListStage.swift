#if os(macOS)
import XCTest
import SwiftUI
import SwiftData
import HITListCore
@testable import HITList

/// The whole Mac app (`ContentView`) on Today in a window no screen shows, and what its list looks like from moment to moment. What
/// moves is moved by Core Animation, which knows where everything is seen at any time, screen or none: `film` asks it every few
/// milliseconds (round 44, brief 228).
@MainActor
final class MacListStage {
    let container: ModelContainer
    let window: NSWindow
    private(set) var popouts: PopoutController!
    private static var kept: [ModelContainer] = []
    var context: ModelContext { container.mainContext }
    var content: NSView { window.contentView! }

    /// `titles`: today's tasks, in the list's order.
    init(tasks count: Int, on item: SidebarItem = .today, size: NSSize = NSSize(width: 1000, height: 640), prepare: (ModelContext) throws -> Void = { _ in }) throws {
        // Every window opens as the first does: a page remembers where the test before this one left it (`PagePlaces`).
        PagePlaces.shared = PagePlaces(defaults: UserDefaults(suiteName: "MacListStage") ?? .standard, forgets: true)
        container = ModelContainerFactory.preview()
        let context = container.mainContext
        for model in try context.fetch(FetchDescriptor<TaskItem>()) { context.delete(model) }
        for model in try context.fetch(FetchDescriptor<Project>()) { context.delete(model) }
        let today = Calendar.current.startOfDay(for: Date())
        for index in 0..<count { context.insert(TaskItem(title: String(format: "Task %02d", index), dueDate: today)) }
        try prepare(context)
        try context.save()
        let host = NSHostingController(rootView: ContentView().preferredColorScheme(.dark).tint(Theme.accent).modelContainer(container))
        host.sceneBridgingOptions = [.toolbars, .title]
        host.sizingOptions = []
        let frame = NSRect(origin: NSPoint(x: -6000, y: 200), size: size)
        window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(Theme.background)
        window.contentViewController = host
        window.setFrame(frame, display: true)
        window.makeKeyAndOrderFront(nil)
        wait(1.2)
        // This window's controller: the one whose panel comes up in it (others may be alive from earlier windows).
        for candidate in PopoutController.live where popouts == nil {
            guard candidate.state.showsAddButton else { continue }
            candidate.openQuickAdd(.inbox)
            wait(0.4)
            if views(NSTextView.self).contains(where: { !$0.isFieldEditor }) { popouts = candidate }
            candidate.closeAll()
            wait(0.3)
        }
        popouts = try XCTUnwrap(popouts, "the window's popouts")
        // A busy Mac draws the rows when it gets to it: until every row that is in sight stands.
        if count > 0 { waitForRows() }
        popouts.soloLifetime = .seconds(120)
    }

    func close() {
        popouts?.closeAll()
        window.contentViewController = nil
        window.orderOut(nil)
        window.close()
        Self.kept.append(container)
    }

    func wait(_ seconds: TimeInterval) { EventLoop.wait(seconds) }

    func views<T: NSView>(_ type: T.Type, in view: NSView? = nil) -> [T] {
        let view = view ?? content
        return (view as? T).map { [$0] } ?? view.subviews.flatMap { views(type, in: $0) }
    }

    // MARK: The list

    /// The page's list: the widest in the window (the other is the sidebar's).
    var table: NSTableView { views(NSTableView.self).max { $0.bounds.width < $1.bounds.width }! }
    var scroll: NSScrollView { table.enclosingScrollView! }
    var clip: NSClipView { scroll.contentView }
    var offset: CGFloat { clip.bounds.minY }
    var lastOffset: CGFloat { max(-scroll.contentInsets.top, table.frame.height + scroll.contentInsets.bottom - clip.bounds.height) }

    func waitForRows() { for _ in 0..<50 where !drawsItsRows { wait(0.1) } }

    private var drawsItsRows: Bool {
        guard let table = views(NSTableView.self).max(by: { $0.bounds.width < $1.bounds.width }) else { return false }
        let seen = table.rows(in: table.visibleRect)
        return seen.length > 0 && (seen.location..<NSMaxRange(seen)).allSatisfy { table.rowView(atRow: $0, makeIfNecessary: false) != nil }
    }

    func scrollToTheFoot() {
        // The list measures its rows as they come: again until its length stands.
        for _ in 0..<8 {
            let length = table.frame.height
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: lastOffset))
            scroll.reflectScrolledClipView(clip)
            wait(0.25)
            if table.frame.height == length, abs(offset - lastOffset) < 0.5 { break }
        }
    }

    func rowView(_ row: Int) -> NSView? { table.rowView(atRow: row, makeIfNecessary: false) }
    /// The "Add task" row, open or closed: the list's last.
    var addRow: NSView? { rowView(table.numberOfRows - 1) }

    /// A click on the check circle of a task's row.
    func check(_ row: NSView?) throws {
        let row = try XCTUnwrap(row, "a row on screen"), place = row.convert(row.bounds, to: nil)
        // An event of nobody's first: a list looks at the last one the app took to say whether a click is its own or its row's, and
        // in a window that is not key a second click in a row would only have selected.
        NSApp.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                           context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: true)
        _ = NSApp.nextEvent(matching: .applicationDefined, until: Date(), inMode: .default, dequeue: true)
        click(CGPoint(x: place.minX + 37, y: content.bounds.height - place.maxY + 19))
    }

    // MARK: As it is seen

    /// Where `view` is seen now, in points from the window's top, and how much of it shows through.
    func seen(_ view: NSView?) -> (top: CGFloat, bottom: CGFloat, opacity: Double)? {
        guard let view, view.window != nil, let layer = view.layer, let shown = layer.presentation(), let root = content.layer else { return nil }
        var top = shown.bounds.minY, bottom = shown.bounds.maxY, opacity: Double = 1
        var current: CALayer = layer
        while current !== root, let above = current.superlayer {
            let now = current.presentation() ?? current, outer = above.presentation() ?? above
            opacity *= Double(now.opacity)
            top = now.convert(CGPoint(x: 0, y: top), to: outer).y
            bottom = now.convert(CGPoint(x: 0, y: bottom), to: outer).y
            current = above
        }
        // The content view's layer counts from its foot unless the view is flipped.
        let height = content.bounds.height
        let ends = root.isGeometryFlipped || content.isFlipped ? (top, bottom) : (height - top, height - bottom)
        return (min(ends.0, ends.1), max(ends.0, ends.1), opacity)
    }

    /// Does `act` and looks at `views` until `seconds` later, and where `isOver` is given until it says so and its movement has come to
    /// rest (on a Mac with too much to do that can take its time); the first moment is from before.
    func film(_ views: [String: NSView?], for seconds: TimeInterval = 0.6, until isOver: () -> Bool = { true }, each: (Int) -> Void = { _ in }, _ act: () throws -> Void) rethrows -> [ListMoment] {
        var film: [ListMoment] = []
        func look(_ time: TimeInterval) {
            var moment = ListMoment(time: time, offset: offset)
            for (name, view) in views { if let now = seen(view) { (moment.tops[name], moment.opacities[name]) = (now.top, now.opacity) } }
            film.append(moment)
        }
        look(0)
        let start = CACurrentMediaTime()
        try act()
        var end = start + seconds
        var waits = !isOver()
        while CACurrentMediaTime() < end || (waits && CACurrentMediaTime() < start + 15) {
            RunLoop.main.run(until: Date().addingTimeInterval(0.008))
            if waits, isOver() { (waits, end) = (false, max(end, CACurrentMediaTime() + 0.5)) }
            look(CACurrentMediaTime() - start)
            each(film.count)
        }
        return film
    }

    /// The window as it is seen now, by its layers (glass and blur come out flat); `part` of it, in points from its top left.
    private func drawn(_ part: CGRect, scale: CGFloat) -> CGImage? {
        guard let shown = content.layer?.presentation(),
              let context = CGContext(data: nil, width: Int(part.width * scale), height: Int(part.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.setFillColor(NSColor(Theme.background).cgColor)
        context.fill(CGRect(origin: .zero, size: part.size))
        // To the window's top left, counted down.
        context.translateBy(x: -part.minX, y: part.maxY)
        context.scaleBy(x: 1, y: -1)
        if !content.isFlipped {
            context.translateBy(x: 0, y: content.bounds.height)
            context.scaleBy(x: 1, y: -1)
        }
        shown.render(in: context)
        return context.makeImage()
    }

    func picture() -> Data? {
        drawn(content.bounds, scale: 2).flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    /// How bright the window is seen at `point`, 0 to 1.
    func brightness(at point: CGPoint) -> Double? {
        guard let dot = drawn(CGRect(x: point.x, y: point.y, width: 1, height: 1), scale: 1),
              let colour = NSBitmapImageRep(cgImage: dot).colorAt(x: 0, y: 0) else { return nil }
        return Double(colour.redComponent + colour.greenComponent + colour.blueComponent) / 3
    }

    // MARK: Typing and clicking, through the app's own events

    func title() throws -> NSTextView {
        for _ in 0..<20 {
            if let found = views(NSTextView.self).first(where: { !$0.isFieldEditor }) { return found }
            wait(0.1)
        }
        return try XCTUnwrap(nil, "the card's title")
    }

    func type(_ words: String) throws {
        let field = try title()
        field.insertText(words, replacementRange: field.selectedRange())
        wait(0.25)
    }

    private func key(_ characters: String, code: UInt16) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                         windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
                         isARepeat: false, keyCode: code)!
    }

    func pressReturn() throws {
        window.makeFirstResponder(try title())
        window.sendEvent(key("\r", code: 36))
    }

    func pressEscape() {
        let escape = key("\u{1b}", code: 53)
        if !window.performKeyEquivalent(with: escape) { window.sendEvent(escape) }
    }

    /// A click at `point`, in points from the window's top left.
    func click(_ point: CGPoint) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: point.x, y: content.bounds.height - point.y), modifierFlags: [],
                                                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                                                eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!)
            wait(0.02)
        }
    }
}
#endif
