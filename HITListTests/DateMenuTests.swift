import XCTest
import SwiftUI
import HITListCore
@testable import HITList

/// Brief 242, the date menu's rules without a view: its rows and their words, its measures, and where it stands on the Mac.
@MainActor
final class DateMenuTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        c.locale = Locale(identifier: "en_US")
        return c
    }()
    private let locale = Locale(identifier: "en_US")

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    /// Wednesday, December 30, 2026, two in the afternoon.
    private var wednesday: Date { date(2026, 12, 30, 14) }

    private func choices(_ selected: Date?, now: Date? = nil, weekStart: Int = 2, clearTitle: String = "No date", canClear: Bool = true,
                         hasTime: Bool = true, time: PickerTime? = nil, hasRepeat: Bool = true, recurrence: RecurrenceRule? = nil) -> [DateMenuRow] {
        DateMenuRow.choices(selected: selected, now: now ?? wednesday, weekStart: weekStart, calendar: calendar, locale: locale,
                            clearTitle: clearTitle, canClear: canClear, hasTime: hasTime, time: time, hasRepeat: hasRepeat, recurrence: recurrence)
    }

    // MARK: The days

    func testTheDaysTheMenuNames() {
        // Saturday 31 October 2026, 2 pm.
        let saturday = date(2026, 10, 31, 14)
        let monday = DatePreset.all(now: saturday, weekStart: 2, calendar: calendar)
        XCTAssertEqual(monday.map(\.kind), [.today, .tomorrow, .weekend, .nextWeek, .none])
        XCTAssertEqual(monday.map(\.date), [date(2026, 10, 31), date(2026, 11, 1), date(2026, 11, 7), date(2026, 11, 2), nil])
        let sunday = DatePreset.all(now: saturday, weekStart: 1, calendar: calendar, clearTitle: "No deadline")
        XCTAssertEqual(sunday[3].date, date(2026, 11, 1), "a Sunday week starts tomorrow")
        XCTAssertEqual(sunday.last?.title, "No deadline")
        // From a Wednesday, the weekend is this Saturday.
        XCTAssertEqual(DatePreset.all(now: date(2026, 11, 4, 9), weekStart: 2, calendar: calendar)[2].date, date(2026, 11, 7))
    }

    /// "This weekend" on a Saturday would be today; the day it means then is the next one's.
    func testTheWeekendIsTheNextOneOnceItIsHere() {
        func title(_ day: Int) -> String { DatePreset.all(now: date(2027, 1, day, 9), weekStart: 2, calendar: calendar)[2].title }
        XCTAssertEqual((1...8).map(title), ["This weekend", "Next weekend", "Next weekend", "This weekend", "This weekend", "This weekend",
                                           "This weekend", "This weekend"], "Friday January 1 to Friday January 8")
    }

    // MARK: The first step

    func testTheChoicesAndTheirDays() {
        let rows = choices(date(2026, 12, 30))
        XCTAssertEqual(rows.map(\.title), ["Today", "Tomorrow", "This weekend", "Next week", "No date", "Pick a date…", "Time", "Repeat"])
        XCTAssertEqual(rows.map(\.value), ["Wed", "Thu", "Sat, Jan 2", "Mon, Jan 4", nil, nil, "None", "Never"])
        XCTAssertEqual(rows.filter(\.isTicked).map(\.title), ["Today"], "the one in force")
        XCTAssertEqual(rows.filter(\.opens).map(\.title), ["Pick a date…", "Time", "Repeat"])
        XCTAssertEqual(rows.filter(\.startsGroup).map(\.title), ["Pick a date…"])
        XCTAssertEqual(rows.compactMap(\.key), ["t", "m", "w", "n"])
        XCTAssertEqual(rows[1].spoken, "Tomorrow, Thursday, December 31", "VoiceOver has the whole day")
    }

    /// The four keep the symbols they had as tiles.
    func testTheSymbols() {
        XCTAssertEqual(choices(date(2026, 12, 30)).map(\.symbol),
                       ["star", "sunrise", "sofa", "arrow.right.circle", "circle.slash", "calendar", "clock", "repeat"])
    }

    func testNoDateIsThereOnlyWithADateToTakeAway() {
        XCTAssertFalse(choices(nil).map(\.title).contains("No date"), "an undated task")
        XCTAssertFalse(choices(date(2026, 12, 30), canClear: false).map(\.title).contains("No date"), "Review Inbox takes none away")
        XCTAssertTrue(choices(date(2027, 3, 1)).map(\.title).contains("No date"))
        XCTAssertEqual(choices(date(2027, 3, 1), clearTitle: "No deadline", hasTime: false, hasRepeat: false).map(\.title),
                       ["Today", "Tomorrow", "This weekend", "Next week", "No deadline", "Pick a date…"])
    }

    /// A day that is none of the four stands on "Pick a date…", and nothing is ticked.
    func testAnotherDayIsNamedOnPickADate() {
        let rows = choices(date(2027, 1, 15))
        XCTAssertEqual(rows.first { $0.id == .calendar }?.value, "Fri, Jan 15")
        XCTAssertFalse(rows.contains(where: \.isTicked))
        XCTAssertEqual(rows.first { $0.id == .calendar }?.spoken, "Pick a date, now Friday, January 15")
        XCTAssertEqual(choices(date(2026, 12, 21)).first { $0.id == .calendar }?.value, "Mon, Dec 21", "overdue")
        XCTAssertEqual(choices(date(2028, 1, 15)).first { $0.id == .calendar }?.value, "Jan 15, 2028", "a year off")
        XCTAssertNil(choices(date(2026, 12, 31)).first { $0.id == .calendar }?.value, "one of the four")
        XCTAssertNil(choices(nil).first { $0.id == .calendar }?.value)
    }

    /// On a Friday tomorrow is the weekend's day, on a Sunday next week's: one of the two is ticked, the first.
    func testTwoNamesForOneDayAreTickedOnce() {
        XCTAssertEqual(choices(date(2027, 1, 2), now: date(2027, 1, 1, 9)).filter(\.isTicked).map(\.title), ["Tomorrow"])
        XCTAssertEqual(choices(date(2027, 1, 4), now: date(2027, 1, 3, 9)).filter(\.isTicked).map(\.title), ["Tomorrow"])
    }

    /// A task with a time is on its day all the same.
    func testATimedTaskIsOnItsDay() {
        let rows = choices(date(2026, 12, 31, 9), time: PickerTime(hour: 9, minute: 0))
        XCTAssertEqual(rows.filter(\.isTicked).map(\.title), ["Tomorrow"])
        XCTAssertEqual(rows.first { $0.id == .time }?.value, "9:00\u{202F}AM")
    }

    func testTheRepeatInForceIsNamedWholeAndShort() {
        let monthly = RecurrenceRule(frequency: .monthly, place: .day(30))
        let row = choices(date(2026, 12, 30), recurrence: monthly).first { $0.id == .repeats }
        XCTAssertEqual(row?.value, monthly.rowText)
        XCTAssertEqual(row?.shortValue, monthly.shortText)
    }

    // MARK: The other steps

    func testTheTimesAreTheReminderCards() {
        let rows = DateMenuRow.times(nil, calendar: calendar, locale: locale)
        XCTAssertEqual(rows.map(\.title), ["Morning", "Noon", "Afternoon", "Evening"])
        XCTAssertEqual(rows.map(\.id), ReminderPickerCard.timePresets.map { .clock($0.1) })
        XCTAssertEqual(rows.compactMap(\.value), ["9:00\u{202F}AM", "12:00\u{202F}PM", "5:00\u{202F}PM", "8:00\u{202F}PM"])
        let five = DateMenuRow.times(PickerTime(hour: 17, minute: 0), calendar: calendar, locale: locale)
        XCTAssertEqual(five.filter(\.isTicked).map(\.title), ["Afternoon"])
        XCTAssertEqual(five.last?.id, .noTime, "a time to take away")
        XCTAssertFalse(DateMenuRow.times(PickerTime(hour: 7, minute: 45)).contains(where: \.isTicked), "another time stands in the field")
    }

    func testTheRepeatStepIsTheRepeatMenu() {
        let rows = DateMenuRow.repeats(nil, on: date(2026, 11, 11), weekStart: 2, calendar: calendar)
        XCTAssertEqual(rows.dropLast().map { $0.detail.isEmpty ? $0.title : $0.title + " " + $0.detail },
                       RepeatChoice.all(for: date(2026, 11, 11), calendar: calendar).map(\.title))
        XCTAssertEqual(rows.last?.id, .custom)
        let weekly = DateMenuRow.repeats(.weekly, on: date(2026, 11, 11), weekStart: 2, calendar: calendar)
        XCTAssertEqual(weekly.filter(\.isTicked).map(\.id), [.rule(.weekly)])
        XCTAssertEqual(weekly.last?.id, .noRepeat, "a repeat to take away")
        // Tuesdays, Thursdays and Saturdays: none of the seven, so a line of its own, over the others.
        let odd = RecurrenceRule(frequency: .weekly, weekdays: [3, 5, 7])
        let rare = DateMenuRow.repeats(odd, on: date(2026, 11, 11), weekStart: 2, calendar: calendar)
        XCTAssertEqual(rare.first?.id, .ruleInForce)
        XCTAssertEqual(rare.first?.title, odd.displayText(weekStart: 2))
        XCTAssertTrue(rare[1].startsGroup)
        XCTAssertEqual(rare.filter(\.isTicked).count, 1)
    }

    // MARK: Its measures

    func testARowIsAThumbsAndTheCalendarFitsTheCard() {
        #if os(iOS)
        XCTAssertGreaterThanOrEqual(DateMenuMetrics.rowHeight, 52)
        XCTAssertGreaterThanOrEqual(DateMenuMetrics.dayPitch, 44, "from one week to the next")
        // An iPhone 16's sheet: 377 pt, 16 off each side.
        let inside: CGFloat = 377 - 2 * DateMenuMetrics.side
        let column = (inside + 2 * HITCalendar.outset(width: inside, daySize: DateMenuMetrics.daySize)) / 7
        XCTAssertGreaterThanOrEqual(column, 44, "from one day to the next")
        XCTAssertGreaterThanOrEqual(DateMenuMetrics.monthControls, 44)
        #else
        XCTAssertEqual(DateMenuMetrics.width, 260)
        // The card of a dated task (seven rows, eight with No date) is as tall as the calendar needs, so the calendar comes in the same card.
        for rows in [7, 8] {
            let card = CGFloat(rows) * DateMenuMetrics.rowHeight + 2 * DateMenuMetrics.rule + 1 + 2 * DateMenuMetrics.ends
            XCTAssertGreaterThanOrEqual(card, DateMenuMetrics.calendarHeight(pitch: DateMenuMetrics.dayPitch), "\(rows) rows")
        }
        #endif
        XCTAssertGreaterThanOrEqual(DateMenuMetrics.side, 12, "nothing nearer to the card's border")
        XCTAssertGreaterThanOrEqual(DateMenuMetrics.calendarFoot, 12)
    }

    /// A calendar in a card with room to spare takes it between its weeks, but no more than looks like a calendar still.
    func testTheCalendarFillsTheCardItComesIn() {
        let least = DateMenuMetrics.calendarHeight(pitch: DateMenuMetrics.dayPitch)
        XCTAssertEqual(DateMenuMetrics.pitch(filling: 0), DateMenuMetrics.dayPitch)
        XCTAssertEqual(DateMenuMetrics.calendarHeight(pitch: DateMenuMetrics.pitch(filling: least + 24)), least + 24, accuracy: 0.01)
        XCTAssertEqual(DateMenuMetrics.pitch(filling: least + 400), DateMenuMetrics.dayPitch + DateMenuMetrics.pitchStretch)
    }

    /// A step a little less tall than the choices keeps their height, so the card does not give way by a few points under the hand; one
    /// much less tall, or taller, is as tall as it is.
    func testTheCardKeepsItsHeightForAStepNearlyAsTall() {
        XCTAssertEqual(DateMenuMetrics.height(of: 280, after: 293), 293)
        XCTAssertEqual(DateMenuMetrics.height(of: 293 - DateMenuMetrics.steady - 1, after: 293), 293 - DateMenuMetrics.steady - 1)
        XCTAssertEqual(DateMenuMetrics.height(of: 320, after: 293), 320)
        XCTAssertEqual(DateMenuMetrics.height(of: 320, after: nil), 320)
    }

    #if os(iOS)
    /// Quick add's card stands on the keyboard or on the menu that has come in its place, and never drops between the two.
    func testTheMenuStandsInForTheKeyboard() async throws {
        let keyboard = KeyboardObserver()
        keyboard.set(height: 336)
        keyboard.sheetReaches(500)
        XCTAssertEqual(keyboard.top, 336, "no sheet of quick add's: nothing to stand on but the keyboard")
        keyboard.sheetComes()
        XCTAssertGreaterThan(keyboard.top, 336)
        keyboard.sheetReaches(512)
        keyboard.set(height: 0)
        XCTAssertEqual(keyboard.top, 512)
        keyboard.sheetGoes()
        keyboard.sheetReaches(470) // on its way down it still says where it is
        XCTAssertEqual(keyboard.top, 336, "the keyboard's place, before the keyboard is back in it")
        keyboard.set(height: 336)
        for _ in 0..<200 where keyboard.sheetHeight != 0 { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(keyboard.sheetHeight, 0)
        XCTAssertEqual(keyboard.top, 336)
        // The next one begins where the last one stood.
        keyboard.sheetComes()
        XCTAssertEqual(keyboard.top, 512)
        keyboard.sheetGoes()
    }
    #endif

    // MARK: Where it stands on the Mac

    #if os(macOS)
    private func menu(_ anchor: CGRect, words: CGRect? = nil, title: CGRect?, in bounds: CGRect,
                      height: CGFloat = DateMenuMetrics.reserve(rows: 8, hasTitle: false)) -> PickerPlacement.Menu {
        PickerPlacement.menu(anchor: anchor, words: words, title: title, width: DateMenuMetrics.width, height: height, bounds: bounds)
    }

    /// The editor in a window with room: under the date row, its words under the row's.
    func testUnderTheDateRow() {
        let window = CGRect(x: 0, y: 52, width: 1120, height: 688)
        let title = CGRect(x: 330, y: 230, width: 494, height: 24), row = CGRect(x: 296, y: 303, width: 528, height: 36)
        let place = menu(row, words: CGRect(x: 312, y: 303, width: 90, height: 36), title: title, in: window)
        XCTAssertEqual(place.edge, .below)
        XCTAssertEqual(place.y, row.maxY + PickerPlacement.gap)
        XCTAssertEqual(place.x, row.minX, "the card's symbols and words stand in the editor's columns")
        // The steps come and go over the same top edge.
        for height in [230, 293, 340] as [CGFloat] {
            XCTAssertEqual(place.frame(for: CGSize(width: 260, height: height)).minY, place.y)
        }
    }

    /// The smallest window: no room under the row, so beside its words, and the title in sight.
    func testBesideTheWordsInASmallWindow() {
        let window = CGRect(x: 0, y: 52, width: 760, height: 508)
        let title = CGRect(x: 150, y: 207, width: 494, height: 24), row = CGRect(x: 116, y: 280, width: 528, height: 36)
        let words = CGRect(x: 132, y: 280, width: 80, height: 36)
        let place = menu(row, words: words, title: title, in: window)
        XCTAssertEqual(place.edge, .trailing)
        XCTAssertEqual(place.x, words.maxX + PickerPlacement.gap)
        let frame = place.frame(for: CGSize(width: 260, height: 293))
        XCTAssertFalse(frame.intersects(title))
        XCTAssertTrue(window.contains(frame))
    }

    /// Quick add's card in the last row of a list: the menu stands on the card's title, never over it.
    func testAboveTheTitleAtTheFootOfAList() {
        let window = CGRect(x: 0, y: 52, width: 1000, height: 588)
        let title = CGRect(x: 280, y: 540, width: 680, height: 20), chip = CGRect(x: 316, y: 576, width: 70, height: 30)
        let place = menu(chip, title: title, in: window)
        XCTAssertEqual(place.edge, .above)
        XCTAssertTrue(place.growsUp)
        XCTAssertEqual(place.frame(for: CGSize(width: 260, height: 200)).maxY, title.minY - PickerPlacement.gap, "on the title")
    }

    /// Review Inbox's three tiles at the foot of its sheet: on the one that opened it, not over its neighbors.
    func testAboveATileAndNotOverItsNeighbors() {
        let sheet = CGRect(x: 0, y: 0, width: 560, height: 660)
        let title = CGRect(x: 44, y: 124, width: 472, height: 28), tile = CGRect(x: 20, y: 508, width: 165, height: 84)
        let place = menu(tile, title: title, in: sheet)
        XCTAssertEqual(place.edge, .above)
        XCTAssertEqual(place.x, tile.minX)
        XCTAssertEqual(place.frame(for: CGSize(width: 260, height: 191)).maxY, tile.minY - PickerPlacement.gap)
        // A title so long that there is no room between the two: beside the tile then, and the title still in sight.
        let long = CGRect(x: 44, y: 124, width: 472, height: 200)
        XCTAssertEqual(menu(tile, title: long, in: sheet).edge, .trailing)
    }

    /// Whatever opens it, wherever in whatever window: in the window, the title in sight, and all of the menu there or scrolling.
    func testNeverOverTheTitleInAnyWindow() {
        for width in stride(from: 760 as CGFloat, through: 1500, by: 74) {
            for height in stride(from: 508 as CGFloat, through: 1000, by: 41) {
                let window = CGRect(x: 0, y: 52, width: width, height: height)
                // The editor: its panel 560 wide, 18% down, titles of one to six lines, a description of up to ten.
                for lines in 1...6 {
                    for described in [0, 3, 10] as [CGFloat] {
                        let left = (width - 560) / 2 + 16, top = 52 + height * 0.18 + 48 + 16
                        let title = CGRect(x: left + 50, y: top, width: 462, height: CGFloat(lines) * 24)
                        let row = CGRect(x: left, y: title.maxY + described * 20 + 12 + 37, width: 528, height: 36)
                        guard row.maxY < window.maxY - 60 else { continue }
                        for words in [70, 150, 220] as [CGFloat] {
                            assertClear(menu(row, words: CGRect(x: row.minX + 16, y: row.minY, width: words, height: 36), title: title, in: window),
                                        of: title, in: window, "\(lines) lines, \(described) of description")
                        }
                    }
                }
                // Quick add at any height in a list, and a row of one.
                for y in stride(from: 60 as CGFloat, through: height, by: 37) {
                    let title = CGRect(x: 256, y: 52 + y, width: width - 290, height: 20)
                    assertClear(menu(CGRect(x: 292, y: title.maxY + 8, width: 70, height: 30), title: title, in: window), of: title, in: window, "quick add")
                    let row = CGRect(x: 256, y: 52 + y, width: width - 290, height: 43).intersection(window)
                    guard row.height > 20 else { continue }
                    for mouse in [260, width / 2, width - 40, -100_000] as [CGFloat] {
                        let hung = PickerPlacement.part(of: row, by: mouse, width: 260)
                        XCTAssertLessThanOrEqual(hung.minX + 260, row.maxX + 0.01, "the card ends with the row")
                        assertClear(menu(hung, title: row, in: window), of: row, in: window, "a row, the mouse at \(mouse)")
                    }
                }
            }
        }
    }

    private func assertClear(_ place: PickerPlacement.Menu, of title: CGRect, in window: CGRect, _ what: String,
                             file: StaticString = #filePath, line: UInt = #line) {
        for size in [CGSize(width: 260, height: 220), CGSize(width: 260, height: 293), CGSize(width: 320, height: 420)] {
            let frame = place.frame(for: size)
            XCTAssertTrue(window.contains(frame), "\(what): \(frame) leaves \(window)", file: file, line: line)
            guard size.width == 260 else { continue }
            XCTAssertFalse(frame.intersects(title), "\(what): \(frame) (\(place.edge)) over the title \(title) in \(window)", file: file, line: line)
        }
        XCTAssertGreaterThan(place.room, 180, "\(what): room for the days at least", file: file, line: line)
    }

    /// A row of a list: the menu hangs by the mouse, from the button at the row's end or "Reschedule…" in its menu, and ends where the row does.
    func testAMenuHangsByTheMouseOnARow() {
        let row = CGRect(x: 260, y: 200, width: 700, height: 43)
        XCTAssertEqual(PickerPlacement.part(of: row, by: 500, width: 260).minX, 500 - PickerPlacement.reach)
        XCTAssertEqual(PickerPlacement.part(of: row, by: 945, width: 260).maxX, row.maxX)
        XCTAssertEqual(PickerPlacement.part(of: row, by: 262, width: 260).minX, row.minX)
        XCTAssertEqual(PickerPlacement.part(of: row, by: -100_000, width: 260).minX, row.minX, "no mouse on the row: where it begins")
    }
    #endif
}
