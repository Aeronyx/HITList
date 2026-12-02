import Foundation

/// Brief 187, rule 5: a due date from Todoist's API is Todoist's date, exactly. `due.date` decides the day and the time
/// (due-dates.md): "YYYY-MM-DD" is a day, an all-day task on that day, made as `TaskActions.create` makes one (the day's
/// start here, which the store's save keeps as the day's anchor, `DayAnchor`); "YYYY-MM-DDTHH:MM:SS" is a floating time,
/// that wall-clock time here; "…Z" is a moment, fixed in the zone `timezone` names. The words (`due.string`) decide only
/// the repeat, read by `TodoistDateReader` (its notes for "every!" and "until" kept). A repeat whose words it cannot read,
/// or written in another language, comes in on its date, not repeating, with the words as the first line of its notes.
/// A repeat whose date is not where its words would put it (one occurrence postponed) keeps Todoist's date and its rule.
public struct TodoistDueReading: Equatable, Sendable {
    public var due: Date
    public var hasTime: Bool
    public var recurrence: RecurrenceRule?
    /// The repeat's words when HITList could not read them: the task comes in on its date, not repeating.
    public var unreadRepeat: String?
    /// Lines for the task's notes, after its description ("Todoist repeated it from the day it was completed …").
    public var notes: [String] = []
    /// A repeat fixed to a zone other than this device's: HITList repeats it at this device's clock.
    public var repeatsInAnotherZone = false
}

public enum TodoistDue {
    /// A day, a floating time or a moment, as `date` writes it; nil when it is none of them.
    public enum Parsed: Equatable, Sendable {
        case day(DayAnchor.Day)
        /// Wall-clock parts, no zone.
        case floating(DayAnchor.Day, hour: Int, minute: Int, second: Int)
        /// A moment: UTC ("Z") or a written offset.
        case moment(Date)
    }

    public static func parse(_ date: String) -> Parsed? {
        let text = date.trimmingCharacters(in: .whitespaces)
        let pattern = #"^(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2})(?::(\d{2})(?:\.\d+)?)?(Z|[+-]\d{2}:?\d{2})?)?$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        func part(_ i: Int) -> String? { Range(match.range(at: i), in: text).map { String(text[$0]) } }
        guard let y = part(1).flatMap(Int.init), let m = part(2).flatMap(Int.init), let d = part(3).flatMap(Int.init),
              (1...12).contains(m), (1...31).contains(d) else { return nil }
        let day = DayAnchor.Day(year: y, month: m, day: d)
        // A day that does not exist (Feb 30) is not read as another.
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        guard let probe = utc.date(from: DateComponents(year: y, month: m, day: d)),
              utc.component(.day, from: probe) == d else { return nil }
        guard let hour = part(4).flatMap(Int.init), let minute = part(5).flatMap(Int.init) else { return .day(day) }
        let second = part(6).flatMap(Int.init) ?? 0
        guard (0...23).contains(hour), (0...59).contains(minute), (0...60).contains(second) else { return nil }
        guard let zone = part(7) else { return .floating(day, hour: hour, minute: minute, second: second) }
        var offset = 0
        if zone != "Z" {
            let digits = zone.dropFirst().replacingOccurrences(of: ":", with: "")
            guard digits.count == 4, let h = Int(digits.prefix(2)), let mm = Int(digits.suffix(2)) else { return nil }
            offset = (h * 3600 + mm * 60) * (zone.hasPrefix("-") ? -1 : 1)
        }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: offset) ?? utc.timeZone
        guard let moment = cal.date(from: DateComponents(year: y, month: m, day: d, hour: hour, minute: minute, second: second))
        else { return nil }
        return .moment(moment)
    }

    /// The moment a parsed date names on this device: a day's start, a floating time on this device's clock, a moment.
    public static func date(of parsed: Parsed, calendar: Calendar) -> Date? {
        switch parsed {
        case .day(let day):
            return DayAnchor.start(of: day, calendar: calendar)
        case .floating(let day, let hour, let minute, let second):
            return calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day,
                                                      hour: hour, minute: minute, second: second))
        case .moment(let moment):
            return moment
        }
    }

    /// The task's due date (rule 5). Nil when `date` is not a date Todoist writes: the caller keeps the words.
    public static func read(_ due: TodoistAccount.Due, reader: TodoistDateReader) -> TodoistDueReading? {
        let calendar = reader.calendar
        guard let parsed = parse(due.date), let date = date(of: parsed, calendar: calendar) else { return nil }
        let hasTime: Bool
        if case .day = parsed { hasTime = false } else { hasTime = true }
        var reading = TodoistDueReading(due: date, hasTime: hasTime)
        guard due.isRecurring else { return reading }

        let words = (due.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // The words give the rule only; the date they would give from today is not used (Todoist's date wins).
        guard !words.isEmpty, let fromWords = reader.read(words, language: due.lang ?? ""), let rule = fromWords.recurrence else {
            reading.unreadRepeat = words.isEmpty ? due.date : words
            return reading
        }
        // Quick add anchored and timed the rule to the day it found from today; Todoist's date is the one to keep.
        let fresh = RecurrenceRule(frequency: rule.frequency, interval: rule.interval, weekdays: rule.weekdays, place: rule.place)
        reading.recurrence = fresh.anchored(to: date, calendar: calendar).timed(to: date, hasTime: hasTime, calendar: calendar)
        reading.notes = fromWords.notes
        if hasTime, case .moment = parsed, let zoneName = due.timezone, let zone = TimeZone(identifier: zoneName),
           zone.identifier != calendar.timeZone.identifier {
            var there = calendar
            there.timeZone = zone
            let clock = there.dateComponents([.hour, .minute], from: date)
            reading.repeatsInAnotherZone = true
            reading.notes.append(String(format: "Todoist repeated it at %02d:%02d %@ time.", clock.hour ?? 0, clock.minute ?? 0, zoneName))
        }
        return reading
    }

    /// A deadline's day (deadlines.md: a day, never a time), as `TaskActions.create` makes one.
    public static func deadline(_ date: String, calendar: Calendar) -> Date? {
        guard case .day(let day)? = parse(date) else { return nil }
        return DayAnchor.start(of: day, calendar: calendar)
    }
}
