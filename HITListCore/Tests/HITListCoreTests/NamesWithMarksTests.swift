import XCTest
@testable import HITListCore

/// A Group or a label picked from its chip is read back whole, whatever marks its name has (the readers of 1.0 before its
/// release): the chip writes `#"My “Wish list”"`, and since curly quotes hold a name too, the inner one cut it short.
final class NamesWithMarksTests: XCTestCase {
    private static let names = [
        "Home", "Home Repairs", "Acme Inc.", "Work.", "Q1: plan", "Home, garden", "What?", "Someday…", "St. Mary’s", "Kids’ school",
        "My “Wish list”", "My “List”", "“Big”", "“Big” ideas", "Read “Dune” soon", "24” monitor", "5” pipes", "Dad’s “to do”", "„Haus“ Garten",
        "Song „Haus“", "Read \"Dune\" soon", "'Quoted' name", "‘Single’ name", "Fix: “sink”", "!", "!!", "?", "...", "C++", "R&D", "#1 goal", "🏠 Home",
    ]

    /// As a chip writes it (`QuickAddTokens`): quoted when there is a space in it.
    private func chip(_ mark: String, _ name: String) -> String { mark + (name.contains(" ") ? "\"\(name)\"" : name) }

    func testAPickedGroupIsThatGroup() {
        for name in Self.names {
            let parser = QuickAddParser(knownProjects: Self.names)
            let read = parser.parse("Buy tickets " + chip("#", name) + " tomorrow p1")
            XCTAssertEqual(read.projectName, name)
            XCTAssertEqual(read.title, "Buy tickets", name)
            XCTAssertEqual(read.priority, .p1, name)
            XCTAssertNotNil(read.dueDate, name)
        }
    }

    func testAPickedLabelIsThatLabel() {
        for name in Self.names {
            let read = QuickAddParser(knownLabels: Self.names).parse("Buy tickets " + chip("@", name) + " tomorrow p1")
            XCTAssertEqual(read.labelNames, [name])
            XCTAssertEqual(read.title, "Buy tickets", name)
            XCTAssertNotNil(read.dueDate, name)
        }
    }

    /// Typed by hand, in the quotes the iPhone's key writes, and with the mark that ends the clause.
    func testANameTypedByHand() {
        let parser = QuickAddParser(knownProjects: ["Home Repairs"], knownLabels: ["errand"])
        for typed in ["#“Home Repairs”", "#”Home Repairs”", "#„Home Repairs“", "#\"Home Repairs\"", "#“Home Repairs”,", "#“Home Repairs\""] {
            XCTAssertEqual(parser.parse("Fix the sink \(typed) tomorrow").projectName, "Home Repairs", typed)
            XCTAssertEqual(parser.parse("Fix the sink \(typed) tomorrow").title, "Fix the sink", typed)
        }
        XCTAssertEqual(parser.parse("Call Sam @errand, then rest").labelNames, ["errand"])
        XCTAssertEqual(parser.parse("Wait #... and see").projectName, nil, "nothing but marks, and no name of yours")
        XCTAssertEqual(parser.parse("Buy a 6” pipe tomorrow").title, "Buy a 6” pipe")
    }
}
