import XCTest

extension XCUIApplication {
    /// Whether the Flipboard is the iPhone's page on show: the bar then has Today's button turned over, lit.
    var showsTheFlipboard: Bool {
        let today = buttons["tab-today"].firstMatch
        return today.exists && today.label == "Flipboard"
    }

    /// To the Flipboard on the iPhone: by the button at the page's top left, and from Browse or a pushed list, which have none, by way of Today.
    /// Nothing where it is on show already: there the same button leads back.
    func openTheFlipboard(file: StaticString = #filePath, line: UInt = #line) {
        let today = buttons["tab-today"].firstMatch, button = buttons["tab-flipboard"].firstMatch
        XCTAssertTrue(today.waitForExistence(timeout: 20), "the bar", file: file, line: line)
        guard !showsTheFlipboard else { return }
        if !button.exists { today.tap() }
        XCTAssertTrue(button.waitForExistence(timeout: 5), "the button at the top left", file: file, line: line)
        // Where it is, as a finger would: now and then XCUITest finds no point of a button to press, and then presses nowhere (1.0.4 too).
        button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(today.wait(for: \.label, toEqual: "Flipboard", timeout: 5), "the Flipboard", file: file, line: line)
    }
}
