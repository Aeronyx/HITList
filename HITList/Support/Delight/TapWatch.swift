import Foundation
import QuartzCore
#if os(iOS)
import UIKit
import UIKit.UIGestureRecognizerSubclass
#else
import AppKit
#endif

/// Sees to it that the next slow tap is seen (round 46, brief 248): when the answer to a completed or an added task comes later than
/// `patience` after the finger lifted, one line in the sync log says how late, who had the main thread meanwhile, what the work behind the
/// tap took, and how long the app had been in front. No title and no id, as in the rest of that log.
///
///     A completed task was answered 0.64 s late · before=reminders 0.31 s, widgets 0.12 s, other 0.21 s · save=0.02 s · list=0.05 s · sound=1.2 s · inFront=12 s
///
/// It costs nothing when all is well: whoever works on the main thread for long says so as it is done (`piece`), which is two readings of
/// the clock; no timer runs and nothing is written.
@MainActor
final class TapWatch {
    static let shared = TapWatch()
    /// Longer than a person takes for one with the press (a tenth of a second), short enough that none they call slow is missed.
    static let patience: TimeInterval = 0.25
    /// What is shorter than this holds up no finger, and isn't kept.
    static let shortest: TimeInterval = 0.008

    /// Work on the main thread by somebody who has a name.
    struct Piece: Equatable {
        let name: String
        let from: TimeInterval
        let to: TimeInterval
    }

    private let clock: () -> TimeInterval
    private let tappedAt: @MainActor () -> TimeInterval?
    private let write: @MainActor (String, [String: String]) -> Void
    private(set) var pieces: [Piece] = []
    private var frontSince: TimeInterval
    private var observer: NSObjectProtocol?

    /// A tap whose answer came late, until the work behind it is done. Its line is written a second later, and once.
    private struct Late {
        let kind: TapAnswer.Kind
        let tapped: TimeInterval
        let answered: TimeInterval
        let inFront: TimeInterval
    }
    private var late: Late?
    /// How long the last sound took from its tap until it began, and when that tap was; from the sound's own queue.
    nonisolated let sound = SoundWait()

    /// All but the last for the tests: the clock counts seconds since the machine started, as events do.
    init(clock: @escaping () -> TimeInterval = { CACurrentMediaTime() }, tappedAt: @escaping @MainActor () -> TimeInterval? = { TapWatch.lastTap() },
         write: @escaping @MainActor (String, [String: String]) -> Void = { CloudSyncMonitor.shared.write(.note, $0, level: .notice, fields: $1) }) {
        self.clock = clock
        self.tappedAt = tappedAt
        self.write = write
        frontSince = clock()
    }

    /// From the app's start: hears when the app comes to the front, when a finger lifts, and on the Mac of clicks and keys.
    func start() {
        guard observer == nil else { return }
        #if os(iOS)
        let front = UIApplication.didBecomeActiveNotification
        LiftedFinger.watch()
        #else
        let front = NSApplication.didBecomeActiveNotification
        PressedButton.watch()
        #endif
        observer = NotificationCenter.default.addObserver(forName: front, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.cameToTheFront() }
        }
    }

    func cameToTheFront() { frontSince = clock() }

    // MARK: Who has the main thread

    /// Where a piece that `note` tells of begins.
    var now: TimeInterval { clock() }

    /// Runs `work`, and remembers whose it was if it took long enough to hold up a finger.
    @discardableResult
    func piece<T>(_ name: String, _ work: () throws -> T) rethrows -> T {
        let from = clock()
        defer { note(name, since: from) }
        return try work()
    }

    func note(_ name: String, since from: TimeInterval) {
        let to = clock()
        guard to - from >= Self.shortest else { return }
        pieces.append(Piece(name: name, from: from, to: to))
        if pieces.count > 40 { pieces.removeFirst(20) }
    }

    // MARK: A tap

    /// What answers the tap is on its way to the screen.
    func answered(_ kind: TapAnswer.Kind) {
        let now = clock()
        // What no finger and no key asked for just now (VoiceOver's action, a shortcut) has no moment of its own.
        guard let tapped = tappedAt(), now - tapped > Self.patience, now - tapped < 10, late == nil else { return }
        late = Late(kind: kind, tapped: tapped, answered: now, inFront: max(0, tapped - frontSince))
    }

    /// The work behind it is done, but for what the lists draw: that is over once the main thread has nothing left to do.
    func worked() {
        let from = clock()
        TapAnswer.afterTheCommit { [weak self] in
            guard let self else { return }
            self.note("list", since: from)
            guard let late = self.late else { return }
            self.late = nil
            // A moment for the sound, which begins when it can.
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1))
                self?.tell(late)
            }
        }
    }

    private func tell(_ tap: Late) {
        write(Self.words(tap.kind, late: tap.answered - tap.tapped), Self.fields(pieces, tapped: tap.tapped, answered: tap.answered, inFront: tap.inFront, sound: sound.since(tap.tapped)))
    }

    nonisolated static func words(_ kind: TapAnswer.Kind, late: TimeInterval) -> String {
        "\(kind == .completed ? "A completed task" : "An added task") was answered \(SyncLogFormat.duration(late)) after the tap"
    }

    /// `before`: who had the main thread between the tap and its answer, the longest first, and how much of it nobody here has a name for.
    nonisolated static func fields(_ pieces: [Piece], tapped: TimeInterval, answered: TimeInterval, inFront: TimeInterval, sound: TimeInterval?) -> [String: String] {
        var held: [String: TimeInterval] = [:]
        for piece in pieces where piece.to > tapped && piece.from < answered {
            held[piece.name, default: 0] += min(piece.to, answered) - max(piece.from, tapped)
        }
        // A save inside of somebody's piece is in both: never more than the whole.
        let other = max(0, answered - tapped - held.values.reduce(0, +))
        var before = held.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map { "\($0.key) \(SyncLogFormat.duration($0.value))" }
        if other >= 0.02 || before.isEmpty { before.append("other \(SyncLogFormat.duration(other))") }
        var fields = ["before": before.joined(separator: ", "), "inFront": SyncLogFormat.duration(inFront)]
        for name in ["save", "list"] {
            let own = pieces.filter { $0.name == name && $0.from >= answered }.reduce(0) { $0 + $1.to - $1.from }
            fields[name] = SyncLogFormat.duration(own)
        }
        if let sound { fields["sound"] = SyncLogFormat.duration(sound) }
        return fields
    }

    /// When the tap, the click or the key was made that the app has just heard of, by its own clock: it may have waited to be heard, and that
    /// is what is to be known. Nil where the last one was heard of a while ago: a spoken task is added a second or two after Return, VoiceOver
    /// presses with no event at all, and neither was late.
    static func lastTap() -> TimeInterval? {
        #if os(iOS)
        let last = LiftedFinger.last
        #else
        let last = PressedButton.last
        #endif
        return last.flatMap { CACurrentMediaTime() - $0.heard < 0.5 ? $0.made : nil }
    }
}

/// How long a sound waited for the system's audio, from the queue it waits on.
final class SoundWait: @unchecked Sendable {
    private let lock = NSLock()
    private var last: (asked: TimeInterval, took: TimeInterval)?

    func began(asked: TimeInterval, took: TimeInterval) { lock.withLock { last = (asked, took) } }
    /// Nil: none that was asked for after `moment` has begun.
    func since(_ moment: TimeInterval) -> TimeInterval? { lock.withLock { last.flatMap { $0.asked >= moment ? $0.took : nil } } }
}

#if os(macOS)
/// Hears of every click and key as the app takes it from its queue, and lets it go on its way.
@MainActor
private enum PressedButton {
    private(set) static var last: (made: TimeInterval, heard: TimeInterval)?
    private static var monitor: Any?

    static func watch() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .keyDown]) { event in
            last = (event.timestamp, CACurrentMediaTime())
            return event
        }
    }
}
#else
/// Hears when a finger leaves the screen, and takes no touch from anybody: SwiftUI's buttons say that they were pressed, not when.
private final class LiftedFinger: UIGestureRecognizer, UIGestureRecognizerDelegate {
    private(set) static var last: (made: TimeInterval, heard: TimeInterval)?
    private static var observer: NSObjectProtocol?

    /// Every window of the app, as it becomes key (as `CaretTaps` does).
    static func watch() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: UIWindow.didBecomeKeyNotification, object: nil, queue: .main) { note in
            MainActor.assumeIsolated {
                guard let window = note.object as? UIWindow, !(window.gestureRecognizers ?? []).contains(where: { $0 is LiftedFinger }) else { return }
                window.addGestureRecognizer(LiftedFinger())
            }
        }
    }

    private init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = touches.first { Self.last = (touch.timestamp, CACurrentMediaTime()) }
        state = .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { false }
}
#endif
