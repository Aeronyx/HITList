import Foundation
import HITListCore

/// The number on HITList's icon (round 45; George: "have the number of tasks due that day show up as a red number badge on the
/// app icon"), now and as time alone changes it. It is Today's own count (`NotificationPlan.Item.todaySection`): what is due
/// today, an opted-in switch that is due and the open shared tasks among them, and the overdue ones only with the second switch
/// in Settings ("Include overdue tasks").
///
/// **Right without the app**: at midnight another day's tasks are due, and an opted-in switch becomes one of today's at its time
/// or with its Switchboard's reset. All of it is known today, so iOS is handed a request for each change that carries the number
/// alone, no words and no sound (`NotificationPlan.badgeRequests`). Everything else that changes the number is a save or an
/// import, and each of those plans it again (`NotificationScheduler.triggers`).
struct BadgePlan: Equatable {
    struct Change: Equatable {
        let at: Date
        let count: Int
        /// Midnight or a Switchboard's reset: an hour on the wall, which comes where the iPhone is by then. False for a switch's
        /// own time, the same moment everywhere.
        let isWallClock: Bool
    }

    /// The number now; 0 is none.
    let count: Int
    /// The changes ahead, the soonest first, at most `limit`.
    let changes: [Change]

    static let none = BadgePlan(count: 0, changes: [])
    /// A week of midnights and one more: by then the app has been open, or iOS has given it a background refresh.
    static let limit = 8
    static let horizonDays = 14

    static func make(tasks: [NotificationPlan.Item], now: Date, includingOverdue: Bool, calendar: Calendar = .current,
                     limit: Int = BadgePlan.limit) -> BadgePlan {
        // A task counts by its day, so the days are counted once; only a switch has to be asked at each moment.
        var byDay: [Date: Int] = [:]
        var switches: [NotificationPlan.Item] = []
        for task in tasks where !task.isCompleted {
            if task.isSwitch {
                if task.switchOptedIn { switches.append(task) }
            } else if let due = task.dueDate {
                byDay[calendar.startOfDay(for: due), default: 0] += 1
            }
        }
        func count(at moment: Date) -> Int {
            let today = calendar.startOfDay(for: moment)
            let tasks = includingOverdue ? byDay.reduce(0) { $1.key <= today ? $0 + $1.value : $0 } : byDay[today] ?? 0
            return tasks + switches.filter { $0.todaySection(now: moment, calendar: calendar) != nil }.count
        }
        let first = count(at: now)
        var changes: [Change] = []
        var last = first
        for (moment, isWallClock) in moments(of: switches, after: now, calendar: calendar) where changes.count < limit {
            let next = count(at: moment)
            guard next != last else { continue }
            changes.append(Change(at: moment, count: next, isWallClock: isWallClock))
            last = next
        }
        return BadgePlan(count: first, changes: changes)
    }

    /// When the number may change by itself: each midnight, and for an opted-in switch each reset of its Switchboard and its time.
    private static func moments(of switches: [NotificationPlan.Item], after now: Date,
                                calendar: Calendar) -> [(at: Date, isWallClock: Bool)] {
        let end = calendar.date(byAdding: .day, value: horizonDays, to: now)!
        var found: [Date: Bool] = [:]
        func note(_ moment: Date, isWallClock: Bool) {
            // An hour on the wall wins: a switch due at 00:00 changes the number with the day.
            if moment > now, moment <= end { found[moment] = found[moment] == true || isWallClock }
        }
        var day = calendar.startOfDay(for: now)
        while day <= end, let next = calendar.date(byAdding: .day, value: 1, to: day) {
            day = calendar.startOfDay(for: next)
            note(day, isWallClock: true)
        }
        for item in switches {
            guard let board = item.switchboard else {
                if item.hasDueTime, let due = item.dueDate { note(due, isWallClock: false) }
                continue
            }
            var period = board.period(containing: now, calendar: calendar)
            while true {
                if item.hasDueTime {
                    note(board.dueMoment(due: item.dueDate, hasTime: true, now: period.start, calendar: calendar), isWallClock: false)
                }
                note(period.end, isWallClock: true)
                let following = board.period(containing: period.end, calendar: calendar)
                guard period.end <= end, following.end > period.end else { break }
                period = following
            }
        }
        return found.map { (at: $0.key, isWallClock: $0.value) }.sorted { $0.at < $1.at }
    }
}

extension NotificationPlan {
    /// Each change of the number has a request of its own, named for its moment.
    static let badgeIdentifierPrefix = "HITList.badge."

    static func isBadgeOnly(_ identifier: String) -> Bool { identifier.hasPrefix(badgeIdentifierPrefix) }

    /// The number's changes ahead as requests with nothing to read or hear in them.
    static func badgeRequests(_ badge: BadgePlan) -> [Request] {
        badge.changes.map { change in
            let at = Int(change.at.timeIntervalSince1970)
            return Request(identifier: "\(badgeIdentifierPrefix)\(at)", kind: .badge, taskID: nil, title: "", body: "",
                           triggerDate: change.at, dueDate: nil,
                           fingerprint: fingerprint(["badge", String(change.count), String(at), change.isWallClock ? "wall" : "moment"]),
                           badge: change.count, isWallClock: change.isWallClock)
        }
    }
}
