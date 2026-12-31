#if os(macOS)
import AppKit
import SwiftUI

/// The scroll view of a list of the Mac.
final class TaskTableScrollView: NSScrollView {
    override class var isCompatibleWithResponsiveScrolling: Bool { true }

    /// The fingers came down on this list.
    private var isUnderFingers = false

    /// Each page has a list of its own, and a scroll that began on another one is not this one's: not the fingers that are still down as the
    /// page changes, nor the glide after them. A wheel's clicks begin nothing and always count.
    func takes(_ event: NSEvent) -> Bool {
        if !event.phase.intersection([.began, .mayBegin]).isEmpty { isUnderFingers = true }
        return isUnderFingers || (event.phase.isEmpty && event.momentumPhase.isEmpty)
    }

    override func scrollWheel(with event: NSEvent) { if takes(event) { super.scrollWheel(with: event) } }

    /// The rows are being changed, and the list put where nothing in sight has moved (`TaskTableController.stand`): nobody scrolls it.
    var isInChange = false
    /// That is over. Whoever keeps a place in the list may look now (`PlacedList`).
    static let hasChanged = Notification.Name("TaskTableScrollView.hasChanged")
}

/// The table of a list of the Mac: AppKit's, asked for what the page needs by its controller.
final class TaskTableView: NSTableView {
    /// Before the rows are put in their places: a width or heights that have changed meanwhile. Never sooner: a table that is asked for
    /// rows while AppKit sizes it leaves some of them behind for good.
    var willTile: () -> Void = {}
    /// The window is on a screen of another fineness.
    var hasNewPixels: () -> Void = {}

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        hasNewPixels()
    }

    /// The mouse is over the list and has moved.
    var mouseHasMoved: () -> Void = {}
    var menuOfRow: (Int, NSEvent) -> NSMenu? = { _, _ in nil }

    /// A row's menu is the table's to show, as in the system's list: it draws a ring round the row that it is for.
    override func menu(for event: NSEvent) -> NSMenu? {
        let row = row(at: convert(event.locationInWindow, from: nil))
        menu = row < 0 ? nil : menuOfRow(row, event)
        return super.menu(for: event)
    }

    override class var isCompatibleWithResponsiveScrolling: Bool { true }

    override func layout() {
        willTile()
        super.layout()
    }

    private lazy var mouse = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        if !trackingAreas.contains(mouse) { addTrackingArea(mouse) }
        Self.all.add(self)
    }

    private static let all = NSHashTable<TaskTableView>.weakObjects()

    /// Each page has a table of its own, and the keys go with the person to the next one. (The window is known by its number: it may be on its
    /// way out itself, and then nothing may hold on to it, not even weakly.)
    override func viewWillMove(toWindow new: NSWindow?) {
        if new == nil, let window, window.firstResponder === self {
            let number = window.windowNumber
            // A moment later: the next page may have a field that asks for them.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                guard !CompletedSearchHandoff.handsTheKeys, let next = Self.all.allObjects.first(where: { $0.window?.windowNumber == number }),
                      let window = next.window, window.firstResponder === window else { return }
                window.makeFirstResponder(next)
            }
        }
        super.viewWillMove(toWindow: new)
    }

    /// The table hears of a scroll before its scroll view does, and waits in a loop of its own for the rest of it, to tell a swipe of a row from
    /// it. It is not to wait for the rest of one that began elsewhere.
    override func scrollWheel(with event: NSEvent) {
        if (enclosingScrollView as? TaskTableScrollView)?.takes(event) ?? true { super.scrollWheel(with: event) }
    }

    override func mouseMoved(with event: NSEvent) {
        mouseHasMoved()
        super.mouseMoved(with: event)
    }

    override func mouseEntered(with event: NSEvent) {
        mouseHasMoved()
        super.mouseEntered(with: event)
    }

    override func setFrameSize(_ size: NSSize) {
        let before = frame.width
        super.setFrameSize(size)
        if frame.width != before { needsLayout = true }
    }

    /// AppKit guesses the length of a long table from its first 300 rows, also where every height can be told, until it was asked where each
    /// of the rows is: the end is somewhere else each time one gets there. So it is asked, 1 ms for 3,000 of them.
    func learnItsLength() { for row in 0..<numberOfRows { _ = rect(ofRow: row) } }
}

/// A row: AppKit's, with a hairline that begins at the title and ends at the content's edge.
///
/// The line and what lies behind a row are plain colored layers: drawn, each of them took a picture as large as the row, for a line of one
/// point.
final class TaskTableRowView: NSTableRowView {
    /// Where the hairline begins, from the row's edge; nil: there is none.
    var line: CGFloat? { didSet { if line != oldValue { needsLayout = true } } }
    /// Behind the row for a moment: a completion's flash.
    var flash: NSColor? { didSet { if flash != oldValue { needsLayout = true } } }
    var isHeader = false { didSet { if isHeader != oldValue { needsLayout = true } } }

    static let margin: CGFloat = 16
    /// Above and below a header, as the system's list has it, and between two sections of which the second has none.
    static let headerMargin: CGFloat = 4, gap: CGFloat = 20

    /// A header held at the top covers all that goes by under it. (The system's list let a strip of 4 points show over and under its words.)
    override var isFloating: Bool { didSet { if isFloating != oldValue { needsLayout = true } } }
    override var isSelected: Bool { didSet { if isSelected != oldValue { needsLayout = true } } }
    override var isNextRowSelected: Bool { didSet { if isNextRowSelected != oldValue { needsLayout = true } } }

    private let ground = CALayer(), hairline = CALayer()
    /// A header's line lies over the shadow that AppKit draws under a floating one.
    private lazy var overlay: NSView = {
        let view = NSView()
        view.wantsLayer = true
        return view
    }()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        // On its way to another place the row is in it already, and Core Animation draws the way. (By itself AppKit would redraw the row at every
        // step, and so take it there step by step.)
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        for layer in [ground, hairline] {
            layer.actions = ["position": NSNull(), "bounds": NSNull(), "backgroundColor": NSNull(), "hidden": NSNull()]
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func setFrameSize(_ size: NSSize) {
        if size != frame.size { needsDisplay = true }
        super.setFrameSize(size)
    }

    override func layout() {
        super.layout()
        guard let layer else { return }
        if ground.superlayer !== layer {
            layer.insertSublayer(hairline, at: 0)
            layer.insertSublayer(ground, at: 0)
        }
        let behind = isFloating ? NSColor(Theme.background) : flash
        ground.isHidden = behind == nil
        ground.backgroundColor = behind?.cgColor
        ground.frame = bounds
        let place = line.map { NSRect(x: $0, y: bounds.maxY - 1, width: max(0, bounds.width - $0 - Self.margin), height: 1) } ?? .zero
        let color = NSColor(Theme.separator).cgColor
        hairline.isHidden = isHeader || line == nil || isSelected || isNextRowSelected
        hairline.backgroundColor = color
        hairline.frame = place
        guard isHeader, line != nil, !isNextRowSelected else { return overlay.removeFromSuperview() }
        overlay.frame = place
        overlay.layer?.backgroundColor = color
        if subviews.last !== overlay { addSubview(overlay) }
    }
}

/// What a row holds: a task's picture (`TaskRowPicture`), or the live line once somebody needs it.
final class TaskTableCell: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        autoresizesSubviews = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private(set) var host: NSView?
    private var picture: TaskRowPicture?
    /// The line it shows.
    var line: TaskTableLine.ID?
    /// Puts the live line in the picture's place.
    var comesAlive: (TaskTableCell) -> Void = { _ in }

    override var isFlipped: Bool { true }
    var isInk: Bool { picture?.superview != nil }

    /// What is in it is as large as it is. (By a mask it would keep the place it had in a cell that had no size yet.)
    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        host?.frame = bounds
        picture?.frame = bounds
    }

    /// The live line stands behind the picture, laid out, and is only to be shown.
    var isPrepared: Bool { isInk && host?.superview === self }

    func prepare(_ host: NSView) {
        if self.host !== host { self.host?.removeFromSuperview() }
        self.host = host
        host.isHidden = true
        host.frame = bounds
        addSubview(host, positioned: .below, relativeTo: picture)
        host.layoutSubtreeIfNeeded()
    }

    /// The live line in the same moment that the picture goes: laid out and drawn before either is seen.
    func show(_ host: NSView) {
        if self.host !== host { self.host?.removeFromSuperview() }
        self.host = host
        host.isHidden = false
        if host.superview !== self {
            host.frame = bounds
            addSubview(host)
        }
        guard isInk else { return }
        host.layoutSubtreeIfNeeded()
        picture?.removeFromSuperview()
    }

    func show(_ facts: TaskRowFacts, compact: Bool) {
        let picture = picture ?? TaskRowPicture(frame: bounds)
        self.picture = picture
        picture.show(facts, compact: compact)
        picture.frame = bounds
        if picture.superview !== self { addSubview(picture) }
        host?.removeFromSuperview()
    }

    func showNothing() {
        host?.removeFromSuperview()
        picture?.removeFromSuperview()
    }

    /// The theme's colors are others now.
    func drawAgain() { picture?.drawAgain() }

    /// When the press came that woke the row.
    private var woken: TimeInterval?

    private func wake(for press: NSEvent) {
        guard isInk else { return }
        comesAlive(self)
        if !isInk { woken = press.timestamp }
    }

    /// A press finds nobody in a row in ink. It begins anew then, with the live row in its place.
    override func mouseDown(with event: NSEvent) {
        wake(for: event)
        guard woken == event.timestamp else { return super.mouseDown(with: event) }
        woken = nil
        window?.sendEvent(event)
    }

    /// A window that is not in front asks, more than once, whether the press is to do something besides bringing it there: a live row's buttons
    /// take it.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        event.map(wake)
        guard let event, woken == event.timestamp, let host else { return super.acceptsFirstMouse(for: event) }
        return host.acceptsFirstMouse(for: event)
    }

    /// A question from VoiceOver or anything like it is the live row's.
    override func accessibilityChildren() -> [Any]? {
        if isInk { comesAlive(self) }
        return super.accessibilityChildren()
    }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        if isInk { comesAlive(self) }
        return super.accessibilityHitTest(point)
    }
}

/// A hosting view that has the size its row gives it, wherever in the window it is.
final class TaskTableHost<Root: View>: NSHostingView<Root> {
    /// The table shows it (`TaskTableView.menu(for:)`).
    override func menu(for event: NSEvent) -> NSMenu? { nil }
    func menuOfItsOwn(for event: NSEvent) -> NSMenu? { super.menu(for: event) }

    required init(rootView: Root) {
        super.init(rootView: rootView)
        sizingOptions = []
        // Under the toolbar a row is where the table puts it, not below the bar.
        safeAreaRegions = []
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}
#endif
