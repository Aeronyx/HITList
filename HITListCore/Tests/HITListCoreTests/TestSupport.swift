import Foundation
import XCTest
@testable import HITListCore

/// Fixed clock: Wednesday 2026-10-21 14:30 UTC, Gregorian calendar, week starts Sunday (US).
enum Fixed {
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.firstWeekday = 1
        return c
    }
    static let now: Date = date(2026, 10, 21, 14, 30)

    static func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        var comps = DateComponents()
        comps.year = y; comps.month = m; comps.day = d; comps.hour = h; comps.minute = min
        return calendar.date(from: comps)!
    }

    static var dateParser: DateExpressionParser { DateExpressionParser(calendar: calendar, now: now) }
}

extension XCTestCase {
    func assertDate(_ actual: Date?, _ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0,
                    file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual, Fixed.date(y, m, d, h, min), file: file, line: line)
    }
}

/// How deep the tests go (round 44, as in HITListTests): all of it with `HITLIST_WHOLE_TESTS=1`.
enum TestDepth {
    static let isWhole = ProcessInfo.processInfo.environment["HITLIST_WHOLE_TESTS"] == "1"
    static func of<T>(_ everyday: T, whole: T) -> T { isWhole ? whole : everyday }
    static func onlyWhole(_ why: String) throws { try XCTSkipUnless(isWhole, "whole runs only: \(why)") }
}

/// What `work` costs this thread in processor time. The suite runs beside many other test processes, and the clock on the wall tells of them.
func processorTime(_ work: () -> Void) -> Duration {
    let began = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
    work()
    return .nanoseconds(Int64(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - began))
}
