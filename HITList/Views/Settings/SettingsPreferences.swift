import Foundation
import HITListCore

/// Preference keys that Settings v2 added (brief 21). `Preferences.swift` holds the shared ones
/// (`startTab`, `defaultReminderOffsetMinutes`, …); these follow the same rules: stored in
/// `AppGroup.defaults`, names stable once shipped.
extension Preferences {
    // MARK: Reminders

    /// One local notification a day listing today's and overdue tasks (`NotificationPlan.summaryRequest`).
    static let morningSummaryEnabled = "pref.morningSummary.enabled"
    static let morningSummaryEnabledDefault = false
    /// When the morning summary goes out, in minutes after midnight; 480 = 8:00.
    static let morningSummaryMinutes = "pref.morningSummary.minutes"
    static let morningSummaryMinutesDefault = 8 * 60

    /// The choices of Settings → Reminders → Default reminder, in minutes before the due time.
    static let defaultReminderOffsetChoices = [0, 5, 10, 15, 30, 60]

    /// "At due time", "15 min before", "1 hr before".
    static func defaultReminderLabel(minutes: Int) -> String {
        switch minutes {
        case ...0: return "At due time"
        case 60: return "1 hr before"
        case let m where m % 60 == 0: return "\(m / 60) hr before"
        default: return "\(minutes) min before"
        }
    }

    // MARK: General

    /// "sunday", "monday" or "system" (the device calendar's first weekday). Default "monday", which is
    /// what `DateExpressionParser` has always used. Read through `weekStartWeekday(calendar:)`.
    static let weekStart = "pref.weekStart"
    static let weekStartDefault = "monday"
    static let weekStartChoices = ["sunday", "monday", "system"]

    /// "Sunday", "Monday", "System (Sunday)".
    static func weekStartLabel(_ stored: String, calendar: Calendar = .current) -> String {
        switch stored {
        case "sunday": return "Sunday"
        case "system":
            let names = calendar.standaloneWeekdaySymbols
            let index = calendar.firstWeekday - 1
            return names.indices.contains(index) ? "System (\(names[index]))" : "System"
        default: return "Monday"
        }
    }

    /// The app icon badge shows how many tasks are due today (`BadgePlan`, set by `NotificationScheduler`). On unless somebody
    /// switched it off (round 45; until 1.0.3 it was off unless somebody switched it on, and counted the overdue ones too).
    static let showBadge = "pref.showBadge"
    static let showBadgeDefault = true
    /// "Include overdue tasks", under it.
    static let badgeIncludesOverdueKey = "pref.badge.includesOverdue"
    static let badgeIncludesOverdueDefault = false

    // MARK: Lists (briefs 57, 61)

    /// The Inbox's and Today's "Sort by" (`ListSort`, stored by raw value), each remembered on its own. New keys
    /// in 0.8.1: 0.8.0's "Group by" (`pref.grouping.*`) is not read, so everyone starts on Priority again.
    static let inboxSort = "pref.sort.inbox"
    static let todaySort = "pref.sort.today"
    static let listSortDefault = ListSort.priority
    /// What the Inbox was sorted by when By hand was chosen: the tasks nobody has moved are still in that order (`ManualOrder`), so
    /// the choice moves none of them.
    static let inboxSortBeforeHand = "pref.sort.inbox.beforeHand"
    /// The Groups whose own list this device shows sorted by hand, by their ids, a space between two; any other is by date.
    static let groupsByHand = "pref.sort.groupsByHand"

    /// A stored sort if `offered` has it; Priority for nothing, a value from another build, or a sort this list
    /// doesn't offer (Today has no Date).
    static func sort(_ stored: String?, offered: [ListSort]) -> ListSort {
        stored.flatMap(ListSort.init(rawValue:)).flatMap { offered.contains($0) ? $0 : nil } ?? listSortDefault
    }

    /// `inboxSortBeforeHand`, which is never By hand itself.
    static func sortBeforeHand(_ stored: String?) -> ListSort { sort(stored, offered: ListSort.inbox.filter { $0 != .manual }) }

    static func isByHand(_ group: UUID, in stored: String) -> Bool { stored.contains(group.uuidString) }

    /// `groupsByHand` with `group` in or out of it. `groups`: every Group there is; one that was deleted is forgotten.
    static func groupsByHand(_ stored: String, setting group: UUID, byHand: Bool, among groups: [UUID]) -> String {
        groups.filter { $0 == group ? byHand : isByHand($0, in: stored) }.map(\.uuidString).joined(separator: " ")
    }

    // MARK: Readers

    /// The calendar weekday (1 = Sunday, 2 = Monday) a week starts on, for `DateExpressionParser(weekStart:)`.
    static func weekStartWeekday(_ stored: String? = AppGroup.defaults.string(forKey: weekStart),
                                 calendar: Calendar = .current) -> Int {
        switch stored ?? weekStartDefault {
        case "sunday": return 1
        case "system": return calendar.firstWeekday
        default: return 2
        }
    }

    /// The default reminder offset in minutes (never negative).
    static var defaultReminderOffset: Int {
        NotificationScheduler.Settings().defaultOffsetMinutes  // brief 214: as the plan reads it, 0 while "Tasks with a time" is off
    }

    /// Settings → Reminders → "Show on the Lock Screen first" (iPhone and iPad, brief 236): a task with a time and a "!"
    /// reminder of its own appears on the Lock Screen an hour before. Off until switched on.
    static let lockScreenFirst = "pref.reminders.lockScreenFirst"
    static let lockScreenFirstDefault = false
    static var isLockScreenFirstOn: Bool { value(lockScreenFirst, default: lockScreenFirstDefault) }

    static var isMorningSummaryOn: Bool { value(morningSummaryEnabled, default: morningSummaryEnabledDefault) }

    /// The summary's time of day, clamped to a valid minute of the day.
    static var morningSummaryTime: Int {
        min(max(0, value(morningSummaryMinutes, default: morningSummaryMinutesDefault)), 24 * 60 - 1)
    }

    static var isBadgeOn: Bool { value(showBadge, default: showBadgeDefault) }
    static var badgeIncludesOverdue: Bool { value(badgeIncludesOverdueKey, default: badgeIncludesOverdueDefault) }

    /// The page the iPhone opens on: the stored one if it names a page, otherwise Today. The Flipboard is one still, though the bar
    /// has no button for it any more, and Browse is one again (a "browse" stored before 0.6.0 opened on Today meanwhile).
    static func startTabValue(_ stored: String? = AppGroup.defaults.string(forKey: startTab)) -> MobileTab {
        stored.flatMap(MobileTab.init(rawValue:)) ?? MobileTab(rawValue: startTabDefault) ?? .today
    }

    /// Settings → General → Start screen's choices: every page, the bar's first, in its order, then the Flipboard.
    static var startScreenChoices: [MobileTab] { MobileTab.allCases }
}
