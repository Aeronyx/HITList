#if os(iOS)
import ActivityKit
import Foundation

/// One task on the Lock Screen, in the Dynamic Island and in StandBy: a Live Activity (brief 236). Compiled into the app,
/// which starts, changes and ends it (`LiveTaskCenter`), and into the widget extension, which draws it (`LiveTaskViews`).
/// The extension never opens the store, so everything it shows is here, and iOS takes 4 KB of it at the most.
struct LiveTaskAttributes: ActivityAttributes, Hashable {
    let taskID: UUID
    /// The task's time as it was when this one was planned to appear by itself (Settings → Reminders → "Show on the Lock
    /// Screen first"); nil for one a person put there.
    var plannedFor: Date?

    /// The task as its row shows it.
    struct ContentState: Codable, Hashable, Sendable {
        var title: String
        /// 1...4, 1 the most urgent.
        var priority: Int
        var due: Date?
        var hasTime: Bool
        var isRecurring: Bool
        var groupName: String?
        var groupColorHex: String?
        /// `ThemePalette.id` of the app's palette.
        var themeID: String
        /// Checked off: the last thing it shows.
        var isDone = false
        /// The next moment at which it reads differently with nothing changed in the task: its time, or midnight. iOS draws it
        /// again then without the app (`staleDate`), once.
        var changesAt: Date?

        init(title: String, priority: Int, due: Date?, hasTime: Bool, isRecurring: Bool, groupName: String?,
             groupColorHex: String?, themeID: String, isDone: Bool = false, now: Date, calendar: Calendar = .current) {
            self.title = Self.cut(title, toBytes: Self.titleBytes)
            self.priority = priority
            self.due = due
            self.hasTime = hasTime
            self.isRecurring = isRecurring
            self.groupName = groupName.map { Self.cut($0, toBytes: Self.groupBytes) }
            self.groupColorHex = groupColorHex
            self.themeID = themeID
            self.isDone = isDone
            changesAt = isDone ? nil : Self.nextChange(due: due, hasTime: hasTime, after: now, calendar: calendar)
        }

        /// Well past what two lines show, and under iOS's 4 KB however its JSON has to spell the letters (six bytes for one at the worst).
        static let titleBytes = 480
        static let groupBytes = 100

        static func cut(_ text: String, toBytes limit: Int) -> String {
            guard text.utf8.count > limit else { return text }
            var kept = String.UnicodeScalarView(), bytes = 0
            for scalar in text.unicodeScalars {
                bytes += UTF8.width(scalar)
                if bytes > limit { break }
                kept.append(scalar)
            }
            return String(kept)
        }

        /// iOS keeps an activity eight hours, and what it has ended four more on the Lock Screen.
        static let longestShown: TimeInterval = 12 * 3600

        /// Its time, when that comes while this one can still be there; otherwise midnight, when "Today" becomes "Yesterday".
        static func nextChange(due: Date?, hasTime: Bool, after now: Date, calendar: Calendar) -> Date? {
            guard let due else { return nil }
            if hasTime, due > now, due.timeIntervalSince(now) <= longestShown { return due }
            return calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
        }

        /// The moment to draw it as of. iOS may draw what follows `changesAt` ahead of time, so the clock alone would still
        /// read a task as not yet late.
        func moment(clock: Date, isStale: Bool) -> Date {
            guard isStale, let changesAt else { return clock }
            return max(clock, changesAt.addingTimeInterval(1))
        }
    }
}
#endif
