import Foundation
import Observation
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Something HITList has to say by itself, on one small card with two buttons (round 45).
struct Notice: Identifiable {
    /// What it is about. The first of them goes first where two wait.
    enum Topic: Int, Comparable {
        case update, badge

        static func < (a: Topic, b: Topic) -> Bool { a.rawValue < b.rawValue }
    }

    let topic: Topic
    var id: Topic { topic }
    let symbol: String
    let title: String
    var detail: String?
    /// The button that does it, in a word or two.
    let action: String
    /// Asked at the moment itself: what has settled meanwhile is not said.
    var holds: @MainActor () -> Bool = { true }
    var shown: @MainActor () -> Void = {}
    let act: @MainActor () -> Void
    /// "Not now", or the card swiped away.
    var putOff: @MainActor () -> Void = {}
}

/// When such a card slides in (`NoticeHost` draws it): one at a time, and never in anybody's way. It waits until HITList has been
/// in front for `quiet` seconds with nothing over the lists: no card or sheet, no question of the system's, no tip, no keyboard.
/// Once one has been shown, the next waits until the person leaves HITList and comes back.
///
/// With nothing to say it does nothing: it looks at the screen, once a second, only while a notice waits and the app is in front.
@MainActor
@Observable
final class NoticeDesk {
    static let shared = NoticeDesk()

    /// What it sees of the app; the tests bring their own.
    struct Surroundings {
        var isInFront: @MainActor () -> Bool = { LaunchScreenProbe.isInFront() }
        var isClear: @MainActor () -> Bool = { LaunchScreenProbe.isScreenClear() }
        var now: () -> Date = Date.init
        var aMoment: @MainActor () async -> Void = { try? await Task.sleep(for: .seconds(1)) }
    }

    static let quiet: TimeInterval = 4

    /// The card on show.
    private(set) var card: Notice?
    @ObservationIgnored private(set) var waiting: [Notice] = []
    @ObservationIgnored private let surroundings: Surroundings
    @ObservationIgnored private var quietSince: Date?
    @ObservationIgnored private var hadOneThisTime = false
    @ObservationIgnored private var look: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init(_ surroundings: Surroundings = Surroundings()) { self.surroundings = surroundings }

    /// Says it at the next good moment, in place of what was said or waited on the same topic.
    func offer(_ notice: Notice) {
        if card?.topic == notice.topic {
            card = notice
            return
        }
        waiting.removeAll { $0.topic == notice.topic }
        waiting.append(notice)
        listen()
        startLooking()
    }

    /// Says it at once: the answer to a button just pressed.
    func say(_ notice: Notice) {
        waiting.removeAll { $0.topic == notice.topic }
        card = notice
        notice.shown()
    }

    /// It has settled by itself.
    func withdraw(_ topic: Notice.Topic) {
        waiting.removeAll { $0.topic == topic }
        if card?.topic == topic { card = nil }
    }

    func act() {
        guard let notice = card else { return }
        card = nil
        notice.act()
    }

    func putOff() {
        guard let notice = card else { return }
        card = nil
        notice.putOff()
    }

    // MARK: - The moment

    /// The app came forward: from another app, or from the background.
    func cameBack() { hadOneThisTime = false }

    private func listen() {
        guard observers.isEmpty else { return }
        #if os(iOS)
        // Coming to the front also follows the system's own alerts, which are no coming back.
        on(UIApplication.willEnterForegroundNotification) { $0.cameBack() }
        on(UIApplication.didBecomeActiveNotification) { $0.startLooking() }
        #else
        on(NSApplication.didBecomeActiveNotification) {
            $0.cameBack()
            $0.startLooking()
        }
        #endif
    }

    private func on(_ name: Notification.Name, _ handle: @escaping @MainActor (NoticeDesk) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { handle(self) } }
        })
    }

    private func startLooking() {
        quietSince = nil
        guard look == nil, !waiting.isEmpty, !hadOneThisTime else { return }
        look = Task { [weak self] in
            while let self, self.looksAgain() { await self.surroundings.aMoment() }
            self?.look = nil
        }
    }

    /// One look. False when there is nothing more to look for: a card has slid in, nothing waits, or HITList is behind another app
    /// (coming forward looks again).
    private func looksAgain() -> Bool {
        waiting.removeAll { !$0.holds() }
        guard !waiting.isEmpty, card == nil, !hadOneThisTime, surroundings.isInFront() else { return false }
        guard surroundings.isClear() else {
            quietSince = nil
            return true
        }
        let now = surroundings.now()
        let since = quietSince ?? now
        quietSince = since
        guard now.timeIntervalSince(since) >= Self.quiet else { return true }
        let next = waiting.sorted { $0.topic < $1.topic }[0]
        waiting.removeAll { $0.topic == next.topic }
        hadOneThisTime = true
        card = next
        next.shown()
        return false
    }
}
