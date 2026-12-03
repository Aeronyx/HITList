import Foundation

/// A deliberately small recurrence model: every N days/weeks/months/years,
/// optionally restricted to specific weekdays (weekly only).
///
/// Monthly and yearly rules may carry an anchor day: the day of the month the task started on, so "every
/// month" from Jan 31 goes Feb 28, Mar 31, Apr 30 instead of drifting to the 28th, and "every year" from
/// Feb 29 comes back to Feb 29 in the next leap year (George, 2026-11-02). A timed task's rule carries its
/// wall-clock time too, so a repeat at 2:30 that the spring change pushed to 3:00 comes back to 2:30 the
/// next day (George, 2026-11-03). Equality ignores both: they follow the task's due date, not the repeat.
///
/// A monthly or yearly rule may also have a place typed in quick add (brief 71): "every month on the
/// 28th", "every last day of the month", "every first Monday", "every year on Mar 3". A place belongs to
/// the repeat, as "every monday" keeps Monday: a task moved off it comes back to it at the next
/// occurrence. Equality includes it.
public struct RecurrenceRule: Codable, Hashable, Sendable {
    public enum Frequency: String, Codable, Sendable, CaseIterable {
        case daily, weekly, monthly, yearly
    }

    public var frequency: Frequency
    public var interval: Int
    /// Calendar weekdays (1 = Sunday ... 7 = Saturday). Only meaningful for `.weekly`.
    public var weekdays: Set<Int>?
    /// The day of the month (1...31) a monthly or yearly repeat keeps returning to; nil for daily and
    /// weekly rules, and for rules written before 0.4.0 (they behave as they always did until a
    /// completion anchors them: see `anchored(to:calendar:)`).
    public var anchorDay: Int?
    /// The wall-clock time each occurrence is rebuilt at; nil for all-day tasks and rules written before
    /// 0.4.1 (they step the stored due date, as they always did, until a completion times them).
    public var time: TimeOfDay?

    public struct TimeOfDay: Codable, Hashable, Sendable {
        public var hour: Int
        public var minute: Int
        public init(hour: Int, minute: Int) {
            self.hour = hour
            self.minute = minute
        }
        var isValid: Bool { (0...23).contains(hour) && (0...59).contains(minute) }
    }

    /// Where in the month or year a monthly or yearly repeat falls (brief 71); nil for every other rule and
    /// for "every month" / "every year" alone, which follow the due date's day (`anchorDay`).
    public var place: Place?

    public enum Place: Hashable, Codable, Sendable {
        /// Monthly on this day (1...31); a shorter month's last day stands in for the 29th to 31st.
        case day(Int)
        /// Monthly on each month's own last day.
        case lastDay
        /// Monthly on a weekday (1 = Sunday ... 7 = Saturday): the first to fifth (1...5) or the last (-1)
        /// of its days in the month. A month without a fifth one is skipped.
        case weekday(Int, ordinal: Int)
        /// Yearly on this date; Feb 29 is Feb 28 in other years.
        case date(month: Int, day: Int)

        /// The longest each month can be, Feb 29 allowed.
        static let monthLengths = [31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]

        func fits(_ frequency: Frequency) -> Bool {
            switch self {
            case .day(let day): return frequency == .monthly && (1...31).contains(day)
            case .lastDay: return frequency == .monthly
            case .weekday(let weekday, let ordinal):
                return frequency == .monthly && (1...7).contains(weekday) && ((1...5).contains(ordinal) || ordinal == -1)
            case .date(let month, let day):
                return frequency == .yearly && (1...12).contains(month) && (1...Self.monthLengths[month - 1]).contains(day)
            }
        }

        /// The anchor day a build that knows no places reads (`encoded`), so to it "every month on the
        /// 28th", "every last day of the month" and "every year on Mar 3" repeat as typed; a weekday in
        /// the month has no day of its own and repeats there on the due date's day.
        var anchorDay: Int? {
            switch self {
            case .day(let day): return day
            case .lastDay: return 31
            case .weekday: return nil
            case .date(_, let day): return day
            }
        }

        /// The sixth part of `encoded`: "d28", "dlast", "w2#1" (first Monday), "w6#-1" (last Friday), "m3d3".
        var code: String {
            switch self {
            case .day(let day): return "d\(day)"
            case .lastDay: return "dlast"
            case .weekday(let weekday, let ordinal): return "w\(weekday)#\(ordinal)"
            case .date(let month, let day): return "m\(month)d\(day)"
            }
        }

        init?(code: String) {
            if code == "dlast" { self = .lastDay; return }
            if code.hasPrefix("d"), let day = Int(code.dropFirst()) { self = .day(day); return }
            if code.hasPrefix("w") {
                let parts = code.dropFirst().split(separator: "#", omittingEmptySubsequences: false)
                guard parts.count == 2, let weekday = Int(parts[0]), let ordinal = Int(parts[1]) else { return nil }
                self = .weekday(weekday, ordinal: ordinal); return
            }
            if code.hasPrefix("m"), let d = code.firstIndex(of: "d"),
               let month = Int(code[code.index(after: code.startIndex)..<d]), let day = Int(code[code.index(after: d)...]) {
                self = .date(month: month, day: day); return
            }
            return nil
        }
    }

    public init(frequency: Frequency, interval: Int = 1, weekdays: Set<Int>? = nil, anchorDay: Int? = nil,
                place: Place? = nil) {
        self.frequency = frequency
        self.interval = min(max(1, interval), Self.maxInterval)
        self.weekdays = weekdays?.isEmpty == true ? nil : weekdays
        self.place = place.flatMap { $0.fits(frequency) ? $0 : nil }
        if let place = self.place {
            self.anchorDay = place.anchorDay
        } else {
            self.anchorDay = Self.usesAnchor(frequency) ? anchorDay.flatMap { (1...31).contains($0) ? $0 : nil } : nil
        }
    }

    private static func usesAnchor(_ frequency: Frequency) -> Bool { frequency == .monthly || frequency == .yearly }

    public static func == (a: RecurrenceRule, b: RecurrenceRule) -> Bool {
        a.frequency == b.frequency && a.interval == b.interval && a.weekdays == b.weekdays && a.place == b.place
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(frequency)
        hasher.combine(interval)
        hasher.combine(weekdays)
        hasher.combine(place)
    }

    /// The longest interval a rule holds: the date arithmetic (7 × interval for weeks, the weekday walk)
    /// trapped on absurd values typed into quick add or arriving from another device.
    public static let maxInterval = 999

    public static let daily = RecurrenceRule(frequency: .daily)
    public static let weekly = RecurrenceRule(frequency: .weekly)
    public static let monthly = RecurrenceRule(frequency: .monthly)
    public static let yearly = RecurrenceRule(frequency: .yearly)
    public static let weekdays = RecurrenceRule(frequency: .weekly, weekdays: [2, 3, 4, 5, 6])

    // MARK: Storage as a compact string ("weekly;2;2,4") so SwiftData/CloudKit can hold it.
    //
    // A fourth part holds the anchor day: "monthly;1;;31". Builds before 0.4.0 read only the first three
    // parts and see an empty weekday list, so to them it is plain "every month" (no schema change).
    // A fifth holds the time: "daily;1;;;02:30", "monthly;1;;31;09:00". Builds up to 0.4.0 (13) read four
    // parts at most, so to them it is the rule without its time.
    // A sixth holds the place (brief 71): "monthly;1;;28;;d28", "monthly;1;;31;09:00;dlast",
    // "monthly;1;;;;w2#1", "yearly;1;;3;;m3d3". Builds up to 0.9.0 (20) read five parts at most, so to them
    // it is the rule with its anchor day: right for a day, the last day and a date in the year, and plain
    // "every month" from the due date for a weekday in the month. A place this build does not know is
    // dropped the same way.

    public var encoded: String {
        var parts = ["\(frequency.rawValue)", "\(interval)"]
        parts.append(weekdays.map { $0.sorted().map(String.init).joined(separator: ",") } ?? "")
        parts.append(anchorDay.map(String.init) ?? "")
        parts.append(time.map { String(format: "%02d:%02d", $0.hour, $0.minute) } ?? "")
        parts.append(place?.code ?? "")
        while parts.count > 2, parts.last == "" { parts.removeLast() }
        return parts.joined(separator: ";")
    }

    public init?(encoded: String) {
        let parts = encoded.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 2, let freq = Frequency(rawValue: parts[0]), let interval = Int(parts[1]) else { return nil }
        var weekdays: Set<Int>? = nil
        if parts.count >= 3, !parts[2].isEmpty {
            weekdays = Set(parts[2].split(separator: ",").compactMap { Int($0) }.filter { (1...7).contains($0) })
        }
        let anchorDay = parts.count >= 4 ? Int(parts[3]) : nil
        let place = parts.count >= 6 ? Place(code: parts[5]) : nil
        self.init(frequency: freq, interval: interval, weekdays: weekdays, anchorDay: anchorDay, place: place)
        if parts.count >= 5 {
            let clock = parts[4].split(separator: ":", omittingEmptySubsequences: false)
            if clock.count == 2, clock.allSatisfy({ $0.count == 2 }), let h = Int(clock[0]), let m = Int(clock[1]) {
                self = withTime(hour: h, minute: m)
            }
        }
    }

    // MARK: Time of day

    /// This rule rebuilding each occurrence at `hour:minute`; an impossible time leaves it untimed.
    public func withTime(hour: Int, minute: Int) -> RecurrenceRule {
        var rule = self
        let time = TimeOfDay(hour: hour, minute: minute)
        rule.time = time.isValid ? time : nil
        return rule
    }

    public var withoutTime: RecurrenceRule {
        var rule = self
        rule.time = nil
        return rule
    }

    /// This rule for a task due at `due`: timed to its wall-clock time when it has one, untimed otherwise.
    /// Call it whenever the task's time changes (quick add, the Repeat menu, the editor's time).
    public func timed(to due: Date?, hasTime: Bool, calendar: Calendar = .current) -> RecurrenceRule {
        guard hasTime, let due else { return withoutTime }
        let parts = calendar.dateComponents([.hour, .minute], from: due)
        return withTime(hour: parts.hour ?? 0, minute: parts.minute ?? 0)
    }

    // MARK: Anchor day

    /// The day of the month a monthly or yearly step from `date` aims for: the anchor while `date` is on
    /// it (or on a shorter month's last day short of it), otherwise `date`'s own day. A task moved from
    /// the 31st to the 15th therefore repeats on the 15th; a rule without an anchor clamps and drifts as
    /// it always did.
    func targetDay(from date: Date, calendar: Calendar) -> Int {
        let day = calendar.component(.day, from: date)
        guard let anchorDay else { return day }
        if day == anchorDay { return anchorDay }
        let monthLength = calendar.range(of: .day, in: .month, for: date)?.count ?? 31
        return day == monthLength && anchorDay > day ? anchorDay : day
    }

    /// This rule anchored to a task due at `due`: monthly and yearly rules take the day it keeps returning
    /// to (an existing anchor `due` still matches is kept); daily and weekly rules, and rules with a place,
    /// are returned as they are.
    public func anchored(to due: Date, calendar: Calendar = .current) -> RecurrenceRule {
        guard Self.usesAnchor(frequency), place == nil else { return self }
        var rule = self
        rule.anchorDay = targetDay(from: due, calendar: calendar)
        return rule
    }

    /// This rule picked from the Repeat menu for a task whose repeat was `previous` and which is due at
    /// `due`. Menu rules carry no anchor and compare equal to anchored ones, so picking "Every month" again
    /// on a "31st" task due Feb 28 must not forget the 31st: a monthly or yearly rule keeps the day
    /// `previous` returned to (same frequency) while `due` still matches it, and otherwise takes `due`'s
    /// day, as a completion would. A rule that already has an anchor, or has no use for one, is returned
    /// as it is; so is any rule for an undated task.
    public func keepingAnchor(of previous: RecurrenceRule?, due: Date?, calendar: Calendar = .current) -> RecurrenceRule {
        guard Self.usesAnchor(frequency), anchorDay == nil, place == nil, let due else { return self }
        var rule = self
        if let previous, previous.frequency == frequency { rule.anchorDay = previous.anchorDay }
        return rule.anchored(to: due, calendar: calendar)
    }

    // MARK: Occurrence math

    /// The first occurrence strictly after `date`: at the rule's time when it has one (rebuilt on the
    /// day, so a time the clock skipped one night is back the next), else at `date`'s time of day.
    public func nextOccurrence(after date: Date, calendar: Calendar = .current) -> Date {
        let next = step(after: date, calendar: calendar)
        guard let time,
              let rebuilt = calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0,
                                          of: calendar.startOfDay(for: next)), rebuilt > date else { return next }
        return rebuilt
    }

    private func step(after date: Date, calendar: Calendar) -> Date {
        if let place { return occurrence(of: place, after: date, inclusive: false, stride: interval, calendar: calendar) }
        switch frequency {
        case .daily:
            return calendar.date(byAdding: .day, value: interval, to: date)!
        case .monthly, .yearly:
            // Calendar clamps to the end of a shorter month (Jan 31 + 1 month = Feb 28); then move to the
            // target day, or as close to it as the new month allows. Adding days keeps the time of day.
            let stepped = calendar.date(byAdding: frequency == .monthly ? .month : .year, value: interval, to: date)!
            let monthLength = calendar.range(of: .day, in: .month, for: stepped)?.count ?? 28
            let day = min(targetDay(from: date, calendar: calendar), monthLength)
            let shift = day - calendar.component(.day, from: stepped)
            return shift == 0 ? stepped : calendar.date(byAdding: .day, value: shift, to: stepped)!
        case .weekly:
            guard let weekdays, !weekdays.isEmpty else {
                return calendar.date(byAdding: .day, value: 7 * interval, to: date)!
            }
            // Walk forward day by day; honor `interval` by only accepting weeks that are a
            // multiple of `interval` away from the anchor week. The weeks are the rule's own
            // (`cycleStart`), so "every other sat and sun" stays one weekend under a Sunday-first calendar.
            let first = Self.cycleStart(of: weekdays, calendarFirst: calendar.firstWeekday)
            let anchorWeek = startOfWeek(date, first: first, calendar: calendar)
            var candidate = date
            for _ in 0..<(7 * interval + 7) {
                candidate = calendar.date(byAdding: .day, value: 1, to: candidate)!
                let wd = calendar.component(.weekday, from: candidate)
                guard weekdays.contains(wd) else { continue }
                let week = startOfWeek(candidate, first: first, calendar: calendar)
                let daysApart = calendar.dateComponents([.day], from: anchorWeek, to: week).day ?? 0
                let weeksApart = daysApart / 7
                if weeksApart % interval == 0 { return candidate }
            }
            return calendar.date(byAdding: .day, value: 7 * interval, to: date)!
        }
    }

    /// What completing a repeating task makes of its rule and its date: `TaskActions.toggleCompletion`'s roll-over, which
    /// every road that completes a task takes. A day with no time rolls from its start in `calendar` (brief 92: an
    /// anchor is 05:00 or 06:00 in New York, and a step keeps a date's time of day); a time rolls from its moment. Before
    /// the step a monthly or yearly rule takes the day it keeps returning to (`anchored(to:)`) and a timed task's rule
    /// takes its time when it has none (`timed(to:hasTime:)`); an all-day task's rule has no time. The date is
    /// `nextDueDate(from:hasTime:now:)`. The caller stores the rule only when its anchor or time changed.
    public func rolledOver(from stored: Date, hasTime: Bool, now: Date,
                           calendar: Calendar = .current) -> (rule: RecurrenceRule, due: Date) {
        let due = hasTime ? stored : calendar.startOfDay(for: stored)
        var next = anchored(to: due, calendar: calendar)
        if !hasTime || next.time == nil { next = next.timed(to: due, hasTime: hasTime, calendar: calendar) }
        return (next, next.nextDueDate(from: due, hasTime: hasTime, now: now, calendar: calendar))
    }

    /// The due date to assign when a task due at `due` is completed at `now`: the first occurrence after `due` that is
    /// also in the future (brief 208; George, 2026-12-02: "Todoist's way of putting the repeating task on the next
    /// future date"). A date with no time (`hasTime` false) must fall on a day after today, the day `now` falls on in
    /// `calendar`; a date with a time must be after `now`. So "every day" due two days ago and completed today is due
    /// tomorrow, and "every day at 9am" due yesterday and completed at 10:00 is due tomorrow at 9:00 (completed at 8:00,
    /// today at 9:00). 0.9.21 stopped at the first occurrence on or after today, so such a task came back due today, or
    /// at a time already past.
    ///
    /// Completed on or before its own day (its own time), a task goes one occurrence on from its own date, never from
    /// today, exactly as in 0.9.21: that occurrence is already in the future. An overdue one walks its own series, each
    /// occurrence the next after the last, so a monthly repeat keeps its day (the 31st, the last day, Feb 29) and "every
    /// 2 weeks" or "every other Monday" stays on its fortnight: the date is a later member of the same series, never
    /// today plus the interval. `OverdueRepeatTests` holds both.
    public func nextDueDate(from due: Date, hasTime: Bool, now: Date, calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now)
        func isFuture(_ date: Date) -> Bool { hasTime ? date > now : calendar.startOfDay(for: date) > today }
        var next = nextOccurrence(after: leap(from: due, before: today, calendar: calendar), calendar: calendar)
        var skipped = 0
        while !isFuture(next) && skipped < Self.maxSkips {
            next = nextOccurrence(after: next, calendar: calendar)
            skipped += 1
        }
        return next
    }

    /// The most occurrences one completion walks past after its leap: "every weekday" overdue for 38 years, a monthly
    /// repeat for 800. Every step is strictly later than the last (`nextOccurrence`), so the walk ends; this only bounds
    /// a nonsense date (0.9.21 stopped at 1,000 steps, under three years of a daily task, under four of a weekday one).
    ///
    /// What a walk costs, on the main thread, one step per occurrence (round 39's review, finding 2: CPU time for one
    /// completion, release build, on a loaded Mac). "Every weekday" one year overdue is 3.6 ms; ten years 23 to 28 ms,
    /// about 47 ms with a time; due in 1988 (9,915 steps) 262 ms, 428 ms with a time. 0.9.21 took at most 41 ms (80 ms
    /// with a time) for these because it gave up at 1,000 steps and left the task in the past. Rules that leap ("every n
    /// days", "every n weeks") take under 0.1 ms at any age. A rule on all seven days ("every sun, mon, tue, wed, thu,
    /// fri and sat") more than about 27 years behind reaches the cap and stays in the past (due in 1990 and completed in
    /// 2026, it lands in 2017). Left so on purpose: no real task is that old, and a second way of leaping is a second way
    /// of being wrong.
    static let maxSkips = 10_000

    /// Where the walk to the next future occurrence may start instead of `due`: `due` itself, or, for "every n days" and
    /// "every n weeks" (no weekdays) three or more periods behind, `due` moved on by whole periods (n days, 7n days) to
    /// between two and three periods before `today`. Each step of such a rule adds its period in days (`step`), so the
    /// walk from there lands on the cycle counted from `due`: each occurrence on a day a whole number of periods from
    /// `due`'s, at the rule's time when it has one. Nothing it leaps over can be in the future: it all falls before today.
    /// So "every day" ten years overdue takes a few steps, not 3,650.
    ///
    /// A step-by-step walk keeps that cycle too wherever the clocks skip one hour (New York, Berlin, Santiago at
    /// midnight), so the two land on the same date. They part only on nights where a time does not exist:
    /// - A date with no time, in a zone that changes its clocks at midnight: the same day, but the walk carries 01:00 on
    ///   from the night midnight was skipped, and the leap keeps 00:00.
    /// - A timed rule whose time falls in a spring gap that is not one hour long (Lord Howe skips 02:00 to 02:29 on the
    ///   first Sunday of October, Troll 01:00 to 02:59 on the last Sunday of March). Foundation rebuilds such a time on
    ///   the next day there (Lord Howe's 02:15 on Sun 4 Oct 2026 is Mon 5 Oct 02:15; New York's 02:30 on its change is
    ///   03:00 the same day). So a walk that meets that night puts the occurrence a day late and counts every later one
    ///   from there, a day for each such night it meets, while the leap jumps the nights in its stretch and lands on the
    ///   cycle counted from `due`, unless the two or three periods it still walks hold such a night, where it loses that
    ///   day as the walk does (Troll, every 5 days at 02:30 from Thu 13 Nov 2025, completed Sun 4 Apr 2027 at noon: the
    ///   leap stops at Tue 23 Mar, the walk meets Sun 28 Mar, and the task lands Thu 8 Apr where the cycle says Wed 7 Apr;
    ///   leap and walk agree, so it is 0.9.21's behaviour). The leap's day is kept: it is the cycle the rule names, and
    ///   the walk's lost day is `nextOccurrence`'s, which brief 208 may not change (round 39's review, finding 1). A
    ///   completion that does not leap (on time, or under three periods behind) walks, and so keeps 0.9.21's series, its
    ///   lost days included.
    ///   `OverdueRepeatTests.testTheLeapKeepsTheCycleWhereASpringGapIsNotAnHour` pins three cases, the walk's dates beside.
    ///
    /// Rules on weekdays walk, as monthly and yearly ones do: their weeks are counted from each occurrence's own
    /// (`step`), and in a zone that changes its clocks at midnight that count can fall a week off where a week begins at
    /// 01:00 (round 39, brief 208: "every 2 weeks on Sun and Thu" in Santiago). A leap would keep the true fortnight and
    /// so part from the series every other completion follows; the walk keeps the series.
    func leap(from due: Date, before today: Date, calendar: Calendar) -> Date {
        guard place == nil else { return due }
        let period: Int
        switch frequency {
        case .daily: period = interval
        case .weekly where weekdays == nil: period = 7 * interval
        case .weekly, .monthly, .yearly: return due
        }
        guard let gap = calendar.dateComponents([.day], from: calendar.startOfDay(for: due), to: today).day else { return due }
        let periods = gap / period - 2
        guard periods > 0 else { return due }
        return calendar.date(byAdding: .day, value: periods * period, to: due) ?? due
    }

    /// The first day on the rule's place strictly after `date`'s day (or on it, when `inclusive`), at
    /// `date`'s time of day. Months (years) are counted from `date`'s own in steps of `stride`, as a
    /// weekly rule counts weeks; one with no such day (no fifth Monday) is skipped.
    private func occurrence(of place: Place, after date: Date, inclusive: Bool, stride: Int, calendar: Calendar) -> Date {
        let day = calendar.startOfDay(for: date)
        let unit: Calendar.Component = frequency == .yearly ? .year : .month
        var start = calendar.dateComponents([.year, .month], from: date)
        start.day = 1
        if frequency == .yearly { start.month = 1 }
        if let first = calendar.date(from: start) {
            for k in 0..<64 {
                guard let period = calendar.date(byAdding: unit, value: k * stride, to: first),
                      let candidate = Self.day(of: place, in: period, calendar: calendar) else { continue }
                guard candidate > day || (inclusive && candidate == day) else { continue }
                let clock = calendar.dateComponents([.hour, .minute, .second], from: date)
                return calendar.date(bySettingHour: clock.hour ?? 0, minute: clock.minute ?? 0, second: clock.second ?? 0,
                                     of: candidate) ?? candidate
            }
        }
        return calendar.date(byAdding: unit, value: interval, to: date)!
    }

    /// The start of the day `place` names in the month of `period` (the year of `period` for a date), or
    /// nil when that month has none.
    static func day(of place: Place, in period: Date, calendar: Calendar) -> Date? {
        var parts = calendar.dateComponents([.year, .month], from: period)
        if case .date(let month, _) = place { parts.month = month }
        parts.day = 1
        guard let first = calendar.date(from: parts),
              let length = calendar.range(of: .day, in: .month, for: first)?.count else { return nil }
        switch place {
        case .day(let day), .date(_, let day):
            parts.day = min(day, length)
        case .lastDay:
            parts.day = length
        case .weekday(let weekday, let ordinal):
            var day = 1 + (weekday - calendar.component(.weekday, from: first) + 7) % 7
            if ordinal > 0 {
                day += 7 * (ordinal - 1)
                guard day <= length else { return nil }
            } else {
                while day + 7 <= length { day += 7 }
            }
            parts.day = day
        }
        return calendar.date(from: parts).map { calendar.startOfDay(for: $0) }
    }

    /// The first occurrence on or after `date` (used to pick a start date for "every monday", "every 28th").
    /// A rule with a place starts on the soonest day on it whatever its interval ("every 3 months on the
    /// 10th" typed on Oct 21 starts Nov 10); the interval counts from there.
    public func firstOccurrence(onOrAfter date: Date, calendar: Calendar = .current) -> Date {
        if let place { return occurrence(of: place, after: date, inclusive: true, stride: 1, calendar: calendar) }
        guard frequency == .weekly, let weekdays, !weekdays.isEmpty else { return date }
        // The soonest of its days, whatever the interval, as for a place: "every other sat and sun" typed on a
        // Wednesday starts this Saturday, and the every-other counts from that weekend.
        var day = date
        for _ in 0..<7 {
            if weekdays.contains(calendar.component(.weekday, from: day)) { return day }
            day = calendar.date(byAdding: .day, value: 1, to: day)!
        }
        return date
    }

    private func startOfWeek(_ date: Date, first: Int, calendar: Calendar) -> Date {
        let d = calendar.startOfDay(for: date)
        let wd = calendar.component(.weekday, from: d)
        let diff = (wd - first + 7) % 7
        return calendar.date(byAdding: .day, value: -diff, to: d)!
    }

    /// The weekday (1 = Sunday ... 7 = Saturday) a several-day repeat's own week begins on: the day after its
    /// longest rest, so days that sit together stay together whichever day the calendar's week starts on. "Every
    /// other sat and sun" is a weekend (its week begins on Saturday), "every other fri and mon" a long weekend,
    /// "every other tue and thu" a week from Tuesday. It only matters when the interval is 2 or more. A set with no
    /// single longest rest (or one day alone) keeps the calendar's week. Found by brief 98: with a Sunday-first
    /// calendar the weekend's Sunday fell in the off week.
    static func cycleStart(of weekdays: Set<Int>, calendarFirst: Int) -> Int {
        let days = weekdays.filter { (1...7).contains($0) }.sorted()
        guard days.count > 1 else { return calendarFirst }
        var longest = 0
        var starts: [Int] = []
        for (i, day) in days.enumerated() {
            let next = days[(i + 1) % days.count]
            let rest = (next - day + 7) % 7
            if rest > longest {
                longest = rest
                starts = [next]
            } else if rest == longest {
                starts.append(next)
            }
        }
        return starts.count == 1 ? starts[0] : calendarFirst
    }

    // MARK: Display

    /// The row's words for the rule, its days listed from Sunday: `displayText(weekStart:)`.
    public var displayText: String { displayText(weekStart: 1) }

    /// What a row, a chip and the Repeat menu call the rule (brief 97: every one begins "Every", as the menu's
    /// choices do): "Every day", "Every 3 days", "Every weekday", "Every Tue, Thu and Sat", "Every 2 weeks on Tue
    /// and Thu", "Every month", "Every month on the 28th", "Every month on the last day", "Every month on the second
    /// Wednesday", "Every year on Mar 3". A weekly rule's days are listed from `weekStart` (1 = Sunday ... 7 =
    /// Saturday), the first day of the week in Settings.
    public func displayText(weekStart: Int) -> String {
        if let place { return Self.words(for: place, interval: interval) }
        switch frequency {
        case .daily: return interval == 1 ? "Every day" : "Every \(interval) days"
        case .monthly: return interval == 1 ? "Every month" : "Every \(interval) months"
        case .yearly: return interval == 1 ? "Every year" : "Every \(interval) years"
        case .weekly:
            if let weekdays, !weekdays.isEmpty {
                if weekdays == [2, 3, 4, 5, 6] { return interval == 1 ? "Every weekday" : "Every \(interval) weeks on weekdays" }
                let names = RepeatWords.list(RepeatWords.ordered(weekdays, weekStart: weekStart).map { RepeatWords.shortWeekdays[$0 - 1] })
                return interval == 1 ? "Every \(names)" : "Every \(interval) weeks on \(names)"
            }
            return interval == 1 ? "Every week" : "Every \(interval) weeks"
        }
    }

    /// How often, without the day or place: "Every day", "Every weekday", "Every 2 weeks", "Every month", "Every
    /// year". What a button too narrow for `displayText` says (the date card's Repeat button, brief 97).
    public var shortText: String {
        let n = interval
        switch frequency {
        case .daily: return n == 1 ? "Every day" : "Every \(n) days"
        case .weekly:
            if n == 1, weekdays == [2, 3, 4, 5, 6] { return "Every weekday" }
            return n == 1 ? "Every week" : "Every \(n) weeks"
        case .monthly: return n == 1 ? "Every month" : "Every \(n) months"
        case .yearly: return n == 1 ? "Every year" : "Every \(n) years"
        }
    }

    /// "Every month on the 28th", "Every month on the last day", "Every month on the first Monday", "Every year on
    /// Mar 3"; with an interval "Every 3 months on the 10th", "Every 2 years on Mar 3". (Brief 71 said "Monthly on the
    /// 28th", "Last day of the month", "First Monday of the month", "Yearly on Mar 3" until brief 97.)
    private static func words(for place: Place, interval n: Int) -> String {
        let head: String
        switch place {
        case .day, .lastDay, .weekday: head = n == 1 ? "Every month" : "Every \(n) months"
        case .date: head = n == 1 ? "Every year" : "Every \(n) years"
        }
        return head + " " + RepeatWords.on(place, shortMonth: true)
    }

    /// "1st", "2nd", "3rd", "4th", "11th", "22nd".
    static func ordinal(_ n: Int) -> String {
        let suffix: String
        switch (n % 10, n % 100) {
        case (_, 11...13): suffix = "th"
        case (1, _): suffix = "st"
        case (2, _): suffix = "nd"
        case (3, _): suffix = "rd"
        default: suffix = "th"
        }
        return "\(n)\(suffix)"
    }
}
