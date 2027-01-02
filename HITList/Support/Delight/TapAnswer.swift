import QuartzCore
import SwiftUI

/// A tap is answered before what it asks for begins (round 46, brief 248; George: "it only registers like a full second after I press the
/// empty circle"). Until 1.0.4 the circle was filled in the same turn as the save, the list's new rows, the sound and the toast, so it was
/// seen once all of them were done. Round 43 did the same for the iPhone's bar.
@MainActor
enum TapAnswer {
    enum Kind: String {
        case completed, added
    }

    /// Draws what `answer` changes, hands it to the screen, and only then does `work`.
    ///
    /// Without motion: one begun here would stand still at its first step, which is what was there before, for as long as the work takes. What
    /// is to move begins after it.
    ///
    /// Both in one call, with nothing between them: there is no moment at which the app could be left, be ended or hear of another tap with
    /// the circle filled and the task not yet saved.
    static func give(_ kind: Kind, watch: TapWatch = .shared, _ answer: () -> Void, then work: () -> Void) {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still, answer)
        // SwiftUI draws what has changed as Core Animation gathers it, and the screen has it from here on, whatever this thread does next.
        CATransaction.flush()
        watch.answered(kind)
        work()
        watch.worked()
    }

    /// In a turn of the run loop of its own, once what has been changed until now is on the screen: what is to be seen next but need not hold
    /// up the finger that is on its way to another button.
    static func afterward(_ work: @escaping @MainActor () -> Void) {
        afterTheCommit { DispatchQueue.main.async { MainActor.assumeIsolated(work) } }
    }

    /// Once: as soon as Core Animation has taken what was drawn in this turn (its own observer has the order 2,000,000).
    static func afterTheCommit(_ work: @escaping @MainActor () -> Void) {
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, 2_000_001) { _, _ in
            MainActor.assumeIsolated(work)
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }
}

/// What a circle needs to answer its press by itself, before the list that does the work has heard of it.
///
///     @PressAnswer private var isAnswered
///     Button { _isAnswered.give { complete(task) } } label: { Image(systemName: isDone || isAnswered ? … : …) }
@propertyWrapper
struct PressAnswer: DynamicProperty {
    @State private var isGiven = false

    /// How long the circle is filled on its own word. Long before that whoever did the work says so itself (`isCompleted`, the list's
    /// `CompletionPhase`); where nobody does, it is empty again: a shared task that could not be changed, a repeating one that is open again.
    static var lasts: Duration = .milliseconds(400)

    var wrappedValue: Bool { isGiven }

    /// Fills the circle, and does `work`. A second press while the first is on its way does nothing.
    @MainActor
    func give(_ work: () -> Void) {
        guard !isGiven else { return }
        TapAnswer.give(.completed) { isGiven = true } then: { work() }
        let given = $isGiven
        Task { @MainActor in
            try? await Task.sleep(for: Self.lasts)
            given.wrappedValue = false
        }
    }
}

/// An editor stays until its circle has been seen filled, and then closes with the toast. The task is completed by then. Where the app is left
/// sooner, or the card goes, what is left to do is done at once.
@MainActor
final class PendingClose {
    private var work: (() -> Void)?

    func finish(after wait: Duration, _ work: @escaping () -> Void) {
        self.work = work
        Task { @MainActor in
            try? await Task.sleep(for: wait)
            finish()
        }
    }

    /// Now, if it is still to be done; never twice.
    func finish() {
        let work = work
        self.work = nil
        work?()
    }
}
