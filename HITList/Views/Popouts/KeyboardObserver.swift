#if os(iOS)
import SwiftUI
import UIKit
import Observation

extension UIApplication {
    /// Takes the keyboard from whichever field has it.
    @MainActor
    static func letKeyboardGo() {
        shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

/// The on-screen keyboard's height, from `keyboardWillChangeFrame`, for views that place themselves
/// above the keyboard by hand instead of through the keyboard safe area. `PopoutHost` uses it for the
/// iPhone quick-add card and `FloatingSwitchCard` for the Flipboard's: the card follows the keyboard up and
/// down on the keyboard's own curve (`Follow`), and when the card is put away it keeps the height it had, so
/// it fades in place while the keyboard drops instead of riding the shrinking safe area down (which stuttered).
@MainActor
@Observable
final class KeyboardObserver {
    static let shared = KeyboardObserver()

    /// The keyboard's height above the bottom of the screen; 0 when it is hidden.
    private(set) var height: CGFloat = 0
    /// The height the latest notification asked for, which `height` reaches a moment later.
    @ObservationIgnored private var target: CGFloat = 0

    /// Where the keyboard is going, read without observing it: a picker card asks once, as it opens (brief 107), and
    /// must not redraw its chip on every keyboard move.
    var heightUnobserved: CGFloat { target }

    /// The keyboard's own curve over `duration` (the notification's, 0.383 s on iOS 26 and 27).
    static func follow(duration: TimeInterval) -> Animation { Animation(Follow(duration: duration)) }

    private var observer: NSObjectProtocol?

    init() {
        observer = NotificationCenter.default.addObserver(forName: UIResponder.keyboardWillChangeFrameNotification,
                                                          object: nil, queue: .main) { [weak self] note in
            let end = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
            let duration = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double
            MainActor.assumeIsolated { self?.update(endFrame: end, duration: duration) }
        }
    }

    private func update(endFrame: CGRect?, duration: Double?) {
        guard let endFrame else { return }
        let screen = UIScreen.main.bounds
        let visible = max(0, screen.maxY - endFrame.minY)
        // A hidden keyboard reports a frame at or below the screen's bottom.
        let newHeight = endFrame.minY >= screen.maxY ? 0 : visible
        guard newHeight != target else { return }
        target = newHeight
        let animation = Self.follow(duration: Follow.duration(fromNotification: duration))
        // The notification arrives inside UIKit's own keyboard animation, and a SwiftUI change made there was
        // drawn wrongly (brief 75): the card vanished for six frames, flew back up from below and only then came
        // down, or jumped up before coming down. Changed on the next turn of the run loop, outside that block, it
        // moves on its own animation, a few frames behind the keyboard and on its curve. (The spring this used until
        // round 17 arrived ~350 ms after the keyboard.)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.target == newHeight else { return }
            withAnimation(animation) { self.height = newHeight }
        }
    }

    // MARK: A sheet in the keyboard's place

    /// How far a sheet reaches up from the bottom of the screen that has taken the keyboard's place: quick add's date menu (brief 242).
    /// 0 with none.
    private(set) var sheetHeight: CGFloat = 0
    /// A sheet is there, or on its way up; not once it goes, when it still says where it is.
    private(set) var sheetIsUp = false
    /// The keyboard's height as the sheet came, to give its place back to.
    @ObservationIgnored private var heightBeforeSheet: CGFloat = 0
    /// The last sheet's height, for the next to begin with: it is known only once the sheet has been laid out.
    @ObservationIgnored private var lastSheetHeight: CGFloat = 440
    @ObservationIgnored private var letsGo: Task<Void, Never>?

    /// What the card stands on: the keyboard, or the sheet that is there instead of it. As the one goes the other comes, and the card
    /// between them goes straight from the one's top to the other's.
    var top: CGFloat { max(height, sheetHeight) }

    /// A sheet comes up in the keyboard's place.
    func sheetComes() {
        letsGo?.cancel()
        letsGo = nil
        if !sheetIsUp { heightBeforeSheet = target }
        sheetIsUp = true
        sheetReaches(lastSheetHeight)
    }

    /// The sheet has been laid out, or has grown.
    func sheetReaches(_ height: CGFloat) {
        guard sheetIsUp, height > 0, height < UIScreen.main.bounds.height, sheetHeight != height else { return }
        lastSheetHeight = height
        withAnimation(Self.follow(duration: Self.sheetDuration)) { sheetHeight = height }
    }

    /// The sheet goes and the keyboard comes back, which says so a moment later: until then the card has the keyboard's place to go
    /// to. Where none comes (a keyboard of its own is connected), the card comes to rest after it.
    func sheetGoes() {
        guard sheetIsUp else { return }
        sheetIsUp = false
        withAnimation(Self.follow(duration: Self.sheetDuration)) { sheetHeight = heightBeforeSheet }
        letsGo = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard let self, !Task.isCancelled else { return }
            withAnimation(Self.follow(duration: Self.sheetDuration)) { self.sheetHeight = 0 }
        }
    }

    /// The keyboard's usual time: the card keeps to its curve whichever it goes with.
    static let sheetDuration: TimeInterval = 0.383

    /// Tests and previews: set the height without a notification.
    func set(height: CGFloat) {
        target = height
        self.height = height
    }

    /// The keyboard's motion, measured frame by frame on the iPhone 17 simulator (iOS 27.0) in round 17: it is no
    /// spring but a plain ease-out, `1 - e^(-t/τ)` with τ a fifth of the notification's duration (77 ms of its
    /// 383 ms; fitted within 0.08 over twelve frames, where a critically damped spring was four times further
    /// off). It starts at full speed, is 90% of the way there in about 170 ms and has settled when the
    /// duration ends.
    struct Follow: CustomAnimation {
        var duration: TimeInterval

        /// The fraction of the way at `time` into a `duration`-long move; exactly 1 at its end.
        static func fraction(at time: TimeInterval, duration: TimeInterval) -> Double {
            guard duration > 0 else { return 1 }
            let t = min(max(time / duration, 0), 1)
            return (1 - exp(-5 * t)) / (1 - exp(-5))
        }

        /// The notification's duration, or the keyboard's usual one when it gives none (or zero, as a keyboard
        /// that is only changing its input view does).
        static func duration(fromNotification value: Double?) -> TimeInterval {
            guard let value, value > 0 else { return 0.383 }
            return value
        }

        func animate<V: VectorArithmetic>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V? {
            guard time < duration else { return nil }
            return value.scaled(by: Self.fraction(at: time, duration: duration))
        }
    }
}
#endif
