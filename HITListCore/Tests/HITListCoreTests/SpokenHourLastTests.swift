import XCTest
@testable import HITListCore

/// Brief 185, the supervisor's last refinements of its own guards (after the third review): the plural guard only where
/// the time opens the text, and a capitalised word a plural only before another capital; "oven" in the temperature rule;
/// the street guard only on the word after a capitalised next word, and "place" no count's word.
final class SpokenHourLastTests: XCTestCase {
    func read(_ text: String) -> QuickAddResult {
        QuickAddParser(now: Fixed.now, calendar: Fixed.calendar).parse(SpokenTask.text(from: text) ?? text)
    }

    func assertTime(_ lines: [String], file: StaticString = #filePath, line: UInt = #line) {
        for text in lines { XCTAssertTrue(read(text).hasDueTime, text, file: file, line: line) }
    }

    func assertNoTime(_ lines: [String], file: StaticString = #filePath, line: UInt = #line) {
        for text in lines {
            let r = read(text)
            XCTAssertFalse(r.hasDueTime, text, file: file, line: line)
            XCTAssertFalse(r.tokens.contains { $0.kind == .time }, text, file: file, line: line)
        }
    }

    // MARK: 1 The plural guard

    func testAPluralAfterALeadingDayIsNoCount() {
        assertTime(["Task, tomorrow at four drinks with Sam.", "Task, tomorrow at nine kids pick-up.",
                    "Task, on Saturday at ten errands in town.", "Task, every day at nine meds.", "Task, tomorrow at one James lunch.",
                    "Task, tomorrow at four Chris drops off the car.", "tomorrow at two locations check stock"])
        let r = read("Task, tomorrow at four drinks with Sam.")
        XCTAssertEqual(r.title, "drinks with Sam")
        assertDate(r.dueDate, 2026, 10, 22, 16, 0)
        // Units, the count's words and the sayings go on blocking after a leading day.
        assertNoTime(["Task, tomorrow at two weeks check the scan.", "tomorrow at two each buy ten", "tomorrow at one point call Sam"])
    }

    func testAPluralWhereTheTimeOpensTheText() {
        assertNoTime(["Task, at three locations, check the stock.", "At ten classes start", "at four Corners Pizza",
                      "At two Rivers Casino trip"])
        // A capitalised word is a name, not a plural, unless the next word has a capital too.
        assertTime(["At one James lunch", "At four Chris drops off the car"])
    }

    // MARK: 2 "oven" in the temperature rule

    func testOvenCountsInTheTemperatureRule() {
        assertNoTime(["Task, set the oven at four twenty five.", "Task, bake the cookies in the oven at three fifty."])
        assertTime(["Task, oven timer at seven fifteen.", "Task, preheat the oven at five thirty.", "Task, turn on the oven at five.",
                    "Task, check the oven at six oh five."])
    }

    // MARK: 3 The street guard, and "place"

    func testOnlyAStreetWordAfterACapitalisedWordMakesAnAddress() {
        assertTime(["Task, tomorrow at two Court hearing.", "tomorrow at four Way of the Warrior class",
                    "tomorrow at ten Drive In Movie night", "Task, tomorrow at three place the order."])
        assertNoTime(["tomorrow at five Main Street drop off the keys", "tomorrow at one Oak Court party",
                      "tomorrow at two Park Place visit", "tomorrow at ten Downing St"])
    }
}
