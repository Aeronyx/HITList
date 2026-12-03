import XCTest
@testable import HITListCore

/// Brief 215, item 2: a span from a day ("a week from Friday", "21 days from today", "3 days from tomorrow") is that day
/// plus the span, the whole phrase one token. 0.9.22 read the day alone ("a week from Friday" was this Friday, "21 days
/// from today" today) and left the span's words in the title. The moments, calendar and helpers are `ThreePhrasesTests`'.
final class SpanFromDayTests: XCTestCase {
    typealias T = ThreePhrasesTests

    func testAWeekFromFridayIsTheFridayAfterTheComingOne() {
        for now in T.moments {
            let r = T.parser(now).parse("Call Sam a week from Friday")
            XCTAssertEqual(r.title, "Call Sam", "\(now)")
            let friday = T.coming(6, after: now)
            XCTAssertEqual(r.dueDate, T.calendar.date(byAdding: .day, value: 7, to: friday), "\(now)")
            XCTAssertFalse(r.hasDueTime)
            XCTAssertEqual(r.tokens.map(\.text), ["a week from Friday"])
        }
    }

    func testTwentyOneDaysFromTodayIsTodayPlusTwentyOne() {
        for now in T.moments {
            let r = T.parser(now).parse("Renew pass 21 days from today")
            XCTAssertEqual(r.title, "Renew pass", "\(now)")
            XCTAssertEqual(r.dueDate, T.day(21, from: now), "\(now)")
            XCTAssertFalse(r.hasDueTime)
            XCTAssertEqual(r.tokens.map(\.text), ["21 days from today"])
        }
    }

    // MARK: Item 2: each form, at each moment

    /// Each form, the day it is counted from ("today", "tomorrow", or a weekday's short name, as `coming` reads it) and
    /// the span added to it.
    static let forms: [(words: String, from: String, unit: Calendar.Component, count: Int)] = [
        ("a week from Friday", "fri", .day, 7), ("two weeks from Monday", "mon", .day, 14),
        ("3 days from tomorrow", "tomorrow", .day, 3), ("21 days from today", "today", .day, 21),
        ("a month from today", "today", .month, 1), ("3 days from now", "today", .day, 3),
        ("2 weeks from now", "today", .day, 14), ("one week from Sunday", "sun", .day, 7),
        ("1 week from sat", "sat", .day, 7), ("twelve days from Wednesday", "wed", .day, 12),
        ("fifteen days from tomorrow", "tomorrow", .day, 15), ("forty five days from Thursday", "thu", .day, 45),
        ("forty-five days from today", "today", .day, 45), ("ninety days from tomorrow", "tomorrow", .day, 90),
        ("2 months from Tuesday", "tue", .month, 2), ("a day from tomorrow", "tomorrow", .day, 1),
        ("an week from Friday", "fri", .day, 7), ("6 weeks from today", "today", .day, 42),
        ("1 month from tomorrow", "tomorrow", .month, 1),
    ]

    static func expected(_ form: (words: String, from: String, unit: Calendar.Component, count: Int), at now: Date) -> Date {
        let weekdays = ["sun": 1, "mon": 2, "tue": 3, "wed": 4, "thu": 5, "fri": 6, "sat": 7]
        let base: Date
        switch form.from {
        case "today": base = T.day(0, from: now)
        case "tomorrow": base = T.day(1, from: now)
        default: base = T.coming(weekdays[form.from]!, after: now)
        }
        return T.calendar.date(byAdding: form.unit, value: form.count, to: base)!
    }

    func testEachFormIsItsDayPlusItsSpan() {
        for now in T.moments {
            let p = T.parser(now)
            for form in Self.forms {
                for sentence in ["Call Sam {}", "{} call Sam", "Call Sam {} p2 #Work", "Call Sam {}, then lunch",
                                 "Remind me {} to call Sam"] {
                    let text = sentence.replacingOccurrences(of: "{}", with: form.words)
                    let r = p.parse(text)
                    XCTAssertEqual(r.dueDate, Self.expected(form, at: now), "\(text) at \(now)")
                    XCTAssertFalse(r.hasDueTime, text)
                    XCTAssertTrue(["Call Sam", "call Sam", "Call Sam then lunch"].contains(r.title), "\(text): \(r.title)")
                    XCTAssertTrue(r.tokens.contains { $0.kind == .date && $0.text.contains(form.words) }, text)
                }
            }
        }
    }

    /// A time after it attaches, as after any day: "a week from Friday at 3pm", "… at four".
    func testATimeAfterItAttaches() {
        for now in T.moments {
            let p = T.parser(now)
            let friday = T.calendar.date(byAdding: .day, value: 7, to: T.coming(6, after: now))!
            for (text, hour, minute) in [("Call Sam a week from Friday at 3pm", 15, 0), ("Call Sam a week from Friday at four", 16, 0),
                                         ("Call Sam a week from Friday 9:30", 9, 30), ("A week from Friday at 10am call Sam", 10, 0)] {
                let r = p.parse(text)
                XCTAssertEqual(r.dueDate, T.calendar.date(bySettingHour: hour, minute: minute, second: 0, of: friday), "\(text) at \(now)")
                XCTAssertTrue(r.hasDueTime, text)
                XCTAssertEqual(r.title.lowercased(), "call sam", text)
            }
            let renew = p.parse("Renew pass 21 days from today at 9am")
            XCTAssertEqual(renew.dueDate, T.calendar.date(bySettingHour: 9, minute: 0, second: 0, of: T.day(21, from: now)))
        }
    }

    /// What is no span from a day keeps 0.9.22's reading, word for word: another word after "from", years, hours, a mark
    /// inside, a number word that is the end of a longer one, a capital in the middle of a sentence, "in" or "every" before.
    func testWhatStaysAsItWas() {
        let p = T.parser(T.date(2026, 12, 4, 13, 0))
        let same: [(text: String, title: String, due: Date?)] = [
            ("Follow up a week from the meeting", "Follow up a week from the meeting", nil),
            ("Call Sam a week from next Friday", "Call Sam a week from", T.date(2026, 12, 11)),
            ("Call Sam a week from this Friday", "Call Sam a week from", T.date(2026, 12, 4)),
            ("Call Sam a year from Friday", "Call Sam a year from", T.date(2026, 12, 11)),
            ("Call Sam two hours from Friday", "Call Sam two hours from", T.date(2026, 12, 11)),
            ("Call Sam a week, from Friday", "Call Sam a week, from", T.date(2026, 12, 11)),
            ("Call Sam twenty one days from Friday", "Call Sam twenty one days from", T.date(2026, 12, 11)),
            ("Call Sam Two Weeks From Friday", "Call Sam Two Weeks From", T.date(2026, 12, 11)),
            ("Call Sam a week from Friday's game", "Call Sam a week from Friday's game", nil),
            ("Call Sam a week from tom", "Call Sam a week from", T.date(2026, 12, 5)),
            ("Call Sam a week from tonight", "Call Sam a week from", T.date(2026, 12, 4)),
            ("Two weeks from Boston", "Two weeks from Boston", nil),
        ]
        for line in same {
            let r = p.parse(line.text)
            XCTAssertEqual(r.title, line.title, line.text)
            XCTAssertEqual(r.dueDate, line.due, line.text)
        }
        // "in" and "every" keep their count: "in a week from Friday" reads as 0.9.22 read it, Friday the later day.
        let inAWeek = p.parse("Call Sam in a week from Friday")
        XCTAssertEqual(inAWeek.title, "Call Sam in a week from")
        XCTAssertEqual(inAWeek.dueDate, T.date(2026, 12, 11))
        let every = p.parse("Gym every 2 weeks from Monday")
        XCTAssertEqual(every.recurrence?.interval, 2)
        XCTAssertEqual(every.title, "Gym from")
    }

    /// Item 3: the whole phrase is one box. A tap on it gives every word back, and while it is typed it never lights half.
    func testOneBoxAndATapGivesTheWordsBack() throws {
        let p = T.parser(T.moments[0])
        for text in ["Call Sam a week from Friday", "Renew pass 21 days from today", "Call mom two weeks from Monday",
                     "Call mom 3 days from tomorrow", "Water plants every third day", "Gym every second week on tue and thu"] {
            let r = p.parse(text, mode: .live)
            let live = r.tokens.filter { !$0.isSuperseded }
            XCTAssertEqual(live.count, 1, text)
            let token = try XCTUnwrap(live.first)
            let off = p.parse(text, switchedOff: [try XCTUnwrap(QuickAddDisabledPhrase(token, in: text))], mode: .live)
            XCTAssertEqual(off.title, text, text)
            XCTAssertNil(off.dueDate, text)
            XCTAssertNil(off.recurrence, text)
        }
        // Typed a letter at a time: nothing lit until "Fri" is a day, then the whole phrase, never the span alone.
        let text = "Call Sam a week from Friday"
        for n in 1...text.count {
            let prefix = String(text.prefix(n))
            let lit = p.parse(prefix, mode: .live).tokens.filter { !$0.isSuperseded }.map(\.text)
            XCTAssertTrue(lit.isEmpty || lit == ["a week from Friday"] || lit == ["a week from Fri"], "\(prefix): \(lit)")
        }
    }

    /// Item 4: said to the ring or to Siri as typed. `SpokenTask` gives the sentence its capital and drops its last mark.
    func testSaidAsTyped() throws {
        for now in T.moments {
            let p = T.parser(now)
            for (said, typed) in [("Task, call Sam a week from Friday.", "Call Sam a week from Friday"),
                                  ("Task: renew pass 21 days from today.", "Renew pass 21 days from today"),
                                  ("Hit list, water plants every third day.", "Water plants every 3 days"),
                                  ("Task, a week from Friday call Sam.", "A week from Friday call Sam"),
                                  ("Task, two weeks from Monday dentist", "2 weeks from Monday dentist")] {
                let text = try XCTUnwrap(SpokenTask.text(from: said))
                let a = p.parse(text), b = p.parse(typed)
                XCTAssertEqual(a.dueDate, b.dueDate, "\(said) at \(now)")
                XCTAssertEqual(a.recurrence, b.recurrence, said)
                XCTAssertEqual(a.title, b.title, said)
                XCTAssertTrue(a.dueDate != nil, said)
            }
            let siri = p.parse(try XCTUnwrap(SpokenTask.text(fromSiri: "Tars, call Sam a week from Friday")))
            XCTAssertEqual(siri.title, "Call Sam")
            XCTAssertEqual(p.capitalizingTitle(in: "A week from Friday call Sam"), "A week from Friday Call Sam")
        }
    }

    func testTheListsNameEveryMember() {
        XCTAssertEqual(QuickAddParser.spanFromDayUnits, ["day", "days", "week", "weeks", "month", "months"])
        XCTAssertEqual(QuickAddParser.spanFromDayEnds, ["today", "tomorrow", "now"])
        let p = T.parser(T.moments[0])
        for unit in QuickAddParser.spanFromDayUnits {
            for end in QuickAddParser.spanFromDayEnds.union(DateExpressionParser.weekdayNames.keys) {
                let r = p.parse("Call Sam 2 \(unit) from \(end)")
                XCTAssertEqual(r.title, "Call Sam", "\(unit) \(end)")
                XCTAssertEqual(r.tokens.map(\.text), ["2 \(unit) from \(end)"])
            }
        }
        for unit in ["d", "wk", "wks", "mo", "year", "years", "hours"] {
            XCTAssertNotEqual(p.parse("Call Sam 2 \(unit) from friday").title, "Call Sam", unit)
        }
    }
}
