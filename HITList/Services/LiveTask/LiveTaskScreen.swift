#if os(iOS)
import ActivityKit
import Foundation
import OSLog

/// One of HITList's Live Activities as iOS has it now.
struct LiveTaskEntry: Equatable, Identifiable {
    enum Phase: Equatable {
        /// Still to appear, at a time given to iOS beforehand.
        case planned
        case shown
        /// Ended (iOS ends one after eight hours), though it may lie on the Lock Screen a while longer.
        case over
    }

    let id: String
    let attributes: LiveTaskAttributes
    let phase: Phase
    let state: LiveTaskAttributes.ContentState

    var taskID: UUID { attributes.taskID }
}

/// ActivityKit as `LiveTaskCenter` uses it; a test passes its own, so none ever starts an activity.
@MainActor
protocol LiveTaskScreen: AnyObject {
    /// The person allows HITList Live Activities on this device.
    var isAllowed: Bool { get }
    /// iOS is the only one who knows: a person swipes one away, and nothing is told.
    var entries: [LiveTaskEntry] { get }
    /// `appearsAt`: iOS shows it then, with an alert, whether HITList runs or not; nil: now. Only while HITList is in front.
    func start(_ attributes: LiveTaskAttributes, _ state: LiveTaskAttributes.ContentState, appearsAt: Date?) throws(LiveTaskRefusal)
    func update(_ id: String, to state: LiveTaskAttributes.ContentState) async
    /// `last`: what it still shows until `until`; without, it goes at once.
    func end(_ id: String, last: LiveTaskAttributes.ContentState?, until: Date?) async
}

/// Why iOS would not show a task, in the toast's words.
enum LiveTaskRefusal: Error, Equatable {
    case switchedOff, notOnThisDevice, full, other

    init(_ error: Error) {
        self = switch error as? ActivityAuthorizationError {
        case .denied: .switchedOff
        case .unsupported, .unsupportedTarget: .notOnThisDevice
        case .targetMaximumExceeded, .globalMaximumExceeded: .full
        default: .other
        }
    }

    var words: String {
        switch self {
        case .switchedOff: "Live Activities off"
        case .notOnThisDevice: "Not on this device"
        case .full: "Lock Screen is full"
        case .other: "Couldn't show it"
        }
    }
}

/// The real thing.
@MainActor
final class SystemLiveTaskScreen: LiveTaskScreen {
    private typealias LiveActivity = Activity<LiveTaskAttributes>
    private static let log = Logger(subsystem: "com.trammells.hitlist", category: "lockscreen")

    var isAllowed: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    var entries: [LiveTaskEntry] {
        LiveActivity.activities.compactMap { activity in
            let phase: LiveTaskEntry.Phase
            switch activity.activityState {
            case .pending: phase = .planned
            case .active, .stale: phase = .shown
            case .ended: phase = .over
            case .dismissed: return nil
            @unknown default: return nil
            }
            return LiveTaskEntry(id: activity.id, attributes: activity.attributes, phase: phase, state: activity.content.state)
        }
    }

    func start(_ attributes: LiveTaskAttributes, _ state: LiveTaskAttributes.ContentState, appearsAt: Date?) throws(LiveTaskRefusal) {
        do {
            if let appearsAt {
                let time = state.due.map { DueFormatter.timeText(for: $0) } ?? ""
                // The words are Apple Watch's; the iPhone shows the card itself.
                let alert = AlertConfiguration(title: "\(state.title)", body: "\(time)", sound: .default)
                _ = try LiveActivity.request(attributes: attributes, content: Self.content(state), pushType: nil, style: .standard,
                                             alertConfiguration: alert, start: appearsAt)
            } else {
                _ = try LiveActivity.request(attributes: attributes, content: Self.content(state), pushType: nil)
            }
            log(appearsAt.map { "planned for \($0.formatted(date: .omitted, time: .shortened))" } ?? "shown", attributes.taskID)
        } catch {
            log("refused: \(error.localizedDescription)", attributes.taskID)
            throw LiveTaskRefusal(error)
        }
    }

    func update(_ id: String, to state: LiveTaskAttributes.ContentState) async {
        guard let activity = activity(id) else { return }
        await activity.update(Self.content(state))
        log("changed", activity.attributes.taskID)
    }

    func end(_ id: String, last: LiveTaskAttributes.ContentState?, until: Date?) async {
        guard let activity = activity(id) else { return }
        await activity.end(last.map(Self.content), dismissalPolicy: until.map { .after($0) } ?? .immediate)
        log(last == nil ? "taken off" : "done, and off", activity.attributes.taskID)
    }

    /// Never a title (brief 159): the first eight characters of the task's id, as the widgets' lines have it.
    private func log(_ what: String, _ taskID: UUID) {
        Self.log.notice("Lock Screen, task \(taskID.uuidString.prefix(8), privacy: .public): \(what, privacy: .public)")
    }

    private func activity(_ id: String) -> LiveActivity? { LiveActivity.activities.first { $0.id == id } }

    /// Of several, the island shows the one with the highest score: the task whose time comes first.
    static func content(_ state: LiveTaskAttributes.ContentState) -> ActivityContent<LiveTaskAttributes.ContentState> {
        ActivityContent(state: state, staleDate: state.changesAt, relevanceScore: score(state))
    }

    static func score(_ state: LiveTaskAttributes.ContentState) -> Double {
        guard let due = state.due else { return 0 }
        // A day without a time comes after that day's times.
        let moment = state.hasTime ? due : due.addingTimeInterval(86_400)
        return max(1, 10_000_000_000 - moment.timeIntervalSinceReferenceDate)
    }
}
#endif
