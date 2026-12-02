import XCTest
@testable import HITListCore

/// Brief 187, rules 6 and 9: each of Todoist's twenty colour names (colors.md) to its HITList palette colour, a row each.
final class TodoistColorsTests: XCTestCase {
    typealias P = TodoistColors.Palette

    func testEveryRowOfTheTable() {
        let expected: [(String, String)] = [
            ("berry_red", P.pink), ("red", P.red), ("orange", P.orange), ("yellow", P.yellow),
            ("olive_green", P.green), ("lime_green", P.green), ("green", P.green), ("mint_green", P.teal),
            ("teal", P.teal), ("sky_blue", P.teal), ("light_blue", P.blue), ("blue", P.blue),
            ("grape", P.purple), ("violet", P.purple), ("lavender", P.pink), ("magenta", P.pink),
            ("salmon", P.red), ("charcoal", P.gray), ("grey", P.gray), ("taupe", P.brown),
        ]
        XCTAssertEqual(TodoistColors.table.count, 20, "every name in Todoist's colours page")
        for (name, hex) in expected { XCTAssertEqual(TodoistColors.hex(for: name), hex, name) }
    }

    func testANameNotKnownIsCharcoalsAsTheDocsAsk() {
        XCTAssertEqual(TodoistColors.hex(for: "ultraviolet"), P.gray)
        XCTAssertEqual(TodoistColors.hex(for: nil), P.gray)
        XCTAssertEqual(TodoistColors.hex(for: " Berry_Red "), P.pink, "read leniently")
    }

    func testThePaletteIsHITListsTen() {
        XCTAssertEqual(Set(TodoistColors.table.values).isSubset(of: [P.red, P.orange, P.yellow, P.green, P.teal, P.blue, P.purple,
                                                                      P.pink, P.brown, P.gray]), true)
    }
}
