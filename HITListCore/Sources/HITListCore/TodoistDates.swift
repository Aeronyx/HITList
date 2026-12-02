import Foundation

/// What a Todoist DATE (or DEADLINE) cell holds, read by HITList's own quick-add reader first.
public struct TodoistDateReading: Equatable, Sendable {
    public var due: Date?
    public var hasTime: Bool
    public var recurrence: RecurrenceRule?
    /// What HITList cannot hold of it, in plain words for the task's notes.
    public var notes: [String] = []
    /// "every!" or "after": Todoist counted the repeat from the day it was completed.
    public var fromCompletion = false
    /// "until" or "ending": Todoist stopped the repeat on a day.
    public var hasEnd = false
}

/// Brief 137: Todoist writes a date the way a person typed it ("every day", "Nov 20", "every mon, wed at 9am",
/// "every! 3 days", "every day until Dec 31"), in the language DATE_LANG names. `QuickAddParser` reads nearly all of
/// it; this adds what Todoist writes and quick add does not ("ev", "every!"/"after", "until"/"ending", an ISO date
/// with a time, the TIMEZONE column), and keeps a day without a year that is only just past (an overdue task) in
/// this year instead of moving it to next. Anything else, and every language but English, is refused: the caller
/// keeps the words in the task's notes.
public struct TodoistDateReader: Sendable {
    public var now: Date
    public var calendar: Calendar
    /// How far back a day written without a year still counts as this year's (overdue) day.
    public static let overdueWindowDays = 31

    public init(now: Date = Date(), calendar: Calendar = .current) {
        self.now = now
        self.calendar = calendar
    }

    public func read(_ text: String, language: String = "", timeZone: String = "") -> TodoistDateReading? {
        var words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return nil }
        let lang = language.trimmingCharacters(in: .whitespaces).lowercased()
        guard lang.isEmpty || lang == "en" || lang.hasPrefix("en_") || lang.hasPrefix("en-") else { return nil }
        let original = words
        var notes: [String] = []
        var fromCompletion = false
        var hasEnd = false

        // Brief 187, round 2: words Todoist's help writes that quick add does not read as they are.
        // "everyday" is "every day"; "every 15" a day of the month ("every 2, 15, 27" lists them); "of month" is "of the
        // month"; the named days of the year are their dates.
        if let r = words.range(of: #"^(every|ev)day\b"#, options: [.regularExpression, .caseInsensitive]) {
            words.replaceSubrange(r, with: "every day")
        }
        if let match = words.wholeMatch(of: #/(?i)(every|ev)\s+([1-9]|[12]\d|3[01])/#) {
            words = "every " + RecurrenceRule.ordinal(Int(match.2) ?? 1)
        }
        words = words.replacingOccurrences(of: #"\bof month\b"#, with: "of the month", options: [.regularExpression, .caseInsensitive])
        // Round 3 (API review N4): the parts of the day at Todoist's documented hours (help, introduction to due dates:
        // "in the morning: At 9 AM", "in the afternoon: At noon", "in the evening: At 7 PM", "tom night: … at 10 PM").
        if words.lowercased().hasPrefix("ev") { words = Self.partsOfTheDay(words) }
        for (holiday, day) in [("halloween", "oct 31"), ("valentine(?:'|’)?s?(?: day)?", "feb 14"), ("new years? eve", "dec 31"),
                               ("new years?(?: day)?", "jan 1"), ("christmas(?: day)?", "dec 25")] {
            if let r = words.range(of: #"^(every|ev)\s+"# + holiday + #"$"#, options: [.regularExpression, .caseInsensitive]) {
                words.replaceSubrange(r, with: "every " + day)
                break
            }
        }
        if let r = words.range(of: #"^ev(?=!|\s)"#, options: [.regularExpression, .caseInsensitive]) {
            words.replaceSubrange(r, with: "every")
        }
        if let r = words.range(of: #"^every!"#, options: [.regularExpression, .caseInsensitive]) {
            words.replaceSubrange(r, with: "every")
            notes.append("Todoist repeated it from the day it was completed (\(original)).")
            fromCompletion = true
        } else if let r = words.range(of: #"^after(?=\s+(\d+|other|a|an|one|two|three)?\s*\w)"#, options: [.regularExpression, .caseInsensitive]) {
            words.replaceSubrange(r, with: "every")
            notes.append("Todoist repeated it from the day it was completed (\(original)).")
            fromCompletion = true
            // "after a week" is every week.
            if let one = words.range(of: #"^every\s+(a|an|one)\s+"#, options: [.regularExpression, .caseInsensitive]) {
                words.replaceSubrange(one, with: "every ")
            }
        }
        if let r = words.range(of: #"\s+(until|ending)\s+.+$"#, options: [.regularExpression, .caseInsensitive]),
           words.lowercased().hasPrefix("every") {
            let end = words[r].trimmingCharacters(in: .whitespaces)
            notes.append("Todoist stopped the repeat: \(end).")
            words.removeSubrange(r)
            hasEnd = true
        }
        // "from <date>", "starting <date>", "starting on <date>": the start is Todoist's own date, which is kept; a time
        // said inside it ("starting tomorrow at 7am") stays with the repeat.
        // A CSV has only the words, so the start is its first day there.
        var startDay: String?
        if words.lowercased().hasPrefix("every"),
           let r = words.range(of: #"\s+(from|starting(\s+on)?)\s+.+$"#, options: [.regularExpression, .caseInsensitive]) {
            let start = String(words[r])
            words.removeSubrange(r)
            let time = #"\b(at\s+)?\d{1,2}(:\d{2})?\s?(am|pm)\b|\bat\s+\d{1,2}(:\d{2})?\b|\bat\s+(noon|midnight)\b"#
            var day = start.replacingOccurrences(of: #"^\s+(from|starting(\s+on)?)\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
            if let t = start.range(of: time, options: [.regularExpression, .caseInsensitive]) {
                words += " " + start[t]
                day = day.replacingOccurrences(of: String(start[t]), with: "").trimmingCharacters(in: .whitespaces)
            }
            startDay = day
        }

        guard var reading = parse(words, calendar: calendar) else { return nil }
        if let startDay, let start = parse(startDay, calendar: calendar), start.recurrence == nil, let first = start.due {
            var day = calendar.dateComponents([.year, .month, .day], from: first)
            if reading.hasTime, let due = reading.due {
                let clock = calendar.dateComponents([.hour, .minute], from: due)
                day.hour = clock.hour
                day.minute = clock.minute
            }
            reading.due = calendar.date(from: day) ?? reading.due
        }
        if reading.hasTime, reading.recurrence == nil, let zone = TimeZone(identifier: timeZone), zone != calendar.timeZone {
            var zoned = calendar
            zoned.timeZone = zone
            if let inZone = parse(words, calendar: zoned) { reading = inZone }
        }
        reading.notes = notes
        reading.fromCompletion = fromCompletion
        reading.hasEnd = hasEnd
        return reading
    }

    /// Round 3 and 4 (API review N4): "every morning", "every! evening", "every monday evening" at Todoist's hours;
    /// with an hour of their own ("every monday evening at 6", "at 6 in the evening", "at 11 at night") the hour in that
    /// half of the day.
    static func partsOfTheDay(_ words: String) -> String {
        let parts: [(part: String, hour: String, pm: Bool)] = [("morning", "9am", false), ("afternoon", "12pm", true),
                                                                 ("evening", "7pm", true), ("night", "10pm", true)]
        func regex(_ pattern: String) -> NSRegularExpression? { try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) }
        let all = NSRange(words.startIndex..., in: words)
        func group(_ match: NSTextCheckingResult, _ i: Int) -> String? {
            Range(match.range(at: i), in: words).map { String(words[$0]) }
        }
        for (part, hour, pm) in parts {
            // "every morning", "every! morning"
            if let m = regex(#"^(every|ev)(!?)\s+"# + part + "$")?.firstMatch(in: words, range: all) {
                return "every" + (group(m, 2) ?? "") + " day at " + hour
            }
            // An hour with the part: "at 6 in the evening", "6:30 in the morning", "at 11 at night", "evening at 6".
            let link = #"\s+(?:(?:in|at)\s+(?:the\s+)?)?"#
            for pattern in [#"\s+(?:at\s+)?(\d{1,2})(:\d{2})?\s*(am|pm)?"# + link + part + "$",
                            #"\s+"# + part + #"\s+at\s+(\d{1,2})(:\d{2})?\s*(am|pm)?$"#] {
                guard let m = regex(pattern)?.firstMatch(in: words, range: all), let r = Range(m.range, in: words),
                      let h = group(m, 1).flatMap(Int.init) else { continue }
                let half = group(m, 3)?.lowercased() ?? (pm && !(part == "night" && h <= 4) ? "pm" : "am")
                return words.replacingCharacters(in: r, with: " at \(h)\(group(m, 2) ?? "")\(half)")
            }
            // "every monday evening", "every day in the morning"
            if let m = regex(#"(?<=\S)"# + link + part + "$")?.firstMatch(in: words, range: all), let r = Range(m.range, in: words) {
                return words.replacingCharacters(in: r, with: " at " + hour)
            }
        }
        return words
    }

    private func parse(_ words: String, calendar: Calendar) -> TodoistDateReading? {
        if let iso = isoDateTime(words, calendar: calendar) { return iso }
        let parsed = QuickAddParser(now: now, calendar: calendar).parse(words)
        guard parsed.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              parsed.dueDate != nil || parsed.recurrence != nil else { return nil }
        var due = parsed.dueDate
        if parsed.recurrence == nil, let date = due, words.range(of: #"\b\d{4}\b"#, options: .regularExpression) == nil,
           calendar.component(.year, from: date) == calendar.component(.year, from: now) + 1,
           let lastYear = calendar.date(byAdding: .year, value: -1, to: date),
           let windowStart = calendar.date(byAdding: .day, value: -Self.overdueWindowDays, to: calendar.startOfDay(for: now)),
           lastYear >= windowStart {
            due = lastYear
        }
        return TodoistDateReading(due: due, hasTime: parsed.hasDueTime, recurrence: parsed.recurrence)
    }

    /// "2026-11-20 14:00", "2026-11-20T14:00:00": a date and time written the machine's way.
    private func isoDateTime(_ words: String, calendar: Calendar) -> TodoistDateReading? {
        let pattern = #"^(\d{4})-(\d{2})-(\d{2})[ T](\d{1,2}):(\d{2})(:\d{2})?$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: words, range: NSRange(words.startIndex..., in: words)) else { return nil }
        func int(_ i: Int) -> Int? { Range(match.range(at: i), in: words).flatMap { Int(words[$0]) } }
        var comps = DateComponents()
        comps.year = int(1); comps.month = int(2); comps.day = int(3); comps.hour = int(4); comps.minute = int(5)
        guard let date = calendar.date(from: comps) else { return nil }
        return TodoistDateReading(due: date, hasTime: true, recurrence: nil)
    }
}
