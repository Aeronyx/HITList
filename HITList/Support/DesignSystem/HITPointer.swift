import SwiftUI
#if os(macOS)
import AppKit
#endif

// The pointer is what stands under the mouse now (round 45, brief 244; George: "Sometimes my mouse cursor is an I-beam when it should be an
// arrow and won't revert").
//
// On the Mac nobody takes a pointer back. A text view puts the I-beam up as the mouse moves over it, and hears the mouse also under what
// covers it; when it goes, with its card, from under the mouse, there is nobody left to say "arrow", neither at rest nor over the list,
// which has no pointer of its own to say. So one place looks, and nobody else sets a pointer by hand (`PointerSourcesTests`):
//
//     PointerKeeper.start()            at launch: from then on an I-beam lasts as long as the mouse is where a click would write
//     field.textPointer()              SwiftUI's own part, for a text view of ours in it: the I-beam, and not while something covers it
//     PointerText                      a text view that says itself what the pointer is over it: the hand over a link or a highlight
//     PointerKeeper.look()             something came, went or moved: the layers that cover a window say so already (`HoverGround`)

extension View {
    /// Text is written here. SwiftUI sets the pointer over its own views, and told nothing it showed the arrow over a text view of ours
    /// (2026-11-05). Covered, or where the text can't be changed, it is told nothing.
    func textPointer(isWritten: Bool = true) -> some View {
        #if os(macOS)
        modifier(TextPointer(isWritten: isWritten))
        #else
        self
        #endif
    }
}

#if os(macOS)
private struct TextPointer: ViewModifier {
    let isWritten: Bool
    @Environment(\.hoverCovers) private var covers

    func body(content: Content) -> some View {
        content.pointerStyle(isWritten && !covers.isCovered(in: .content) ? .horizontalText : nil)
    }
}

/// A text view of ours, which says what the pointer is over it. It tells the keeper that it is there (`stands`) as it comes into a window,
/// and hands it what it hears of the mouse (`heard`).
@MainActor protocol PointerText: NSTextView {
    /// Over `point` (this view's coordinates): the I-beam where a click writes, the hand where it does something else, nil where neither.
    func pointer(at point: NSPoint) -> NSCursor?
}

/// Keeps the pointer to what stands under the mouse now.
///
/// What that is, a hit test says: what a click there would reach. So a card, a tip, a toast or a panel over a text needs to say nothing, nor
/// does a text that goes or scrolls away. It is asked as the app comes to rest after each turn, and only while an I-beam or a hand of ours is
/// up, the mouse is within one of our texts, or something has just come or gone. At any other time a turn costs less than a microsecond: a hit
/// test takes 40 to 130 of them, which no list should pay for at each step of its scrolling.
@MainActor enum PointerKeeper {
    /// Where the mouse is, and in which window of ours; nil where a click would not write at once. Tests bring their own.
    static var mouse: () -> (window: NSWindow, place: NSPoint)? = {
        guard NSApp.isActive else { return nil }
        let number = NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0)
        guard let window = NSApp.window(withWindowNumber: number), window.isKeyWindow else { return nil }
        return (window, window.mouseLocationOutsideOfEventStream)
    }
    /// A selection that is being drawn keeps its I-beam outside its text too, and a drag its own pointer.
    static var isPressed: () -> Bool = { NSEvent.pressedMouseButtons != 0 }

    private static var observer: CFRunLoopObserver?
    /// Our own text views: a card's title and its description, so none at all most of the time.
    private static let texts = NSHashTable<NSTextView>.weakObjects()
    /// Until when each turn looks, whatever is up: as long as what came or went takes to do so.
    private static var looksUntil: TimeInterval = 0
    /// The hand is up for a text of ours, not for a link of SwiftUI's.
    private static var isOurHand = false

    static func start() {
        guard observer == nil else { return }
        // After everything else that is done before the app rests: the views stand as they will be seen.
        observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, .max) { _, _ in
            MainActor.assumeIsolated { settle() }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        HoverGround.changed = look
        for name in [NSScrollView.didEndLiveScrollNotification, NSWindow.didBecomeKeyNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in MainActor.assumeIsolated { look() } }
        }
    }

    /// Something else may be under the mouse now, or in a moment: a card fades and moves as it goes.
    static func look() { looksUntil = ProcessInfo.processInfo.systemUptime + 0.6 }

    /// `text` is in a window now: the mouse may be on it before it has moved.
    static func stands(_ text: some PointerText) { texts.add(text) }

    /// The mouse was heard over `view`, which may lie under something else. `more`: what the view does besides where the I-beam is right (a text
    /// view's own handling puts the I-beam up wherever the mouse is heard).
    static func heard(_ event: NSEvent, over view: NSView, _ more: () -> Void = {}) {
        guard let window = view.window else { return }
        let wanted = pointer(in: window, at: event.locationInWindow)
        if wanted == .iBeam { more() }
        show(wanted)
    }

    /// What the pointer has to be at `place` of `window` for the text that is there; nil where one can't write.
    static func pointer(in window: NSWindow, at place: NSPoint) -> NSCursor? {
        guard window.attachedSheet == nil, let root = window.contentView?.superview ?? window.contentView else { return nil }
        let hit = root.hitTest(place)
        var view = hit
        while let now = view {
            if let text = now as? PointerText { return text.pointer(at: text.convert(place, from: nil)) }
            if let text = now as? NSTextView { return text.isEditable ? .iBeam : nil }
            if let field = now as? NSTextField { return field.isEditable && field.isEnabled ? .iBeam : nil }
            view = now.superview
        }
        // Before macOS 27 a hit test ends at SwiftUI's own view for a field that shares its place with a gesture (a Group's name, whose whole
        // box takes the click), though a click there writes: the field that stands there counts.
        if #unavailable(macOS 27), let hit, fields(in: hit).contains(where: { $0.isEditable && $0.isEnabled && stands($0, at: place) }) { return .iBeam }
        return nil
    }

    /// The fields that are drawn together with `view`. One in a hosting view of its own further in, the sidebar's search under quick add's
    /// backdrop, is in another layer: there the hit test's word is right.
    private static func fields(in view: NSView) -> [NSTextField] {
        view.subviews.flatMap { sub -> [NSTextField] in
            if let field = sub as? NSTextField { return [field] }
            return NSStringFromClass(type(of: sub)).contains("NSHostingView") ? [] : fields(in: sub)
        }
    }

    private static func stands(_ field: NSTextField, at place: NSPoint) -> Bool {
        func has(_ view: NSView) -> Bool { view.bounds.contains(view.convert(place, from: nil)) }
        return has(field) && !field.isHiddenOrHasHiddenAncestor && (field.enclosingScrollView.map(has) ?? true)
    }

    private static func settle() {
        let isUp = NSCursor.current == .iBeam || (isOurHand && NSCursor.current == .pointingHand)
        guard isUp || looksUntil > 0 || isOnAText else { return }
        guard !isPressed() else { return looksUntil > 0 ? look() : () }
        if looksUntil > 0, ProcessInfo.processInfo.systemUptime > looksUntil { looksUntil = 0 }
        show(mouse().flatMap { pointer(in: $0.window, at: $0.place) })
    }

    /// Within the frame of one of our texts, covered or not.
    private static var isOnAText: Bool {
        texts.allObjects.contains { text in
            text.window.map { text.visibleRect.contains(text.convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false
        }
    }

    private static func show(_ wanted: NSCursor?) {
        let now = NSCursor.current
        if let wanted {
            isOurHand = wanted == .pointingHand
            if now != wanted { wanted.set() }
        } else if now == .iBeam || (isOurHand && now == .pointingHand) {
            isOurHand = false
            NSCursor.arrow.set()
        }
    }
}
#endif
