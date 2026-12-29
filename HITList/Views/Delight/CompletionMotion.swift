import SwiftUI

/// The completion sequence's timing in one place, each step on its `HITMotion` role:
///
/// 1. the check pops (`celebrate`, `hitCelebratePop`) and swaps to a filled check;
/// 2. the strike sweeps across the title left to right while the title dims (200 ms ease-out);
/// 3. the row flashes the accent (`completionRowBackground`), then slides a little to the trailing edge
///    as the list fades it (`exit`, 150 ms ease-in), and while it fades the list closes over it (`gap`);
/// 4. the undo toast rises in with `enter` and leaves with `exit`, or is swiped away (`toastSwipe`).
///
/// Reduce Motion (and Reduce Effects, for the pop and the slide) keeps the swap, the strike as a fade and
/// the toast as a fade, and drops the pop and the slide.
enum CompletionMotion {
    /// The strike sweep and the title dimming with it. Stays at 200 ms: long enough to read as a stroke.
    static let strikeDuration: TimeInterval = 0.2
    static let strike = Animation.easeOut(duration: strikeDuration)

    /// How long a checked row stays before it leaves: long enough for the check's pop (`hitCelebratePop`,
    /// 330 ms) and the strike (200 ms) to land, no longer (George, build 11: "snappier"; it was 600 ms).
    static let hold: Duration = .milliseconds(380)
    /// How long a row waits at most for others that are checked right after it (`CompletionAnimator.wait`).
    static let patience: Duration = .milliseconds(1500)
    /// The list closes over the row while it still fades, from this long after the fade began: one movement. Until 1.0.2 the row
    /// left a hole that stood for a moment and then shut in one go. (A Mac's list closes it at its own pace, 250 ms.)
    static let gapDelay: Duration = .milliseconds(80)
    static let gap = Animation.easeInOut(duration: 0.22)

    /// How far a completed row slides toward the trailing edge while it fades out.
    static let slideDistance: CGFloat = 24
    static func slideAway(calmMotion: Bool) -> Animation? { HITMotion.exit(reduceMotion: calmMotion) }

    /// The undo toast: rises from the bottom edge with `enter`, fades down with `exit`; a plain fade under
    /// Reduce Motion. The animations ride on the transition, so it looks the same whatever animation the
    /// caller wraps the change in.
    ///
    ///     if toast.isVisible {
    ///         CompletionToast(message: toast.message, onUndo: undo)
    ///             .transition(CompletionMotion.toastTransition(reduceMotion: reduceMotion))
    ///     }
    static func toastTransition(reduceMotion: Bool) -> AnyTransition {
        let insertion: AnyTransition = reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity)
        let removal: AnyTransition = reduceMotion ? .opacity : .offset(y: 12).combined(with: .opacity)
        return .asymmetric(insertion: insertion.animation(HITMotion.enter(reduceMotion: reduceMotion)),
                           removal: removal.animation(HITMotion.exit(reduceMotion: reduceMotion)))
    }

    /// What a drag on the undo toast ends in: back in place, or away (no undo) to `fling`, the offset it
    /// leaves toward on `exit`.
    enum ToastSwipe: Equatable {
        case stay
        case away(fling: CGSize)
    }

    /// Down past `swipeDistance`, or sideways or up past twice that, sends the toast away; so does a short
    /// flick whose predicted end gets there. (Up gave a little and came back until brief 219; there is nothing else a
    /// flick up on a toast can mean.)
    static let swipeDistance: CGFloat = 28
    static let flingDistance: CGFloat = 120

    static func toastSwipe(translation t: CGSize, predicted p: CGSize) -> ToastSwipe {
        let side = max(abs(t.width), abs(p.width))
        let down = max(t.height, p.height)
        let up = max(-t.height, -p.height)
        if side >= swipeDistance * 2, side >= down, side >= up {
            let sign: CGFloat = (abs(p.width) >= abs(t.width) ? p.width : t.width) < 0 ? -1 : 1
            return .away(fling: CGSize(width: sign * max(flingDistance * 2, side), height: t.height))
        }
        if down >= swipeDistance, down >= up {
            return .away(fling: CGSize(width: t.width, height: max(flingDistance, down)))
        }
        if up >= swipeDistance * 2 {
            return .away(fling: CGSize(width: t.width, height: -max(flingDistance, up)))
        }
        return .stay
    }
}

/// What becomes of a completed row once its check has been seen.
enum CompletedRowFate {
    /// It still belongs where it is (Show completed): it settles there.
    case settles
    /// A repeating task, open on its next day, in a list that shows that day too: it goes there.
    case movesOn
    case leaves
}

extension Binding {
    /// A completed row's way from the tap to its end, for every list: its check, strike and flash (`CompletionMotion.hold`), then
    /// `fate`. Rows checked quickly one after another go together, in one movement, which the first of their tasks to wake makes for all
    /// of them. Every step asks for the row's token, so an Undo or a newer completion of the same task wins.
    @MainActor
    func finish<Anchor>(_ id: UUID, token: Int, reduceMotion: Bool, fate: (UUID) -> CompletedRowFate) async
    where Value == CompletionAnimator<Anchor> {
        try? await Task.sleep(for: CompletionMotion.hold)
        while wrappedValue.isPending(id, token: token), !Task.isCancelled,
              let wait = wrappedValue.wait(at: .now, hold: CompletionMotion.hold, patience: CompletionMotion.patience) {
            try? await Task.sleep(for: wait)
        }
        guard wrappedValue.isPending(id, token: token) else { return }
        let seen = wrappedValue.seen(at: .now, hold: CompletionMotion.hold)
        var leaving: [UUID: Int] = [:]
        for (id, token) in seen {
            switch fate(id) {
            case .settles: withAnimation(HITMotion.standard) { _ = wrappedValue.remove(id, token: token) }
            case .movesOn: withAnimation(reduceMotion ? nil : .snappy) { _ = wrappedValue.remove(id, token: token) }
            case .leaves: leaving[id] = token
            }
        }
        guard !leaving.isEmpty else { return }
        /// All of them in one write, which is one change of the list.
        func change(_ step: (inout Value, UUID, Int) -> Void) {
            var rows = wrappedValue
            for (id, token) in leaving { step(&rows, id, token) }
            wrappedValue = rows
        }
        withAnimation(HITMotion.exit) { change { $0.collapse($1, token: $2) } }
        // Reduce Motion: the fade is the whole effect; the gap closes without sliding, once the row has gone.
        try? await Task.sleep(for: reduceMotion ? .seconds(HITMotion.Role.exit.arrival) : CompletionMotion.gapDelay)
        var transaction = Transaction(animation: reduceMotion ? nil : CompletionMotion.gap)
        transaction.disablesAnimations = reduceMotion
        withTransaction(transaction) { change { $0.remove($1, token: $2) } }
    }
}
