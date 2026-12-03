import Foundation

// What else speech writes that typing does not (brief 195): a day of the month said as an ordinal in words. George speaks
// his tasks to a ring and to Siri, and nobody is at a keyboard to mend a capture: a wrong date on a task is worse than a
// date missed.
//
// How, as for hours said in words (`QuickAddParser+SpokenTimes`): before the words are read, each is swapped for the
// digits that say the same, the words as said kept for the highlight and the title. Everything the parser does with the
// digits then holds for the words without being written twice. These are swapped first, and the times and counts said
// in words are read on what they leave ("January first at nine" is a day before "at nine", as "January 1st at 9" is).
//
// A day of the month said as an ordinal, first to thirty-first ("twentieth", "twenty-first", "twenty first"), reads as
// its digits ("20th", "21st") only where the parser reads those digits as a day with a month: beside a month's full name
// ("December twentieth", "on December twentieth", "twentieth December", "every March third", "annually on the third of
// March") or in a monthly repeat's place ("every month on the fifth", "on the fifth of every month"). Nowhere else: "the
// twentieth", "on the fifth" and "the twentieth of December" are not read, as "the 20th", "on the 5th" and "the 20th of
// December" are not. And not where it can be a name:
//   - a capital on the ordinal in the middle of a sentence ("December Third Street");
//   - "every third day", "every second": no month in the phrase ("every third day" is a count, brief 215);
//   - a month's short name beside it ("Call Jan first thing");
//   - "may" and "march" in lower case are verbs ("we march first", "Sam may second it");
//   - April, May, June and August are names too: with any ordinal beside one as a date, the month (or the ordinal, when
//     it comes first) opens the text or a sentence or comes after a word that says a day is coming (on, by, due, until,
//     till, from, starting, before, after, for): "Dentist on June first", "June third call the dentist"; not "Ask June
//     first about the car", "Plan the first June meeting", "Call mom June third" (review round 1: one rule for every
//     ordinal, the stricter);
//   - What is already read as said stays as it was: "every first Monday", "every first day of the month";
//   - a rank noun after the ordinal keeps it a word (`rankNouns`): "December first thing in the morning", "Finish the
//     December first draft", "Help May third grade homework";
//   - an ordinal right after "twenty" or "thirty" ("thirty first September", which cannot be);
//   - a year said in words after the day ("March third twenty twenty eight"): not read, nor the day.
//
// A span said with "from now" ("two weeks from now", "an hour from now") reads as the same span with "in" before it
// ("in 2 weeks", "in an hour"), which 0.9.21 reads (`spokenSpan`). Since brief 215 a span from tomorrow or a weekday ("a
// week from Friday", "two weeks from Monday") has its count read as digits for `matchSpanFromDay`, which reads "2 weeks from
// now" and "21 days from today" typed in digits too (`QuickAddParser+SpanFromDay`).
extension QuickAddParser {
    /// The days and spans said in words in `said` (their lowercased words `lowers`), left to right: what is read before
    /// the times and counts (`spokenTimes`).
    func spokenDays(_ said: [String], _ lowers: [String], allCaps: Bool) -> [SpokenTime] {
        var refused = false
        return spokenDays(said, lowers, allCaps: allCaps, refused: &refused)
    }

    /// Whether `said` holds a day said in words that this build refuses to read although its words make one: a name month
    /// with no lead word ("dentist June fourth"), a rank noun after the ordinal ("December twentieth birthday party"), a
    /// year said in words after it ("March third twenty twenty eight"). The parser then reads no date, time or repeat in
    /// the line (review round 2, findings 1 and 2: its time or repeat put the task on today or tomorrow).
    func refusesADaySaidInWords(_ said: [String]) -> Bool {
        let lowers = said.map { $0.lowercased() }
        var refused = false
        _ = spokenDays(said, lowers, allCaps: !said.contains { $0.contains(where: \.isLowercase) }, refused: &refused)
        return refused
    }

    /// `spokenDays`, and whether a day said in words was refused (`refusesADaySaidInWords`).
    func spokenDays(_ said: [String], _ lowers: [String], allCaps: Bool, refused: inout Bool) -> [SpokenTime] {
        guard lowers.contains(where: { Self.mayStartSpokenDay(Self.plain($0)) || $0 == "from" }) else { return [] }
        var found: [SpokenTime] = []
        var k = 0
        while k < said.count {
            if let day = spokenDay(said, lowers, at: k, allCaps: allCaps, refused: &refused)
                ?? Self.spokenSpan(said, lowers, at: k, allCaps: allCaps) {
                found.append(day)
                k = day.range.upperBound
            } else {
                k += 1
            }
        }
        return found
    }

    // MARK: - A day of the month

    /// The ordinal said in words at `lowers[k]`, read as its digits where those digits are a day the parser reads.
    /// `refused` is set where the words make a day this build will not read (`refusesADaySaidInWords`).
    func spokenDay(_ said: [String], _ lowers: [String], at k: Int, allCaps: Bool, refused: inout Bool) -> SpokenTime? {
        guard let (day, length) = Self.spokenOrdinal(lowers, at: k) else { return nil }
        // After a number word with no mark an ordinal is never read alone (review rounds 1 and 2): "thirty first September"
        // cannot be, and is no September 1; nor "forty first July", "one hundred first January", "twenty- first October".
        if k > 0, lowers[k - 1].first?.isLetter == true, Self.isNumber(lowers[k - 1]) { return nil }
        let end = k + length
        // A capital in the middle of a sentence is a name ("December Third Street").
        if !allCaps, (k..<end).contains(where: { Self.isMidSentence(said, $0) && said[$0].contains(where: \.isUppercase) }) {
            return nil
        }
        // Read already as said: "every first Monday", "the first day of the month".
        let nextWord = end < lowers.count && lowers[end - 1] == Self.plain(lowers[end - 1]) ? Self.plain(lowers[end]) : nil
        if let next = nextWord, length == 1, day <= 5, DateExpressionParser.weekdayNames[next] != nil || next == "day" { return nil }
        // Only near a month's name or "month" can it be a day: most ordinals ("first aid kit") stop here.
        let near = lowers[max(0, k - 5)..<min(lowers.count, end + 4)].map(DateExpressionParser.normalize)
        guard near.contains(where: { DateExpressionParser.monthNames[$0] != nil || Self.monthWords.contains($0) }) else { return nil }
        let marks = String(lowers[end - 1].reversed().prefix(while: { Self.marks.contains($0) }).reversed())
        let digits = "\(day)\(Self.ordinalSuffix(day))" + marks
        // The words around it with the digits in place: is there a day or a repeat the parser reads that takes them?
        let before = Self.countsInDigits(Array(lowers[max(0, k - 5)..<k]))
        let trial = before + [digits] + Array(lowers[end..<min(lowers.count, end + 4)])
        let at = before.count
        var phrase: ArraySlice<String>? = nil
        var isDate = false
        for d in 0...at {
            if let match = matchDateOrStart(trial, at: d), d + match.consumed > at {
                phrase = trial[d..<(d + match.consumed)]; isDate = true; break
            }
            if let (_, n) = Self.matchRecurrence(trial, at: d), d + n > at {
                phrase = trial[d..<(d + n)]; break
            }
        }
        guard let phrase else { return nil }
        // From here the words make a day: where it is refused, so is every date, time and repeat in the line (`refused`).
        // A year said in words after it ("March third twenty twenty eight", "June twentieth two thousand twenty eight") is
        // not this brief's to read, and the day is not read without it (review round 1, finding 3).
        let after = end + (phrase.endIndex - at - 1)
        // Every said form (review round 2, finding 6): "twenty twenty eight", "twenty-twenty-eight", "two thousand …",
        // "two-thousand-…", and any of these after "of" or "in" ("December first of twenty twenty eight").
        func startsAYear(_ j: Int) -> Bool {
            guard j < lowers.count else { return false }
            let word = Self.plain(lowers[j])
            if word == "twenty" || word.hasPrefix("twenty-") || word.hasPrefix("two-thousand") { return true }
            return word == "two" && j + 1 < lowers.count && Self.plain(lowers[j + 1]) == "thousand"
        }
        if after < lowers.count, startsAYear(after)
            || (["of", "in"].contains(Self.plain(lowers[after])) && startsAYear(after + 1)) {
            refused = true
            return nil
        }
        // The month beside it, as said: before it, after it, or after "of".
        var month: (name: String, said: Int)? = nil
        for (t, s) in [(at - 1, k - 1), (at + 1, end), (at + 2, end + 1)] where t >= 0 && t < trial.count {
            let word = DateExpressionParser.normalize(trial[t])
            guard DateExpressionParser.monthNames[word] != nil else { continue }
            if t == at + 2, DateExpressionParser.normalize(trial[at + 1]) != "of" { continue }
            month = (word, s)
            break
        }
        if let month {
            // "Call Jan first thing": speech writes a month's full name.
            guard Self.fullMonthNames.contains(month.name) else { return nil }
            // "we march first", "Sam may second it": the verbs.
            if Self.monthsThatAreVerbs.contains(month.name), !allCaps, !said[month.said].contains(where: \.isUppercase) {
                return nil
            }
            // "Ask June first about the car", "Plan the first June meeting", "Call mom June third": the names, one rule
            // whatever the ordinal (review round 1, finding 4).
            if isDate, Self.monthsThatAreNames.contains(month.name) {
                let first = min(month.said, k)
                let lead = first > 0 ? Self.plain(lowers[first - 1]) : nil
                // "remind me" says a day is coming as "on" does ("Remind me June fourth to renew passport").
                let remindMe = lead == "me" && first > 1 && Self.plain(lowers[first - 2]) == "remind"
                guard !Self.isMidSentence(said, first) || remindMe || lead.map({ Self.dayLeads.contains($0) }) == true else {
                    refused = true
                    return nil
                }
            }
        } else {
            // "every third day", "every second": no day of the month without a month in the phrase.
            guard phrase.contains(where: { Self.monthWords.contains(DateExpressionParser.normalize($0)) }) else { return nil }
        }
        // A rank noun after the ordinal keeps it a word ("December first thing in the morning", "Finish the December first
        // draft", "Help May third grade homework"; review round 1, finding 4), and the day is refused.
        if let next = nextWord, Self.rankNouns.contains(next) {
            refused = true
            return nil
        }
        return SpokenTime(range: k..<end, standIns: [.init(lower: digits, covers: k..<end)])
    }

    // MARK: - A span from now

    /// A span said with "from now" ("two weeks from now", "an hour from now", "half an hour from now"), or for days and
    /// longer "from today" ("a week from today"), read as the same span with "in" before it is ("in 2 weeks", "in 1
    /// hour", "in 30 minutes"), the whole phrase its words. The count: "a", "an", one to twelve, fifteen, twenty, thirty,
    /// forty-five, sixty, ninety, or "half an" before "hour", read whole: not after another number, a number and "and" or
    /// "or", "half" or a "!" word (`spanJoins`). Not after "in" or "every" (`spanCountOwners`: the count is theirs), not
    /// before "from now on", and no word of it with a capital in the middle of a sentence.
    ///
    /// And (brief 215) a span of days, weeks or months from tomorrow or a weekday ("a week from Friday", "two weeks from
    /// Monday"), under the same guards (the weekday's own capital aside): only its count, read as digits, for
    /// `matchSpanFromDay` to read the whole phrase.
    static func spokenSpan(_ said: [String], _ lowers: [String], at k: Int, allCaps: Bool) -> SpokenTime? {
        func word(_ j: Int) -> String? { j < lowers.count && plain(lowers[j]) == lowers[j] ? lowers[j] : nil }
        var count: Int
        var length: Int
        var half = false
        if word(k) == "half", let a = word(k + 1), a == "a" || a == "an" {
            (count, length, half) = (30, 2, true)
        } else if let first = word(k), let n = spanCountWords[first] {
            (count, length) = (n, 1)
        } else if let first = word(k), let (n, l) = spokenCountWords(lowers, at: k, first: first) {
            (count, length) = (n, l)
        } else {
            return nil
        }
        let u = k + length
        guard let unit = word(u), spanUnits.contains(unit), word(u + 1) == "from", u + 2 < lowers.count else { return nil }
        // A span from tomorrow or a weekday ("a week from Friday", "two weeks from Monday"; brief 215): its count read as
        // digits, for `matchSpanFromDay`. The day as a date is read: its ",", "." or ";" dropped, any other mark a word's.
        let end = DateExpressionParser.normalize(lowers[u + 2])
        // Under the refusals the digits take too (`refusesSpanFromDay`: days from a weekday, "for", "off", a range), so a
        // refused span keeps its words and "a day from Friday" never reads as "1 day".
        let fromADay = spanEnds[plain(lowers[u + 2])] == nil && !half && spanFromDayUnits.contains(unit)
            && (end == "tomorrow" || spanFromDayWeekdays[end] != nil)
            && !refusesSpanFromDay(lowers, count: k, unit: unit, day: u + 2)
        guard let reach = fromADay ? SpanReach.days : spanEnds[plain(lowers[u + 2])] else { return nil }
        if half, unit != "hour" { return nil }
        let inDays = DateExpressionParser.unitDays(unit) != nil
        if reach == .days, !inDays { return nil }
        // "from now on": from this moment, not a moment to come.
        if lowers[u + 2] == "now", u + 3 < lowers.count, plain(lowers[u + 3]) == "on" { return nil }
        // The count is read whole or not at all (review round 1, finding 1): never the last word of a longer count
        // ("twenty five minutes from now" is no 5 minutes; "a hundred and twenty"; "one or two"), nor after "half" ("half a
        // day") or a "!" word (the reminder's: "!forty five minutes from now"). And "in two weeks from now", "every two weeks
        // from now": the count is theirs.
        if k > 0 {
            let previous = plain(lowers[k - 1])
            // Only an unmarked number word joins the count: digits and a time before it are no part of it ("Dentist at 4pm
            // two weeks from now", "Room 4 an hour from now"), and a mark ends a number ("p one, two weeks from now";
            // review round 2, finding 3).
            func isNumberWord(_ word: String) -> Bool { plain(word) == word && word.first?.isLetter == true && isNumber(word) }
            if fromADay {
                // From a day (brief 215, the second review): only two number words make one count ("twenty one days from
                // Friday"); "a" and "an" never join a number ("Dinner for six a week from Friday"). The rest ("!", "or",
                // "for", "in", "every", "half" …) is `refusesSpanFromDay`'s, which the digits take too.
                if spanCountWords[lowers[k]] == nil, isNumberWord(lowers[k - 1]) { return nil }
            } else {
                if lowers[k - 1].hasPrefix("!") || isNumberWord(lowers[k - 1]) || previous == "half" || spanCountOwners.contains(previous) {
                    return nil
                }
                if spanJoins.contains(previous), k > 1, isNumberWord(lowers[k - 2]) { return nil }
            }
        }
        // A weekday's name has its capital wherever it stands ("a week from Friday"): only the count, the unit and "from".
        if !allCaps, (k...(fromADay ? u + 1 : u + 2)).contains(where: { isMidSentence(said, $0) && said[$0].contains(where: \.isUppercase) }) {
            return nil
        }
        if fromADay { return SpokenTime(range: k..<u, standIns: [.init(lower: "\(count)", covers: k..<u)]) }
        let marks = String(lowers[u + 2].reversed().prefix(while: { Self.marks.contains($0) }).reversed())
        return SpokenTime(range: k..<(u + 3), standIns: [
            .init(lower: "in", covers: k..<u),
            .init(lower: "\(count)", covers: u..<(u + 1)),
            .init(lower: (half ? "minutes" : unit) + marks, covers: (u + 1)..<(u + 3)),
        ])
    }

    /// What may end a span said with "from" (`spokenSpan`): "now" after any unit, "today" after days and longer.
    enum SpanReach: Equatable { case all, days }
    static let spanEnds: [String: SpanReach] = ["now": .all, "today": .days]
    /// The counts of a span besides the number words (`spokenCountWords`).
    static let spanCountWords = ["a": 1, "an": 1]
    /// Before these the count is theirs, not a span's: "in two weeks from now", "every two weeks from now", and "of" a
    /// fraction's ("a quarter of an hour from now" is no hour from now; review round 2, finding 4).
    static let spanCountOwners = ["in", "every", "of"]
    /// After a number, these join it to the count ("a hundred and twenty", "one or two"): no span of the rest.
    static let spanJoins = ["and", "or"]
    /// The units of a span said in words.
    static let spanUnits: Set<String> = ["minute", "minutes", "hour", "hours", "day", "days", "week", "weeks", "month",
                                         "months", "year", "years"]

    /// The ordinal from first to thirty-first said in words at `lowers[k]` and how many words it takes: "twentieth",
    /// "twenty-first", "twenty first" (the tens without a mark after them).
    static func spokenOrdinal(_ lowers: [String], at k: Int) -> (day: Int, length: Int)? {
        let word = plain(lowers[k])
        if let day = ordinalDayWords[word] { return (day, 1) }
        let parts = word.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        if parts.count == 2, let tens = ordinalTensWords[parts[0]], let one = ordinalDayWords[parts[1]], one < 10, tens + one <= 31 {
            return (tens + one, 1)
        }
        guard parts.count == 1, let tens = ordinalTensWords[word], lowers[k] == word, k + 1 < lowers.count,
              let one = ordinalDayWords[plain(lowers[k + 1])], one < 10, tens + one <= 31 else { return nil }
        return (tens + one, 2)
    }

    /// "st", "nd", "rd" or "th" after a day's digits.
    static func ordinalSuffix(_ day: Int) -> String {
        if (11...13).contains(day % 100) { return "th" }
        switch day % 10 {
        case 1: return "st"
        case 2: return "nd"
        case 3: return "rd"
        default: return "th"
        }
    }

    /// A word that may open a day or a span said in words.
    static func mayStartSpokenDay(_ word: String) -> Bool {
        let head = String(word.split(separator: "-").first ?? "")
        return ordinalDayWords[head] != nil || ordinalTensWords[head] != nil
    }

    /// The ordinals said in words that are a day of the month by themselves; "twenty-first" and the like are the tens
    /// before one of the first nine (`spokenOrdinal`).
    static let ordinalDayWords = ["first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7,
                                  "eighth": 8, "ninth": 9, "tenth": 10, "eleventh": 11, "twelfth": 12, "thirteenth": 13,
                                  "fourteenth": 14, "fifteenth": 15, "sixteenth": 16, "seventeenth": 17, "eighteenth": 18,
                                  "nineteenth": 19, "twentieth": 20, "thirtieth": 30]
    /// The tens before "first" to "ninth": "twenty-first", "thirty first".
    static let ordinalTensWords = ["twenty": 20, "thirty": 30]
    /// A month's full name, which speech writes; beside a short name ("Jan first") an ordinal is not read.
    static let fullMonthNames = ["january", "february", "march", "april", "may", "june", "july", "august", "september",
                                 "october", "november", "december"]
    /// Months that are people's names too: "first" or "second" beside one is a date only after a word in `dayLeads`, or
    /// where it opens the text or a sentence ("Ask June first").
    static let monthsThatAreNames: Set<String> = ["april", "may", "june", "august"]
    /// Months that are verbs too: in lower case, they are ("we march first").
    static let monthsThatAreVerbs: Set<String> = ["may", "march"]
    /// After an ordinal these make it a rank, not a day: "the December first draft", "May third grade homework", "first
    /// thing" (review round 1, finding 4).
    static let rankNouns = ["thing", "things", "grade", "grades", "time", "times", "anniversary", "birthday", "floor", "draft",
                            "half", "place", "round", "quarter", "inning", "class", "edition", "aid", "century", "street",
                            "avenue", "person", "prize", "step", "chapter", "season", "episode", "period", "semester", "week",
                            "year", "date", "choice", "lady", "base", "string", "team", "row", "seat", "gear", "wheel", "cousin",
                            "generation", "degree", "amendment", "lieutenant", "mate",
                            // Review round 2, finding 7 ("Remind me April second opinion"), and their kind from the corpora.
                            "opinion", "opinions", "hand", "party", "thoughts", "sense", "note", "notes", "hour", "hole",
                            "reunion", "responder", "responders", "rate", "nature", "language", "act"]
    /// A monthly repeat's words: without one of them or a month's name in its phrase, an ordinal is no day ("every third
    /// day", "every second").
    static let monthWords: Set<String> = ["month", "months", "monthly", "quarter", "quarterly"]
    /// Words after which a date is coming: "on June first", "by April second".
    static let dayLeads: Set<String> = ["on", "by", "due", "until", "till", "from", "starting", "before", "after", "for",
                                        "every", "annually", "yearly"]
}
