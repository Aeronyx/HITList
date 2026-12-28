import Foundation

/// Dates and times between Claude and HITList (brief 222): read as quick add reads them, or as ISO 8601; written as ISO 8601.
public enum ClaudeDates {
    // MARK: Reading

    /// `phrase` with each ISO 8601 date and time in it as the words quick add reads: "2026-12-28T15:00" is "2026-12-28 15:00".
    /// Without an offset it is `calendar`'s own clock; with one it is that moment on it. A date alone quick add reads as it is.
    /// So "every week 2026-12-28T09:00" is one phrase like any other. Nil when one of them is no date or no time ("2026-02-30T10:00").
    public static func quickAddWords(_ phrase: String, calendar: Calendar) -> String? {
        var words: [String] = []
        for word in phrase.split(whereSeparator: \.isWhitespace).map(String.init) {
            switch isoMoment(word, calendar: calendar) {
            case .notOne: words.append(word)
            case .impossible: return nil
            case .moment(let date): words.append(day(date, calendar: calendar) + " " + clock(date, calendar: calendar))
            }
        }
        return words.joined(separator: " ")
    }

    private enum Reading { case notOne, impossible, moment(Date) }

    /// "2026-12-28T15:00", with seconds, a fraction and an offset ("Z", "+01:00", "-0500") or without; a comma or a full stop
    /// after it is its sentence's.
    private static func isoMoment(_ word: String, calendar: Calendar) -> Reading {
        let pattern = #/(\d{4})-(\d{2})-(\d{2})[Tt](\d{2}):(\d{2})(?::(\d{2})(?:[.,]\d+)?)?([Zz]|[+-]\d{2}(?::?\d{2})?)?[,.;]?/#
        guard let match = word.wholeMatch(of: pattern) else { return .notOne }
        let hour = Int(match.4) ?? 99, minute = Int(match.5) ?? 99, second = match.6.flatMap { Int($0) } ?? 0
        guard hour < 24, minute < 60, second < 60 else { return .impossible }
        var clock = Calendar(identifier: .gregorian)
        clock.timeZone = calendar.timeZone
        if let offset = match.7 {
            guard let zone = zone(String(offset)) else { return .impossible }
            clock.timeZone = zone
        }
        let days = DateExpressionParser(calendar: clock, now: Date(timeIntervalSinceReferenceDate: 0))
        guard let start = days.makeDate(year: Int(match.1) ?? 0, month: Int(match.2) ?? 0, day: Int(match.3) ?? 0) else { return .impossible }
        return .moment(days.date(start, hour: hour, minute: minute))
    }

    private static func zone(_ offset: String) -> TimeZone? {
        guard offset.uppercased() != "Z" else { return TimeZone(secondsFromGMT: 0) }
        let digits = offset.dropFirst().filter(\.isNumber)
        guard let hours = Int(digits.prefix(2)), let minutes = Int(digits.dropFirst(2).isEmpty ? "0" : digits.dropFirst(2)),
              hours <= 14, minutes < 60 else { return nil }
        let seconds = hours * 3600 + minutes * 60
        return TimeZone(secondsFromGMT: offset.hasPrefix("-") ? -seconds : seconds)
    }

    /// `phrase` with the ways there are to say where a repeat starts in quick add's one word for it: "every monday from jan 4" and
    /// "every monday beginning jan 4" are "every monday starting jan 4". Only where there is a date and nothing else, as in `due`: in a
    /// title "from" and "beginning" are words like any other.
    public static func startsAsQuickAddSaysThem(_ phrase: String) -> String {
        phrase.replacing(#/(?i)\b(?:(?:starting|beginning)(?:\s+(?:on|from))?|from|as\s+of)\s+/#) { _ in "starting " }
    }

    /// The words that take something away from a task's date, in a phrase or alone.
    public struct Taken: Equatable, Sendable {
        /// The phrase without them.
        public var phrase: String
        /// "no time": the day stays.
        public var time = false
        /// "no repeat": the date stays.
        public var repeats = false
    }

    /// "friday, no time" is "friday" with its time taken away.
    public static func taken(from phrase: String) -> Taken {
        var words = phrase.split(whereSeparator: \.isWhitespace).map(String.init)
        var taken = Taken(phrase: phrase)
        func plain(_ word: String) -> String { word.lowercased().trimmingCharacters(in: .punctuationCharacters) }
        for index in words.indices.reversed() where index + 1 < words.count && plain(words[index]) == "no" {
            switch plain(words[index + 1]) {
            case "time": taken.time = true
            case "repeat", "repeats", "recurrence": taken.repeats = true
            default: continue
            }
            words.removeSubrange(index...(index + 1))
        }
        guard taken.time || taken.repeats else { return taken }
        // "tomorrow and no time", "friday, no repeat": what joined them goes too.
        while let last = words.last, ["", "and", "with", "but"].contains(plain(last)) { words.removeLast() }
        if let last = words.last, last.hasSuffix(",") || last.hasSuffix(";") { words[words.count - 1] = String(last.dropLast()) }
        taken.phrase = words.joined(separator: " ")
        return taken
    }

    // MARK: Writing

    /// A repeat in words that `due` reads back as it: "every weekday", "every 2 weeks on tue and thu". (`typedWords` has none for
    /// weeks apart on days of their own, which the card's menu keeps as they were picked; quick add reads them all the same.)
    public static func words(of rule: RecurrenceRule) -> String {
        if let words = rule.typedWords { return words }
        let days = (rule.weekdays ?? []).sorted().map { RepeatWords.shortWeekdays[$0 - 1].lowercased() }
        return "every \(rule.interval) weeks on " + RepeatWords.list(days)
    }

    private static func parts(_ date: Date, calendar: Calendar) -> DateComponents {
        var clock = Calendar(identifier: .gregorian)
        clock.timeZone = calendar.timeZone
        return clock.dateComponents([.year, .month, .day, .hour, .minute], from: date)
    }

    private static func padded(_ value: Int?, _ width: Int) -> String {
        let digits = String(value ?? 0)
        return String(repeating: "0", count: max(0, width - digits.count)) + digits
    }

    /// "2026-12-28", the day `date` falls on here.
    public static func day(_ date: Date, calendar: Calendar) -> String {
        let parts = parts(date, calendar: calendar)
        return padded(parts.year, 4) + "-" + padded(parts.month, 2) + "-" + padded(parts.day, 2)
    }

    /// "15:00".
    public static func clock(_ date: Date, calendar: Calendar) -> String {
        let parts = parts(date, calendar: calendar)
        return padded(parts.hour, 2) + ":" + padded(parts.minute, 2)
    }

    /// "2026-12-28T15:00-05:00": to the minute, with the offset the clock here has then.
    public static func moment(_ date: Date, calendar: Calendar) -> String {
        let seconds = calendar.timeZone.secondsFromGMT(for: date)
        let minutes = abs(seconds) / 60
        let offset = (seconds < 0 ? "-" : "+") + padded(minutes / 60, 2) + ":" + padded(minutes % 60, 2)
        return day(date, calendar: calendar) + "T" + clock(date, calendar: calendar) + offset
    }

    /// "Sunday", whatever the device's language: the tools are in English.
    public static func weekday(_ date: Date, calendar: Calendar) -> String {
        var clock = Calendar(identifier: .gregorian)
        clock.timeZone = calendar.timeZone
        return RepeatWords.weekdays[clock.component(.weekday, from: date) - 1]
    }
}
