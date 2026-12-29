import XCTest
@testable import HITListCore

/// Brief 237 (round 44): several lines pasted into quick add are a task each.
final class PastedTasksTests: XCTestCase {
    private func lines(_ text: String) -> [String] {
        PastedTasks(text)?.lines ?? []
    }

    func testPlainLinesAreATaskEach() {
        XCTAssertEqual(lines("Milk\nEggs\nBread"), ["Milk", "Eggs", "Bread"])
        XCTAssertEqual(lines("Milk\r\nEggs\r\n\r\n  Bread  \r\n"), ["Milk", "Eggs", "Bread"], "Windows' line ends, a blank line, spaces")
        XCTAssertEqual(lines("Milk\u{2028}Eggs\u{2029}Bread"), ["Milk", "Eggs", "Bread"], "a line break of a web page")
    }

    func testOneLineIsNothingToChoose() {
        XCTAssertNil(PastedTasks("Milk"))
        XCTAssertNil(PastedTasks("- Milk\n"), "one line and its end")
        XCTAssertNil(PastedTasks("\n\nMilk\n\n"))
        XCTAssertNil(PastedTasks(""))
        XCTAssertNil(PastedTasks(" \n\t\n"))
        XCTAssertNil(PastedTasks("-\n---\nMilk"), "an empty item and a rule are no lines")
    }

    func testBulletsGo() {
        for bullet in ["- ", "* ", "+ ", "• ", "•\t", "•", "◦ ", "– ", "— ", "‣ ", "▪ ", "● ", "\t- ", "    • "] {
            XCTAssertEqual(lines("\(bullet)Milk\n\(bullet)Eggs"), ["Milk", "Eggs"], "“\(bullet)”")
        }
        XCTAssertEqual(lines("\u{FEFF}- Milk\n\u{200B}- Eggs"), ["Milk", "Eggs"], "marks nobody sees")
    }

    func testNumbersGo() {
        XCTAssertEqual(lines("1. Milk\n2. Eggs\n10. Bread\n100) Salt\n(4) Tea\n5.\tJam"), ["Milk", "Eggs", "Bread", "Salt", "Tea", "Jam"])
    }

    func testWhatIsNoMarkerStays() {
        let kept = ["-5 degrees tonight", "*important* call", "+1 for dinner", "3 eggs", "2.5 liters of milk", "2027. A year", "9am call",
                    "(maybe) paint", "[Draft] letter", "[link](https://example.com)", "Milk - Eggs", "p1 rent", "#Home vacuum",
                    "10 - 12 people", "(3. floor) lamp"]
        XCTAssertEqual(lines(kept.joined(separator: "\n")), kept)
    }

    func testOneMarkerOnly() {
        XCTAssertEqual(lines("- - 5\n1. 2 eggs\n- 3. floor"), ["- 5", "2 eggs", "3. floor"])
    }

    func testCheckBoxesGoAndTickedLinesAreLeftOut() throws {
        let pasted = try XCTUnwrap(PastedTasks("""
            - [ ] Milk
            - [x] Eggs
            * [X] Bread
            [] Salt
            1. [ ] Tea
            ☐ Jam
            ☑ Rice
            ✓ Beans
            ✔️ Flour
            ✅ Oil
            ⬜️ Soap
            """))
        XCTAssertEqual(pasted.lines, ["Milk", "Salt", "Tea", "Jam", "Soap"])
        XCTAssertEqual(pasted.ticked, 6)
    }

    func testATickedLineBesideOneTaskIsStillAChoice() throws {
        let pasted = try XCTUnwrap(PastedTasks("[x] Milk\n[ ] Eggs"))
        XCTAssertEqual(pasted.lines, ["Eggs"])
        XCTAssertEqual(pasted.ticked, 1)
        XCTAssertNil(PastedTasks("[x] Milk\n[x] Eggs"), "nothing left to add")
    }

    func testEmptyItemsAndRulesAreNoTasks() {
        XCTAssertEqual(lines("Milk\n-\n•\n2.\n- [ ]\n---\n***\n====\nEggs"), ["Milk", "Eggs"])
    }

    func testALongListKeepsItsOrder() throws {
        let text = (1...400).map { "\($0). Task number \($0)" }.joined(separator: "\n")
        let pasted = try XCTUnwrap(PastedTasks(text))
        XCTAssertEqual(pasted.lines, (1...400).map { "Task number \($0)" })
    }

    /// A line is left as it was written, for the parser to read: its date, its priority, its Group.
    func testTheWordsOfALineAreUntouched() {
        XCTAssertEqual(lines("- Call the bank next monday p1 #Home\n- tomorrow"), ["Call the bank next monday p1 #Home", "tomorrow"])
    }
}
