import Foundation
import XCTest
@testable import HITListCore

/// Brief 208 (George, 2026-12-02: "Yes, please do Todoist's way of putting the repeating task on the next future
/// date"): completing a repeating task puts it on the first occurrence after the one it was on that is also after
/// today (a date with no time) or after now (a date with a time). 0.9.21 stopped at the first one on or after today, so
/// a daily task due two days ago came straight back as due today, and a timed one landed on a time already past.
///
/// Every row of the brief's table is a test by name, run as `TaskActions.toggleCompletion` runs a roll-over (`roll`),
/// in New York and in Auckland (east of Greenwich, summer time in December, weeks from Monday), a day with no time
/// stored both as its anchor (10:00 UTC) and as an older build's local midnight. Below the table: one row across each
/// zone's daylight-saving change, the anchor day of monthly and yearly repeats, a rule's own cycle, a postponed
/// occurrence, and a few thousand random completions on or before their own day or time held equal to 0.9.21's
/// roll-over line for line (`legacyNextDueDate`, copied from the v0.9.21 tag).
final class OverdueRepeatTests: XCTestCase {
    static let newYork = calendar("America/New_York", firstWeekday: 1)
    static let auckland = calendar("Pacific/Auckland", firstWeekday: 2)
    static let zones = [newYork, auckland]

    static func calendar(_ id: String, firstWeekday: Int) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: id)!
        c.firstWeekday = firstWeekday
        return c
    }

    /// `hour:minute` on a day, wall clock in `cal`.
    static func at(_ cal: Calendar, _ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    /// The two ways a day with no time is stored: its anchor (0.9.3 on) and the writer's local midnight (before).
    static func storedForms(of y: Int, _ m: Int, _ d: Int, in cal: Calendar) -> [(String, Date)] {
        [("anchor", DayAnchor.anchor(of: DayAnchor.Day(year: y, month: m, day: d))), ("local midnight", at(cal, y, m, d))]
    }

    /// A roll-over exactly as `TaskActions.toggleCompletion` makes one (`rolledOver`): the rule anchored to the task's
    /// day and timed to its time, then the next date.
    func roll(_ rule: RecurrenceRule, stored: Date, hasTime: Bool, now: Date, in cal: Calendar) -> Date {
        rule.rolledOver(from: stored, hasTime: hasTime, now: now, calendar: cal).due
    }

    /// An all-day row: the rule from the day `from`, completed at `now` (wall clock in each zone), lands on `expected`,
    /// a day with no time (its local midnight), whichever way `from` is stored.
    func assertAllDay(_ rule: RecurrenceRule, from: (Int, Int, Int), completed now: (Int, Int, Int, Int, Int),
                      lands expected: (Int, Int, Int), in zones: [Calendar] = OverdueRepeatTests.zones,
                      file: StaticString = #filePath, line: UInt = #line) {
        for cal in zones {
            let moment = Self.at(cal, now.0, now.1, now.2, now.3, now.4)
            for (form, stored) in Self.storedForms(of: from.0, from.1, from.2, in: cal) {
                let next = roll(rule, stored: stored, hasTime: false, now: moment, in: cal)
                XCTAssertEqual(next, Self.at(cal, expected.0, expected.1, expected.2),
                               "\(cal.timeZone.identifier), \(form): \(DayAnchor.localDay(of: next, calendar: cal))",
                               file: file, line: line)
            }
        }
    }

    /// A timed row: the rule at `from`'s time, completed at `now`, lands on `expected` (wall clock in each zone).
    func assertTimed(_ rule: RecurrenceRule, from: (Int, Int, Int, Int, Int), completed now: (Int, Int, Int, Int, Int),
                     lands expected: (Int, Int, Int, Int, Int), in zones: [Calendar] = OverdueRepeatTests.zones,
                     file: StaticString = #filePath, line: UInt = #line) {
        for cal in zones {
            let stored = Self.at(cal, from.0, from.1, from.2, from.3, from.4)
            let moment = Self.at(cal, now.0, now.1, now.2, now.3, now.4)
            let next = roll(rule, stored: stored, hasTime: true, now: moment, in: cal)
            XCTAssertEqual(next, Self.at(cal, expected.0, expected.1, expected.2, expected.3, expected.4),
                           "\(cal.timeZone.identifier): \(next)", file: file, line: line)
        }
    }

    static let at9 = RecurrenceRule.daily.withTime(hour: 9, minute: 0)
    static let everyMonday = RecurrenceRule(frequency: .weekly, weekdays: [2])
    static let everyTwoWeeks = RecurrenceRule(frequency: .weekly, interval: 2)

    // MARK: - The brief's table, row by row

    /// Every day, Mon 30 Nov, completed Wed 2 Dec 10:00: 0.9.21 gave Wed 2 Dec; now Thu 3 Dec.
    func testRow1_everyDay_dueMon30Nov_completedWed2Dec1000_landsThu3Dec() {
        assertAllDay(.daily, from: (2026, 11, 30), completed: (2026, 12, 2, 10, 0), lands: (2026, 12, 3))
    }

    /// Every day at 9am, Tue 1 Dec 09:00, completed Wed 2 Dec 10:00: 0.9.21 gave Wed 2 Dec 09:00 (past); now Thu 09:00.
    func testRow2_everyDayAt9_dueTue1Dec0900_completedWed2Dec1000_landsThu3Dec0900() {
        assertTimed(Self.at9, from: (2026, 12, 1, 9, 0), completed: (2026, 12, 2, 10, 0), lands: (2026, 12, 3, 9, 0))
    }

    /// Every day at 9am, Tue 1 Dec 09:00, completed Wed 2 Dec 08:00: Wed 2 Dec 09:00 is still ahead, as in 0.9.21.
    func testRow3_everyDayAt9_dueTue1Dec0900_completedWed2Dec0800_staysWed2Dec0900() {
        assertTimed(Self.at9, from: (2026, 12, 1, 9, 0), completed: (2026, 12, 2, 8, 0), lands: (2026, 12, 2, 9, 0))
    }

    /// Every monday, Mon 30 Nov, completed Mon 7 Dec 08:00: 0.9.21 gave Mon 7 Dec; now Mon 14 Dec.
    func testRow4_everyMonday_dueMon30Nov_completedMon7Dec0800_landsMon14Dec() {
        assertAllDay(Self.everyMonday, from: (2026, 11, 30), completed: (2026, 12, 7, 8, 0), lands: (2026, 12, 14))
    }

    /// Every weekday, Fri 4 Dec, completed Mon 7 Dec: 0.9.21 gave Mon 7 Dec; now Tue 8 Dec, at any moment of Monday.
    func testRow5_everyWeekday_dueFri4Dec_completedMon7Dec_landsTue8Dec() {
        for (h, m) in [(0, 0), (10, 0), (23, 59)] {
            assertAllDay(.weekdays, from: (2026, 12, 4), completed: (2026, 12, 7, h, m), lands: (2026, 12, 8))
        }
    }

    /// Every 2 weeks, Wed 18 Nov, completed Wed 2 Dec: 0.9.21 gave Wed 2 Dec; now Wed 16 Dec.
    func testRow6_every2Weeks_dueWed18Nov_completedWed2Dec_landsWed16Dec() {
        for (h, m) in [(0, 0), (10, 0), (23, 59)] {
            assertAllDay(Self.everyTwoWeeks, from: (2026, 11, 18), completed: (2026, 12, 2, h, m), lands: (2026, 12, 16))
        }
    }

    /// Every weekday at 9, Fri 27 Nov 09:00, completed Wed 2 Dec 10:00: 0.9.21 gave Wed 2 Dec 09:00; now Thu 3 Dec 09:00.
    func testRow7_everyWeekdayAt9_dueFri27Nov0900_completedWed2Dec1000_landsThu3Dec0900() {
        assertTimed(RecurrenceRule.weekdays.withTime(hour: 9, minute: 0), from: (2026, 11, 27, 9, 0),
                    completed: (2026, 12, 2, 10, 0), lands: (2026, 12, 3, 9, 0))
    }

    // MARK: - Across a daylight-saving change

    /// New York falls back on Sun 1 Nov 2026: every day at 9am, due Sat 31 Oct 09:00 EDT, completed Mon 2 Nov 10:00 EST,
    /// lands Tue 3 Nov 09:00 EST (0.9.21: Mon 2 Nov 09:00, already past). All day: due Sat 31 Oct, completed Sun 1 Nov,
    /// lands Mon 2 Nov.
    func testRowAcrossDaylightSaving_newYorkFallsBack() {
        let ny = [Self.newYork]
        assertTimed(Self.at9, from: (2026, 10, 31, 9, 0), completed: (2026, 11, 2, 10, 0), lands: (2026, 11, 3, 9, 0), in: ny)
        assertTimed(Self.at9, from: (2026, 10, 31, 9, 0), completed: (2026, 11, 1, 10, 0), lands: (2026, 11, 2, 9, 0), in: ny)
        assertAllDay(.daily, from: (2026, 10, 31), completed: (2026, 11, 1, 10, 0), lands: (2026, 11, 2), in: ny)
        // Spring forward, Sun 14 Mar 2027 (2:00 to 3:00 does not happen): a 2:30 repeat overdue since Friday, completed
        // Sunday at 10:00, lands Monday 2:30 (0.9.21: Sunday's stand-in for 2:30, already past).
        assertTimed(RecurrenceRule.daily.withTime(hour: 2, minute: 30), from: (2027, 3, 12, 2, 30),
                    completed: (2027, 3, 14, 10, 0), lands: (2027, 3, 15, 2, 30), in: ny)
    }

    /// Auckland leaves summer time on Sun 4 Apr 2027: every day at 9am, due Fri 2 Apr 09:00 NZDT, completed Mon 5 Apr
    /// 10:00 NZST, lands Tue 6 Apr 09:00 NZST. All day: due Fri 2 Apr, completed Sun 4 Apr, lands Mon 5 Apr.
    func testRowAcrossDaylightSaving_aucklandLeavesSummerTime() {
        let nz = [Self.auckland]
        assertTimed(Self.at9, from: (2027, 4, 2, 9, 0), completed: (2027, 4, 5, 10, 0), lands: (2027, 4, 6, 9, 0), in: nz)
        assertAllDay(.daily, from: (2027, 4, 2), completed: (2027, 4, 4, 10, 0), lands: (2027, 4, 5), in: nz)
    }

    // MARK: - Item 1: not overdue, nothing changes

    /// Completed on its own day, or early, a task goes one occurrence on from its own date, never from today.
    func testCompletedOnItsDayOrEarlyStepsOnceFromItsOwnDate() {
        // On its day, at any hour.
        for (h, m) in [(0, 0), (10, 0), (23, 59)] {
            assertAllDay(.daily, from: (2026, 12, 2), completed: (2026, 12, 2, h, m), lands: (2026, 12, 3))
        }
        // Three days early: from its own Saturday, not from today.
        assertAllDay(.daily, from: (2026, 12, 5), completed: (2026, 12, 2, 10, 0), lands: (2026, 12, 6))
        assertAllDay(Self.everyTwoWeeks, from: (2026, 12, 16), completed: (2026, 12, 2, 10, 0), lands: (2026, 12, 30))
        // A time still ahead, and the very minute of it.
        assertTimed(Self.at9, from: (2026, 12, 2, 9, 0), completed: (2026, 12, 2, 8, 59), lands: (2026, 12, 3, 9, 0))
        assertTimed(Self.at9, from: (2026, 12, 2, 9, 0), completed: (2026, 12, 2, 9, 0), lands: (2026, 12, 3, 9, 0))
        assertTimed(Self.at9, from: (2026, 12, 4, 9, 0), completed: (2026, 12, 2, 10, 0), lands: (2026, 12, 5, 9, 0))
        // Late on its own day: an hour after its time, tomorrow at 9, as in 0.9.21.
        assertTimed(Self.at9, from: (2026, 12, 2, 9, 0), completed: (2026, 12, 2, 10, 0), lands: (2026, 12, 3, 9, 0))
    }

    // MARK: - Item 3: a skip keeps the series

    /// "Every month" from the 31st, overdue since January and completed on Mar 31 (its own day in March): Apr 30, then
    /// back to May 31. The anchor is not moved by the skip.
    func testMonthlyOnThe31stSkippingKeepsItsDay() {
        let rule = RecurrenceRule(frequency: .monthly)
        for cal in Self.zones {
            for (form, stored) in Self.storedForms(of: 2027, 1, 31, in: cal) {
                let first = rule.rolledOver(from: stored, hasTime: false, now: Self.at(cal, 2027, 3, 31, 10), calendar: cal)
                XCTAssertEqual(first.due, Self.at(cal, 2027, 4, 30), "\(cal.timeZone.identifier), \(form)")
                XCTAssertEqual(first.rule.anchorDay, 31)
                let second = first.rule.rolledOver(from: first.due, hasTime: false, now: Self.at(cal, 2027, 4, 30, 10),
                                                   calendar: cal)
                XCTAssertEqual(second.due, Self.at(cal, 2027, 5, 31), "\(cal.timeZone.identifier), \(form)")
                XCTAssertEqual(second.rule.anchorDay, 31)
            }
        }
        // "Every month on the last day", overdue since November, completed on the last day of December: Jan 31.
        let last = RecurrenceRule(frequency: .monthly, place: .lastDay)
        assertAllDay(last, from: (2026, 11, 30), completed: (2026, 12, 31, 9, 0), lands: (2027, 1, 31))
        // "Every month on the 31st" overdue from Jan 31, completed Feb 28 (its stand-in day): Mar 31.
        assertAllDay(RecurrenceRule(frequency: .monthly, place: .day(31)), from: (2027, 1, 31), completed: (2027, 2, 28, 9, 0),
                     lands: (2027, 3, 31))
    }

    /// "Every year" from Feb 29, 2028, completed on Feb 28, 2029 (its stand-in that year): Feb 28, 2030, and Feb 29
    /// again in 2032. The anchor stays 29.
    func testYearlyOnFebruary29SkippingKeepsItsDay() {
        let rule = RecurrenceRule(frequency: .yearly)
        for cal in Self.zones {
            var roll = rule.rolledOver(from: Self.at(cal, 2028, 2, 29), hasTime: false, now: Self.at(cal, 2029, 2, 28, 12),
                                       calendar: cal)
            XCTAssertEqual(roll.due, Self.at(cal, 2030, 2, 28), cal.timeZone.identifier)
            XCTAssertEqual(roll.rule.anchorDay, 29)
            roll = roll.rule.rolledOver(from: roll.due, hasTime: false, now: Self.at(cal, 2031, 3, 1, 12), calendar: cal)
            XCTAssertEqual(roll.due, Self.at(cal, 2032, 2, 29), cal.timeZone.identifier)
        }
    }

    /// A rule's own cycle: the next date is a later member of the same series, never today plus the interval.
    func testASkipStaysOnTheRulesOwnCycle() {
        // Every 2 weeks from Wed 18 Nov, completed Thu 3 Dec: Wed 16 Dec (not Thu 17 Dec).
        assertAllDay(Self.everyTwoWeeks, from: (2026, 11, 18), completed: (2026, 12, 3, 10, 0), lands: (2026, 12, 16))
        // Every 3 days from Mon 30 Nov (30, 3, 6), completed Fri 4 Dec: Sun 6 Dec (not Mon 7 Dec).
        assertAllDay(RecurrenceRule(frequency: .daily, interval: 3), from: (2026, 11, 30), completed: (2026, 12, 4, 10, 0),
                     lands: (2026, 12, 6))
        // Every 3 days completed on one of its own days that was overdue: Thu 3 Dec is skipped too.
        assertAllDay(RecurrenceRule(frequency: .daily, interval: 3), from: (2026, 11, 30), completed: (2026, 12, 3, 10, 0),
                     lands: (2026, 12, 6))
        // Every other Monday from Mon 23 Nov (23 Nov, 7 Dec, 21 Dec): completed Tue 1 Dec → 7 Dec; Mon 7 Dec → 21 Dec.
        let otherMonday = RecurrenceRule(frequency: .weekly, interval: 2, weekdays: [2])
        assertAllDay(otherMonday, from: (2026, 11, 23), completed: (2026, 12, 1, 10, 0), lands: (2026, 12, 7))
        assertAllDay(otherMonday, from: (2026, 11, 23), completed: (2026, 12, 7, 10, 0), lands: (2026, 12, 21))
        // Every other Sat and Sun from Sat 21 Nov (21, 22 Nov; 5, 6 Dec): completed Sat 5 Dec → Sun 6 Dec.
        let otherWeekend = RecurrenceRule(frequency: .weekly, interval: 2, weekdays: [7, 1])
        assertAllDay(otherWeekend, from: (2026, 11, 21), completed: (2026, 12, 5, 10, 0), lands: (2026, 12, 6))
        // Every first Monday, overdue since Nov 2, completed on Dec 7 (its own day in December): Jan 4.
        assertAllDay(RecurrenceRule(frequency: .monthly, place: .weekday(2, ordinal: 1)), from: (2026, 11, 2),
                     completed: (2026, 12, 7, 10, 0), lands: (2027, 1, 4))
        // Every 3 months on the 10th from Sep 10, completed Dec 10: Mar 10 (not Jan 10).
        assertAllDay(RecurrenceRule(frequency: .monthly, interval: 3, place: .day(10)), from: (2026, 9, 10),
                     completed: (2026, 12, 10, 10, 0), lands: (2027, 3, 10))
    }

    /// A postponed occurrence: "every monday" moved by hand to Tue 1 Dec, still open on Thu 3 Dec, comes back to its
    /// Monday (7 Dec); one moved to Wed 9 Dec and completed early goes on from Wednesday to Mon 14 Dec. A timed one whose
    /// occurrence was moved to 14:00 comes back at the rule's 9:00.
    func testAPostponedOccurrenceComesBackToItsRule() {
        assertAllDay(Self.everyMonday, from: (2026, 12, 1), completed: (2026, 12, 3, 10, 0), lands: (2026, 12, 7))
        assertAllDay(Self.everyMonday, from: (2026, 12, 9), completed: (2026, 12, 3, 10, 0), lands: (2026, 12, 14))
        assertTimed(Self.at9, from: (2026, 11, 30, 14, 0), completed: (2026, 12, 2, 10, 0), lands: (2026, 12, 3, 9, 0))
        assertTimed(Self.at9, from: (2026, 11, 30, 14, 0), completed: (2026, 12, 2, 8, 0), lands: (2026, 12, 2, 9, 0))
    }

    /// A rule from before 0.4.1 has no time: a timed task's first roll gives it the task's, and an all-day task's rule
    /// has none, whatever it carried. The skip does not change what is stored besides that.
    func testTheStoredRuleAfterASkipIsTheRuleAfterAStep() {
        let cal = Self.newYork
        let timed = RecurrenceRule.daily.rolledOver(from: Self.at(cal, 2026, 12, 1, 9, 0), hasTime: true,
                                                    now: Self.at(cal, 2026, 12, 2, 10, 0), calendar: cal)
        XCTAssertEqual(timed.rule.encoded, "daily;1;;;09:00")
        XCTAssertEqual(timed.due, Self.at(cal, 2026, 12, 3, 9, 0))
        let allDay = Self.at9.rolledOver(from: Self.at(cal, 2026, 11, 30), hasTime: false, now: Self.at(cal, 2026, 12, 2, 10),
                                         calendar: cal)
        XCTAssertEqual(allDay.rule.encoded, "daily;1")
        XCTAssertEqual(allDay.due, Self.at(cal, 2026, 12, 3))
    }

    /// A daily task overdue for years lands tomorrow (0.9.21 gave up after 1,000 steps and left it in the past), at once:
    /// "every n days" and "every n weeks" leap whole periods (`leap`), so this is a few steps, not 9,466. Rules on
    /// weekdays, months and years walk.
    func testAYearsOverdueDailyTaskLandsTomorrow() {
        let cal = Self.newYork
        let started = SyncInvariantsTests.cpuSeconds()
        assertAllDay(.daily, from: (2001, 1, 1), completed: (2026, 12, 2, 10, 0), lands: (2026, 12, 3), in: [cal])
        assertTimed(Self.at9, from: (2001, 1, 1, 9, 0), completed: (2026, 12, 2, 10, 0), lands: (2026, 12, 3, 9, 0), in: [cal])
        // Every 3 days from Mon 1 Jan 2001: 9,466 days on is a multiple of 3 plus 1, so Wed 2 Dec is one past an
        // occurrence (Tue 1 Dec) and the next is Fri 4 Dec.
        assertAllDay(RecurrenceRule(frequency: .daily, interval: 3), from: (2001, 1, 1), completed: (2026, 12, 2, 10, 0),
                     lands: (2026, 12, 4), in: [cal])
        // Every 2 weeks from Mon 1 Jan 2001: 9,464 days (676 fortnights) on, Mon 30 Nov 2026 is one; next, Mon 14 Dec.
        assertAllDay(Self.everyTwoWeeks, from: (2001, 1, 1), completed: (2026, 12, 2, 10, 0), lands: (2026, 12, 14), in: [cal])
        // Walks: 311 months; a year of weekdays.
        assertAllDay(RecurrenceRule(frequency: .monthly), from: (2001, 1, 31), completed: (2026, 12, 2, 10, 0),
                     lands: (2026, 12, 31), in: [cal])
        assertAllDay(.weekdays, from: (2025, 11, 3), completed: (2026, 12, 2, 10, 0), lands: (2026, 12, 3), in: [cal])
        XCTAssertLessThan(SyncInvariantsTests.cpuSeconds() - started, 5, "four leaps, a walk of 311 months and one of 282 weekdays")
    }

    /// A rule on weekdays does not leap: "every 2 weeks on Sun and Thu at 4:30" in Santiago, due Thu 8 Jul 2027 at 00:17 and
    /// completed Thu 9 Mar 2028 at 22:09, lands where its own series goes, Sun 12 Mar 04:30. (Counted from Thursday, 9 Mar
    /// begins the 35th week, an odd one, so the fortnight itself would say Thu 16 Mar: `step` counts a week short where one
    /// began at 01:00, a midnight Santiago skips. That is the series every completion has followed; this brief keeps it.)
    func testARuleOnWeekdaysWalksItsOwnSeries() {
        let cal = Self.calendar("America/Santiago", firstWeekday: 1)
        let rule = RecurrenceRule(encoded: "weekly;2;1,5;;04:30")!
        let stored = Date(timeIntervalSince1970: 1_815_020_220)  // 2027-07-08 04:17:00 UTC
        let now = Date(timeIntervalSince1970: 1_836_263_362)     // 2028-03-10 01:09:22 UTC
        XCTAssertEqual(DayAnchor.localDay(of: stored, calendar: cal).description, "2027-07-08")
        XCTAssertEqual(DayAnchor.localDay(of: now, calendar: cal).description, "2028-03-09")
        let rolled = rule.rolledOver(from: stored, hasTime: true, now: now, calendar: cal)
        var walk = rule.nextOccurrence(after: stored, calendar: cal)
        while walk <= now { walk = rule.nextOccurrence(after: walk, calendar: cal) }
        XCTAssertEqual(rolled.due, walk)
        XCTAssertEqual(DayAnchor.localDay(of: rolled.due, calendar: cal).description, "2028-03-12")
        XCTAssertEqual(cal.dateComponents([.hour, .minute], from: rolled.due), DateComponents(hour: 4, minute: 30))
    }

    /// The leap lands where a day-by-day walk of the same series does: the same moment for a timed task, the same day for
    /// one with no time. 200 random daily and weekly rules (weekday ones walk, and are here to show it), 100 days to two
    /// years behind, in zones that change their clocks (Santiago and Havana at midnight, Lord Howe by half an hour). The
    /// one place they part, a time inside a spring gap that is not an hour, is the next test's.
    func testTheLeapLandsWhereADayByDayWalkDoes() {
        var r = SeededRandom(2080)
        let ids = ["America/New_York", "America/Santiago", "America/Havana", "Australia/Lord_Howe", "Pacific/Auckland",
                   "Europe/London"]
        var failures: [String] = []
        for i in 0..<200 {
            let cal = Self.calendar(ids[r.next(ids.count)], firstWeekday: 1 + r.next(2))
            var rule: RecurrenceRule
            switch r.next(3) {
            case 0: rule = RecurrenceRule(frequency: .daily, interval: 1 + r.next(14))
            case 1: rule = RecurrenceRule(frequency: .weekly, interval: 1 + r.next(3))
            default:
                var days = Set<Int>()
                for _ in 0..<(1 + r.next(4)) { days.insert(1 + r.next(7)) }
                rule = RecurrenceRule(frequency: .weekly, interval: 1 + r.next(3), weekdays: days)
            }
            let hasTime = r.next(2) == 0
            if hasTime { rule = rule.withTime(hour: r.next(24), minute: [0, 30, 45][r.next(3)]) }
            let day = cal.date(byAdding: .day, value: r.next(730), to: Self.at(cal, 2026, 1, 1))!
            let stored = hasTime ? (cal.date(bySettingHour: r.next(24), minute: r.next(60), second: 0, of: day) ?? day)
                                 : cal.startOfDay(for: day)
            let now = cal.date(byAdding: .day, value: 100 + r.next(630), to: stored)!.addingTimeInterval(TimeInterval(r.next(86_400)))
            let rolled = rule.rolledOver(from: stored, hasTime: hasTime, now: now, calendar: cal)
            let isFuture: (Date) -> Bool = { hasTime ? $0 > now : cal.startOfDay(for: $0) > cal.startOfDay(for: now) }
            var walk = rolled.rule.nextOccurrence(after: stored, calendar: cal)
            while !isFuture(walk) { walk = rolled.rule.nextOccurrence(after: walk, calendar: cal) }
            let same = hasTime ? rolled.due == walk
                               : DayAnchor.localDay(of: rolled.due, calendar: cal) == DayAnchor.localDay(of: walk, calendar: cal)
            if !same {
                failures.append("#\(i) \(cal.timeZone.identifier) \(rolled.rule.encoded) from \(stored) at \(now): \(rolled.due), walk \(walk)")
            }
        }
        XCTAssertTrue(failures.isEmpty, failures.joined(separator: "\n"))
    }

    /// Where a zone's spring gap is not an hour (Lord Howe skips 02:00 to 02:29, Troll 01:00 to 02:59), Foundation rebuilds
    /// a time inside it on the next day, so a step-by-step walk of a timed rule at that time puts the occurrence a day late
    /// on each such night and counts on from there. Three or more periods behind, the leap jumps those nights and lands on
    /// the cycle counted from the task's date: this pins that it does, for round 39's review's three cases (finding 1).
    /// The walk's dates are in each message: Troll Mon 7 Jun 2027, Lord Howe Mon 6 Apr 2026 and Thu 24 Jun 2027.
    func testTheLeapKeepsTheCycleWhereASpringGapIsNotAnHour() {
        typealias Moment = (Int, Int, Int, Int, Int)
        let cases: [(String, String, Moment, Moment, Moment)] = [
            // Every 5 days at 02:30 from Sat 20 Oct 2018, done Thu 3 Jun 2027 at noon: Sat 5 Jun 02:30.
            ("Antarctica/Troll", "daily;5;;;02:30", (2018, 10, 20, 2, 30), (2027, 6, 3, 12, 0), (2027, 6, 5, 2, 30)),
            // Every 2 weeks at 02:00 from Sun 31 Jul 2022, done Sun 5 Apr 2026 at 10:55: Sun 19 Apr 02:00.
            ("Australia/Lord_Howe", "weekly;2;;;02:00", (2022, 7, 31, 2, 0), (2026, 4, 5, 10, 55), (2026, 4, 19, 2, 0)),
            // Every 2 days at 02:15 from Thu 28 Feb 2013, done Tue 22 Jun 2027 at 16:28: Wed 23 Jun 02:15.
            ("Australia/Lord_Howe", "daily;2;;;02:15", (2013, 2, 28, 2, 15), (2027, 6, 22, 16, 28), (2027, 6, 23, 2, 15)),
        ]
        for (zone, encoded, from, done, lands) in cases {
            let cal = Self.calendar(zone, firstWeekday: 1)
            let rule = RecurrenceRule(encoded: encoded)!
            let due = Self.at(cal, from.0, from.1, from.2, from.3, from.4)
            let now = Self.at(cal, done.0, done.1, done.2, done.3, done.4)
            var walk = rule.nextOccurrence(after: due, calendar: cal)
            while walk <= now { walk = rule.nextOccurrence(after: walk, calendar: cal) }
            let rolled = rule.rolledOver(from: due, hasTime: true, now: now, calendar: cal)
            XCTAssertEqual(rolled.due, Self.at(cal, lands.0, lands.1, lands.2, lands.3, lands.4),
                           "\(zone) \(encoded): the cycle counted from the task's date; a step-by-step walk gives \(walk)")
            XCTAssertEqual(rolled.rule.encoded, encoded, "\(zone): the stored rule is unchanged")
        }
    }

    // MARK: - Item 1, at random: on time is exactly 0.9.21; overdue is the first future member of the series

    /// 0.9.21's `nextDueDate`, copied from the v0.9.21 tag line for line (only its name and the rule as an argument).
    static func legacyNextDueDate(_ rule: RecurrenceRule, from due: Date, now: Date, calendar: Calendar) -> Date {
        let today = calendar.startOfDay(for: now)
        var next = rule.nextOccurrence(after: due, calendar: calendar)
        var guardCount = 0
        while calendar.startOfDay(for: next) < today && guardCount < 1000 {
            next = rule.nextOccurrence(after: next, calendar: calendar)
            guardCount += 1
        }
        return next
    }

    /// 0.9.21's `TaskActions.toggleCompletion` roll-over (lines 150-154 of the tag), with `legacyNextDueDate`: the date and
    /// the rule it stores (nil when it stores none).
    static func legacyRoll(_ rule: RecurrenceRule, stored: Date, hasTime: Bool, now: Date,
                           calendar: Calendar) -> (due: Date, stores: String?) {
        let due = hasTime ? stored : calendar.startOfDay(for: stored)
        var next = rule.anchored(to: due, calendar: calendar)
        if !hasTime || next.time == nil { next = next.timed(to: due, hasTime: hasTime, calendar: calendar) }
        let date = legacyNextDueDate(next, from: due, now: now, calendar: calendar)
        return (date, next.anchorDay != rule.anchorDay || next.time != rule.time ? next.encoded : nil)
    }

    static let randomZones = ["America/New_York", "Pacific/Auckland", "Europe/London", "Asia/Kolkata", "Pacific/Honolulu",
                              "America/Santiago", "Australia/Lord_Howe", "Pacific/Chatham"]

    /// A random rule of every shape the app stores: daily, weekly (plain, on days, every other), monthly and yearly (plain,
    /// anchored, with a place), with and without a time.
    static func randomRule(_ r: inout SeededRandom) -> RecurrenceRule {
        let interval = [1, 1, 1, 2, 3, 4, 6, 12][r.next(8)]
        var rule: RecurrenceRule
        switch r.next(9) {
        case 0, 1: rule = RecurrenceRule(frequency: .daily, interval: interval)
        case 2: rule = RecurrenceRule(frequency: .weekly, interval: interval)
        case 3, 4:
            var days = Set<Int>()
            for _ in 0..<(1 + r.next(4)) { days.insert(1 + r.next(7)) }
            rule = RecurrenceRule(frequency: .weekly, interval: [1, 1, 2, 3][r.next(4)], weekdays: days)
        case 5: rule = RecurrenceRule(frequency: .monthly, interval: interval, anchorDay: r.next(3) == 0 ? nil : 28 + r.next(4))
        case 6:
            let places: [RecurrenceRule.Place] = [.day(1 + r.next(31)), .lastDay,
                                                  .weekday(1 + r.next(7), ordinal: [1, 2, 3, 4, 5, -1][r.next(6)])]
            rule = RecurrenceRule(frequency: .monthly, interval: [1, 1, 2, 3][r.next(4)], place: places[r.next(3)])
        case 7: rule = RecurrenceRule(frequency: .yearly, interval: [1, 1, 2][r.next(3)], anchorDay: r.next(2) == 0 ? nil : 29)
        default:
            let month = 1 + r.next(12)
            rule = RecurrenceRule(frequency: .yearly, place: .date(month: month, day: 1 + r.next(month == 2 ? 29 : 30)))
        }
        if r.next(3) == 0 { rule = rule.withTime(hour: r.next(24), minute: [0, 15, 30, 45, 59][r.next(5)]) }
        return rule
    }

    /// 4,000 random completions (a wider run of 0.9.21's own core beside this one, 20,000 cases over thirty years of
    /// lateness, is brief 208's report). On time: date and stored rule exactly 0.9.21's. Overdue: 0.9.21's own series
    /// walked on from 0.9.21's answer to its first occurrence in the future, the stored rule unchanged.
    func testOnTimeCompletionsAreExactly0921AndOverdueOnesTheFirstFutureMember() {
        var r = SeededRandom(208)
        var onTime = 0, overdue = 0, moved = 0
        var failures: [String] = []
        for i in 0..<4000 {
            let cal = Self.calendar(Self.randomZones[r.next(Self.randomZones.count)], firstWeekday: 1 + r.next(2))
            let rule = Self.randomRule(&r)
            let hasTime = r.next(2) == 0
            // A day from 2026 to 2028, stored as an anchor or a local midnight, or a moment on it.
            let day = cal.date(byAdding: .day, value: r.next(3 * 365), to: Self.at(cal, 2026, 1, 1))!
            let parts = cal.dateComponents([.year, .month, .day], from: day)
            let stored: Date
            if hasTime {
                stored = cal.date(bySettingHour: r.next(24), minute: r.next(60), second: 0, of: day) ?? day
            } else if r.next(2) == 0 {
                stored = DayAnchor.anchor(of: DayAnchor.Day(year: parts.year!, month: parts.month!, day: parts.day!))
            } else {
                stored = cal.startOfDay(for: day)
            }
            // Completed on the task's own day, up to 40 days early or up to 45 days late, at any minute.
            let offsetDays = [0, -(1 + r.next(40)), 1 + r.next(45)][r.next(3)]
            let nowDay = cal.date(byAdding: .day, value: offsetDays, to: cal.startOfDay(for: stored))!
            let now = nowDay.addingTimeInterval(TimeInterval(r.next(86_400)))

            let new = rule.rolledOver(from: stored, hasTime: hasTime, now: now, calendar: cal)
            let old = Self.legacyRoll(rule, stored: stored, hasTime: hasTime, now: now, calendar: cal)
            let label = "#\(i) \(cal.timeZone.identifier) \(rule.encoded) hasTime=\(hasTime) stored=\(stored) now=\(now)"
            // The rule stored is 0.9.21's in every case: the skip changes only the date.
            let stores = new.rule.anchorDay != rule.anchorDay || new.rule.time != rule.time ? new.rule.encoded : nil
            if stores != old.stores { failures.append("\(label): stores \(stores ?? "nil"), 0.9.21 \(old.stores ?? "nil")") }

            let due = hasTime ? stored : cal.startOfDay(for: stored)
            let isOverdue = hasTime ? now > due : cal.startOfDay(for: now) > due
            let isFuture: (Date) -> Bool = { hasTime ? $0 > now : cal.startOfDay(for: $0) > cal.startOfDay(for: now) }
            if !isOverdue {
                onTime += 1
                if new.due != old.due { failures.append("\(label): on time, \(new.due) where 0.9.21 gave \(old.due)") }
                continue
            }
            overdue += 1
            // 0.9.21's answer is a member of the series on or after today; the first member in the future is it or one
            // after it, walked here with the rule 0.9.21 rolled with (`legacyRoll` stores no other).
            var expected = old.due
            while !isFuture(expected) { expected = new.rule.nextOccurrence(after: expected, calendar: cal) }
            if new.due != expected { failures.append("\(label): overdue, \(new.due) where the series' first future one is \(expected)") }
            if new.due != old.due { moved += 1 }
        }
        XCTAssertTrue(failures.isEmpty, "\(failures.count) of 4000:\n" + failures.prefix(20).joined(separator: "\n"))
        // Enough of each to mean something.
        XCTAssertGreaterThan(onTime, 1500)
        XCTAssertGreaterThan(overdue, 1000)
        XCTAssertGreaterThan(moved, 100)
        print("OverdueRepeatTests: \(onTime) on time held equal to 0.9.21; \(overdue) overdue, \(moved) of them moved")
    }
}
