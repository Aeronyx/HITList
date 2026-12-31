#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import HITList

/// A page of the Mac app in a window of its own, off every screen, with a mouse and a drag that are made up: nothing here reaches the
/// system's own drags or the person's mouse.
@MainActor
final class HostedMacPage {
    let window: NSWindow
    var root: NSView { window.contentView! }

    init(_ view: some View, size: NSSize = NSSize(width: 700, height: 600), whole: Bool = false) {
        window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -6000, y: 200), size: size),
                          styleMask: whole ? [.titled, .closable, .resizable, .fullSizeContentView] : [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(Theme.background)
        let host = NSHostingController(rootView: view.preferredColorScheme(.dark).tint(Theme.accent).font(HITType.body))
        host.sizingOptions = []
        if whole { host.sceneBridgingOptions = [.toolbars, .title] }
        window.contentViewController = host
        window.setFrame(NSRect(origin: NSPoint(x: -6000, y: 200), size: size), display: true)
        window.orderFrontRegardless()
        root.layoutSubtreeIfNeeded()
        EventLoop.wait(whole ? 1.2 : 0.4)
    }

    func close() {
        MadeUpMouse.leave()
        RowUnderTheMouse.clear()
        window.contentViewController = nil
        window.orderOut(nil)
        window.close()
        EventLoop.wait(0.05)
    }

    static func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }

    // MARK: The list

    /// The page's list: its longest table.
    var table: NSTableView { Self.all(root).compactMap { $0 as? NSTableView }.max { $0.numberOfRows < $1.numberOfRows }! }

    /// Its rows with a task in them, from the top: a section's header is a row of the table's too, also where it has none. Every `row`
    /// here counts these.
    var rows: [Int] { (0..<table.numberOfRows).filter { Self.mouse(in: rowView(at: $0)) != nil } }

    private func rowView(at index: Int) -> NSView { table.rowView(atRow: index, makeIfNecessary: true)! }
    /// The view of a task's row that hears the mouse. In our own table a row that is ink hears none: the live one comes as the mouse gets there
    /// (`MacListScrollTests`), and here it has. (Not told by its tracking area: a row that was just made has none yet.)
    private static func mouse(in rowView: NSView) -> NSView? {
        if let cell = all(rowView).lazy.compactMap({ $0 as? TaskTableCell }).first {
            guard case .row? = cell.line else { return nil }
            if cell.isInk { cell.comesAlive(cell) }
            return cell.host
        }
        return all(rowView).first { view in view.trackingAreas.contains { $0.owner === view } }
    }

    func rowView(_ row: Int) -> NSView { rowView(at: rows[row]) }
    /// The row's own hosting view, which hears the mouse for it.
    func cell(_ row: Int) -> NSView { Self.mouse(in: rowView(row))! }
    func rect(_ row: Int) -> NSRect { table.rect(ofRow: rows[row]) }

    /// `x` from the list's left edge, `y` down from the row's top, in the window's coordinates.
    func place(row: Int, x: CGFloat, y: CGFloat) -> NSPoint { table.convert(NSPoint(x: x, y: rect(row).minY + y), to: nil) }

    private weak var hovered: NSView?

    /// `leaves`: the row it was on is told that it has left, as AppKit tells it (mostly).
    func hover(row: Int, x: CGFloat = 200, y: CGFloat = 20, leaves: Bool = true) {
        if leaves { leave() }
        let cell = cell(row)
        MadeUpMouse.move(over: cell, to: cell.convert(place(row: row, x: x, y: y), from: nil))
        hovered = cell
        EventLoop.wait(0.2)
    }

    /// The list scrolls under a mouse that rests.
    func scroll(by distance: CGFloat) {
        guard let scroll = table.enclosingScrollView else { return }
        scroll.contentView.scroll(to: NSPoint(x: scroll.contentView.bounds.minX, y: scroll.contentView.bounds.minY + distance))
        scroll.reflectScrolledClipView(scroll.contentView)
        EventLoop.wait(0.3)
    }

    func leave() {
        MadeUpMouse.leave()
        guard let cell = hovered, let area = cell.trackingAreas.first(where: { $0.owner === cell }) else { return }
        hovered = nil
        if let exited = NSEvent.enterExitEvent(with: .mouseExited, location: NSPoint(x: -100, y: -100), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                               trackingNumber: Int(bitPattern: Unmanaged.passUnretained(area).toOpaque()), userData: nil) {
            window.sendEvent(exited)
        }
        EventLoop.wait(0.2)
    }

    func click(row: Int, x: CGFloat, y: CGFloat = 20) { click(place(row: row, x: x, y: y)) }

    /// The table follows the button in a loop of its own until it comes up, so that event is in the queue before the press.
    func click(_ point: NSPoint) {
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
        }
        NSApp.postEvent(event(.leftMouseUp), atStart: false)
        window.sendEvent(event(.leftMouseDown))
        EventLoop.turn(0.2) { [window] in window.sendEvent($0) }
    }

    // MARK: A drag

    /// Whether the list would begin a drag of this row, and what it would carry. Asked as the table asks as a drag begins; no drag does.
    func dragged(row: Int) -> NSPasteboardItem? {
        let place = rows[row], outline = table as? NSOutlineView
        let asked = outline.map { outline in outline.item(atRow: place).flatMap { outline.dataSource?.outlineView?(outline, pasteboardWriterForItem: $0) } }
        guard let writer = asked ?? table.dataSource?.tableView?(table, pasteboardWriterForRow: place) else { return nil }
        let board = NSPasteboard(name: .init("HITListTests-\(UUID().uuidString)"))
        board.clearContents()
        defer { board.releaseGlobally() }
        guard board.writeObjects([writer]), let item = board.pasteboardItems?.first else { return nil }
        let copy = NSPasteboardItem()
        for type in item.types { if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
        return copy
    }

    /// Carries what `TaskDrag` last began over `points` (the window's coordinates) and, with `letsGo`, lets go at the last: what each
    /// said, and whether the drop was taken.
    @discardableResult
    func carry(over points: [NSPoint], types: [NSPasteboard.PasteboardType]? = nil, letsGo: Bool = true, pause: TimeInterval = 0.15, at each: (Int) -> Void = { _ in })
        -> (operations: [NSDragOperation], taken: Bool) {
        let info = MadeUpDrag(window: window, types: types ?? [.init(TaskDrag.type.identifier)])
        var target: NSView?, operations: [NSDragOperation] = []
        for (index, point) in points.enumerated() {
            info.draggingLocation = point
            let next = destination(at: point, for: info)
            if next !== target {
                target?.draggingExited(info)
                target = next
                _ = target?.draggingEntered(info)
            }
            operations.append(target?.draggingUpdated(info) ?? [])
            EventLoop.wait(pause)
            each(index)
        }
        defer { EventLoop.wait(0.3) }
        guard letsGo, let target, operations.last != [] else {
            target?.draggingExited(info)
            if let target { end(target, info) }
            return (operations, false)
        }
        let taken = target.prepareForDragOperation(info) && target.performDragOperation(info)
        if taken { target.concludeDragOperation(info) }
        end(target, info)
        return (operations, taken)
    }

    private func end(_ target: NSView, _ info: MadeUpDrag) {
        if target.responds(to: #selector(NSDraggingDestination.draggingEnded(_:))) { target.draggingEnded(info) }
    }

    /// Whether AppKit scrolls the list for a drag that is held at `point`, as it asks the view that the drag is over.
    func scrollsForADrag(at point: NSPoint) -> Bool {
        let info = MadeUpDrag(window: window, types: [.init(TaskDrag.type.identifier)])
        info.draggingLocation = point
        let should = NSSelectorFromString("_shouldAutoscrollForDraggingInfo:")
        typealias Asks = @convention(c) (NSView, Selector, NSDraggingInfo) -> Bool
        guard let target = destination(at: point, for: info), let method = class_getInstanceMethod(type(of: target), should) else { return false }
        return unsafeBitCast(method_getImplementation(method), to: Asks.self)(target, should, info)
    }

    /// The view AppKit would tell of a drag at `point`: the deepest that has registered for what it carries.
    private func destination(at point: NSPoint, for info: MadeUpDrag) -> NSView? {
        let frame = root.superview ?? root
        typealias HitTest = @convention(c) (NSView, Selector, UnsafeMutablePointer<NSPoint>, NSSet) -> NSView?
        let selector = NSSelectorFromString("_hitTest:dragTypes:")
        guard let method = class_getInstanceMethod(NSView.self, selector) else { return nil }
        var point = frame.superview?.convert(point, from: nil) ?? point
        let types = NSSet(array: (info.draggingPasteboard.types ?? []).map(\.rawValue) + ["public.data", "public.item"])
        return unsafeBitCast(method_getImplementation(method), to: HitTest.self)(frame, selector, &point, types)
    }

    // MARK: A picture

    func picture(_ view: NSView? = nil) -> NSBitmapImageRep {
        let view = view ?? root.superview ?? root
        view.layoutSubtreeIfNeeded()
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }
}

/// What AppKit tells a view of a drag, made up.
private final class MadeUpDrag: NSObject, NSDraggingInfo {
    let window: NSWindow
    let board = NSPasteboard(name: .init("HITListTests-\(UUID().uuidString)"))
    var draggingLocation = NSPoint.zero

    init(window: NSWindow, types: [NSPasteboard.PasteboardType]) {
        self.window = window
        super.init()
        board.clearContents()
        let item = NSPasteboardItem()
        for type in types { item.setData(Data("made up".utf8), forType: type) }
        board.writeObjects([item])
    }

    deinit { board.releaseGlobally() }

    var draggingDestinationWindow: NSWindow? { window }
    var draggingSourceOperationMask: NSDragOperation { [.move, .copy, .generic] }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingPasteboard: NSPasteboard { board }
    var draggingSource: Any? { nil }
    /// Asked by AppKit itself, though in no header.
    @objc var isTouchDragging: Bool { false }
    let draggingSequenceNumber = Int.random(in: 1...1_000_000)
    var draggingFormation = NSDraggingFormation.default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}
#endif
