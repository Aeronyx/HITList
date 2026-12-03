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
        // Digits from 2nd, each suffix, up to the longest interval a repeat holds: before week, month and year (before
        // "day", digits are Todoist's day of the month: `testDigitsBeforeDayAreTodoistsDayOfTheMonth`).
        for word in ["2nd", "3rd", "4th", "11th", "15th", "21st", "22nd", "100th", "999th"] {
            for unit in ["week", "month", "year"] {
                XCTAssertEqual(p.parse("Water plants every \(word) \(unit)").recurrence?.interval, Int(word.dropLast(2)),
                               "\(word) \(unit)")
            }
        }
        XCTAssertEqual(QuickAddParser.ordinalDayCount("third"), 3)
        XCTAssertNil(QuickAddParser.ordinalDayCount("3rd"))
        XCTAssertEqual(QuickAddParser.ordinalCount("1000th"), nil)
        for word in ["first", "1st", "last", "0th", "thirteenth", "twentieth", "twenty-first", "3", "third,", "+3rd", "3rdx"] {
            XCTAssertNil(QuickAddParser.ordinalCount(word), word)
        }
    }

    /// Every form the brief names, at every moment: the same reading as its digits ("every 3 days"), the title and the one
    /// token over the whole phrase.
    func testEachOrdinalFormReadsAsItsDigits() {
        let forms: [(said: String, digits: String)] = [
            ("every third day", "every 3 days"), ("every second day", "every 2 days"), ("every second week", "every 2 weeks"),
            ("every fourth month", "every 4 months"), ("every 2nd year", "every 2 years"), ("every sixth day", "every 6 days"),
            ("every twelfth day", "every 12 days"), ("every twelfth month", "every 12 months"), ("every 3rd week", "every 3 weeks"),
            ("every 4th month", "every 4 months"),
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

    /// The supervisor's ruling on brief 215: an ordinal in digits before "day" is Todoist's absolute date (its help gives
    /// "every 15th day" as the 15th of each month) and reads as 0.9.22 read it; in words it is the count said aloud. Both
    /// sides, at every moment.
    func testDigitsBeforeDayAreTodoistsDayOfTheMonth() {
        for now in Self.moments {
            let p = Self.parser(now)
            let said = p.parse("Water plants every third day")
            XCTAssertEqual(said.recurrence?.frequency, .daily, "\(now)")
            XCTAssertEqual(said.recurrence?.interval, 3, "\(now)")
            XCTAssertEqual(said.dueDate, Self.day(0, from: now), "\(now)")
            for (digits, day) in [("3rd", 3), ("15th", 15), ("2nd", 2), ("20th", 20), ("31st", 31)] {
                let r = p.parse("Water plants every \(digits) day")
                XCTAssertEqual(r.recurrence?.frequency, .monthly, "\(digits) at \(now)")
                XCTAssertEqual(r.recurrence?.interval, 1, digits)
                XCTAssertEqual(r.recurrence?.place, .day(day), digits)
                XCTAssertEqual(r.title, "Water plants", digits)
                XCTAssertEqual(r.tokens.map(\.text), ["every \(digits) day"], digits)
                if day < 29 {
                    XCTAssertEqual(Self.calendar.component(.day, from: r.dueDate ?? .distantPast), day, "\(digits) at \(now)")
                }
            }
            // Past the 31st, as 0.9.22: no day of a month, so words ("every 32nd day", "every 100th day").
            for line in ["Water plants every 32nd day", "Water plants every 100th day"] {
                let r = p.parse(line)
                XCTAssertNil(r.recurrence, line)
                XCTAssertNil(r.dueDate, line)
                XCTAssertEqual(r.title, line, line)
            }
        }
    }

    /// The review of brief 215 (A1): after an ordinal and its unit, "of" or "in" names a place ("the second week of the
    /// month"), not a count: the words stay words, in the plain grammar, the head of a placed repeat and the weekday list.
    /// "every third day of the month" keeps its 3rd, and a plain number keeps its count ("every 2 weeks in December").
    func testAnOrdinalBeforeOfOrInIsAPlace() {
        XCTAssertEqual(QuickAddParser.ordinalPlaceAfterIn, ["each", "every"])
        XCTAssertEqual(QuickAddParser.ordinalPlaceAfterInThe, ["month", "year"])
        for now in Self.moments {
            let p = Self.parser(now)
            for text in ["Book club every second week of the month", "Order tree every second week of December",
                         "Renew passport every second year in March", "Estimated taxes every third month of the year",
                         "Walk every third day of the week", "Walk every third day in the month",
                         "Sing every twelfth day of Christmas", "Inventory every third week of the month",
                         "Pay sitter every second week of each month", "Check every 3rd week of the month",
                         "Renew every 2nd year in June", "Review every fourth month of the year",
                         "Gym every second week of the month on Monday", "Plan every second week in each month",
                         "Plan every third month in the year",
                         // "starting in" after the unit (the second review): master leaves the words.
                         "Change filter every second month starting in March", "Plan every 2nd week starting in January"] {
                let r = p.parse(text)
                XCTAssertFalse(r.recurrence.map { $0.interval > 1 } ?? false, "\(text) at \(now)")
                XCTAssertFalse(r.tokens.contains { $0.kind == .recurrence }, text)
            }
            XCTAssertEqual(p.parse("Pay rent every third day of the month").recurrence?.place, .day(3))
            XCTAssertEqual(p.parse("Visit every 2 weeks in December").recurrence?.interval, 2)
            // An ordinal with a mark after it is no count: "every third, day" and "every second, week" read as 0.9.22 read
            // them (the 3rd of every month; words), and digits read through the mark as before ("every 3, days").
            XCTAssertEqual(p.parse("Water every third, day").recurrence?.place, .day(3))
            XCTAssertNil(p.parse("Water every second, week").recurrence)
            XCTAssertEqual(p.parse("Water every 3, days").recurrence?.interval, 3)
            XCTAssertEqual(p.parse("Gym every second week on Monday").recurrence?.interval, 2)
        }
    }

    /// The second review (B1): "in" before a time of day is no place. The ordinal reads as its digits do, at every moment
    /// ("every third day in the morning" as "every 3 days in the morning"); and a mark on the unit ends the phrase, so
    /// nothing after it refuses the count ("every third day, in March").
    func testAnOrdinalBeforeATimeOfDayReadsAsItsDigits() {
        for now in Self.moments {
            let p = Self.parser(now)
            for (said, typed) in [("Water plants every third day in the morning", "Water plants every 3 days in the morning"),
                                  ("Take meds every second day in the evening", "Take meds every 2 days in the evening"),
                                  ("Gym every third day in the afternoon at 4", "Gym every 3 days in the afternoon at 4"),
                                  ("Call every second week in the evening", "Call every 2 weeks in the evening"),
                                  ("Plan every second month in the summer", "Plan every 2 months in the summer"),
                                  ("Water every third day, in March", "Water every 3 days, in March"),
                                  ("Water every second week, of course", "Water every 2 weeks, of course")] {
                let s = p.parse(said), t = p.parse(typed)
                XCTAssertEqual(s.recurrence, t.recurrence, "\(said) at \(now)")
                XCTAssertNotNil(s.recurrence, said)
                XCTAssertEqual(s.dueDate, t.dueDate, "\(said) at \(now)")
                XCTAssertEqual(s.hasDueTime, t.hasDueTime, said)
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
