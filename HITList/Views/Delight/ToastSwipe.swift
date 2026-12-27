import SwiftUI
#if os(macOS)
import AppKit
#endif

extension View {
    /// A toast that a swipe sends away without doing what it offers (George, 2026-12-26: "A tap/click should trigger the
    /// undo, but a swipe outwards should just send it away"). Every toast in the app has it: a finger or a click and drag in
    /// any direction, and on the Mac two fingers sideways on the trackpad, as macOS's own notifications go.
    ///
    /// `shows`: what the toast says. The next toast may come while this one is still leaving, in the same view: it starts in
    /// its place, not where this one was flung. `follows`: the toast moves with the swipe (not one drawn in a small window of
    /// its own on the Mac, which would cut it off).
    func toastSwipe(shows: String, follows: Bool = true, onDismiss: @escaping () -> Void) -> some View {
        modifier(ToastSwipe(shows: shows, follows: follows, onDismiss: onDismiss))
    }

    /// A corner toast stands above the inline quick-add card it came from where the two would meet: at the foot of a long list
    /// that card reaches into the toast's corner, its × and Add under it (the second review of brief 219).
    func keepsClear(of card: CGRect?) -> some View { modifier(KeepsClearOfCard(card: card)) }

    /// Tells where this inline card stands (`PopoutController.inlineCard`).
    /// Only while it is the open one: on its way out it still moves.
    func tellsInlineCard(_ popouts: PopoutController, key: String) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
            if popouts.state.isInlineOpen(key) { popouts.inlineCard = $0 }
        }
    }
}

struct KeepsClearOfCard: ViewModifier {
    let card: CGRect?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Where the toast stands when nothing is in its way.
    @State private var place: CGRect = .zero

    func body(content: Content) -> some View {
        let lift = Self.lift(place, over: card)
        content
            .offset(y: -lift)
            .animation(HITMotion.standard(reduceMotion: reduceMotion), value: lift)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { place = $0 }
    }

    /// The window's top, which a toast is never lifted into.
    static let top: CGFloat = 60

    static func lift(_ toast: CGRect, over card: CGRect?, gap: CGFloat = HITSpacing.s) -> CGFloat {
        guard let card, !toast.isEmpty, toast.insetBy(dx: -gap, dy: -gap).intersects(card) else { return 0 }
        return max(0, min(toast.maxY + gap - card.minY, toast.minY - top))
    }
}

/// Whose a scroll over a toast is when it is no swipe of the toast's (the Mac's two fingers and wheel).
enum ToastScrolls {
    /// The list's under it.
    case list
    /// Nobody's: the toast stands over a dimmed window.
    case nobody
    /// Not the toast's to say: a card lies over it.
    case covered
}

extension EnvironmentValues {
    @Entry var toastScrolls = ToastScrolls.list
}

private struct ToastSwipe: ViewModifier {
    let shows: String
    let follows: Bool
    let onDismiss: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Where the finger has dragged the toast.
    @State private var drag: CGSize = .zero
    /// Counts the swipes that sent it away, for the moment it is back in its place if it is still here.
    @State private var flings = 0
    /// Where the finger that is dragging it came down, and where one did that a new toast has taken the toast from: a swipe
    /// ends with its toast, and what is left of it does nothing to the next one.
    @State private var grip: CGPoint?
    @State private var spent: CGPoint?
    @Environment(\.toastScrolls) private var scrolls

    func body(content: Content) -> some View {
        content
            .offset(follows ? drag : .zero)
            .opacity(1 - min(1, hypot(drag.width, drag.height) / 160) * 0.6)
            // High priority: a drag takes over from the toast's button once it moves; a tap stays the button's.
            .highPriorityGesture(DragGesture(minimumDistance: 8)
                .onChanged {
                    guard $0.startLocation != spent else { return }
                    grip = $0.startLocation
                    drag = $0.translation
                }
                .onEnded {
                    let isMine = $0.startLocation != spent
                    grip = nil
                    spent = nil
                    if isMine { end($0.translation, predicted: $0.predictedEndTranslation) }
                })
            #if os(macOS)
            .background(TrackpadSwipeReader(shows: shows, scrolls: scrolls, onChange: { drag = $0 }, onEnd: { end($0, predicted: $1) },
                                            onCancel: { end(.zero, predicted: .zero) }))
            #endif
            .onChange(of: shows) { _, _ in
                spent = grip
                putBack()
            }
            .task(id: flings) {
                guard flings > 0, (try? await Task.sleep(for: .seconds(HITMotion.Role.exit.arrival + 0.1))) != nil else { return }
                putBack()
            }
            .accessibilityAction(named: "Dismiss", onDismiss)
    }

    /// In its place at once.
    private func putBack() {
        guard drag != .zero else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { drag = .zero }
    }

    private func end(_ translation: CGSize, predicted: CGSize) {
        switch CompletionMotion.toastSwipe(translation: translation, predicted: predicted) {
        case .stay:
            withAnimation(HITMotion.standard(reduceMotion: reduceMotion)) { drag = .zero }
        case .away(let fling):
            flings += 1
            withAnimation(HITMotion.exit(reduceMotion: reduceMotion)) {
                drag = fling
                onDismiss()
            }
        }
    }
}

#if os(macOS)
/// Two fingers on the trackpad (or a finger on a Magic Mouse) over a toast. A swipe that sets out sideways is the toast's
/// to the end of its glide; one that sets out up or down is the list's under the pointer, and so are a wheel's clicks, which
/// have no beginning.
struct TrackpadSwipe {
    enum Step: Equatable {
        /// Not the toast's, nor were the ones held.
        case pass
        /// Too soon to say whose it is.
        case hold
        case moved(CGSize)
        case ended(CGSize, predicted: CGSize)
        case cancelled
        /// The toast's, with nothing to draw (the glide after the fingers have gone).
        case swallow
    }

    private enum State { case idle, starting, tracking, spent, gliding }
    private var state = State.idle
    private var translation: CGSize = .zero
    private var speed: CGSize = .zero
    private var last: TimeInterval = 0

    /// The fingers are on it now: its events are the toast's wherever the pointer is.
    var isTracking: Bool { state == .tracking }

    /// How far a flick carries, in seconds of its speed.
    static let carry: TimeInterval = 0.18
    /// Less than this is a brush of the fingers, whatever its speed: it carries nowhere.
    static let brush: CGFloat = 12
    /// The way they went counts from here: a first report can slip a point aside on its way up (the second review of brief 219:
    /// such a scroll over Review Inbox's toast made the delete for good).
    static let start: CGFloat = 5

    /// A swipe began somewhere else: what was left of this one is over.
    mutating func release() { state = .idle }

    /// Another toast stands here now: what is left of this swipe is nobody's.
    mutating func spend() { if state == .tracking || state == .starting { state = .spent } }

    /// `delta`: how far the fingers moved, right and down positive.
    mutating func handle(phase: NSEvent.Phase, momentum: NSEvent.Phase, delta: CGSize, time: TimeInterval) -> Step {
        if phase.contains(.began) {
            state = .starting
            translation = .zero
            speed = .zero
            last = time
        }
        switch state {
        case .idle:
            return .pass
        case .gliding:
            // Only the glide itself: anything else (a wheel's click) says that it is over.
            guard !momentum.isEmpty else {
                state = .idle
                return .pass
            }
            if momentum.contains(.ended) || momentum.contains(.cancelled) { state = .idle }
            return .swallow
        case .spent:
            if phase.contains(.ended) || phase.contains(.cancelled) { state = .gliding }
            return .swallow
        case .starting, .tracking:
            break
        }
        if phase.contains(.cancelled) {
            defer { state = .idle }
            return state == .starting ? .pass : .cancelled
        }
        translation.width += delta.width
        translation.height += delta.height
        if state == .starting {
            let isUnderWay = hypot(translation.width, translation.height) >= Self.start
            // Clearly sideways: what sets out aslant is the list's.
            if isUnderWay, abs(translation.width) > 1.5 * abs(translation.height) {
                state = .tracking
            } else if isUnderWay || phase.contains(.ended) {
                state = .idle
                return .pass
            }
        }
        if phase.contains(.ended) {
            state = .gliding
            let flicked = time - last < 0.1 && hypot(translation.width, translation.height) >= Self.brush
            return .ended(translation, predicted: CGSize(width: translation.width + (flicked ? speed.width * Self.carry : 0),
                                                         height: translation.height + (flicked ? speed.height * Self.carry : 0)))
        }
        let dt = time - last
        if delta != .zero, dt > 0 {
            // A trackpad reports at most every 8 ms: a shorter gap is two reports delivered together, no speed.
            let gap = max(dt, 0.008)
            speed = CGSize(width: delta.width / gap, height: delta.height / gap)
            last = time
        }
        return state == .starting ? .hold : .moved(translation)
    }
}

/// Watches the window's scroll events while the toast shows, and takes those that begin sideways over it.
private struct TrackpadSwipeReader: NSViewRepresentable {
    let shows: String
    let scrolls: ToastScrolls
    let onChange: (CGSize) -> Void
    let onEnd: (CGSize, CGSize) -> Void
    let onCancel: () -> Void

    func makeNSView(context: Context) -> TrackpadSwipeView { TrackpadSwipeView() }

    func updateNSView(_ view: TrackpadSwipeView, context: Context) {
        view.shows = shows
        view.scrolls = scrolls
        view.onChange = onChange
        view.onEnd = onEnd
        view.onCancel = onCancel
    }
}

final class TrackpadSwipeView: NSView {
    /// What the toast says: other words are another toast's.
    var shows = "" { didSet { if shows != oldValue { swipe.spend() } } }
    var scrolls = ToastScrolls.list
    var onChange: (CGSize) -> Void = { _ in }
    var onEnd: (CGSize, CGSize) -> Void = { _, _ in }
    var onCancel: () -> Void = {}
    private var swipe = TrackpadSwipe()
    /// The first reports of two fingers that have not said yet which way they go (`TrackpadSwipe.start`): the list gets them
    /// after all if they go up or down.
    private var held: [NSEvent] = []
    private var monitor: Any?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stop()
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self else { return event }
            return MainActor.assumeIsolated { self.takes(event) } ? nil : event
        }
    }

    override func removeFromSuperview() {
        stop()
        super.removeFromSuperview()
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    /// Clicks are the toast's own, above this view.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Whether the event is dealt with here: the toast's own, or handed to the list under the toast, which it would not
    /// reach by itself (the toast lies over it).
    func takes(_ event: NSEvent) -> Bool {
        let isOver = event.window === window && scrolls != .covered
            && bounds.contains(convert(event.locationInWindow, from: nil)) && !isUnderALayer(at: event.locationInWindow)
        if event.phase.contains(.began) {
            // The last swipe's end never came (the app was hidden in the middle of it): the toast goes back to its place.
            if swipe.isTracking { onCancel() }
            held = []
            if !isOver {
                swipe.release()
                return false
            }
        }
        // The way the fingers went, whichever way the person has scrolling set.
        let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
        let delta = CGSize(width: event.scrollingDeltaX * sign, height: event.scrollingDeltaY * sign)
        let step = swipe.handle(phase: event.phase, momentum: event.momentumPhase, delta: delta, time: event.timestamp)
        // The toast's, or nobody's: what was held is not the list's any more.
        if step != .hold, step != .pass { held = [] }
        switch step {
        case .hold: held.append(event)
        case .pass:
            let events = held + [event]
            held = []
            guard isOver || events.count > 1 else { return false }
            guard scrolls == .list else { return true }
            guard let list = scrollView(under: event.locationInWindow) else { return false }
            // The list follows two fingers by itself from their first event, taking the next ones from the queue: what was held
            // behind it goes back there before.
            for event in events.dropFirst().reversed() { NSApp.postEvent(event, atStart: true) }
            list.scrollWheel(with: events[0])
        case .moved(let translation): onChange(translation)
        case .ended(let translation, let predicted): onEnd(translation, predicted)
        case .cancelled: onCancel()
        case .swallow: break
        }
        return true
    }

    /// A chip's card lies over the toast there: it has a layer of its own above the window's content (`PickerPortal`).
    private func isUnderALayer(at point: NSPoint) -> Bool {
        guard let content = window?.contentView, let hit = content.superview?.hitTest(point) else { return false }
        return !hit.isDescendant(of: content)
    }

    /// The innermost list at `point` (in the window) that scrolls up and down.
    private func scrollView(under point: NSPoint) -> NSScrollView? {
        func find(in view: NSView) -> NSScrollView? {
            guard !view.isHidden, view.alphaValue > 0, view.bounds.contains(view.convert(point, from: nil)) else { return nil }
            for child in view.subviews.reversed() { if let found = find(in: child) { return found } }
            guard let list = view as? NSScrollView, let document = list.documentView,
                  document.frame.height > list.contentView.bounds.height + 1 else { return nil }
            return list
        }
        return window?.contentView.flatMap(find)
    }
}
#endif
