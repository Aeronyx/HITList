import XCTest
@testable import HITListCore

/// Brief 215: three readings that 0.9.21 and 0.9.22 had wrong. "Water plants every third day" was the 3rd of every
/// month, "Call Sam a week from Friday" this Friday, "Renew pass 21 days from today" today. At the moments the brief
/// names, in New York: a Friday, a Sunday night, a month's and a year's last day, and on both sides of a clock change.
/// Item 1 (an ordinal before a unit is a count) is here; item 2 (a span from a day) is `SpanFromDayTests`.
final class ThreePhrasesTests: XCTestCase {
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        c.locale = Locale(identifier: "en_US_POSIX")
        return c
    }

    static func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    /// Fri 4 Dec 13:00; Sun 6 Dec 23:50; Thu 31 Dec 18:30; Sun 31 Jan 07:00; Sun 28 Feb 23:50; Sat 31 Oct 2026 23:50 (the
    /// clocks go back that night); Sat 13 Mar 2027 23:50 (they go forward that night); Sun 14 Mar 2027 01:30 (just before).
    static let moments: [Date] = [date(2026, 12, 4, 13, 0), date(2026, 12, 6, 23, 50), date(2026, 12, 31, 18, 30),
                                  date(2027, 1, 31, 7, 0), date(2027, 2, 28, 23, 50), date(2026, 10, 31, 23, 50),
                                  date(2027, 3, 13, 23, 50), date(2027, 3, 14, 1, 30)]

    static func parser(_ now: Date) -> QuickAddParser {
        QuickAddParser(now: now, calendar: calendar, knownProjects: ["Work"], knownLabels: ["errand"])
    }

    /// The day `days` after the start of `now`'s day, counted on the calendar (never by seconds: a clock change).
    static func day(_ days: Int, from now: Date) -> Date {
        calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: now))!
    }

    /// The coming day with that weekday (1 = Sunday), never today: as the weekday's name alone is read.
    static func coming(_ weekday: Int, after now: Date) -> Date {
        var d = day(1, from: now)
        while calendar.component(.weekday, from: d) != weekday { d = calendar.date(byAdding: .day, value: 1, to: d)! }
        return d
    }

    // MARK: The brief's table

    func testEveryThirdDayIsEveryThreeDays() {
        for now in Self.moments {
            let r = Self.parser(now).parse("Water plants every third day")
            XCTAssertEqual(r.title, "Water plants", "\(now)")
            XCTAssertEqual(r.recurrence?.frequency, .daily, "\(now)")
            XCTAssertEqual(r.recurrence?.interval, 3, "\(now)")
            XCTAssertNil(r.recurrence?.place, "\(now)")
            XCTAssertEqual(r.dueDate, Self.day(0, from: now), "\(now)")
            XCTAssertFalse(r.hasDueTime)
            XCTAssertEqual(r.tokens.map(\.text), ["every third day"])
        }
    }

    // MARK: Item 1: an ordinal before a unit is a count

    func testTheOrdinalListsNameEveryMember() {
        XCTAssertEqual(QuickAddParser.ordinalCountWords, ["second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6,
                                                          "seventh": 7, "eighth": 8, "ninth": 9, "tenth": 10, "eleventh": 11,
                                                          "twelfth": 12])
        XCTAssertEqual(QuickAddParser.ordinalCountUnits, ["day", "week", "month", "year"])
        let p = Self.parser(Self.moments[0])
        for (word, n) in QuickAddParser.ordinalCountWords {
            for unit in QuickAddParser.ordinalCountUnits {
                let r = p.parse("Water plants every \(word) \(unit)")
                XCTAssertEqual(r.recurrence?.interval, n, "\(word) \(unit)")
                XCTAssertEqual(r.title, "Water plants", "\(word) \(unit)")
            }
        }
        // Digits from 2nd, each suffix, up to the longest interval a repeat holds.
        for word in ["2nd", "3rd", "4th", "11th", "15th", "21st", "22nd", "100th", "999th"] {
            XCTAssertEqual(p.parse("Water plants every \(word) day").recurrence?.interval, Int(word.dropLast(2)), word)
        }
        XCTAssertEqual(QuickAddParser.ordinalCount("1000th"), nil)
        for word in ["first", "1st", "last", "0th", "thirteenth", "twentieth", "twenty-first", "3", "third,", "+3rd", "3rdx"] {
            XCTAssertNil(QuickAddParser.ordinalCount(word), word)
        }
    }

    /// Every form the brief names, at every moment: the same reading as its digits ("every 3 days"), the title and the one
    /// token over the whole phrase.
    func testEachOrdinalFormReadsAsItsDigits() {
        let forms: [(said: String, digits: String)] = [
            ("every third day", "every 3 days"), ("every 3rd day", "every 3 days"), ("every second week", "every 2 weeks"),
            ("every fourth month", "every 4 months"), ("every 2nd year", "every 2 years"), ("every sixth day", "every 6 days"),
            ("every 15th day", "every 15 days"), ("every twelfth month", "every 12 months"),
            // With a place or days after it, as the digits are read (they read nothing in 0.9.22).
            ("every second month on the 15th", "every 2 months on the 15th"),
            ("every third year on March 3", "every 3 years on March 3"),
            ("every second week on tue and thu", "every 2 weeks on tue and thu"),
            ("every 2nd week on Monday", "every 2 weeks on Monday"),
            // A time after it.
            ("every third day at 9am", "every 3 days at 9am"), ("every second week at 5pm", "every 2 weeks at 5pm"),
        ]
        for now in Self.moments {
            let p = Self.parser(now)
            for form in forms {
                for sentence in ["Water plants {}", "{} water plants", "Water plants {} p2 #Work"] {
                    let said = sentence.replacingOccurrences(of: "{}", with: form.said)
                    let typed = sentence.replacingOccurrences(of: "{}", with: form.digits)
                    let a = p.parse(said), b = p.parse(typed)
                    XCTAssertEqual(a.recurrence, b.recurrence, "\(said) at \(now)")
                    XCTAssertEqual(a.dueDate, b.dueDate, "\(said) at \(now)")
                    XCTAssertEqual(a.hasDueTime, b.hasDueTime, "\(said) at \(now)")
                    XCTAssertEqual(a.priority, b.priority, said)
                    XCTAssertEqual(a.projectName, b.projectName, said)
                    XCTAssertEqual(a.title, b.title, said)
                    XCTAssertNotNil(a.recurrence, said)
                    XCTAssertEqual(a.tokens.map(\.kind), b.tokens.map(\.kind), said)
                }
            }
        }
    }

    /// What stays as it was: an ordinal alone, before a weekday, before "day of the month", "first" and "last", the words
    /// after it that are not a unit, and "every other day".
    func testWhatAnOrdinalStillIs() {
        for now in Self.moments {
            let p = Self.parser(now)
            // "every 3rd" is the 3rd of every month (Todoist's reading); "every third" alone stays words, as in 0.9.22.
            XCTAssertEqual(p.parse("Pay rent every 3rd").recurrence?.place, .day(3))
            XCTAssertNil(p.parse("Pay rent every third").recurrence)
            XCTAssertEqual(p.parse("Pay rent every third").title, "Pay rent every third")
            // Before a weekday: the month's third Friday.
            XCTAssertEqual(p.parse("Book club every third Friday").recurrence?.place, .weekday(6, ordinal: 3))
            XCTAssertEqual(p.parse("Book club every 2nd tuesday").recurrence?.place, .weekday(3, ordinal: 2))
            // Before "day of the month": that day.
            XCTAssertEqual(p.parse("Pay rent every third day of the month").recurrence?.place, .day(3))
            XCTAssertEqual(p.parse("Pay rent every 3rd day of every month").recurrence?.place, .day(3))
            XCTAssertEqual(p.parse("Pay rent every 15th day of each month").recurrence?.place, .day(15))
            // "first", "1st" and "last" name a place.
            XCTAssertEqual(p.parse("Pay rent every first day").recurrence?.place, .day(1))
            XCTAssertEqual(p.parse("Pay rent every 1st day").recurrence?.place, .day(1))
            XCTAssertEqual(p.parse("Pay rent every last day").recurrence?.place, .lastDay)
            XCTAssertNil(p.parse("Plan every first week").recurrence)
            XCTAssertNil(p.parse("Plan every last month").recurrence)
            // "every other day" as before.
            let other = p.parse("Water every other day").recurrence
            XCTAssertEqual(other?.frequency, .daily)
            XCTAssertEqual(other?.interval, 2)
            // Not a unit after it, a plural, an abbreviation: words.
            for line in ["Check every second", "Count every second counts", "Ask every third person", "Water every third days",
                         "Run every 3rd wk", "Run every second w", "Water every twentieth day",
                         "Water every thirteenth week", "Read every second chapter"] {
                let r = p.parse(line)
                XCTAssertNil(r.recurrence, line)
                XCTAssertEqual(r.title, line, line)
            }
            // Not after anything but "every".
            for line in ["Finish the third day of training", "Plan the second week", "Grade the 3rd day"] {
                XCTAssertNil(p.parse(line).recurrence, line)
            }
        }
    }
}
