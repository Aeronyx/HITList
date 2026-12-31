#if os(iOS)
import Foundation

/// iOS shows a number on an icon only for an app that may send notifications. It asks that once, and its question says nothing of a
/// number, so HITList says first what it is for, on a card that slides in (`NoticeDesk`): only its button brings iOS's question.
///
/// Once, and at a moment when there is a number to show: a task is due today, HITList has been used before (never the very first
/// launch) and the lists are up with nothing over them. Not on the day iOS has asked something else for HITList. Whoever has allowed
/// notifications has the number without a word, and to whoever has refused them nothing is said here: Settings → General says it,
/// under the switch.
@MainActor
enum BadgeQuestion {
    /// The card has been shown on this device, whatever came of it.
    static let askedKey = "badge.asked"

    struct Situation: Equatable {
        var isOn = true
        /// iOS has never been asked for notifications.
        var isUndecided = true
        var asked = false
        var count = 1
        var isLaterLaunch = true
        /// When iOS last asked for the location, the other question that HITList brings up by itself.
        var otherQuestionAt: Date?
        var now = Date()
    }

    nonisolated static func isDue(_ s: Situation) -> Bool {
        guard s.isOn, s.isUndecided, !s.asked, s.count > 0, s.isLaterLaunch else { return false }
        return s.otherQuestionAt.map { abs(s.now.timeIntervalSince($0)) >= 86_400 } ?? true
    }

    static let title = "See today's count on the icon?"
    static var detail: String {
        "HITList can show how many tasks are due today. Your \(DevicePermissions.device) asks you to allow notifications for it."
    }
    static let action = "Show it"

    /// After each pass that finds iOS undecided (`NotificationScheduler`).
    static func look(count: Int, defaults: UserDefaults = AppGroup.defaults, desk: NoticeDesk? = nil, isLaterLaunch: Bool? = nil,
                     ask: @escaping @MainActor () async -> Void) {
        let desk = desk ?? .shared
        let isOn = { defaults.object(forKey: Preferences.showBadge) as? Bool ?? Preferences.showBadgeDefault }
        let situation = Situation(isOn: isOn(), asked: defaults.bool(forKey: askedKey), count: count,
                                  isLaterLaunch: isLaterLaunch ?? usedBefore,
                                  otherQuestionAt: defaults.object(forKey: Preferences.companionWeatherAskedAt) as? Date)
        guard isDue(situation) else { return desk.withdraw(.badge) }
        desk.offer(Notice(topic: .badge, symbol: "app.badge", title: title, detail: detail, action: action, holds: isOn,
                          shown: { defaults.set(true, forKey: askedKey) },
                          act: { Task { await ask() } }))
    }

    /// HITList has been opened here before this launch. `-askBadge YES` (Debug) says so on a first one, for the screen tests.
    static var usedBefore: Bool {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "askBadge") { return true }
        #endif
        return HITTips.isLaterLaunch
    }
}
#endif
