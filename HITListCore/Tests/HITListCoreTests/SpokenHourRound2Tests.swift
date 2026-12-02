import XCTest
@testable import HITListCore

/// Brief 185, second round: the supervisor's rulings on the review (`round-38/185/ROUND-2.md` in the notes folder). Each
/// test is one item of that list.
final class SpokenHourRound2Tests: XCTestCase {
    static let moments = [(7, 0), (13, 0), (18, 30), (23, 50)].map { Fixed.date(2026, 10, 21, $0.0, $0.1) }

    func parser(_ now: Date = Fixed.now) -> QuickAddParser {
        QuickAddParser(now: now, calendar: Fixed.calendar, knownProjects: ["Work"], knownLabels: ["errand"])
    }

    /// The words read as the digits in their place, at four times of day.
    func assertReadsAsDigits(_ pairs: [(String, String)], file: StaticString = #filePath, line: UInt = #line) {
        for now in Self.moments {
            let p = parser(now)
            for (said, typed) in pairs {
                let s = p.parse(said), t = p.parse(typed)
                let context = "\(said) | \(typed) | \(now)"
                XCTAssertEqual(s.dueDate, t.dueDate, context, file: file, line: line)
                XCTAssertEqual(s.hasDueTime, t.hasDueTime, context, file: file, line: line)
                XCTAssertEqual(s.title, t.title, context, file: file, line: line)
                XCTAssertEqual(s.recurrence, t.recurrence, context, file: file, line: line)
                XCTAssertEqual(s.priority, t.priority, context, file: file, line: line)
                XCTAssertEqual(s.reminderOffsetMinutes, t.reminderOffsetMinutes, context, file: file, line: line)
                XCTAssertEqual(s.reminderFromNow, t.reminderFromNow, context, file: file, line: line)
                XCTAssertEqual(s.reminderDate, t.reminderDate, context, file: file, line: line)
                XCTAssertEqual(s.tokens.map(\.kind), t.tokens.map(\.kind), context, file: file, line: line)
            }
        }
    }

    /// No time, no reminder: the words stay words.
    func assertNoTime(_ lines: [String], file: StaticString = #filePath, line: UInt = #line) {
        for text in lines {
            let r = parser().parse(text)
            XCTAssertFalse(r.hasDueTime, text, file: file, line: line)
            XCTAssertFalse(r.tokens.contains { $0.kind == .time || $0.kind == .reminder }, text, file: file, line: line)
        }
    }

    // MARK: 1 (A1) A time said in words before the task

    func testATimeBeforeTheTaskReadsAsItsDigits() {
        assertReadsAsDigits([
            ("Tomorrow at four call the dentist", "Tomorrow at 4 call the dentist"),
            ("tomorrow at four call the dentist", "tomorrow at 4 call the dentist"),
            ("On Friday at nine pay rent", "On Friday at 9 pay rent"),
            ("Tonight at eleven take the pills", "Tonight at 11 take the pills"),
            ("At four call the dentist", "At 4 call the dentist"),
            ("at four thirty pick up the kids", "at 4:30 pick up the kids"),
            ("Call mom. Tomorrow at half past four bring the cake", "Call mom. Tomorrow at 4:30 bring the cake"),
            ("Every day at one take vitamins", "Every day at 1 take vitamins"),
            ("Next monday at ten review the budget", "Next monday at 10 review the budget"),
        ])
        // George's sentence in the other order, as the ring sends it.
        let r = parser().parse(SpokenTask.text(from: "Task, tomorrow at four call the dentist.") ?? "")
        XCTAssertEqual(r.title, "call the dentist")
        assertDate(r.dueDate, 2026, 10, 22, 16, 0)
    }

    func testATimeBeforeTheTaskStillKeepsNamesAndSayings() {
        assertNoTime(["Tomorrow at one point call Sam", "At one time I knew this", "Tomorrow at two three bedroom apartments",
                      "Tomorrow at four Seasons brunch", "tomorrow at four seasons brunch", "At one go do the dishes",
                      "Friday at five guys with Sam", "Tomorrow at two of them", "At four or five call",
                      "Tomorrow at two 3 bedroom flats", "At one remove", "At eleven plus exams", "At twelve step meeting",
                      "At seven seventy", "At one am I right", "Tomorrow at two Rivers Casino trip"])
        // In the middle of a sentence the rule is as before.
        assertNoTime(["Call mom at four people"])
    }

    // MARK: 2 (A2) o'clock and am/pm after a determiner or possessive

    func testOclockAndMeridiemAfterADeterminerStayWords() {
        assertNoTime(["move my four o'clock to tomorrow", "move the two o'clock to friday", "Prep for the two o'clock with Sam",
                      "ask about the four o'clock", "Push back my one o'clock", "take the five o'clock to boston",
                      "Call back the one PM candidate", "cover the one AM shift", "catch the half past four"])
        let moved = parser().parse("move my four o'clock to tomorrow")
        XCTAssertTrue(moved.title.contains("four o'clock"), moved.title)
        assertDate(moved.dueDate, 2026, 10, 22)
        // Without a determiner, as before.
        XCTAssertTrue(parser().parse("Call mom four o'clock tomorrow").hasDueTime)
        XCTAssertTrue(parser().parse("Call mom four pm").hasDueTime)
    }

    // MARK: 3 (B1) A switched-off neighbour still follows

    func testASwitchedOffNeighbourStillCountsAsWhatFollows() throws {
        for (text, neighbour) in [("Call mom at four #Work", "#Work"), ("Call mom at four p1", "p1"),
                                  ("Call mom at four @errand", "@errand"), ("Call mom at four priority one", "priority one")] {
            let p = parser()
            let token = try XCTUnwrap(p.parse(text).tokens.first { $0.text == neighbour }, text)
            let off = try XCTUnwrap(QuickAddDisabledPhrase(token, in: text))
            let r = p.parse(text, switchedOff: [off])
            XCTAssertTrue(r.hasDueTime, text)
            assertDate(r.dueDate, 2026, 10, 21, 16, 0)
            XCTAssertEqual(r.title, "Call mom " + neighbour, text)
        }
    }

    // MARK: 4 (B2, C1) Counts, scores and prices

    func testCountsScoresAndPricesStayWords() {
        assertNoTime(["look at two and three bedroom apartments", "kids eat free at twelve and under", "ended at two and a half",
                      "kids at two and four", "came at two and 3", "count up at two and up", "Look at three at a time",
                      "Tied at two with Boston", "leading at five with two to play", "trailing at one", "sell at ten for a profit",
                      "look at two before buying", "Game tied at two", "Look at one", "priced at four", "capped at ten",
                      "sold at eleven", "looking at two", "looked at three", "do it at one and over",
                      "start at two at once"])
        // The joining words still join a real time.
        for line in ["Call mom at four and dad", "Meet at four at the cafe", "Call mom at four and then the bank",
                     "Lunch at one with Sam", "Dinner at seven for four"] {
            XCTAssertTrue(parser().parse(line).hasDueTime, line)
        }
    }

    // MARK: 5 (B3) am or pm in the middle of a sentence

    func testMeridiemInTheMiddleOfASentenceObeysWhatFollows() {
        assertNoTime(["Talk to two PM candidates", "Interview one PM candidate today"])
        for line in ["Four pm call mom", "Tomorrow four pm call the dentist", "Call mom four pm", "Call mom four pm, then dinner",
                     "Call mom four pm tomorrow", "team call four pm sharp"] {
            XCTAssertTrue(parser().parse(line).hasDueTime, line)
        }
    }

    // MARK: 6 (B4, B5) Contractions and the shop with a hyphen

    func testContractionsAndTheShopWithAHyphen() {
        assertNoTime(["I'm at one with this", "I\u{2019}m at one with this", "he's at one with nature", "we're at one with it",
                      "they\u{2019}re at one with the plan", "stop at seven-eleven for milk", "Grab snacks at seven-eleven"])
        XCTAssertTrue(parser().parse("Lunch at one with Sam").hasDueTime)
    }

    // MARK: 7 (B6) Oven temperatures

    func testAnOvenTemperatureIsNoTime() {
        assertNoTime(["Bake the cookies at three fifty for twelve minutes", "Roast the chicken at four twenty five for an hour",
                      "Preheat the oven at four fifty", "Broil at five hundred"])
        // Round 3: a temperature after a cooking verb only; these are times ("SpokenHourRound3Tests").
        for line in ["bake at four", "Put it in the oven at three fifty", "start selling at nine"] {
            XCTAssertTrue(parser().parse(line).hasDueTime, line)
        }
        // A time on a cooking day is still a time when it is an hour alone or follows its day.
        XCTAssertTrue(parser().parse("Pick up the cake at four thirty").hasDueTime)
        XCTAssertTrue(parser().parse("Bake the cookies tomorrow at four").hasDueTime)
    }

    // MARK: 8 (C3) Symbols, "sharp", "or so", "if"

    func testSymbolsSharpOrSoAndIfMayFollow() {
        assertReadsAsDigits([
            ("🎂 Call mom at four thirty 🎉", "🎂 Call mom at 4:30 🎉"), ("Call mom at four ❤️ tomorrow", "Call mom at 4 ❤️ tomorrow"),
            ("Call mom at four & dad", "Call mom at 4 & dad"), ("Call mom at four (dentist)", "Call mom at 4 (dentist)"),
            ("Call mom at four \u{2026}", "Call mom at 4 \u{2026}"), ("Call mom at four sharp", "Call mom at 4 sharp"),
            ("Call mom at four sharp, then dinner", "Call mom at 4 sharp, then dinner"), ("Call mom at four or so", "Call mom at 4 or so"),
            ("Call mom at four if possible", "Call mom at 4 if possible"),
        ])
        assertNoTime(["Buy at four sharp knives", "Pack four sharp knives", "Call mom at four or five people"])
    }

    // MARK: 9 (C4) The "!" list agrees with the field

    func testTheBangListAgreesWithTheField() {
        let text = "Call mom !Four pm tomorrow"
        XCTAssertFalse(parser().parse(text, mode: .live).tokens.contains { $0.kind == .reminder || $0.kind == .time })
        let word = ReminderSuggestions.bangWord(in: text, cursor: 11)
        XCTAssertEqual(word?.range, NSRange(location: 9, length: 5), "the \"!\" word alone, as the field leaves it plain")
        XCTAssertNil(word?.typed)
        let lower = "Call mom !four pm tomorrow"
        XCTAssertEqual(ReminderSuggestions.bangWord(in: lower, cursor: 11)?.range, NSRange(location: 9, length: 8))
        XCTAssertTrue(parser().parse(lower, mode: .live).tokens.contains { $0.kind == .reminder })
    }

    // MARK: 10 (C7) All capitals

    func testAllCapitalsIsReadAsLowerCase() {
        let r = parser().parse("CALL MOM AT FOUR")
        XCTAssertEqual(r.title, "CALL MOM")
        assertDate(r.dueDate, 2026, 10, 21, 16, 0)
        assertNoTime(["DINNER AT FIVE GUYS", "LOOK AT TWO"])
        // One lower-case letter and capitals mean names again.
        assertNoTime(["Pay rent at Four"])
    }

    // MARK: 11 (Lens 8) The two rules nothing held

    func testAColonEndsASentence() {
        let r = parser().parse("Note: Four pm call mom")
        XCTAssertTrue(r.hasDueTime)
        assertDate(r.dueDate, 2026, 10, 21, 16, 0)
        assertNoTime(["Note, Four pm call mom"])
    }

    func testOClockSpacedAsTwoWords() {
        let r = parser().parse("Call mom at five o clock")
        XCTAssertEqual(r.title, "Call mom")
        assertDate(r.dueDate, 2026, 10, 21, 17, 0)
    }

    func testOIsReadAsOh() {
        assertReadsAsDigits([("Call mom at four o five", "Call mom at 4:05"), ("Call mom at nine o nine", "Call mom at 9:09")])
    }

    // MARK: The addition: a count in words before its unit

    func testACountInWordsBeforeItsUnitReadsAsItsDigits() {
        assertReadsAsDigits([
            ("Water plants every two weeks", "Water plants every 2 weeks"), ("Water plants every three days", "Water plants every 3 days"),
            ("Change filter every six months", "Change filter every 6 months"), ("Pay every twelve months", "Pay every 12 months"),
            ("Vacuum every two weeks on tue and thu", "Vacuum every 2 weeks on tue and thu"),
            ("Rent every three months on the 5th", "Rent every 3 months on the 5th"),
            ("Water every fifteen days", "Water every 15 days"), ("Check every ninety days", "Check every 90 days"),
            ("Call back in fifteen minutes", "Call back in 15 minutes"), ("Call back in two hours", "Call back in 2 hours"),
            ("Call back in ninety minutes", "Call back in 90 minutes"), ("Call back in forty five minutes", "Call back in 45 minutes"),
            ("Call back in forty-five minutes", "Call back in 45 minutes"), ("Call back in twenty minutes", "Call back in 20 minutes"),
            ("Renew in sixty days", "Renew in 60 days"), ("Call back !In thirty minutes", "Call back !In 30 minutes"),
            ("Call mom tomorrow at 4 remind me thirty minutes before", "Call mom tomorrow at 4 remind me 30 minutes before"),
            ("Call mom tomorrow at 4 !thirty minutes before", "Call mom tomorrow at 4 !30 minutes before"),
            ("Call mom tomorrow at 4, reminder fifteen minutes before", "Call mom tomorrow at 4, reminder 15 minutes before"),
            ("Call mom tomorrow at 4 remind me sixty minutes before", "Call mom tomorrow at 4 remind me 60 minutes before"),
            ("Tea, remind me in fifteen minutes", "Tea, remind me in 15 minutes"),
            // A phrase with a count in words after an hour in words is what follows it.
            ("Water plants at nine every two weeks", "Water plants at 9 every 2 weeks"),
            ("Call mom at four remind me thirty minutes before", "Call mom at 4 remind me 30 minutes before"),
        ])
        // The unit at once, nowhere else: counts that are not before a unit stay words.
        assertNoTime(["Buy fifteen apples", "Read thirty pages in two sittings", "Every fifteen seconds stretch"])
        XCTAssertEqual(parser().parse("Buy fifteen apples every week").recurrence?.interval, 1)
        XCTAssertEqual(ReminderPhrase(token: "remind me thirty minutes before"), .beforeDue(minutes: 30))
    }
}
