import XCTest
import SwiftUI
@testable import HITList

/// Brief 114: the room inside the cards. The frames themselves are measured on a simulator by `CardInsetsUITests`;
/// these pin the arithmetic behind them.
@MainActor
final class CardInsetsTests: XCTestCase {

    // MARK: The calendar's edges

    func testCalendarCirclesSitOnItsEdges() {
        // The phone's date menu: 345 pt of calendar, 40 pt days.
        let width: CGFloat = 345, day: CGFloat = 40
        let outset = HITCalendar.outset(width: width, daySize: day)
        let column = (width + 2 * outset) / 7
        XCTAssertEqual((column - day) / 2, outset, accuracy: 0.001, "the first circle's edge is the calendar's edge")
        XCTAssertEqual(HITCalendar.outset(width: 100, daySize: 32), 0, "never inwards")
    }

    // MARK: The cards on a narrow screen

    func testACardIsNeverWiderThanTheScreensRoom() {
        // The iPhone Duo's outer display: 376 pt beside the bar column; the 360 pt cards ran into the column.
        let area = CGRect(x: 0, y: 15, width: 376, height: 648)
        let placed = PhonePickerPlacement.place(anchor: CGRect(x: 220, y: 256, width: 107, height: 30), area: area)
        XCTAssertEqual(placed.width, 376 - 2 * PhonePickerPlacement.margin)
        #if !os(macOS)
        // The phone's short Reminder card (360) is the one that needs it; the Mac's cards are placed in its window.
        XCTAssertLessThan(placed.width ?? .infinity, PickerKind.reminder.width(room: placed.room))
        #endif
        // The iPhone 16 has the room for the whole card.
        let sixteen = PhonePickerPlacement.place(anchor: CGRect(x: 220, y: 300, width: 107, height: 30),
                                                 area: CGRect(x: 0, y: 59, width: 393, height: 759))
        XCTAssertGreaterThanOrEqual(sixteen.width ?? 0, PickerKind.allCases.map(\.width).max() ?? 0)
    }

    func testReminderCardInsetsAreAtTheFloors() {
        XCTAssertGreaterThanOrEqual(ReminderCardMetrics.shortInset, 12)
        XCTAssertGreaterThanOrEqual(ReminderCardMetrics.inset, 16)
    }

    // MARK: The fading chip row

    func testScrollingRowFadesOnlyWhereChipsAreHidden() {
        typealias Hidden = HITScrollingChipRow<EmptyView>.Hidden
        XCTAssertEqual(Hidden.edges(offset: 0, content: 300, container: 300), Hidden(), "all of it shows: no fade")
        XCTAssertEqual(Hidden.edges(offset: 0, content: 500, container: 300), Hidden(leading: false, trailing: true))
        XCTAssertEqual(Hidden.edges(offset: 100, content: 500, container: 300), Hidden(leading: true, trailing: true))
        XCTAssertEqual(Hidden.edges(offset: 200, content: 500, container: 300), Hidden(leading: true, trailing: false))
    }
}
