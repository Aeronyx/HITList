import XCTest
@testable import HITListCore

/// A day of the month said as an ordinal in words is a day (brief 195), wherever its digits are read: "December
/// twentieth" as "December 20th", "every month on the fifth" as "every month on the 5th". The rule: the reading with the
/// words equals the reading with the digits in their place, at several times of day and near a month's and a year's end.
/// Where the digits are not read ("the 20th", "on the 5th", "the 20th of December"), neither are the words.
final class SpokenDayTests: XCTestCase {
    /// Near a month's and a year's end, at four times of day (UTC).
    static let moments: [Date] = [(2026, 10, 21), (2026, 12, 28), (2026, 12, 31), (2027, 1, 30), (2027, 2, 28), (2027, 4, 30)]
        .flatMap { day in [(7, 0), (13, 0), (18, 30), (23, 50)].map { Fixed.date(day.0, day.1, day.2, $0.0, $0.1) } }

    func parser(_ now: Date = Fixed.now) -> QuickAddParser {
        QuickAddParser(now: now, calendar: Fixed.calendar, knownProjects: ["Work"], knownLabels: ["errand"])
    }

    /// Every ordinal from first to thirty-first, as said and as its digits.
    static let ordinals: [(words: String, digits: String)] = {
        let ones = ["first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth"]
        let teens = ["tenth", "eleventh", "twelfth", "thirteenth", "fourteenth", "fifteenth", "sixteenth", "seventeenth",
                     "eighteenth", "nineteenth"]
        func suffix(_ n: Int) -> String {
            if (11...13).contains(n % 100) { return "th" }
            switch n % 10 { case 1: return "st"; case 2: return "nd"; case 3: return "rd"; default: return "th" }
        }
        var all: [(String, String)] = []
        for (k, word) in (ones + teens).enumerated() { all.append((word, "\(k + 1)\(suffix(k + 1))")) }
        all.append(("twentieth", "20th"))
        for (k, word) in ones.enumerated() {
            all.append(("twenty-\(word)", "\(21 + k)\(suffix(21 + k))"))
            all.append(("twenty \(word)", "\(21 + k)\(suffix(21 + k))"))
        }
        all += [("thirtieth", "30th"), ("thirty-first", "31st"), ("thirty first", "31st")]
        return all
    }()

    func testTheListNamesEveryOrdinal() {
        XCTAssertEqual(QuickAddParser.ordinalDayWords, [
            "first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7, "eighth": 8, "ninth": 9,
            "tenth": 10, "eleventh": 11, "twelfth": 12, "thirteenth": 13, "fourteenth": 14, "fifteenth": 15, "sixteenth": 16,
            "seventeenth": 17, "eighteenth": 18, "nineteenth": 19, "twentieth": 20, "thirtieth": 30,
        ])
        XCTAssertEqual(QuickAddParser.ordinalTensWords, ["twenty": 20, "thirty": 30])
        XCTAssertEqual(QuickAddParser.fullMonthNames, ["january", "february", "march", "april", "may", "june", "july",
                                                       "august", "september", "october", "november", "december"])
        XCTAssertEqual(QuickAddParser.monthsThatAreNames, ["april", "may", "june", "august"])
        XCTAssertEqual(QuickAddParser.monthsThatAreVerbs, ["may", "march"])
        XCTAssertEqual(QuickAddParser.dayLeads, ["on", "by", "due", "until", "till", "from", "starting", "before", "after",
                                                 "for", "every", "annually", "yearly"])
        for (words, digits) in Self.ordinals {
            let said = words.split(separator: " ").map(String.init)
            XCTAssertEqual(QuickAddParser.spokenOrdinal(said, at: 0).map { "\($0.day)" }, String(digits.dropLast(2)), words)
            XCTAssertEqual(QuickAddParser.spokenOrdinal(said, at: 0)?.length, said.count, words)
        }
        for word in ["twenty", "thirty", "thirty-second", "thirty second", "fortieth", "twenty-tenth", "hundredth", "last"] {
            XCTAssertNil(QuickAddParser.spokenOrdinal(word.split(separator: " ").map(String.init), at: 0)?.day, word)
        }
    }

    /// Where a day said in digits is read, and around it: days, a time, a priority, a reminder, a repeat.
    static let sentences = [
        "Call mom December {d}", "Call mom on December {d}", "Call mom {d} December", "December {d} call mom",
        "Call mom December {d} at nine", "Call mom January {d} at 9am p1", "Pay rent October {d} #Work @errand",
        "Remind me November {d} to call mom", "Call mom, remind me July {d}", "Dentist on September {d}, then lunch",
        "Call mom February {d} !15m", "Call mom starting December {d} every week", "Pay rent every month on the {d}",
        "Pay rent monthly on the {d}", "Pay rent on the {d} of every month", "Pay rent the {d} of each month",
        "Pay rent every other month on the {d}", "Pay rent every year on March {d}", "Pay rent every March {d}",
        "Pay rent annually on the {d} of March", "Call mom December {d} 2027", "CALL MOM DECEMBER {d}",
        "Call mom {d} of December", "Call mom the {d}", "Call mom on the {d}", "Call mom the {d} of December",
    ]

    func testEveryOrdinalReadsAsItsDigits() {
        for now in Self.moments {
            let p = parser(now)
            for sentence in Self.sentences {
                for form in Self.ordinals {
                    let said = sentence.replacingOccurrences(of: "{d}", with: form.words)
                    let typed = sentence.replacingOccurrences(of: "{d}", with: form.digits)
                    let typedReading = p.parse(typed)
                    let title = typedReading.title.replacingOccurrences(of: form.digits, with: form.words)
                    SpokenHourTests().assertSameReading(p.parse(said), typedReading, title: title, said: said, typed: typed,
                                                        now: now)
                }
            }
        }
    }

    // MARK: The brief's sentences

    func testTheBriefsSentences() {
        let p = parser(Fixed.date(2026, 12, 28, 13, 0))
        let december = p.parse("Call mom December twentieth")
        XCTAssertEqual(december.title, "Call mom")
        assertDate(december.dueDate, 2027, 12, 20)
        XCTAssertEqual(december.tokens.map(\.text), ["December twentieth"])
        let march = p.parse("Pay the gardener March third")
        assertDate(march.dueDate, 2027, 3, 3)
        let january = p.parse("Call grandma January first at nine")
        XCTAssertEqual(january.title, "Call grandma")
        assertDate(january.dueDate, 2027, 1, 1, 9, 0)
        XCTAssertEqual(january.tokens.map(\.text), ["January first", "at nine"])
        let twentyFirst = p.parse("Party December twenty-first")
        assertDate(twentyFirst.dueDate, 2027, 12, 21)
        XCTAssertEqual(p.parse("Party December twenty first at seven pm").tokens.map(\.text), ["December twenty first", "at seven pm"])
        let monthly = p.parse("Pay rent every month on the fifth")
        XCTAssertEqual(monthly.recurrence?.place, .day(5))
        XCTAssertEqual(monthly.tokens.map(\.text), ["every month on the fifth"])
        // Their digits are not read, nor are the words.
        for line in ["Call mom on the fifth", "Call mom the twenty-first", "Call mom the twentieth of December"] {
            let r = p.parse(line)
            XCTAssertNil(r.dueDate, line)
            XCTAssertEqual(r.title, line)
        }
    }

    /// A day that cannot be (February thirtieth) is not read, as "February 30th" is not.
    func testADayThatCannotBeStaysWords() {
        for line in ["Call mom February thirtieth", "Call mom April thirty-first", "Call mom February thirty first"] {
            let r = parser().parse(line)
            XCTAssertNil(r.dueDate, line)
            XCTAssertEqual(r.title, line)
        }
    }

    // MARK: A month that is a name or a verb

    /// April, May, June and August are names too: an ordinal after one ("Ask June first", "Call mom June third") reads only
    /// after a word that says a day is coming (on, by, due, until, every…) or where the month opens the text or a sentence
    /// (one rule for every ordinal since review round 1). May and March are verbs too: lower-case, they are ("we march
    /// first", "Sam may second it").
    func testAMonthThatIsANameOrAVerb() {
        let p = parser()
        for line in ["Ask June first about the car", "Call April first thing", "Tell August second thoughts",
                     "Have May first look", "we march first to the park", "Sam may second it", "Call Jan first thing",
                     "Plan the first June meeting", "Book the second May trip", "Call mom June third", "Call mom May fourth",
                     "Text June third reminder"] {
            let r = p.parse(line)
            XCTAssertNil(r.dueDate, line)
            XCTAssertEqual(r.title, line, line)
        }
        for (line, month, day) in [("Dentist on June first", 6, 1), ("Pay taxes by April second", 4, 2),
                                   ("June first call the dentist", 6, 1), ("Lunch. May second, call mom", 5, 2),
                                   ("Call mom on June third", 6, 3), ("May fourth call mom", 5, 4), ("Hike March twentieth", 3, 20),
                                   ("Call mom due August first", 8, 1)] {
            let r = p.parse(line)
            let parts = Fixed.calendar.dateComponents([.month, .day], from: r.dueDate ?? .distantPast)
            XCTAssertEqual(parts.month, month, line)
            XCTAssertEqual(parts.day, day, line)
        }
    }

    /// A capital on an ordinal in the middle of a sentence is a name ("December Third Street"); "every second" is no day
    /// of the month, nor "every first". ("every third day" was read by 0.9.21 as the 3rd of every month, as "every 3rd
    /// day" is: a reading of words that this brief does not move, listed in its report.)
    func testACapitalOrAnEveryThatIsNoDay() {
        let p = parser()
        for line in ["Walk December Third Street", "Check every second", "Stretch every first", "Review every twentieth week"] {
            let r = p.parse(line)
            XCTAssertNil(r.recurrence, line)
            XCTAssertFalse(r.tokens.contains { $0.text.lowercased().contains("third") || $0.text.lowercased().contains("second")
                || $0.text.lowercased().contains("first") }, line)
        }
        // "first thing" is the saying, not the 1st (the corpus: "December first thing in the morning call Sam").
        for line in ["December first thing in the morning call Sam", "Call Sam on December first thing tomorrow",
                     "Pay rent January first things first"] {
            XCTAssertFalse(p.parse(line).tokens.contains { $0.text.lowercased().contains("first") }, line)
        }
        XCTAssertNil(p.parse("December first thing in the morning call Sam").dueDate)
        // What is read as it was: "every first Monday", "every second Tuesday", "every first day of the month".
        XCTAssertEqual(p.parse("Book club every first Monday").recurrence?.place, .weekday(2, ordinal: 1))
        XCTAssertEqual(p.parse("Book club every second Tuesday").recurrence?.place, .weekday(3, ordinal: 2))
        XCTAssertEqual(p.parse("Pay rent every first day of the month").recurrence?.place, .day(1))
    }

    // MARK: The highlight and the tap

    func testTheHighlightCoversTheWordsAndATapGivesThemBack() throws {
        let text = "Call mom on December twenty first at nine"
        let p = parser()
        let r = p.parse(text)
        let date = try XCTUnwrap(r.tokens.first { $0.kind == .date })
        XCTAssertEqual(String(text[date.range]), "on December twenty first")
        let off = try XCTUnwrap(QuickAddDisabledPhrase(date, in: text))
        let plain = p.parse(text, switchedOff: [off])
        XCTAssertEqual(plain.title, "Call mom on December twenty first")
        XCTAssertTrue(plain.hasDueTime)
        // While it is typed: lit once the ordinal is whole, as "December 2" then "December 21st" are.
        XCTAssertEqual(p.parse("Call mom December twentieth", mode: .live).tokens.map(\.text), ["December twentieth"])
    }

    /// The ring's line: "Task, call mom December twentieth." is "Call mom", due December 20.
    func testTheRingsLine() {
        let p = parser(Fixed.date(2026, 12, 1, 9, 0))
        let r = p.parse(SpokenTask.text(from: "Task, call mom December twentieth.") ?? "")
        XCTAssertEqual(r.title, "Call mom")
        assertDate(r.dueDate, 2026, 12, 20)
    }

    // MARK: The rules no test held (review round 1, mutants D5 and D8)

    func testTheMonthWordsListNamesEveryMember() {
        XCTAssertEqual(QuickAddParser.monthWords, ["month", "months", "monthly", "quarter", "quarterly"])
        let p = parser(Fixed.date(2026, 10, 21, 9, 0))
        for line in ["Pay rent every month on the fifth", "Pay rent every 2 months on the fifth", "Pay rent monthly on the fifth",
                     "Pay rent on the fifth of every month", "Pay rent every quarter on the fifth", "Pay rent quarterly on the fifth"] {
            XCTAssertEqual(p.parse(line).recurrence?.place, .day(5), line)
        }
    }

    /// A month's short name beside an ordinal is not read: speech writes the full name, and "Jan" is a name too (D5).
    func testAShortMonthNameIsNotRead() {
        let p = parser(Fixed.date(2026, 10, 21, 9, 0))
        for line in ["Call mom Dec twentieth", "Call mom Sept fifth", "Pay rent Nov thirtieth", "Call mom twentieth Dec",
                     "Call Jan twentieth again"] {
            let r = p.parse(line)
            XCTAssertNil(r.dueDate, line)
            XCTAssertEqual(r.title, line, line)
        }
    }

    /// With a month's word near but not in the phrase that would read the ordinal, it is no day (D8): "every second this
    /// month" is no repeat on the 2nd, and "quarterly every fifth" stays the quarterly repeat.
    func testNoMonthInThePhraseIsNoDay() {
        let p = parser(Fixed.date(2026, 10, 21, 9, 0))
        let second = p.parse("Stretch every second this month")
        XCTAssertNil(second.recurrence)
        XCTAssertEqual(second.title, "Stretch every second this month")
        let quarterly = p.parse("Pay estimated tax quarterly every fifth")
        XCTAssertEqual(quarterly.recurrence?.interval, 3)
        XCTAssertNil(quarterly.recurrence?.place)
        XCTAssertEqual(quarterly.title, "Pay estimated tax every fifth")
    }
}
