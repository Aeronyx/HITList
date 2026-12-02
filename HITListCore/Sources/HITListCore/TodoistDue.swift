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
    /// "every!" / "after": Todoist counted it from completion; HITList repeats on a fixed schedule.
    public var fromCompletion = false
    /// "until" / "ending": Todoist stopped it on a day; HITList's repeat does not stop.
    public var hasEnd = false
    /// Exactly one of the words and this occurrence has a time (round 2): said in the notes.
    public var timeDiffers = false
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
        // "every weekend": Todoist's help names it without saying whether it is Saturday or both days (its "this weekend"
        // is one day); HITList would read both and might double the task. Not read until an account shows what it means.
        if words.range(of: #"^(every|ev)!?\s.*\bweekends?\b"#, options: [.regularExpression, .caseInsensitive]) != nil {
            reading.unreadRepeat = words
            return reading
        }
        // The words give the rule only; the date they would give from today is not used (Todoist's date wins).
        guard !words.isEmpty, let fromWords = reader.read(words, language: due.lang ?? ""), let rule = fromWords.recurrence else {
            reading.unreadRepeat = words.isEmpty ? due.date : words
            return reading
        }
        reading.notes = fromWords.notes
        reading.fromCompletion = fromWords.fromCompletion
        reading.hasEnd = fromWords.hasEnd
        // Quick add anchored the rule to the day it found from today; Todoist's date is the one to keep.
        let fresh = RecurrenceRule(frequency: rule.frequency, interval: rule.interval, weekdays: rule.weekdays, place: rule.place)
            .anchored(to: date, calendar: calendar)

        // Round 2: the repeat's time is its words' time; this occurrence is Todoist's date ("Setting a time with the Time
        // option only changes the time of the next occurrence", Todoist's help on recurring dates).
        var wordsClock: RecurrenceRule.TimeOfDay?
        if fromWords.hasTime {
            if let time = fromWords.recurrence?.time { wordsClock = time }
            else if let parsedDue = fromWords.due {
                let parts = calendar.dateComponents([.hour, .minute], from: parsedDue)
                wordsClock = .init(hour: parts.hour ?? 0, minute: parts.minute ?? 0)
            }
        }
        // A moment fixed to a zone: the words' clock is that zone's; HITList's rule keeps this device's clock.
        var zone: TimeZone?
        if case .moment = parsed, let zoneName = due.timezone, let named = TimeZone(identifier: zoneName),
           named.identifier != calendar.timeZone.identifier { zone = named }
        func hereClock(_ clock: RecurrenceRule.TimeOfDay) -> RecurrenceRule.TimeOfDay {
            guard let zone else { return clock }
            var there = calendar
            there.timeZone = zone
            guard let moment = there.date(bySettingHour: clock.hour, minute: clock.minute, second: 0, of: date) else { return clock }
            let parts = calendar.dateComponents([.hour, .minute], from: moment)
            return .init(hour: parts.hour ?? 0, minute: parts.minute ?? 0)
        }
        func clockWords(_ clock: RecurrenceRule.TimeOfDay) -> String { String(format: "%02d:%02d", clock.hour, clock.minute) }
        // Round 3 (API review N1): a bare hour ("every day at 7") is read by quick add as morning or afternoon, by its own
        // guess; Todoist's date says which half of the day Todoist read it as. When the words' clock and the date's clock
        // have the same minute and the same hour on a twelve-hour face, the date's half of the day is the repeat's; only a
        // clock that differs otherwise was moved by hand. (A true twelve-hour move by hand is the rare cost.)
        if hasTime, let words = wordsClock, !Self.saysWhichHalf(due.string ?? "") {
            var frame = calendar
            if let zone { frame.timeZone = zone }
            let parts = frame.dateComponents([.hour, .minute], from: date)
            let dateClock = RecurrenceRule.TimeOfDay(hour: parts.hour ?? 0, minute: parts.minute ?? 0)
            if dateClock.minute == words.minute, dateClock.hour % 12 == words.hour % 12 { wordsClock = dateClock }
        }
        switch (hasTime, wordsClock) {
        case (true, let clock?):
            let here = hereClock(clock)
            reading.recurrence = fresh.withTime(hour: here.hour, minute: here.minute)
        case (true, nil):
            // A time given to this occurrence only: HITList's repeat takes a timed task's time on its first roll.
            reading.recurrence = fresh.timed(to: date, hasTime: true, calendar: calendar)
            let parts = calendar.dateComponents([.hour, .minute], from: date)
            reading.timeDiffers = true
            reading.notes.append("Todoist gave only this occurrence a time (\(clockWords(.init(hour: parts.hour ?? 0, minute: parts.minute ?? 0)))); HITList repeats it at that time.")
        case (false, let clock?):
            // This occurrence made all-day: HITList's repeat of an all-day task has no time.
            reading.recurrence = fresh.withoutTime
            reading.timeDiffers = true
            reading.notes.append("Todoist repeats it at \(clockWords(clock)); this occurrence has no time, so HITList repeats it without one.")
        case (false, nil):
            reading.recurrence = fresh.withoutTime
        }
        if hasTime, let zone {
            var there = calendar
            there.timeZone = zone
            let clock = wordsClock ?? {
                let parts = there.dateComponents([.hour, .minute], from: date)
                return RecurrenceRule.TimeOfDay(hour: parts.hour ?? 0, minute: parts.minute ?? 0)
            }()
            reading.repeatsInAnotherZone = true
            reading.notes.append("Todoist repeated it at \(clockWords(clock)) \(zone.identifier) time.")
        }
        return reading
    }

    /// Round 4 (API review): whether the words say which half of the day their time is in ("9am", "at 19", "07:00",
    /// "noon", "midnight", "in the evening"). Only a bare hour of 1 to 12 ("at 7") leaves the half to Todoist's date.
    static func saysWhichHalf(_ words: String) -> Bool {
        let named = #"(?i)\d\s*[ap]\.?m\.?(?![a-z])|\b(am|pm|noon|midday|midnight|morning|afternoon|evening|night|tonight)\b"#
        if words.range(of: named, options: .regularExpression) != nil { return true }
        let time = try? NSRegularExpression(pattern: #"(?i)\bat\s+(\d{1,2})(?::\d{2})?\b|\b(\d{1,2}):\d{2}\b"#)
        let range = NSRange(words.startIndex..., in: words)
        for match in time?.matches(in: words, range: range) ?? [] {
            for group in [1, 2] {
                guard let r = Range(match.range(at: group), in: words) else { continue }
                let hour = String(words[r])
                if hour.count == 2, hour.hasPrefix("0") { return true } // "07:00": the 24-hour clock
                if let value = Int(hour), value == 0 || value >= 13 { return true }
            }
        }
        return false
    }

    /// A deadline's day (deadlines.md: a day, never a time), as `TaskActions.create` makes one.
    public static func deadline(_ date: String, calendar: Calendar) -> Date? {
        guard case .day(let day)? = parse(date) else { return nil }
        return DayAnchor.start(of: day, calendar: calendar)
    }
}
