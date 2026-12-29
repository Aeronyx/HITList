import XCTest
@testable import HITListCore

/// The review of brief 237 (round 44). The left sides are what Apple's transcriber wrote on macOS 27.2 for these sentences said by the
/// Mac's voice ("dentist on january fifth ten a m"): right, until `clocksReadable` made one clock of the day and the hour.
final class Review237CoreTests: XCTestCase {
    private func parser() -> QuickAddParser { QuickAddParser(now: Fixed.now, calendar: Fixed.calendar, knownProjects: [], knownLabels: []) }

    func testADayAndAnHourAreNoClock() {
        let p = parser()
        for (heard, title, month, day, hour) in [("Dentist on January 5 10 AM", "Dentist", 1, 5, 10), ("Dentist January 5 11 AM", "Dentist", 1, 5, 11),
                                                 ("Fly to Boston March 12 12 PM", "Fly to Boston", 3, 12, 12),
                                                 ("Vet appointment June 3 12 PM", "Vet appointment", 6, 3, 12),
                                                 ("Call mom on May 2 11 AM", "Call mom", 5, 2, 11),
                                                 ("Soccer practice March 3 10 AM", "Soccer practice", 3, 3, 10)] {
            for (text, who) in [(heard, "as the transcriber wrote it"), (QuickAddParser.clocksReadable(in: heard), "after clocksReadable")] {
                let result = p.parse(text)
                XCTAssertEqual(result.title, title, "“\(text)”, \(who)")
                let due = result.dueDate.map { Fixed.calendar.dateComponents([.month, .day, .hour, .minute], from: $0) }
                XCTAssertEqual(due, DateComponents(month: month, day: day, hour: hour, minute: 0), "“\(text)”, \(who)")
            }
        }
    }
}
