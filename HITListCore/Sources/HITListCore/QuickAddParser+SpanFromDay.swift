import Foundation

// A span from a day (brief 215): "a week from Friday", "two weeks from Monday", "3 days from tomorrow", "21 days from
// today", "a month from today" are that day plus the span, the whole phrase one token (one box on the card, so a tap on
// it gives every word back). 0.9.22 read the day alone and left the span's words in the title: "Call Sam a week from
// Friday" was this Friday, "Renew pass 21 days from today" today.
//
//   <count> <unit> from <day>
//   count: digits here; "a", "an", "one" and the number words brief 195 reads ("two" to "twelve", "fifteen", "twenty",
//          "thirty", "forty-five", "sixty", "ninety") are read as their digits first, under that brief's guards
//          (`spokenSpan`: never the last word of a longer number, nor after "in", "every", "of", "half" or a "!" word, nor
//          with a capital in the middle of a sentence);
//   unit:  day(s), week(s), month(s) (`spanFromDayUnits`);
//   day:   today, tomorrow, now (as today), or a weekday's name, read as that name alone is read ("Friday" on a Friday is
//          the next one) and then moved (`spanFromDayEnds`).
// A mark inside the phrase ends it ("3 days, from Friday"). Anything else after "from" ("a week from the meeting", "a week
// from next Friday") is no span from a day: its words read as 0.9.22 read them. A time after it attaches as after any day
// ("a week from Friday at 3pm").
extension QuickAddParser {
    /// The units of a span from a day.
    static let spanFromDayUnits: Set<String> = ["day", "days", "week", "weeks", "month", "months"]
    /// The days a span is counted from, besides a weekday's name.
    static let spanFromDayEnds: Set<String> = ["today", "tomorrow", "now"]

    /// The day a span from a day at `words[i]` (lowercased; its count in digits) lands on, and the words it takes.
    func matchSpanFromDay(_ words: [String], at i: Int) -> (date: ParsedDate, consumed: Int)? {
        guard i + 3 < words.count else { return nil }
        let count = words[i], unit = words[i + 1]
        // Digits only, and no mark on the count, the unit or "from".
        guard count.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(count),
              (1...DateExpressionParser.relativeCounts.upperBound).contains(n),
              Self.spanFromDayUnits.contains(unit), words[i + 2] == "from",
              let component = DateExpressionParser.unitDays(unit)?.component else { return nil }
        // The day, as a date word is read: its trailing ",", "." or ";" dropped ("21 days from today,"), any other mark
        // keeping it a word ("from Friday!", "from today's").
        let end = DateExpressionParser.normalize(words[i + 3])
        let from: Date
        if Self.spanFromDayEnds.contains(end) {
            from = end == "tomorrow" ? dateParser.day(1) : dateParser.today
        } else if let weekday = DateExpressionParser.weekdayNames[end] {
            from = dateParser.nextWeekday(weekday, after: dateParser.today, inclusive: false)
        } else {
            return nil
        }
        guard let date = dateParser.calendar.date(byAdding: component, value: n, to: from) else { return nil }
        return (ParsedDate(date: dateParser.startOfDay(date), hasTime: false), 4)
    }
}
