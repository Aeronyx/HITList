import Foundation

/// Upcoming's day rules (brief 74), pure so the app's Upcoming and the Upcoming widget judge a task the same way: an
/// open top-level task is scheduled on the day it is listed under (`FlipboardSwitch.listedDueDate`): a Flipboard switch that has
/// become a task on today, as on every other list (round 45), and any other switch nowhere. The app's `UpcomingSchedule` asks here.
public enum UpcomingDays {
    /// An open top-level task, a switch only as one of today's tasks.
    public static func isScheduled<T: FilterableTask>(_ task: T, now: Date, calendar: Calendar = .current) -> Bool {
        !task.filterIsCompleted && !task.filterIsSubtask
            && FlipboardSwitch.listing(for: task, now: now, calendar: calendar) != .hidden
    }

    /// Scheduled tasks per day (each a start of day), for the dots under a week or a month: every dated one, the days
    /// before today too.
    public static func counts<T: FilterableTask>(_ tasks: [T], now: Date, calendar: Calendar = .current) -> [Date: Int] {
        var counts: [Date: Int] = [:]
        for task in tasks where isScheduled(task, now: now, calendar: calendar) {
            guard let due = FlipboardSwitch.listedDueDate(for: task, now: now, calendar: calendar) else { continue }
            counts[calendar.startOfDay(for: due), default: 0] += 1
        }
        return counts
    }

    /// The scheduled tasks of `dayCount` days from today, by day (each a start of day), in Today's order
    /// (`TaskOrdering.sorted`); days without tasks are left out.
    public static func days<T: FilterableTask>(_ tasks: [T], now: Date, dayCount: Int,
                                               calendar: Calendar = .current) -> [(date: Date, tasks: [T])] {
        let today = DayNumber(now, calendar: calendar)
        var buckets: [Int: [T]] = [:]
        for task in tasks where isScheduled(task, now: now, calendar: calendar) {
            guard let due = FlipboardSwitch.listedDueDate(for: task, now: now, calendar: calendar) else { continue }
            let index = DayNumber(due, calendar: calendar).value - today.value
            if (0..<dayCount).contains(index) { buckets[index, default: []].append(task) }
        }
        return buckets.keys.sorted().map { index in
            (start(ofDay: index, after: now, calendar: calendar),
             TaskOrdering.sorted(buckets[index] ?? [], now: now, calendar: calendar))
        }
    }

    // MARK: - Counting days (brief 194's review)

    /// Whole days from `from`'s day to `to`'s, in `calendar`'s zone. Counted between the local dates, never between the
    /// days' first instants: where the clocks jump at midnight (America/Santiago on 2026-09-06, America/Havana on
    /// 2026-03-08) a day starts at 01:00 and is 23 hours long, so tomorrow's first instant came "0 days" after today's
    /// and tomorrow's tasks were filed under today.
    public static func days(from: Date, to: Date, calendar: Calendar = .current) -> Int {
        DayNumber(to, calendar: calendar).value - DayNumber(from, calendar: calendar).value
    }

    /// The first instant of the day `offset` days after `day`'s, in `calendar`'s zone (01:00 on a day that starts
    /// then).
    public static func start(ofDay offset: Int, after day: Date, calendar: Calendar = .current) -> Date {
        let local = DayAnchor.localDay(of: day, calendar: calendar)
        let anchor = DayAnchor.anchor(of: local).addingTimeInterval(Double(offset) * 86_400)
        return DayAnchor.start(of: DayAnchor.day(of: anchor, calendar: calendar), calendar: calendar)
    }

    /// A local date as a whole number: the moment's wall-clock time in `calendar`'s zone, in whole days since the
    /// reference date. Two moments share it exactly when they share a date there, and consecutive dates are one apart.
    struct DayNumber {
        let value: Int

        init(_ moment: Date, calendar: Calendar) {
            self.init(moment, zone: calendar.timeZone)
        }

        init(_ moment: Date, zone: TimeZone) {
            let local = moment.timeIntervalSinceReferenceDate + Double(zone.secondsFromGMT(for: moment))
            value = Int((local / 86_400).rounded(.down))
        }
    }
}
