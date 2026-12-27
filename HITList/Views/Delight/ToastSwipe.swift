import SwiftUI
#if os(macOS)
import AppKit
#endif

extension View {
    /// A toast that a swipe sends away without doing what it offers (George, 2026-12-26: "A tap/click should trigger the
    /// undo, but a swipe outwards should just send it away"). Every toast in the app has it: a finger or a click and drag in
    /// any direction, and on the Mac two fingers sideways on the trackpad, as macOS's own notifications go. `follows`: the
    /// toast moves with the swipe (not one drawn in a small window of its own on the Mac, which would cut it off).
    func toastSwipe(follows: Bool = true, onDismiss: @escaping () -> Void) -> some View {
        modifier(ToastSwipe(follows: follows, onDismiss: onDismiss))
    }
}

private struct ToastSwipe: ViewModifier {
    let follows: Bool
    let onDismiss: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Where the finger has dragged the toast.
    @State private var drag: CGSize = .zero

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
            .accessibilityAction(named: "Dismiss", onDismiss)
    }

    private func end(_ translation: CGSize, predicted: CGSize) {
        switch CompletionMotion.toastSwipe(translation: translation, predicted: predicted) {
        case .stay:
            withAnimation(HITMotion.standard(reduceMotion: reduceMotion)) { drag = .zero }
        case .away(let fling):
            withAnimation(HITMotion.exit(reduceMotion: reduceMotion)) {
                drag = fling
                onDismiss()
            }
        }
    }
}

#if os(macOS)
/// Two fingers on the trackpad (or a finger on a Magic Mouse) over a toast. A swipe that sets out sideways is the toast's
/// from its first event to its last; one that sets out up or down is the list's under the pointer, which scrolls as if the
/// toast were not there. A wheel's clicks have no beginning and are always the list's.
struct TrackpadSwipe {
    enum Step: Equatable {
        /// Not the toast's: let it through.
        case pass
        case moved(CGSize)
        case ended(CGSize, predicted: CGSize)
        case cancelled
        /// The toast's, with nothing to draw (the momentum after the fingers have gone).
        case swallow
    }

    private(set) var isMine = false
    private var translation: CGSize = .zero
    private var speed: CGSize = .zero
    private var last: TimeInterval = 0

    /// How far a flick carries, in seconds of its speed.
    static let carry: TimeInterval = 0.18

    /// `delta`: how far the fingers moved, right and down positive.
    mutating func handle(phase: NSEvent.Phase, momentum: NSEvent.Phase, delta: CGSize, time: TimeInterval) -> Step {
        if phase.contains(.began) {
            isMine = abs(delta.width) > abs(delta.height)
            translation = .zero
            speed = .zero
            last = time
        }
        guard isMine else { return .pass }
        if !momentum.isEmpty {
            if momentum.contains(.ended) || momentum.contains(.cancelled) { isMine = false }
            return .swallow
        }
        if phase.contains(.cancelled) {
            isMine = false
            return .cancelled
        }
        translation.width += delta.width
        translation.height += delta.height
        if phase.contains(.ended) {
            // The momentum that follows is still the toast's (`isMine` stays until it ends or another swipe begins).
            let carried = time - last < 0.1 ? speed : .zero
            return .ended(translation, predicted: CGSize(width: translation.width + carried.width * Self.carry,
                                                         height: translation.height + carried.height * Self.carry))
        }
        let dt = max(time - last, 0.004)
        if delta != .zero {
            speed = CGSize(width: delta.width / dt, height: delta.height / dt)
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

    /// Whether the event is the toast's; it is then kept from the list.
    func takes(_ event: NSEvent) -> Bool {
        // A swipe is the toast's by where it begins; its later events come wherever the pointer is.
        if event.phase.contains(.began) || !swipe.isMine {
            guard event.window === window, bounds.contains(convert(event.locationInWindow, from: nil)) else { return false }
        }
        // The way the fingers went, whichever way the person has scrolling set.
        let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
        let delta = CGSize(width: event.scrollingDeltaX * sign, height: event.scrollingDeltaY * sign)
        switch swipe.handle(phase: event.phase, momentum: event.momentumPhase, delta: delta, time: event.timestamp) {
        case .pass: return false
        case .moved(let translation): onChange(translation)
        case .ended(let translation, let predicted): onEnd(translation, predicted)
        case .cancelled: onCancel()
        case .swallow: break
        }
        return true
    }
}
#endif
