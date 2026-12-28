import XCTest
@testable import HITListCore

/// The writer of the tools' answers and their dates (brief 222).
final class ClaudeAnswerTests: XCTestCase {
    // MARK: JSON in the order it was put in

    func testFieldsKeepTheirOrderOnOneLine() throws {
        var task: ClaudeAnswer.Fields = ["title": "Buy milk", "due": "2026-12-28"]
        task["priority"] = nil
        task["labels"] = ["errand", "home"]
        task["id"] = "A"
        task["due"] = "2026-12-29"
        let answer: ClaudeAnswer = ["total": 1, "tasks": [.object(task)], "more": false]
        XCTAssertEqual(answer.text, #"{"total":1,"tasks":[{"title":"Buy milk","due":"2026-12-29","labels":["errand","home"],"id":"A"}],"more":false}"#)
        task["labels"] = nil
        XCTAssertEqual(ClaudeAnswer.object(task).text, #"{"title":"Buy milk","due":"2026-12-29","id":"A"}"#)
        XCTAssertEqual(answer["tasks"], [["title": "Buy milk", "due": "2026-12-29", "labels": ["errand", "home"], "id": "A"]])
        XCTAssertEqual(ClaudeAnswer.array([]).text, "[]")
        XCTAssertEqual(ClaudeAnswer.object([:]).text, "{}")
    }

    func testAnyTextIsJSONAndReadsBack() throws {
        for text in ["", "a \"quote\" and a \\", "two\nlines\r\n\tand a tab", "Café ☕ 👩‍👩‍👧", "\u{1}\u{1F}\u{7F}\u{2028}", "https://example.com/a?b=c", String(repeating: "é", count: 500)] {
            let written = ClaudeAnswer.object(["title": .string(text)]).text
            XCTAssertFalse(written.contains("\n"), "one line")
            XCTAssertEqual(try JSONValue.decode(Data(written.utf8))["title"]?.stringValue, text)
        }
        XCTAssertEqual(ClaudeAnswer.string("https://example.com/a").text, "\"https://example.com/a\"", "slashes as they are")
    }

    func testTheLongestTextsAreCutToOneLength() {
        XCTAssertEqual(ClaudeAnswer.longest([10, 20, 30], in: 60), .max, "they fit")
        XCTAssertEqual(ClaudeAnswer.longest([10, 200, 300], in: 110), 50)
        XCTAssertEqual(ClaudeAnswer.longest([100, 100], in: 0), 0)
        XCTAssertEqual(ClaudeAnswer.longest([], in: 0), .max)
        for lengths in [[5, 90, 7, 400, 33], [1, 1, 1, 1000], [50, 50, 50]] {
            for room in [0, 20, 100, 149, 150, 500, 2000] {
                let longest = ClaudeAnswer.longest(lengths, in: room)
                XCTAssertLessThanOrEqual(lengths.map { min($0, longest) }.reduce(0, +), max(room, 0), "\(lengths) in \(room)")
            }
        }
    }

    // MARK: Dates

    private func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    func testMomentsAreWrittenToTheMinuteWithTheOffsetOfTheirDay() {
        let newYork = calendar("America/New_York")
        let winter = newYork.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 15, minute: 5, second: 30))!
        XCTAssertEqual(ClaudeDates.moment(winter, calendar: newYork), "2026-12-28T15:05-05:00")
        XCTAssertEqual(ClaudeDates.day(winter, calendar: newYork), "2026-12-28")
        XCTAssertEqual(ClaudeDates.weekday(winter, calendar: newYork), "Monday")
        let summer = newYork.date(from: DateComponents(year: 2026, month: 7, day: 4, hour: 0))!
        XCTAssertEqual(ClaudeDates.moment(summer, calendar: newYork), "2026-07-04T00:00-04:00")
        XCTAssertEqual(ClaudeDates.moment(winter, calendar: calendar("Asia/Kathmandu")), "2026-12-29T01:50+05:45")
        XCTAssertEqual(ClaudeDates.moment(winter, calendar: calendar("UTC")), "2026-12-28T20:05+00:00")
        XCTAssertEqual(ClaudeDates.day(winter, calendar: calendar("Asia/Tokyo")), "2026-12-29", "the day it is there")
    }

    func testAnISOTimeIsReadOnTheClockHereOrByItsOffset() {
        let newYork = calendar("America/New_York"), tokyo = calendar("Asia/Tokyo")
        for (given, here, there) in [("2026-12-28T15:00", "2026-12-28 15:00", "2026-12-28 15:00"),
                                     ("2026-12-28T15:00:00", "2026-12-28 15:00", "2026-12-28 15:00"),
                                     ("2026-12-28t05:30", "2026-12-28 05:30", "2026-12-28 05:30"),
                                     ("2026-12-28T15:00Z", "2026-12-28 10:00", "2026-12-29 00:00"),
                                     ("2026-12-28T15:00:00.000Z", "2026-12-28 10:00", "2026-12-29 00:00"),
                                     ("2026-12-28T15:00-05:00", "2026-12-28 15:00", "2026-12-29 05:00"),
                                     ("2026-12-28T15:00+0100", "2026-12-28 09:00", "2026-12-28 23:00"),
                                     ("2026-12-28T15:00+01", "2026-12-28 09:00", "2026-12-28 23:00"),
                                     ("every week 2026-12-28T09:00,", "every week 2026-12-28 09:00", "every week 2026-12-28 09:00"),
                                     ("2026-12-28", "2026-12-28", "2026-12-28"),
                                     ("tomorrow  3pm", "tomorrow 3pm", "tomorrow 3pm")] {
            XCTAssertEqual(ClaudeDates.quickAddWords(given, calendar: newYork), here, given)
            XCTAssertEqual(ClaudeDates.quickAddWords(given, calendar: tokyo), there, given)
        }
        for given in ["2026-02-30T10:00", "2026-13-01T10:00", "2026-12-28T24:00", "2026-12-28T10:60", "2026-12-28T10:00+25:00"] {
            XCTAssertNil(ClaudeDates.quickAddWords(given, calendar: newYork), given)
        }
    }

    /// What an answer says of a date can be given back.
    func testWhatIsWrittenIsReadBack() {
        for zone in ["America/New_York", "Asia/Kathmandu", "Pacific/Chatham", "UTC", "Pacific/Honolulu"] {
            let calendar = calendar(zone)
            for offset in stride(from: 0, to: 366 * 86_400, by: 1_234_560) {
                let moment = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 0))!.addingTimeInterval(TimeInterval(offset))
                let written = ClaudeDates.moment(moment, calendar: calendar)
                let words = ClaudeDates.quickAddWords(written, calendar: calendar)
                XCTAssertEqual(words, ClaudeDates.day(moment, calendar: calendar) + " " + ClaudeDates.clock(moment, calendar: calendar), "\(zone) \(written)")
                XCTAssertEqual(DateExpressionParser(calendar: calendar, now: moment).parse(words ?? "")?.date, moment, "\(zone) \(written)")
            }
        }
    }

    /// What an answer calls a repeat is what `due` takes for it, whatever the repeat: read back, it is the same.
    func testTheWordsOfARepeatAreReadBackAsIt() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 4, hour: 10)))
        var rules: [RecurrenceRule] = []
        for interval in 1...4 {
            for frequency in [RecurrenceRule.Frequency.daily, .weekly, .monthly, .yearly] { rules.append(RecurrenceRule(frequency: frequency, interval: interval)) }
            for days in [[2], [1, 7], [3, 5], [2, 4, 6], [2, 3, 4, 5, 6], [1, 2, 3, 4, 5, 6, 7]] as [Set<Int>] { rules.append(RecurrenceRule(frequency: .weekly, interval: interval, weekdays: days)) }
            for place in [RecurrenceRule.Place.day(1), .day(31), .lastDay, .weekday(3, ordinal: 2), .weekday(6, ordinal: -1)] { rules.append(RecurrenceRule(frequency: .monthly, interval: interval, place: place)) }
            rules.append(RecurrenceRule(frequency: .yearly, interval: interval, place: .date(month: 2, day: 29)))
        }
        let parser = QuickAddParser(now: now, calendar: calendar, weekStart: 2)
        for rule in rules {
            let words = ClaudeDates.words(of: rule), read = parser.parse("x " + words)
            XCTAssertEqual(read.title, "x", words)
            XCTAssertEqual(read.recurrence.map(ClaudeDates.words), words)
            XCTAssertEqual(read.recurrence?.frequency, rule.frequency, words)
            XCTAssertEqual(read.recurrence?.interval, rule.interval, words)
            XCTAssertEqual(read.recurrence?.weekdays, rule.weekdays, words)
            XCTAssertEqual(read.recurrence?.place, rule.place, words)
        }
    }

    /// The ways there are to say where a repeat starts, in `due` alone: quick add has one word for it.
    func testARepeatStartsOnADayHoweverThatIsSaid() throws {
        let newYork = calendar("America/New_York")
        let now = try XCTUnwrap(newYork.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 16)))
        func read(_ phrase: String) -> (title: String, due: String?, repeats: String?) {
            let words = ClaudeDates.quickAddWords(ClaudeDates.startsAsQuickAddSaysThem(phrase), calendar: newYork) ?? "?"
            let read = QuickAddParser(now: now, calendar: newYork, weekStart: 2).parse("x " + words)
            return (read.title, read.dueDate.map { read.hasDueTime ? ClaudeDates.moment($0, calendar: newYork) : ClaudeDates.day($0, calendar: newYork) }, read.recurrence.map(ClaudeDates.words))
        }
        for words in ["starting", "starting on", "starting from", "from", "From", "beginning", "beginning on", "beginning from", "as of"] {
            for (day, timed) in [("jan 4", true), ("2027-01-04", true), ("4 jan 2027", true), ("2027-01-04T09:00", false)] {
                let phrase = "every monday " + (timed ? "9am " : "") + words + " " + day, found = read(phrase)
                XCTAssertEqual(found.title, "x", phrase)
                XCTAssertEqual(found.due, "2027-01-04T09:00-05:00", phrase)
                XCTAssertEqual(found.repeats, "every mon", phrase)
            }
        }
        XCTAssertEqual(read("every 2 weeks from friday").due, "2027-01-01")
        XCTAssertEqual(read("every month on the 15th, beginning feb 1").due, "2027-02-15", "on the first such day from there")
        for phrase in ["tomorrow 3pm", "every weekday 9am", "every monday starting jan 4"] { XCTAssertEqual(ClaudeDates.startsAsQuickAddSaysThem(phrase), phrase) }
    }

    func testWordsThatTakeAway() {
        XCTAssertEqual(ClaudeDates.taken(from: "tomorrow 3pm"), .init(phrase: "tomorrow 3pm"))
        XCTAssertEqual(ClaudeDates.taken(from: "no time"), .init(phrase: "", time: true))
        XCTAssertEqual(ClaudeDates.taken(from: "No repeat"), .init(phrase: "", repeats: true))
        XCTAssertEqual(ClaudeDates.taken(from: "friday, no time"), .init(phrase: "friday", time: true))
        XCTAssertEqual(ClaudeDates.taken(from: "2026-12-28 with no repeat and no time"), .init(phrase: "2026-12-28", time: true, repeats: true))
        XCTAssertEqual(ClaudeDates.taken(from: "no date"), .init(phrase: "no date"), "that is another matter")
    }
}
