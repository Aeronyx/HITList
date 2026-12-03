import XCTest
@testable import HITListCore

/// A span said in words (brief 195). What 0.9.21 read already: "in three days", "in two weeks", "in an hour", "in half an
/// hour", "in fifteen minutes" (the count in words before its unit). What it did not: "two weeks from now", "an hour from
/// now", "a week from today", which say "in two weeks", "in an hour", "in a week": they read as those do, the whole
/// phrase lit. No new meaning: "a week from Friday" reads as 0.9.21 read it, and "2 weeks from now" typed in digits too.
final class SpokenSpanTests: XCTestCase {
    static let moments: [Date] = [(2026, 10, 21), (2026, 12, 31), (2027, 2, 28)]
        .flatMap { day in [(7, 0), (13, 0), (18, 30), (23, 50)].map { Fixed.date(day.0, day.1, day.2, $0.0, $0.1) } }

    func parser(_ now: Date = Fixed.now) -> QuickAddParser {
        QuickAddParser(now: now, calendar: Fixed.calendar, knownProjects: ["Work"], knownLabels: ["errand"])
    }

    func testTheListsNameEveryWord() {
        XCTAssertEqual(QuickAddParser.spanEnds, ["now": .all, "today": .days])
        XCTAssertEqual(QuickAddParser.spanCountWords, ["a": 1, "an": 1])
    }

    /// Each span said with "from now" (or, for days and longer, "from today"), and what it says with "in".
    static let spans: [(words: String, digits: String)] = {
        var spans: [(String, String)] = [("an hour from now", "in an hour"), ("half an hour from now", "in half an hour"),
                                         ("a minute from now", "in 1 minute"), ("forty five minutes from now", "in 45 minutes"),
                                         ("forty-five minutes from now", "in 45 minutes"), ("a week from today", "in a week"),
                                         ("a day from now", "in 1 day"), ("a month from now", "in 1 month"),
                                         ("a year from today", "in 1 year")]
        let counts = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
                      "eleven": 11, "twelve": 12, "fifteen": 15, "twenty": 20, "thirty": 30, "sixty": 60, "ninety": 90]
        for (word, n) in counts {
            let s = n == 1 ? "" : "s"
            for unit in ["minute", "hour"] { spans.append(("\(word) \(unit)\(s) from now", "in \(n) \(unit)\(s)")) }
            for unit in ["day", "week", "month", "year"] where n <= 12 {
                spans.append(("\(word) \(unit)\(s) from now", "in \(n) \(unit)\(s)"))
                spans.append(("\(word) \(unit)\(s) from today", "in \(n) \(unit)\(s)"))
            }
        }
        return spans
    }()

    func testEverySpanReadsAsItsWordsWithIn() {
        let sentences = ["Call mom {s}", "Call mom {s} p1", "Call mom {s}, then lunch", "Call mom {s} #Work @errand",
                         "Remind me {s} to call mom", "Call mom tomorrow, remind me {s}", "Call mom {s} at four"]
        for now in Self.moments {
            let p = parser(now)
            for sentence in sentences {
                for span in Self.spans {
                    let said = sentence.replacingOccurrences(of: "{s}", with: span.words)
                    let typed = sentence.replacingOccurrences(of: "{s}", with: span.digits)
                    let typedReading = p.parse(typed)
                    let title = typedReading.title.replacingOccurrences(of: span.digits, with: span.words)
                    SpokenHourTests().assertSameReading(p.parse(said), typedReading, title: title, said: said, typed: typed,
                                                        now: now)
                }
            }
        }
    }

    func testTheBriefsSentences() throws {
        let now = Fixed.date(2026, 12, 31, 23, 50)
        let p = parser(now)
        let weeks = p.parse(SpokenTask.text(from: "Task, follow up with Sam two weeks from now.") ?? "")
        XCTAssertEqual(weeks.title, "Follow up with Sam")
        assertDate(weeks.dueDate, 2027, 1, 14)
        XCTAssertEqual(weeks.tokens.map(\.text), ["two weeks from now"])
        let hour = p.parse("Check the oven an hour from now")
        XCTAssertEqual(hour.title, "Check the oven")
        assertDate(hour.dueDate, 2027, 1, 1, 0, 50)
        XCTAssertTrue(hour.hasDueTime)
        // Read already, and still: "in three days", "in an hour", "in half an hour".
        assertDate(p.parse("Renew passport in three days").dueDate, 2027, 1, 3)
        assertDate(p.parse("Call back in an hour").dueDate, 2027, 1, 1, 0, 50)
        assertDate(p.parse("Call back in half an hour").dueDate, 2027, 1, 1, 0, 20)
        // A reminder said that way: "remind me an hour from now" is "remind me in an hour".
        let reminder = p.parse("Stir the soup, remind me twenty minutes from now")
        XCTAssertEqual(reminder.title, "Stir the soup")
        XCTAssertEqual(reminder.reminderFromNow, ReminderSpan(minutes: 20))
        XCTAssertEqual(ReminderPhrase(token: "remind me an hour from now"), ReminderPhrase(token: "remind me in an hour"))
    }

    /// No new meaning, and a name stays a name.
    func testWhatStaysAsItWas() {
        let p = parser()
        // Since brief 215 (`SpanFromDayTests`): "a week from Friday" is the Friday after the coming one, and "2 weeks from
        // now" two weeks, each the whole phrase (0.9.21 read Friday alone, and "2 weeks" with "from now" left in the title).
        let friday = p.parse("Call mom a week from Friday")
        XCTAssertEqual(friday.title, "Call mom")
        assertDate(friday.dueDate, 2026, 10, 30)
        XCTAssertEqual(p.parse("Call mom 2 weeks from now").title, "Call mom")
        assertDate(p.parse("Call mom 2 weeks from now").dueDate, 2026, 11, 4)
        for line in ["Two weeks notice letter", "Three days of rain", "Pack for two weeks", "From now on floss",
                     "Two hours from Boston", "an hour from here", "Call mom Two Weeks From Now", "an hour from now on",
                     "the hour from now on"] {
            let r = p.parse(line)
            XCTAssertNil(r.dueDate, line)
            XCTAssertEqual(r.title, line, line)
        }
    }

    func testATapGivesTheWordsBack() throws {
        let text = "Call mom two weeks from now"
        let p = parser()
        let token = try XCTUnwrap(p.parse(text).tokens.first)
        XCTAssertEqual(token.text, "two weeks from now")
        let r = p.parse(text, switchedOff: [try XCTUnwrap(QuickAddDisabledPhrase(token, in: text))])
        XCTAssertEqual(r.title, text)
        XCTAssertNil(r.dueDate)
    }

    // MARK: The rules no test held (review round 1, mutants S2, S2b, S4, S5)

    func testTheUnitsListNamesEveryMember() {
        XCTAssertEqual(QuickAddParser.spanUnits, ["minute", "minutes", "hour", "hours", "day", "days", "week", "weeks", "month",
                                                  "months", "year", "years"])
        let p = parser(Fixed.date(2026, 10, 21, 9, 0))
        for unit in QuickAddParser.spanUnits {
            XCTAssertNotNil(p.parse("Call mom two \(unit) from now").dueDate, unit)
        }
        for unit in ["min", "mins", "hr", "hrs", "wk", "d", "seconds", "decades"] {
            XCTAssertEqual(p.parse("Call mom two \(unit) from now").title, "Call mom two \(unit) from now", unit)
        }
    }

    /// "from today" only with days and longer (S4): "an hour from today" reads "today" alone, as 0.9.21 does.
    func testFromTodayOnlyWithDaysAndLonger() {
        let p = parser(Fixed.date(2026, 10, 21, 9, 0))
        for line in ["Call mom an hour from today", "Call mom ten minutes from today"] {
            let r = p.parse(line)
            XCTAssertFalse(r.hasDueTime, line)
            XCTAssertNil(r.reminderFromNow, line)
            XCTAssertTrue(r.title.hasSuffix("from"), line)
        }
    }

    /// "half an" only before "hour" (S5): "half a day from now" is no span, nor is "a day" after "half".
    func testHalfOnlyBeforeAnHour() {
        let p = parser(Fixed.date(2026, 10, 21, 9, 0))
        for line in ["Call mom half a day from now", "Call mom half a week from now", "Call mom half an day from now"] {
            let r = p.parse(line)
            XCTAssertNil(r.dueDate, line)
            XCTAssertEqual(r.title, line, line)
        }
        XCTAssertEqual(p.parse("Call mom half an hour from now").dueDate, Fixed.date(2026, 10, 21, 9, 30))
    }

    /// Not after "in" or "every" (S2, S2b): the count is theirs, read as 0.9.21 reads it.
    func testNotAfterInOrEvery() {
        let p = parser(Fixed.date(2026, 10, 21, 9, 0))
        let every = p.parse("Water plants every two weeks from now")
        XCTAssertEqual(every.recurrence?.frequency, .weekly)
        XCTAssertEqual(every.recurrence?.interval, 2)
        XCTAssertEqual(every.title, "Water plants from now")
        let inTwo = p.parse("Call mom in two weeks from now")
        assertDate(inTwo.dueDate, 2026, 11, 4)
        XCTAssertEqual(inTwo.title, "Call mom from now")
    }
}
