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
//          the next one, so "a week from Friday" typed on a Friday is the Friday after next) and then moved
//          (`spanFromDayEnds`, `spanFromDayWeekdays`).
// A mark inside the phrase ends it ("3 days, from Friday"). Anything else after "from" ("a week from the meeting", "a week
// from next Friday") is no span from a day: its words read as 0.9.22 read them. A time after it attaches as after any day
// ("a week from Friday at 3pm").
//
// Refused (the review of brief 215; a refusal leaves the words as words and reads the rest as 0.9.22 did,
// `refusesSpanFromDay`), because the words say how long rather than how far, or the count is part of something else:
//   - days from a weekday's name, whatever the count ("PTO 3 days from Monday", "Take a day from Friday off"); weeks and
//     months from one are read;
//   - "for" before the count ("Antibiotics for 10 days from today"), "off" after the day ("Take 2 weeks from Monday off");
//   - before the count, a number word when the count is one too ("twenty one days from today"), a "!" word still open
//     ("!", "!in", "!at"; `spanFromDayOpenCodes`), or one of `spanFromDayRefusingLeads` ("2 or 3 days from today", "2 to 3
//     weeks from Friday", "Take 1 of 3 days from Friday"); a number in digits before it is another number ("Table for 2 a
//     week from Friday", "Gate 4", "10 15 days from today" reads 15 days), and "a" or "an" never joins a number;
//   - "from now on";
//   - a weekday that opens a list of days, a weekly repeat's ("a week from Friday and Monday");
//   - "sun", "sat", "wed" and "weds", which are words too ("Rest 2 weeks from sun exposure").
extension QuickAddParser {
    /// The units of a span from a day.
    static let spanFromDayUnits: Set<String> = ["day", "days", "week", "weeks", "month", "months"]
    /// The days a span is counted from, besides a weekday's name.
    static let spanFromDayEnds: Set<String> = ["today", "tomorrow", "now"]
    /// A weekday's names a span is counted from: the full names and the abbreviations that are no ordinary word (not
    /// "sun", "sat", "wed" or "weds").
    static let spanFromDayWeekdays: [String: Int] = DateExpressionParser.weekdayNames
        .filter { !["sun", "sat", "wed", "weds"].contains($0.key) }
    /// Before the count, these make it part of something else: a range ("2 or 3", "2 to 3", "1 and 2"), a share ("1 of
    /// 3"), how long ("for 10 days"), or another phrase's count ("in", "every", "half").
    static let spanFromDayRefusingLeads: Set<String> = ["for", "or", "and", "to", "of", "in", "every", "half"]
    /// "!" words still open before the count: they take the words after them (a reminder being typed).
    static let spanFromDayOpenCodes: Set<String> = ["!", "!in", "!at"]

    /// The day a span from a day at `words[i]` (lowercased; its count in digits) lands on, and the words it takes.
    func matchSpanFromDay(_ words: [String], at i: Int) -> (date: ParsedDate, consumed: Int)? {
        guard i + 3 < words.count else { return nil }
        let count = words[i], unit = words[i + 1]
        // Digits only, and no mark on the count, the unit or "from".
        guard count.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(count),
              (1...DateExpressionParser.relativeCounts.upperBound).contains(n),
              Self.spanFromDayUnits.contains(unit), words[i + 2] == "from",
              let component = DateExpressionParser.unitDays(unit)?.component,
              !Self.refusesSpanFromDay(words, count: i, unit: unit, day: i + 3) else { return nil }
        // The day, as a date word is read: its trailing ",", "." or ";" dropped ("21 days from today,"), any other mark
        // keeping it a word ("from Friday!", "from today's").
        let end = DateExpressionParser.normalize(words[i + 3])
        let from: Date
        if Self.spanFromDayEnds.contains(end) {
            from = end == "tomorrow" ? dateParser.day(1) : dateParser.today
        } else if let weekday = Self.spanFromDayWeekdays[end] {
            from = dateParser.nextWeekday(weekday, after: dateParser.today, inclusive: false)
        } else {
            return nil
        }
        guard let date = dateParser.calendar.date(byAdding: component, value: n, to: from) else { return nil }
        return (ParsedDate(date: dateParser.startOfDay(date), hasTime: false), 4)
    }

    /// The span whose count starts at `lowers[k]`, of `unit`, from the day at `lowers[d]` is refused (see the header): its
    /// words stay words. Shared by the digits (`matchSpanFromDay`) and the words that become them (`spokenSpan`), so typed
    /// and said read alike.
    static func refusesSpanFromDay(_ lowers: [String], count k: Int, unit: String, day d: Int) -> Bool {
        guard d < lowers.count else { return true }
        let end = DateExpressionParser.normalize(lowers[d])
        let isWeekday = spanFromDayWeekdays[end] != nil
        guard isWeekday || spanFromDayEnds.contains(end) else { return true }
        // How long from a weekday: "3 days from Monday".
        if isWeekday, DateExpressionParser.unitDays(unit)?.component == .day { return true }
        // A weekday that opens a list of days is a weekly repeat's ("a week from Friday and Monday", "Tue Thu Sat"), as 0.9.22
        // read it (the second review of brief 215).
        if isWeekday, matchWeekdayRepeat(lowers, at: d) != nil { return true }
        // "from now on"; "… from Monday off".
        if d + 1 < lowers.count {
            let after = plain(lowers[d + 1])
            if end == "now", lowers[d] == "now", after == "on" { return true }
            if lowers[d] == end, after == "off" { return true }
        }
        guard k > 0 else { return false }
        let previous = lowers[k - 1]
        // A "!" word still open takes the words after it ("!", "!in", "!at"); a finished code ("!1d", "!15mb", "!6pm")
        // takes none (the second review).
        if spanFromDayOpenCodes.contains(DateExpressionParser.normalize(previous)) { return true }
        // A number before the count is another number ("Table for 2 a week from Friday", "Gate 4", "at 9"), not part of
        // it: only two number words make one ("twenty one"), and `spokenSpan` refuses those before the count is digits.
        return spanFromDayRefusingLeads.contains(plain(previous))
    }
}
