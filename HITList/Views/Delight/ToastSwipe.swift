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

    func body(content: Content) -> some View {
        content
            .offset(follows ? drag : .zero)
            .opacity(1 - min(1, hypot(drag.width, drag.height) / 160) * 0.6)
            // High priority: a drag takes over from the toast's button once it moves; a tap stays the button's.
            .highPriorityGesture(DragGesture(minimumDistance: 8)
                .onChanged { drag = $0.translation }
                .onEnded { end($0.translation, predicted: $0.predictedEndTranslation) })
            #if os(macOS)
            .background(TrackpadSwipeReader(onChange: { drag = $0 }, onEnd: { end($0, predicted: $1) },
                                            onCancel: { end(.zero, predicted: .zero) }))
            #endif
            .onChange(of: shows) { _, _ in putBack() }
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
/// from its first event to the end of its glide; one that sets out up or down is the list's under the pointer, and so are a
/// wheel's clicks, which have no beginning.
struct TrackpadSwipe {
    enum Step: Equatable {
        /// Not the toast's.
        case pass
        case moved(CGSize)
        case ended(CGSize, predicted: CGSize)
        case cancelled
        /// The toast's, with nothing to draw (the glide after the fingers have gone).
        case swallow
    }

    private enum State { case idle, tracking, gliding }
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

    /// A swipe began somewhere else: what was left of this one is over.
    mutating func release() { state = .idle }

    /// `delta`: how far the fingers moved, right and down positive.
    mutating func handle(phase: NSEvent.Phase, momentum: NSEvent.Phase, delta: CGSize, time: TimeInterval) -> Step {
        if phase.contains(.began) {
            state = abs(delta.width) > abs(delta.height) ? .tracking : .idle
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
        case .tracking:
            break
        }
        if phase.contains(.cancelled) {
            state = .idle
            return .cancelled
        }
        translation.width += delta.width
        translation.height += delta.height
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
        return .moved(translation)
    }
}

/// Watches the window's scroll events while the toast shows, and takes those that begin sideways over it.
private struct TrackpadSwipeReader: NSViewRepresentable {
    let onChange: (CGSize) -> Void
    let onEnd: (CGSize, CGSize) -> Void
    let onCancel: () -> Void

    func makeNSView(context: Context) -> TrackpadSwipeView { TrackpadSwipeView() }

    func updateNSView(_ view: TrackpadSwipeView, context: Context) {
        view.onChange = onChange
        view.onEnd = onEnd
        view.onCancel = onCancel
    }
}

final class TrackpadSwipeView: NSView {
    var onChange: (CGSize) -> Void = { _ in }
    var onEnd: (CGSize, CGSize) -> Void = { _, _ in }
    var onCancel: () -> Void = {}
    private var swipe = TrackpadSwipe()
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
        let isOver = event.window === window && bounds.contains(convert(event.locationInWindow, from: nil))
        if event.phase.contains(.began), !isOver {
            swipe.release()
            return false
        }
        // The way the fingers went, whichever way the person has scrolling set.
        let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
        let delta = CGSize(width: event.scrollingDeltaX * sign, height: event.scrollingDeltaY * sign)
        switch swipe.handle(phase: event.phase, momentum: event.momentumPhase, delta: delta, time: event.timestamp) {
        case .pass:
            guard isOver, let list = scrollView(under: event.locationInWindow) else { return false }
            list.scrollWheel(with: event)
        case .moved(let translation): onChange(translation)
        case .ended(let translation, let predicted): onEnd(translation, predicted)
        case .cancelled: onCancel()
        case .swallow: break
        }
        return true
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
