import Foundation

/// Dates and repeats as the system hands them over (Siri's reminders, brief 238), read as a task's own, and the way back.
/// Pure: `now` and the calendar are given.
public enum SystemDates {
    // MARK: A date

    /// The due date `parts` name. Without an hour it is a day, never a time. A part that is missing is the next one to
    /// come: "at five" is today, or tomorrow once five has gone by; "on the 3rd" is this month's or the next's. An hour alone
    /// falls on `day` when there is one (a task that has its day already). Nil when they name no date there is (Feb 30).
    public static func due(from parts: DateComponents, on day: Date? = nil, now: Date,
                           calendar: Calendar = .current) -> (date: Date, hasTime: Bool)? {
        var source = parts.calendar ?? calendar
        // A moment said for another place keeps that place's clock; a day is the same day everywhere.
        source.timeZone = parts.hour == nil ? calendar.timeZone : parts.timeZone ?? calendar.timeZone
        let today = source.startOfDay(for: now)
        func at(_ day: Date) -> Date? {
            source.date(bySettingHour: parts.hour ?? 0, minute: parts.hour == nil ? 0 : parts.minute ?? 0, second: 0, of: day)
        }
        func found(_ date: Date?) -> (date: Date, hasTime: Bool)? {
            date.map { (parts.hour == nil ? calendar.startOfDay(for: $0) : $0, parts.hour != nil) }
        }
        if let hour = parts.hour, !(0...23).contains(hour) || !(0...59).contains(parts.minute ?? 0) { return nil }

        var named = DateComponents(year: parts.year, month: parts.month, day: parts.day)
        // The weekday that comes with a whole date says nothing more, and may be another calendar's.
        if named.year == nil || named.month == nil || named.day == nil {
            (named.weekday, named.weekdayOrdinal) = (parts.weekday, parts.weekdayOrdinal)
        }
        if named == DateComponents() {
            guard parts.hour != nil else { return nil }
            if let day { return found(at(source.startOfDay(for: day))) }
            guard let first = at(today) else { return nil }
            return found(first > now ? first : source.date(byAdding: .day, value: 1, to: today).flatMap(at))
        }
        if named.year != nil, named.month != nil, named.day != nil {
            guard named.isValidDate(in: source), let day = source.date(from: named) else { return nil }
            return found(at(source.startOfDay(for: day)))
        }
        func next(after date: Date) -> Date? {
            restOfTheMonth(after: date) ?? source.nextDate(after: date, matching: named, matchingPolicy: .strict).map(source.startOfDay)
        }
        // "A Tuesday in November", said in November: the calendar looks for a month from its first day on, and would find next year's.
        func restOfTheMonth(after date: Date) -> Date? {
            guard named.month != nil, named.day == nil, named.weekday != nil, var day = source.date(byAdding: .day, value: 1, to: date).map(source.startOfDay) else { return nil }
            while source.component(.month, from: day) == named.month {
                let has = source.dateComponents([.year, .weekday, .weekdayOrdinal], from: day)
                if named.year ?? has.year == has.year, named.weekday ?? has.weekday == has.weekday,
                   named.weekdayOrdinal ?? has.weekdayOrdinal == has.weekdayOrdinal { return day }
                guard let next = source.date(byAdding: .day, value: 1, to: day) else { return nil }
                day = source.startOfDay(for: next)
            }
            return nil
        }
        // From the second before today began, so that today itself counts.
        guard let first = next(after: today.addingTimeInterval(-1)), let moment = at(first) else { return nil }
        guard parts.hour != nil, moment <= now else { return found(moment) }
        return found(next(after: first).flatMap(at) ?? moment)
    }

    /// The parts of a task's due date: its day, and its hour and minute only when it has a time.
    public static func parts(of due: Date, hasTime: Bool, calendar: Calendar = .current) -> DateComponents {
        var parts = calendar.dateComponents(hasTime ? [.year, .month, .day, .hour, .minute] : [.year, .month, .day], from: due)
        parts.calendar = calendar
        if hasTime { parts.timeZone = calendar.timeZone }
        return parts
    }

    // MARK: A repeat

    /// Why a repeat is not one HITList has. It is said, never bent into one that is near it.
    public enum NoSuchRepeat: Error, Equatable, Sendable {
        /// "Until June", "ten times".
        case ends
        /// By the minute or the hour, or more than once a day.
        case withinADay
        /// Any other: two days of a month, the third Thursday of November, a weekday every third day.
        case shape
    }

    /// `system` as one of HITList's repeats, with the time of day it names, if any. `due` is the date the task has:
    /// "every year in May" is known by it.
    @available(iOS 18, macOS 15, watchOS 11, *)
    public static func repeats(from system: Calendar.RecurrenceRule, due: Date? = nil, calendar: Calendar = .current) throws
        -> (rule: RecurrenceRule, time: RecurrenceRule.TimeOfDay?) {
        guard system.end == .never else { throw NoSuchRepeat.ends }
        guard system.frequency != .minutely, system.frequency != .hourly, system.hours.count < 2, system.minutes.count < 2 else {
            throw NoSuchRepeat.withinADay
        }
        guard (1...RecurrenceRule.maxInterval).contains(system.interval), system.weeks.isEmpty, system.daysOfTheYear.isEmpty,
              system.seconds.allSatisfy({ $0 == 0 }) else { throw NoSuchRepeat.shape }
        // Minutes without their hour belong to the due time, or to nothing.
        if system.hours.isEmpty, let minute = system.minutes.first, minute != due.map({ calendar.component(.minute, from: $0) }) ?? 0 {
            throw NoSuchRepeat.shape
        }
        let time = system.hours.first.map { RecurrenceRule.TimeOfDay(hour: $0, minute: system.minutes.first ?? 0) }
        return (try shape(of: system, due: due, calendar: calendar), time)
    }

    @available(iOS 18, macOS 15, watchOS 11, *)
    private static func shape(of system: Calendar.RecurrenceRule, due: Date?, calendar: Calendar) throws -> RecurrenceRule {
        let n = system.interval, days = system.daysOfTheMonth
        let months = system.months.filter { !$0.isLeap }.map(\.index)
        guard months.count == system.months.count else { throw NoSuchRepeat.shape }
        // Every one of these weekdays, or one of them counted in the month (the second Tuesday).
        var every: Set<Int> = [], counted: [(ordinal: Int, weekday: Int)] = []
        for weekday in system.weekdays {
            switch weekday {
            case .every(let day): every.insert(number(of: day))
            case .nth(let ordinal, let day): counted.append((ordinal, number(of: day)))
            @unknown default: throw NoSuchRepeat.shape
            }
        }
        let positions = system.setPositions

        switch system.frequency {
        case .daily, .weekly:
            guard days.isEmpty, months.isEmpty, counted.isEmpty, positions.isEmpty else { throw NoSuchRepeat.shape }
            if n == 1, every.count == 7 { return .daily }
            if system.frequency == .weekly { return RecurrenceRule(frequency: .weekly, interval: n, weekdays: every) }
            guard !every.isEmpty else { return RecurrenceRule(frequency: .daily, interval: n) }
            // Every day that is one of these is every week on them; every third such day is nothing HITList has.
            guard n == 1 else { throw NoSuchRepeat.shape }
            return RecurrenceRule(frequency: .weekly, weekdays: every)
        case .monthly:
            guard months.isEmpty else { throw NoSuchRepeat.shape }
            if days.isEmpty, every.isEmpty, counted.isEmpty, positions.isEmpty { return RecurrenceRule(frequency: .monthly, interval: n) }
            guard let day = RecurrenceRule.Place.named(days: days, positions: positions, every: every, counted: counted) else {
                throw NoSuchRepeat.shape
            }
            return try place(day, .monthly, n)
        case .yearly:
            guard every.isEmpty, counted.isEmpty, positions.isEmpty, months.count < 2, days.count < 2 else { throw NoSuchRepeat.shape }
            if let month = months.first, let day = days.first { return try place(.date(month: month, day: day), .yearly, n) }
            // A month or a day alone is the due date's own, or nobody has said which.
            let dueParts = due.map { calendar.dateComponents([.month, .day], from: $0) }
            guard months.isEmpty || months.first == dueParts?.month, days.isEmpty || days.first == dueParts?.day else {
                throw NoSuchRepeat.shape
            }
            return RecurrenceRule(frequency: .yearly, interval: n)
        default:
            throw NoSuchRepeat.shape
        }
    }

    /// The rule on `place`, when there is such a place: `RecurrenceRule.init` leaves out one that doesn't fit.
    private static func place(_ place: RecurrenceRule.Place, _ frequency: RecurrenceRule.Frequency, _ interval: Int) throws -> RecurrenceRule {
        let rule = RecurrenceRule(frequency: frequency, interval: interval, place: place)
        guard rule.place != nil else { throw NoSuchRepeat.shape }
        return rule
    }

    /// `rule` as the system writes repeats, for a task handed back to it.
    @available(iOS 18, macOS 15, watchOS 11, *)
    public static func system(_ rule: RecurrenceRule, calendar: Calendar = .current) -> Calendar.RecurrenceRule {
        let frequency: Calendar.RecurrenceRule.Frequency = switch rule.frequency {
        case .daily: .daily
        case .weekly: .weekly
        case .monthly: .monthly
        case .yearly: .yearly
        }
        var system = Calendar.RecurrenceRule(calendar: calendar, frequency: frequency, interval: rule.interval)
        system.weekdays = (rule.weekdays ?? []).sorted().map { .every(weekday($0)) }
        switch rule.place {
        case .day(let day)?: system.daysOfTheMonth = [day]
        case .lastDay?: system.daysOfTheMonth = [-1]
        case .weekday(let day, let ordinal)?: system.weekdays = [.nth(ordinal, weekday(day))]
        case .date(let month, let day)?: (system.months, system.daysOfTheMonth) = ([.init(month)], [day])
        case nil: break
        }
        if let time = rule.time { (system.hours, system.minutes) = ([time.hour], [time.minute]) }
        return system
    }

    /// Sunday first, as `Calendar`'s weekday numbers.
    private static let week: [Locale.Weekday] = [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday]
    private static func number(of day: Locale.Weekday) -> Int { (week.firstIndex(of: day) ?? 0) + 1 }
    private static func weekday(_ number: Int) -> Locale.Weekday { week[min(max(number, 1), 7) - 1] }
}

private extension RecurrenceRule.Place {
    /// The one place in a month these name; nil for several, or none.
    static func named(days: [Int], positions: [Int], every: Set<Int>, counted: [(ordinal: Int, weekday: Int)]) -> Self? {
        if days.count == 1, let day = days.first, positions.isEmpty, every.isEmpty, counted.isEmpty {
            return day == -1 ? .lastDay : .day(day)
        }
        guard days.isEmpty else { return nil }
        if counted.count == 1, let one = counted.first, every.isEmpty, positions.isEmpty {
            return .weekday(one.weekday, ordinal: one.ordinal)
        }
        // "The first of the month's Mondays", said in two parts.
        if every.count == 1, let weekday = every.first, counted.isEmpty, positions.count == 1, let ordinal = positions.first {
            return .weekday(weekday, ordinal: ordinal)
        }
        return nil
    }
}

extension QuickAddParser {
    /// Reads a title whose date somebody else has taken out already: its priority, Group and labels ("p1", "#Home",
    /// "@errands") are read as always, and every other word stays in it ("Call May about the June trip").
    public func parseMarks(in title: String) -> QuickAddResult {
        parse(title, mode: .final) { key, _ in ![.priority, .project, .label].contains(key.kind) }
    }
}
