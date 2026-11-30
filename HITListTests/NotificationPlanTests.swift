import XCTest
import UserNotifications
import SwiftData
import HITListCore
@testable import HITList

final class NotificationPlanTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    /// Wednesday 2026-10-28 09:00 in New York.
    private lazy var now = calendar.date(from: DateComponents(year: 2026, month: 10, day: 28, hour: 9))!

    private func item(_ title: String, in offset: TimeInterval?, timed: Bool = true, done: Bool = false,
                      priority: Priority = .p4, project: String? = nil, updated: TimeInterval = -86_400) -> NotificationPlan.Item {
        NotificationPlan.Item(id: UUID(), title: title, projectName: project, priority: priority,
                              dueDate: offset.map { now.addingTimeInterval($0) }, hasDueTime: timed, isCompleted: done,
                              updatedAt: now.addingTimeInterval(updated))
    }

    private func plan(_ items: [NotificationPlan.Item], limit: Int = 60, alreadyScheduled: Set<String> = []) -> NotificationPlan {
        NotificationPlan.make(tasks: items, now: now, limit: limit, alreadyScheduled: alreadyScheduled, calendar: calendar)
    }

    private let hour: TimeInterval = 3600

    /// 14 calendar days ahead. From this `now` that spans the Nov 1 DST change, so it is 14 × 24 h + 1 h.
    private var horizon: TimeInterval {
        calendar.date(byAdding: .day, value: 14, to: now)!.timeIntervalSince(now)
    }

    // MARK: Candidates

    func testExcludesCompletedUntimedUndatedAndBeyondHorizon() {
        let keep = item("keep", in: hour)
        let result = plan([
            keep,
            item("done", in: hour, done: true),
            item("untimed", in: hour, timed: false),
            item("no date", in: nil),
            item("past horizon", in: horizon + 60),
            item("long overdue", in: -2 * hour),
        ])
        XCTAssertEqual(result.requests.map(\.title), ["keep"])
        XCTAssertEqual(result.requests.first?.identifier, keep.id.uuidString)
        XCTAssertEqual(result.requests.first?.triggerDate, now.addingTimeInterval(hour))
        XCTAssertEqual(result.requests.first?.kind, .due)
        XCTAssertEqual(result.droppedCount, 0)
    }

    func testHorizonIsFourteenCalendarDays() {
        XCTAssertEqual(horizon, 14 * 24 * hour + hour)
        let result = plan([item("inside", in: horizon - 60), item("at horizon", in: horizon)])
        XCTAssertEqual(result.requests.map(\.title), ["inside"])
    }

    func testOrdersByDueDateThenPriority() {
        let result = plan([
            item("later", in: 3 * hour),
            item("soon p4", in: hour),
            item("soon p1", in: hour, priority: .p1),
            item("soonest", in: 60),
        ])
        XCTAssertEqual(result.requests.map(\.title), ["soonest", "soon p1", "soon p4", "later"])
    }

    // MARK: Cap and summary

    func testCapKeepsSoonestSixtyAndAddsSummaryAtFirstDroppedDueTime() {
        // 65 tasks, one per minute starting in 10 minutes, all today, shuffled.
        let items = (0..<65).map { item("t\($0)", in: 600 + Double($0) * 60) }.shuffled()
        let result = plan(items)
        XCTAssertEqual(result.requests.count, 61)
        XCTAssertEqual(result.droppedCount, 5)
        XCTAssertEqual(result.requests.prefix(60).map(\.title), (0..<60).map { "t\($0)" })
        let summary = result.requests.last!
        XCTAssertEqual(summary.kind, .summary)
        XCTAssertEqual(summary.identifier, NotificationPlan.summaryIdentifier)
        XCTAssertNil(summary.taskID)
        XCTAssertEqual(summary.triggerDate, now.addingTimeInterval(600 + 60 * 60))
        XCTAssertEqual(summary.body, "5 more tasks due later today")
    }

    func testSummaryCountsThatDayAndMentionsTheRest() {
        let tomorrow = 24 * hour
        let result = plan([item("a", in: hour), item("b", in: 2 * hour), item("c", in: 3 * hour), item("d", in: tomorrow)], limit: 2)
        XCTAssertEqual(result.requests.map(\.title), ["a", "b", "More tasks due"])
        XCTAssertEqual(result.requests.last?.body, "1 more task due later today · 1 more after that")
        XCTAssertEqual(result.requests.last?.triggerDate, now.addingTimeInterval(3 * hour))
    }

    func testNoSummaryAtOrUnderTheLimit() {
        let result = plan((0..<60).map { item("t\($0)", in: hour + Double($0)) })
        XCTAssertEqual(result.requests.count, 60)
        XCTAssertFalse(result.requests.contains { $0.kind == .summary })
    }

    // MARK: Content

    func testBodyShowsProjectAndPriorityAsBefore() {
        let result = plan([
            item("both", in: hour, priority: .p1, project: "Work"),
            item("project only", in: 2 * hour, project: "Home"),
            item("neither", in: 3 * hour),
        ])
        XCTAssertEqual(result.requests.map(\.body), ["Work · P1", "Home", ""])
    }

    func testTaskThatSyncedInLateGetsOneImmediateOverdueReminder() {
        let late = item("late", in: -10 * 60, priority: .p2, project: "Work")
        let result = plan([late])
        XCTAssertEqual(result.requests.count, 1)
        XCTAssertEqual(result.requests[0].kind, .overdue)
        XCTAssertEqual(result.requests[0].triggerDate, now)
        XCTAssertEqual(result.requests[0].dueDate, now.addingTimeInterval(-10 * 60))
        XCTAssertEqual(result.requests[0].body, "Overdue · Work · P2")

        // Once scheduled here, it is not announced again.
        let key = NotificationPlan.ledgerKey(taskID: late.id, dueDate: late.dueDate!)
        XCTAssertEqual(result.requests[0].ledgerKey, key)
        XCTAssertTrue(plan([late], alreadyScheduled: [key]).requests.isEmpty)
    }

    func testTaskEnteredAfterItsDueTimeIsNotAnnounced() {
        XCTAssertTrue(plan([item("typed in late", in: -10 * 60, updated: -60)]).requests.isEmpty)
    }

    func testOverdueRemindersSortFirstAndCountTowardTheLimit() {
        let result = plan([item("future", in: hour), item("late", in: -60)], limit: 1)
        XCTAssertEqual(result.requests.map(\.title), ["late", "More tasks due"])
    }

    // MARK: Reminder offsets

    private func item(_ title: String, in offset: TimeInterval, remindMinutesBefore minutes: Int?,
                      updated: TimeInterval = -86_400) -> NotificationPlan.Item {
        var result = item(title, in: offset, updated: updated)
        result.reminderOffsetMinutes = minutes
        return result
    }

    func testHaircutTomorrow11amWith15MinOffsetFiresAt1045() throws {
        // "Haircut tom 11am p1 !15mb", typed at 9:00 on Wednesday, through the real parser.
        let parsed = QuickAddParser(now: now, calendar: calendar).parse("Haircut tom 11am p1 !15mb")
        let haircut = NotificationPlan.Item(id: UUID(), title: parsed.title, projectName: nil, priority: parsed.priority,
                                            dueDate: parsed.dueDate, hasDueTime: parsed.hasDueTime, isCompleted: false,
                                            updatedAt: now, reminderOffsetMinutes: parsed.reminderOffsetMinutes)
        let request = try XCTUnwrap(plan([haircut]).requests.first)
        XCTAssertEqual(request.kind, .due)
        XCTAssertEqual(request.title, "in 15 min · Haircut")
        XCTAssertEqual(request.body, "P1")
        XCTAssertEqual(request.dueDate, calendar.date(from: DateComponents(year: 2026, month: 10, day: 29, hour: 11)))
        let fire = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: request.triggerDate)
        XCTAssertEqual(fire, DateComponents(year: 2026, month: 10, day: 29, hour: 10, minute: 45))
        let trigger = NotificationScheduler.calendarTrigger(for: request.triggerDate, calendar: calendar)
        XCTAssertEqual(trigger.dateComponents.hour, 10)
        XCTAssertEqual(trigger.dateComponents.minute, 45)
    }

    func testOffsetCopyForHoursAndDaysAndNoneAtTheDueTime() {
        let result = plan([
            item("Flight", in: 3 * 24 * hour, remindMinutesBefore: 24 * 60),
            item("Call", in: 5 * hour, remindMinutesBefore: 60),
            item("Plain", in: 6 * hour, remindMinutesBefore: nil),
            item("At time", in: 7 * hour, remindMinutesBefore: 0),
        ])
        XCTAssertEqual(result.requests.map(\.title), ["in 1 hour · Call", "Plain", "At time", "in 1 day · Flight"])
        XCTAssertEqual(result.requests.map(\.triggerDate), [4 * hour, 6 * hour, 7 * hour, 2 * 24 * hour].map(now.addingTimeInterval))
    }

    func testOffsetPastButDueAheadFiresNowOnce() throws {
        // Due in 10 minutes with a 15-minute offset: the offset moment is gone, so remind now.
        let soon = item("Haircut", in: 10 * 60, remindMinutesBefore: 15, updated: -60)
        let request = try XCTUnwrap(plan([soon]).requests.first)
        XCTAssertEqual(request.kind, .early)
        XCTAssertEqual(request.triggerDate, now)
        XCTAssertEqual(request.title, "in 10 min · Haircut")
        XCTAssertEqual(request.body, "", "not overdue")
        // Once it has gone out, a later pass inside the window doesn't repeat it.
        let key = try XCTUnwrap(request.ledgerKey)
        XCTAssertEqual(key, NotificationPlan.ledgerKey(taskID: soon.id, dueDate: now.addingTimeInterval(-5 * 60)))
        XCTAssertTrue(plan([soon], alreadyScheduled: [key]).requests.isEmpty)
    }

    func testScheduledOffsetReminderIsNotRepeatedInsideTheWindow() throws {
        // Scheduled for 8:45 (due 9:00, 15 min before); now it's 8:50 and it has gone out.
        let task = item("Standup", in: 10 * 60, remindMinutesBefore: 15)
        let scheduledAt = NotificationPlan.ledgerKey(taskID: task.id, dueDate: now.addingTimeInterval(-5 * 60))
        XCTAssertTrue(plan([task], alreadyScheduled: [scheduledAt]).requests.isEmpty)
    }

    func testBothPassedFollowsTheLateGraceRule() throws {
        // Due 10 minutes ago with a 15-minute offset, set up long before, never scheduled here: overdue now.
        let late = item("Pills", in: -10 * 60, remindMinutesBefore: 15)
        let request = try XCTUnwrap(plan([late]).requests.first)
        XCTAssertEqual(request.kind, .overdue)
        XCTAssertEqual(request.triggerDate, now)
        XCTAssertEqual(request.title, "Pills")
        XCTAssertEqual(request.body, "Overdue")
        // Its offset reminder was scheduled here: not announced again.
        let offsetKey = NotificationPlan.ledgerKey(taskID: late.id, dueDate: now.addingTimeInterval(-25 * 60))
        XCTAssertTrue(plan([late], alreadyScheduled: [offsetKey]).requests.isEmpty)
        // Typed in after the due time: the user knows.
        XCTAssertTrue(plan([item("Typed late", in: -10 * 60, remindMinutesBefore: 15, updated: -60)]).requests.isEmpty)
        // Beyond the grace window: nothing.
        XCTAssertTrue(plan([item("Old", in: -2 * hour, remindMinutesBefore: 15)]).requests.isEmpty)
    }

    func testChangingTheOffsetReplacesThePendingRequest() {
        let base = item("Dentist", in: 5 * hour)
        var offset = base
        offset.reminderOffsetMinutes = 30
        let before = plan([base]).requests[0]
        let after = plan([offset]).requests[0]
        XCTAssertEqual(before.identifier, after.identifier)
        XCTAssertNotEqual(before.fingerprint, after.fingerprint)
        XCTAssertEqual(plan([offset]).diff(pending: [before.identifier: before.fingerprint]).add, [after])
        // No offset: the request (and its ledger key) is exactly build 4's.
        XCTAssertEqual(before.triggerDate, base.dueDate)
        XCTAssertEqual(before.ledgerKey, NotificationPlan.ledgerKey(taskID: base.id, dueDate: base.dueDate!))
    }

    func testOffsetsOrderByWhenTheyFire() {
        let result = plan([item("later due, earlier reminder", in: 3 * hour, remindMinutesBefore: 180 - 30),
                           item("sooner due", in: hour, remindMinutesBefore: nil)])
        XCTAssertEqual(result.requests.map(\.triggerDate), [now.addingTimeInterval(30 * 60), now.addingTimeInterval(hour)])
    }

    // MARK: Default reminder offset (Settings)

    func testDefaultOffsetAppliesToTasksWithoutTheirOwn() throws {
        let plain = item("Dentist", in: 5 * hour, remindMinutesBefore: nil)
        let result = NotificationPlan.make(tasks: [plain], now: now, defaultOffsetMinutes: 15, calendar: calendar)
        let request = try XCTUnwrap(result.requests.first)
        XCTAssertEqual(request.triggerDate, now.addingTimeInterval(5 * hour - 15 * 60))
        XCTAssertEqual(request.title, "in 15 min · Dentist")
        XCTAssertEqual(request.dueDate, plain.dueDate)
    }

    /// A task's own reminder moment that is the due-time reminder's moment goes out once, as that request: "Call mom 5pm
    /// !5pm", "Standup every weekday at 9am !9am", Later on the hour (the second review of brief 175: two banners for one
    /// moment). A moment of its own at another time still goes out beside it.
    func testAReminderMomentOnTheDueTimeRemindersMomentIsOneBanner() {
        var call = item("Call mom", in: 8 * hour)
        call.reminderDate = now.addingTimeInterval(8 * hour)
        var flight = item("Flight", in: 5 * hour, remindMinutesBefore: 60)
        flight.reminderDate = now.addingTimeInterval(4 * hour)
        var pack = item("Pack", in: 8 * hour)
        pack.reminderDate = now.addingTimeInterval(7 * hour)
        let result = plan([call, flight, pack])
        XCTAssertEqual(result.requests.filter { $0.taskID == call.id }.map(\.kind), [.due])
        XCTAssertEqual(result.requests.filter { $0.taskID == flight.id }.map(\.kind), [.due], "the offset's moment too")
        XCTAssertEqual(result.requests.filter { $0.taskID == pack.id }.map(\.kind), [.reminder, .due])
        // With Settings' default making the due-time one earlier, the moment is its own again.
        let withDefault = NotificationPlan.make(tasks: [call], now: now, defaultOffsetMinutes: 15, calendar: calendar)
        XCTAssertEqual(withDefault.requests.map(\.kind), [.due, .reminder])
    }

    /// The system's centre and the ledger as `NotificationScheduler.performReschedule` keeps them, pass by pass: a pending
    /// request goes off at its time; a pass removes what the plan no longer wants, adds what is new or changed (one whose
    /// time has come goes off at once), records each wanted request's ledger key and prunes the ledger. `banners` is
    /// every notification that went out, by identifier and when.
    private struct Centre {
        var pending: [String: (trigger: Date, fingerprint: String)] = [:]
        var ledger: Set<String> = []
        var banners: [(identifier: String, at: Date)] = []

        /// `defaultOffset` is Settings → Default reminder, applied to the items before the plan as the scheduler does.
        mutating func pass(_ items: [NotificationPlan.Item], at time: Date, calendar: Calendar,
                           arrivals: [UUID: NotificationPlan.Arrival] = [:], defaultOffset: Int = 0) {
            let items = items.map { $0.withDefaultOffset(defaultOffset) }
            for (id, request) in pending.sorted(by: { $0.value.trigger < $1.value.trigger }) where request.trigger <= time {
                banners.append((id, request.trigger))
                pending[id] = nil
            }
            let plan = NotificationPlan.make(tasks: items, now: time, alreadyScheduled: ledger, calendar: calendar,
                                             arrivals: arrivals)
            let diff = plan.diff(pending: pending.mapValues(\.fingerprint))
            for id in diff.remove { pending[id] = nil }
            for request in diff.add {
                if request.triggerDate <= time { banners.append((request.identifier, time)); pending[request.identifier] = nil }
                else { pending[request.identifier] = (request.triggerDate, request.fingerprint) }
            }
            ledger = NotificationPlan.prunedLedger(ledger.union(plan.requests.compactMap(\.ledgerKey))
                                                    .union(plan.requests.flatMap(\.standsFor)), now: time)
        }
    }

    /// Round 37, brief 181 (the review's finding 1): a reminder moment the due-time request stood in for rings once. Each
    /// typed form is planned an hour before its moment, goes off at it, and is planned again ten minutes after (the app
    /// comes forward, an import, any save) with the first pass's ledger: nothing more goes out. Before, the second pass
    /// found the due request spent, so the moment was its own again, passed the late rule and rang a second time.
    func testAMomentTheDueRequestStoodInForRingsOnceWhenPlannedAgainAfterIt() throws {
        let wednesday5pm = calendar.date(from: DateComponents(year: 2026, month: 10, day: 28, hour: 17))!
        let thursday9am = calendar.date(from: DateComponents(year: 2026, month: 10, day: 29, hour: 9))!
        let wednesday2pm = calendar.date(from: DateComponents(year: 2026, month: 10, day: 28, hour: 14))!
        func task(_ title: String, due: Date, offset: Int?, remindAt: Date, typed: Date) -> NotificationPlan.Item {
            NotificationPlan.Item(id: UUID(), title: title, projectName: nil, priority: .p4, dueDate: due, hasDueTime: true,
                                  isCompleted: false, updatedAt: typed, reminderOffsetMinutes: offset, reminderDate: remindAt)
        }
        let forms: [(String, NotificationPlan.Item)] = [
            // "Call mom 5pm !5pm" typed at 4: an explicit 0 ("at the time of the task") and a clock moment on it.
            ("Call mom 5pm !5pm", task("Call mom", due: wednesday5pm, offset: 0, remindAt: wednesday5pm,
                                         typed: wednesday5pm.addingTimeInterval(-hour))),
            // "Standup every weekday at 9am !9am" typed the evening before: no offset of its own.
            ("Standup every weekday at 9am !9am", task("Standup", due: thursday9am, offset: nil, remindAt: thursday9am,
                                                        typed: thursday9am.addingTimeInterval(-12 * hour))),
            // "Dentist 2pm" and Later, which lands on the hour that is the task's own time.
            ("Later on the hour", task("Dentist", due: wednesday2pm, offset: nil, remindAt: wednesday2pm,
                                        typed: wednesday2pm.addingTimeInterval(-2 * hour))),
            // "Pick up Sam 6pm !60mb" with a moment at the offset's minute: the second pass is inside the offset window.
            ("!60mb and a moment on it", task("Pick up Sam", due: wednesday5pm.addingTimeInterval(hour), offset: 60,
                                              remindAt: wednesday5pm, typed: wednesday5pm.addingTimeInterval(-hour))),
        ]
        for (form, item) in forms {
            let moment = try XCTUnwrap(item.reminderDate)
            var centre = Centre()
            centre.pass([item], at: moment.addingTimeInterval(-hour), calendar: calendar)
            XCTAssertEqual(Array(centre.pending.keys), [item.id.uuidString], "\(form): one request, the due-time one")
            XCTAssertEqual(centre.ledger, [NotificationPlan.ledgerKey(taskID: item.id, dueDate: moment),
                                           NotificationPlan.reminderLedgerKey(taskID: item.id, at: moment)],
                           "\(form): the due request's key and the moment's it stands for, each in 0.9.19's form")
            centre.pass([item], at: moment.addingTimeInterval(10 * 60), calendar: calendar)
            XCTAssertEqual(centre.banners.map(\.identifier), [item.id.uuidString], "\(form): one banner")
            XCTAssertEqual(centre.banners.map(\.at), [moment], "\(form): at its moment")
            // And a ledger 0.9.19 wrote (the due-time key only), read by the first pass after the update.
            var updated = Centre(ledger: [NotificationPlan.ledgerKey(taskID: item.id, dueDate: moment)])
            updated.pass([item], at: moment.addingTimeInterval(10 * 60), calendar: calendar)
            XCTAssertTrue(updated.banners.isEmpty, "\(form): nothing after an update from 0.9.19")
        }
        // The same minute is the same moment, as a banner shows it: a moment 30 seconds into 5:00 ("!In 15 minutes" picked
        // at 4:45:30) goes out as the 5 pm request, once.
        let halfMinute = task("Call mom", due: wednesday5pm, offset: 0, remindAt: wednesday5pm.addingTimeInterval(30),
                              typed: wednesday5pm.addingTimeInterval(-hour))
        var centre = Centre()
        centre.pass([halfMinute], at: wednesday5pm.addingTimeInterval(-15 * 60), calendar: calendar)
        centre.pass([halfMinute], at: wednesday5pm.addingTimeInterval(10 * 60), calendar: calendar)
        XCTAssertEqual(centre.banners.map(\.identifier), [halfMinute.id.uuidString], "one banner in the same minute")
        XCTAssertEqual(centre.banners.map(\.at), [wednesday5pm])
    }

    /// Finding 1, the ledger's half: a moment a due-time request went out for is known to have gone out, even when the
    /// task's time has moved since (on another device, synced in after the moment): no late banner for it.
    func testAMomentADueRequestWentOutForIsNotAnnouncedLateAfterTheTimeMoves() {
        let fivePm = calendar.date(from: DateComponents(year: 2026, month: 10, day: 28, hour: 17))!
        var call = NotificationPlan.Item(id: UUID(), title: "Call mom", projectName: nil, priority: .p4, dueDate: fivePm,
                                         hasDueTime: true, isCompleted: false, updatedAt: fivePm.addingTimeInterval(-hour),
                                         reminderOffsetMinutes: 0, reminderDate: fivePm)
        var centre = Centre()
        centre.pass([call], at: fivePm.addingTimeInterval(-hour), calendar: calendar)
        // At 4:30 the other device moves the call to 7 pm; this one hears of it at 5:10, after its own banner at 5.
        call.dueDate = fivePm.addingTimeInterval(2 * hour)
        call.updatedAt = fivePm.addingTimeInterval(-30 * 60)
        centre.pass([call], at: fivePm.addingTimeInterval(10 * 60), calendar: calendar)
        XCTAssertEqual(centre.banners.map(\.at), [fivePm], "the 5 pm one, and no second for the same moment")
        XCTAssertEqual(Array(centre.pending.keys), [call.id.uuidString], "7 pm is still to come")
    }

    /// Finding 1 on the arrival path: a late capture whose offset moment and clock moment are the same minute rings once,
    /// on arrival, and not again at the next pass. Inside the offset window ("Call Sam at 3:30, remind me 30 minutes
    /// before, remind me at 3", said 2:55, taken 3:10) and past the due time (the same at 3 with "30 minutes before" and
    /// "at 2:30", said 2:00, taken 3:10).
    func testALateCaptureWhoseOffsetAndClockMomentsAreOneMinuteRingsOnce() {
        func at(_ hour: Int, _ minute: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 10, day: 28, hour: hour, minute: minute))!
        }
        let cases: [(String, due: Date, said: Date)] = [("inside the offset window", at(15, 30), at(14, 55)),
                                                        ("past the due time", at(15, 0), at(14, 0))]
        for (name, due, said) in cases {
            let arrived = at(15, 10)
            let moment = due.addingTimeInterval(-30 * 60)
            let sam = NotificationPlan.Item(id: UUID(), title: "Call Sam", projectName: nil, priority: .p4, dueDate: due,
                                            hasDueTime: true, isCompleted: false, updatedAt: arrived,
                                            reminderOffsetMinutes: 30, reminderDate: moment)
            let arrivals = [sam.id: NotificationPlan.Arrival(taskID: sam.id, saidAt: said, arrivedAt: arrived)]
            var centre = Centre()
            centre.pass([sam], at: arrived, calendar: calendar, arrivals: arrivals)
            XCTAssertEqual(centre.banners.map(\.at), [arrived], "\(name): on arrival")
            centre.pass([sam], at: arrived.addingTimeInterval(5 * 60), calendar: calendar, arrivals: arrivals)
            centre.pass([sam], at: arrived.addingTimeInterval(20 * 60), calendar: calendar, arrivals: arrivals)
            XCTAssertEqual(centre.banners.map(\.at), [arrived], "\(name): once")
        }
    }

    /// Round 36's arrival rules that no test held (round 37's table, brief 181): a capture's late moment goes off on arrival
    /// only while the task is as it arrived and within the hour after; and not when this device already scheduled that
    /// moment the ordinary way (a reminder still ahead when the capture came, planned again after it went off).
    func testACapturesArrivalCountsOnlyWhileItIsAsItArrivedForAnHour() {
        func at(_ hour: Int, _ minute: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 10, day: 28, hour: hour, minute: minute))!
        }
        // "Move the car, remind me in 10 minutes", said 2:48, taken 3:00: its moment (2:58) fell in between.
        let car = NotificationPlan.Item(id: UUID(), title: "Move the car", projectName: nil, priority: .p4, dueDate: nil,
                                        hasDueTime: false, isCompleted: false, updatedAt: at(15, 0), reminderDate: at(14, 58))
        let arrivals = [car.id: NotificationPlan.Arrival(taskID: car.id, saidAt: at(14, 48), arrivedAt: at(15, 0))]
        func requests(_ item: NotificationPlan.Item, at time: Date, ledger: Set<String> = []) -> [NotificationPlan.Request.Kind] {
            NotificationPlan.make(tasks: [item], now: time, alreadyScheduled: ledger, calendar: calendar, arrivals: arrivals)
                .requests.map(\.kind)
        }
        XCTAssertEqual(requests(car, at: at(15, 0)), [.reminder], "on arrival")
        var edited = car
        edited.updatedAt = at(15, 1)
        XCTAssertEqual(requests(edited, at: at(15, 2)), [], "edited since it arrived: planned as typed")
        XCTAssertEqual(requests(car, at: at(16, 0)), [], "an hour after it arrived: planned as typed")

        // Said 2:48 with "remind me in 15 minutes", taken 2:50: the moment (3:03) was still ahead and was scheduled.
        var ahead = car
        ahead.reminderDate = at(15, 3)
        ahead.updatedAt = at(14, 50)
        let aheadArrivals = [ahead.id: NotificationPlan.Arrival(taskID: ahead.id, saidAt: at(14, 48), arrivedAt: at(14, 50))]
        let first = NotificationPlan.make(tasks: [ahead], now: at(14, 50), calendar: calendar, arrivals: aheadArrivals)
        XCTAssertEqual(first.requests.map(\.triggerDate), [at(15, 3)])
        let again = NotificationPlan.make(tasks: [ahead], now: at(15, 10), alreadyScheduled: Set(first.requests.compactMap(\.ledgerKey)),
                                          calendar: calendar, arrivals: aheadArrivals)
        XCTAssertTrue(again.requests.isEmpty, "it went off at 3:03; the arrival does not ring it again")

        // A moment before the words is not one that fell between them and the arrival: "Call Sam at 3" said at 3:00:40 and
        // taken at 3:10 is planned as if typed then (after its time: nothing).
        let sam = NotificationPlan.Item(id: UUID(), title: "Call Sam", projectName: nil, priority: .p4, dueDate: at(15, 0),
                                        hasDueTime: true, isCompleted: false, updatedAt: at(15, 10))
        let samArrival = [sam.id: NotificationPlan.Arrival(taskID: sam.id, saidAt: at(15, 0).addingTimeInterval(40),
                                                           arrivedAt: at(15, 10))]
        XCTAssertTrue(NotificationPlan.make(tasks: [sam], now: at(15, 10), calendar: calendar, arrivals: samArrival).requests.isEmpty,
                      "said after its time: as typed")

        // Remembered under its arrival, not its moment: "remind me in an hour" said at noon and taken at 3:10 goes off on
        // arrival and not again at 3:15, though its moment (1:00) is past the hour the ledger keeps moments for.
        let pills = NotificationPlan.Item(id: UUID(), title: "Pills", projectName: nil, priority: .p4, dueDate: nil,
                                          hasDueTime: false, isCompleted: false, updatedAt: at(15, 10), reminderDate: at(13, 0))
        let pillsArrival = [pills.id: NotificationPlan.Arrival(taskID: pills.id, saidAt: at(12, 0), arrivedAt: at(15, 10))]
        var centre = Centre()
        centre.pass([pills], at: at(15, 10), calendar: calendar, arrivals: pillsArrival)
        centre.pass([pills], at: at(15, 15), calendar: calendar, arrivals: pillsArrival)
        XCTAssertEqual(centre.banners.map(\.at), [at(15, 10)], "once, on arrival")
    }

    // MARK: Round 37, brief 181, round 2 (the breaking review)

    private func at(_ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: 28, hour: hour, minute: minute, second: second))!
    }

    /// Finding 1: a moment the due request stood in for is known as gone whatever happens to Settings → Default reminder
    /// after the banner. "Call mom 5pm" with "!4pm": its 4 pm reminder snoozed at 16:00:20 is 17:00:20, which the 5 pm
    /// request stands for; at 17:05 the default becomes 15 minutes, so the due-time moment is 16:45, and the snoozed
    /// moment would be its own again, late and unannounced: before, a second "Call mom" at 17:05. And the same with the
    /// due request snoozed (its time 17:00:20) beside an exact "!5pm".
    func testAMomentTheDueRequestStoodInForStaysGoneWhenTheDefaultChangesAfter() {
        var call = NotificationPlan.Item(id: UUID(), title: "Call mom", projectName: nil, priority: .p4, dueDate: at(17, 0),
                                         hasDueTime: true, isCompleted: false, updatedAt: at(15, 0), reminderDate: at(16, 0))
        var centre = Centre()
        centre.pass([call], at: at(15, 0), calendar: calendar)
        call.reminderDate = at(17, 0, 20)  // Snooze, from the 4 pm banner
        call.updatedAt = at(16, 0, 20)
        centre.pass([call], at: at(16, 0, 22), calendar: calendar)
        centre.pass([call], at: at(17, 5), calendar: calendar, defaultOffset: 15)
        XCTAssertEqual(centre.banners.map(\.at), [at(16, 0), at(17, 0)], "a snoozed moment: the 4 pm one and the 5 pm one")

        // "Pills 4pm": its 4 pm banner snoozed at 16:00:20 moves it to 17:00:20; at 16:30 "!5pm" is typed beside it.
        var pills = NotificationPlan.Item(id: UUID(), title: "Pills", projectName: nil, priority: .p4, dueDate: at(16, 0),
                                          hasDueTime: true, isCompleted: false, updatedAt: at(15, 0))
        var snoozed = Centre()
        snoozed.pass([pills], at: at(15, 0), calendar: calendar)
        pills.dueDate = at(17, 0, 20)
        pills.updatedAt = at(16, 0, 20)
        snoozed.pass([pills], at: at(16, 0, 22), calendar: calendar)
        pills.reminderDate = at(17, 0)
        pills.updatedAt = at(16, 30)
        snoozed.pass([pills], at: at(16, 30), calendar: calendar)
        snoozed.pass([pills], at: at(17, 5), calendar: calendar, defaultOffset: 15)
        XCTAssertEqual(snoozed.banners.map(\.at), [at(16, 0), at(17, 0, 20)], "a snoozed due time beside \"!5pm\"")

        // A ledger 0.9.19 wrote holds the 5 pm request's key and not the snoozed moment's it stood in for: the first pass
        // after the update, with the default changed, still knows the moment went out with it.
        var updated = Centre(ledger: [NotificationPlan.ledgerKey(taskID: call.id, dueDate: at(17, 0))])
        updated.pass([call], at: at(17, 5), calendar: calendar, defaultOffset: 15)
        XCTAssertTrue(updated.banners.isEmpty, "a 0.9.19 ledger")
    }

    /// Finding 1's arrival twin: "Call Sam at 3, remind me in 10 minutes" said at 14:50:30 and taken at 15:10 goes off once
    /// on arrival (the due time and the 15:00:30 moment are one); the default set to 15 minutes at 15:15 rings nothing.
    func testACapturesMomentTheDueRequestStoodInForStaysGoneWhenTheDefaultChangesAfter() {
        let sam = NotificationPlan.Item(id: UUID(), title: "Call Sam", projectName: nil, priority: .p4, dueDate: at(15, 0),
                                        hasDueTime: true, isCompleted: false, updatedAt: at(15, 10), reminderDate: at(15, 0, 30))
        let arrivals = [sam.id: NotificationPlan.Arrival(taskID: sam.id, saidAt: at(14, 50, 30), arrivedAt: at(15, 10))]
        var centre = Centre()
        centre.pass([sam], at: at(15, 10), calendar: calendar, arrivals: arrivals)
        centre.pass([sam], at: at(15, 15), calendar: calendar, arrivals: arrivals, defaultOffset: 15)
        XCTAssertEqual(centre.banners.map(\.at), [at(15, 10)], "once, on arrival")
    }

    /// Finding 2 (the supervisor's ruling): the same moment is under 60 seconds apart either way, not the same minute on
    /// the clock. A 5:00 PM task's moment at 16:59:59 or 17:00:59 is one banner, the due request's; one a whole minute
    /// away ("!4:59pm", or 17:01) is a banner of its own.
    func testTheSameMomentIsUnderAMinuteApartEitherWay() {
        for (offset, kinds) in [(-1.0, [NotificationPlan.Request.Kind.due]), (59, [.due]), (-60, [.reminder, .due]),
                                (60, [.due, .reminder])] {
            let call = NotificationPlan.Item(id: UUID(), title: "Call mom", projectName: nil, priority: .p4, dueDate: at(17, 0),
                                             hasDueTime: true, isCompleted: false, updatedAt: at(15, 0),
                                             reminderDate: at(17, 0).addingTimeInterval(offset))
            var centre = Centre()
            centre.pass([call], at: at(16, 0), calendar: calendar)
            XCTAssertEqual(NotificationPlan.make(tasks: [call], now: at(16, 0), calendar: calendar).requests.map(\.kind), kinds,
                           "\(Int(offset)) s from 5 pm")
            centre.pass([call], at: at(17, 10), calendar: calendar)
            XCTAssertEqual(centre.banners.count, kinds.count, "\(Int(offset)) s from 5 pm: rings \(kinds.count), and not again")
        }
    }

    /// The same moment is decided from the task, not from this pass's due requests (the second breaking review): a device
    /// that first plans "Call mom" (due 08:00:00, at the time, a moment at 08:00:40) at 09:00:20, with an empty ledger,
    /// finds the due time past the grace and the moment just inside it. The moment was the due request's, which this device
    /// never had to send: nothing. The same when the task was edited between the due time and the moment.
    func testAMomentIsTheDueRequestsEvenWhenThisPassHasNoDueRequest() {
        for updated in [at(7, 0), at(8, 0, 20)] {
            let call = NotificationPlan.Item(id: UUID(), title: "Call mom", projectName: nil, priority: .p4, dueDate: at(8, 0),
                                             hasDueTime: true, isCompleted: false, updatedAt: updated,
                                             reminderOffsetMinutes: 0, reminderDate: at(8, 0, 40))
            XCTAssertTrue(NotificationPlan.make(tasks: [call], now: at(9, 0, 20), calendar: calendar).requests.isEmpty,
                          "updated \(updated): no late moment of its own")
        }
    }

    /// Held by no test before (the review): a moment and the due request standing for it take one place under the limit;
    /// an untimed task's moment at its day's start, and a moment whose task is due beyond the horizon, are their own.
    func testTheRuleThatJudgesAMomentKeepsTheLimitAndItsGuards() {
        var call = item("Call mom", in: hour)
        call.reminderDate = call.dueDate
        let later = item("Later one", in: 2 * hour)
        let limited = plan([call, later], limit: 1)
        XCTAssertEqual(limited.requests.map(\.kind), [.due, .summary])
        XCTAssertEqual(limited.droppedCount, 1, "the moment took no place of its own")

        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
        var untimed = NotificationPlan.Item(id: UUID(), title: "Bins", projectName: nil, priority: .p4, dueDate: tomorrow,
                                            hasDueTime: false, isCompleted: false, updatedAt: now)
        untimed.reminderDate = tomorrow.addingTimeInterval(30)
        XCTAssertEqual(plan([untimed]).requests.map(\.kind), [.reminder], "no due request to stand for it")

        var far = item("Flight", in: horizon + 30 * 60, remindMinutesBefore: 60)
        far.reminderDate = far.remindAt
        XCTAssertEqual(plan([far]).requests.map(\.kind), [.reminder], "its due request is beyond the horizon")
    }

    func testTasksOwnOffsetWinsOverTheDefault() {
        let own = item("Flight", in: 5 * hour, remindMinutesBefore: 60)
        let explicitAtTime = item("Call", in: 6 * hour, remindMinutesBefore: 0)
        let result = NotificationPlan.make(tasks: [own, explicitAtTime], now: now, defaultOffsetMinutes: 15, calendar: calendar)
        XCTAssertEqual(result.requests.map(\.title), ["in 1 hour · Flight", "Call"])
        XCTAssertEqual(result.requests.map(\.triggerDate), [4 * hour, 6 * hour].map(now.addingTimeInterval))
    }

    func testNoDefaultIsBuildFoursPlan() {
        let tasks = [item("a", in: hour), item("b", in: 2 * hour, remindMinutesBefore: 30)]
        XCTAssertEqual(NotificationPlan.make(tasks: tasks, now: now, defaultOffsetMinutes: 0, calendar: calendar),
                       plan(tasks))
        XCTAssertEqual(tasks[0].withDefaultOffset(0), tasks[0])
        XCTAssertEqual(tasks[0].withDefaultOffset(-5), tasks[0], "never negative")
        XCTAssertEqual(tasks[0].withDefaultOffset(10).reminderOffsetMinutes, 10)
        XCTAssertEqual(tasks[1].withDefaultOffset(10).reminderOffsetMinutes, 30)
    }

    func testChangingTheDefaultReplacesThePendingRequest() {
        let task = item("Standup", in: 3 * hour)
        let before = plan([task]).requests[0]
        let after = NotificationPlan.make(tasks: [task], now: now, defaultOffsetMinutes: 10, calendar: calendar).requests[0]
        XCTAssertEqual(before.identifier, after.identifier)
        XCTAssertNotEqual(before.fingerprint, after.fingerprint)
    }

    // MARK: Morning summary (Settings)

    private func task(_ title: String, day: Int, hour: Int? = nil, minute: Int = 0, done: Bool = false,
                      priority: Priority = .p4) -> NotificationPlan.Item {
        let date = calendar.date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour ?? 0, minute: minute))!
        return NotificationPlan.Item(id: UUID(), title: title, projectName: nil, priority: priority, dueDate: date,
                                     hasDueTime: hour != nil, isCompleted: done, updatedAt: now.addingTimeInterval(-86_400))
    }

    private func summary(_ tasks: [NotificationPlan.Item], at minutes: Int = 8 * 60) -> NotificationPlan.Request? {
        NotificationPlan.summaryRequest(tasks: tasks, at: minutes, now: now, calendar: calendar,
                                        locale: Locale(identifier: "en_GB"))
    }

    /// Brief 159, item 1: the scheduler's log line gives the summary's time, never its body (which names a task).
    @MainActor
    /// Round 32: a person who gives a task a reminder is asked for notifications then, once, unless they already
    /// chose in Settings or iOS was already asked.
    func testNotificationsAreAskedForAtTheFirstReminderOnce() {
        func ask(chosen: Bool = false, asked: Bool = false, _ status: UNAuthorizationStatus = .notDetermined, reminder: Bool = true) -> Bool {
            NotificationScheduler.shouldAskAtFirstReminder(everChosen: chosen, alreadyAsked: asked, authorization: status,
                                                           hasOwnReminder: reminder)
        }
        XCTAssertTrue(ask())
        XCTAssertFalse(ask(reminder: false), "no task has a reminder of its own: nothing to ask for")
        XCTAssertFalse(ask(chosen: true), "switched on or off in Settings: the person chose")
        XCTAssertFalse(ask(asked: true), "asked once already")
        XCTAssertFalse(NotificationScheduler.shouldAskAtFirstReminder(
            everChosen: false, alreadyAsked: false, authorization: .notDetermined, hasOwnReminder: true, inFront: false),
            "woken in the background nobody can answer: a 'no' nobody gave must not switch reminders off (round 35)")
        XCTAssertFalse(ask(.denied), "iOS was asked and said no: Settings is the way")
        XCTAssertFalse(ask(.authorized))
    }

    @MainActor
    func testATaskWithAReminderOfItsOwnIsFound() throws {
        let container = ModelContainerFactory.preview()
        let context = container.mainContext
        XCTAssertFalse(NotificationScheduler.hasOwnReminder(in: context))
        context.insert(TaskItem(title: "No reminder"))
        try context.save()
        XCTAssertFalse(NotificationScheduler.hasOwnReminder(in: context))
        let done = TaskItem(title: "Done, with a reminder")
        done.reminderOffsetMinutes = 15
        done.isCompleted = true
        context.insert(done)
        try context.save()
        XCTAssertFalse(NotificationScheduler.hasOwnReminder(in: context), "a completed task's reminder asks for nothing")
        let offset = TaskItem(title: "Fifteen minutes before")
        offset.reminderOffsetMinutes = 15
        context.insert(offset)
        try context.save()
        XCTAssertTrue(NotificationScheduler.hasOwnReminder(in: context))
        context.delete(offset)
        let moment = TaskItem(title: "At a moment")
        moment.reminderDate = Date().addingTimeInterval(3600)
        context.insert(moment)
        try context.save()
        XCTAssertTrue(NotificationScheduler.hasOwnReminder(in: context))
    }

    func testTheSchedulersLineNeverCarriesTheSummarysBody() throws {
        let request = try XCTUnwrap(summary([task("Haircut", day: 29, hour: 11)]))
        XCTAssertTrue(request.body.contains("Haircut"))
        let line = NotificationScheduler.summaryLog(request, on: true)
        XCTAssertTrue(line.hasPrefix("; morning summary at "), line)
        XCTAssertFalse(line.contains("Haircut"), line)
        XCTAssertFalse(line.contains(request.body), line)
    }

    func testMorningSummaryCountsTodayAndOverdueAndNamesTheFirstTimedTask() throws {
        // It's Wednesday 9:00, so the 8:00 summary is tomorrow's (Thursday the 29th).
        let request = try XCTUnwrap(summary([
            task("Haircut", day: 29, hour: 11),
            task("Dentist", day: 29, hour: 15),
            task("Groceries", day: 29),
            task("Laundry", day: 29),
            task("Call mum", day: 29),
            task("Pay rent", day: 28),            // due today (Wednesday): overdue by Thursday morning
            task("Tax form", day: 20),
            task("Done already", day: 29, hour: 10, done: true),
            task("Next week", day: 36, hour: 9),  // "October 36" = November 5: another day
        ]))
        XCTAssertEqual(request.title, "Today in HITList")
        XCTAssertEqual(request.body, "5 tasks today, 2 overdue · first: Haircut 11:00")
        XCTAssertEqual(request.kind, .morningSummary)
        XCTAssertEqual(request.identifier, NotificationPlan.morningSummaryIdentifier)
        XCTAssertNil(request.taskID)
        XCTAssertNil(request.ledgerKey)
        XCTAssertEqual(request.triggerDate, calendar.date(from: DateComponents(year: 2026, month: 10, day: 29, hour: 8)))
    }

    func testMorningSummaryLaterTodayDescribesToday() throws {
        // 10:00 is still ahead at 9:00: today's summary. The 9:30 task counts, but "first" names the
        // first one still ahead when the summary goes out.
        let request = try XCTUnwrap(summary([task("Standup", day: 28, hour: 9, minute: 30),
                                             task("Lunch", day: 28, hour: 12, minute: 30)], at: 10 * 60))
        XCTAssertEqual(request.triggerDate, calendar.date(from: DateComponents(year: 2026, month: 10, day: 28, hour: 10)))
        XCTAssertEqual(request.body, "2 tasks today · first: Lunch 12:30")
    }

    func testMorningSummaryWordingForOneTaskAndOverdueOnly() {
        XCTAssertEqual(summary([task("Groceries", day: 29)])?.body, "1 task today")
        XCTAssertEqual(summary([task("Old", day: 27), task("Older", day: 2)])?.body, "2 overdue")
    }

    func testMorningSummarySkippedWhenNothingIsDue() {
        XCTAssertNil(summary([]))
        XCTAssertNil(summary([task("Friday", day: 30, hour: 9), task("Done", day: 29, done: true),
                              task("Done late", day: 20, done: true)]))
    }

    func testMorningSummaryFingerprintFollowsItsText() throws {
        let one = try XCTUnwrap(summary([task("A", day: 29)]))
        let two = try XCTUnwrap(summary([task("A", day: 29), task("B", day: 29)]))
        XCTAssertEqual(one.identifier, two.identifier)
        XCTAssertNotEqual(one.fingerprint, two.fingerprint)
        XCTAssertEqual(one.fingerprint, try XCTUnwrap(summary([task("A", day: 29)])).fingerprint)
    }

    // MARK: Diff

    func testDiffAddsNewAndChangedRemovesStaleAndLeavesUnchangedAlone() {
        let unchanged = item("unchanged", in: hour)
        let changed = item("changed", in: 2 * hour)
        let new = item("new", in: 3 * hour)
        let result = plan([unchanged, changed, new])
        let fingerprints = Dictionary(uniqueKeysWithValues: result.requests.map { ($0.identifier, $0.fingerprint) })
        let gone = UUID().uuidString
        let pending = [
            unchanged.id.uuidString: fingerprints[unchanged.id.uuidString]!,
            changed.id.uuidString: "stale-fingerprint",
            gone: "anything",
            NotificationPlan.summaryIdentifier: "old summary",
        ]
        let diff = result.diff(pending: pending)
        XCTAssertEqual(diff.add.map(\.title), ["changed", "new"])
        XCTAssertEqual(Set(diff.remove), [gone, NotificationPlan.summaryIdentifier])
        XCTAssertFalse(diff.remove.contains(unchanged.id.uuidString))
    }

    func testDiffAgainstItselfIsEmptyAndAgainstNothingAddsAll() {
        let result = plan([item("a", in: hour), item("b", in: 2 * hour)], limit: 1)
        let pending = Dictionary(uniqueKeysWithValues: result.requests.map { ($0.identifier, $0.fingerprint) })
        XCTAssertEqual(result.diff(pending: pending), NotificationPlan.Diff(add: [], remove: []))
        XCTAssertEqual(result.diff(pending: [:]).add, result.requests)
    }

    func testFingerprintIsStableAndTracksTitleTimeAndZone() {
        let task = item("a", in: hour)
        let first = plan([task]).requests[0].fingerprint
        XCTAssertEqual(plan([task]).requests[0].fingerprint, first)

        var renamed = task
        renamed.title = "b"
        XCTAssertNotEqual(plan([renamed]).requests[0].fingerprint, first)

        var moved = task
        moved.dueDate = task.dueDate!.addingTimeInterval(60)
        XCTAssertNotEqual(plan([moved]).requests[0].fingerprint, first)

        var elsewhere = calendar
        elsewhere.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let travelled = NotificationPlan.make(tasks: [task], now: now, calendar: elsewhere).requests[0]
        XCTAssertNotEqual(travelled.fingerprint, first)
        XCTAssertEqual(travelled.triggerDate, task.dueDate)

        XCTAssertEqual(NotificationPlan.fingerprint(["x", "y"]), "x\u{1F}y".fnv1aForTest)
    }

    // MARK: Ledger and delivered

    func testPrunedLedgerKeepsOnlyKeysWithinTheGraceWindow() {
        let id = UUID()
        let recent = NotificationPlan.ledgerKey(taskID: id, dueDate: now.addingTimeInterval(-30 * 60))
        let future = NotificationPlan.ledgerKey(taskID: id, dueDate: now.addingTimeInterval(hour))
        let old = NotificationPlan.ledgerKey(taskID: id, dueDate: now.addingTimeInterval(-2 * hour))
        XCTAssertEqual(NotificationPlan.prunedLedger([recent, future, old, "garbage"], now: now), [recent, future])
    }

    func testStaleDeliveredClearsCompletedDeletedAndMovedTasks() {
        let open = item("open", in: -3 * hour)
        let moved = item("moved", in: hour)
        let done = item("done", in: -hour, done: true)
        let delivered: [(identifier: String, dueDate: Date?)] = [
            (open.id.uuidString, open.dueDate),
            (moved.id.uuidString, now.addingTimeInterval(-hour)),
            (done.id.uuidString, done.dueDate),
            (UUID().uuidString, now),
            (NotificationPlan.summaryIdentifier, nil),
        ]
        let stale = NotificationPlan.staleDelivered(delivered, tasks: [open, moved, done])
        XCTAssertEqual(stale, [delivered[1].identifier, delivered[2].identifier, delivered[3].identifier])
    }

    // MARK: System trigger

    func testCalendarTriggerFiresAtTheDueInstantInAnyZone() {
        let due = Date().addingTimeInterval(2 * 24 * hour).rounded(toSeconds: 1)
        for zone in ["America/New_York", "Asia/Tokyo", "UTC"] {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(identifier: zone)!
            XCTAssertEqual(NotificationScheduler.calendarTrigger(for: due, calendar: cal).nextTriggerDate(), due, zone)
        }
    }
}

private extension Date {
    func rounded(toSeconds step: TimeInterval) -> Date {
        Date(timeIntervalSinceReferenceDate: (timeIntervalSinceReferenceDate / step).rounded(.down) * step)
    }
}

private extension String {
    /// Independent FNV-1a (64-bit) so the fingerprint format is pinned.
    var fnv1aForTest: String {
        var h: UInt64 = 14_695_981_039_346_656_037
        for b in utf8 { h = (h ^ UInt64(b)) &* 1_099_511_628_211 }
        return String(h, radix: 16)
    }
}

/// Brief 72: a switch's time reminds at that time as any timed task does (the reminder settings and offsets apply;
/// no time, no notification), whether or not it is ever listed as a task. A switch on a Switchboard missed on an
/// earlier board day is due again at this board day's time, so it reminds then.
@MainActor
final class SwitchReminderTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private let cal = Calendar.current

    override func setUp() async throws { container = ModelContainerFactory.preview() }
    override func tearDown() async throws { container = nil }

    private func at(_ hour: Int, _ minute: Int = 0, dayOffset: Int = 0) -> Date {
        let day = cal.date(byAdding: .day, value: dayOffset, to: cal.startOfDay(for: Date()))!
        return cal.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
    }

    private func timedSwitch(_ title: String, due: Date) throws -> TaskItem {
        let task = try Flipboard.createSwitch(title: title, rule: .daily, in: context)
        task.dueDate = due
        task.hasDueTime = true
        task.updatedAt = due.addingTimeInterval(-3 * 86_400)
        try context.save()
        return task
    }

    func testALooseTimedSwitchRemindsAtItsTimeEvenWhenItNeverBecomesATask() throws {
        let meds = try timedSwitch("Take meds", due: at(21))
        let item = NotificationPlan.Item(meds, now: at(9))
        XCTAssertTrue(item.isSwitch)
        XCTAssertFalse(item.switchOptedIn)
        let plan = NotificationPlan.make(tasks: [item], now: at(9), calendar: cal)
        XCTAssertEqual(plan.requests.map(\.triggerDate), [at(21)])
        XCTAssertEqual(plan.requests.first?.title, "Take meds")
        XCTAssertNil(item.todaySection(now: at(22), calendar: cal), "never a task, so never in the badge")
    }

    func testTheReminderOffsetAppliesToASwitch() throws {
        let meds = try timedSwitch("Take meds", due: at(21))
        meds.reminderOffsetMinutes = 15
        let plan = NotificationPlan.make(tasks: [NotificationPlan.Item(meds, now: at(9))], now: at(9), calendar: cal)
        XCTAssertEqual(plan.requests.map(\.triggerDate), [at(20, 45)])
    }

    func testABoardSwitchMissedYesterdayRemindsAtTodaysTime() throws {
        let board = Switchboard(name: "Before Bed")
        context.insert(board)
        let meds = try timedSwitch("Take meds", due: at(21, dayOffset: -1))
        meds.switchboard = board
        try context.save()
        let item = NotificationPlan.Item(meds, now: at(9))
        XCTAssertEqual(item.dueDate, at(21), "this board day's 21:00, not yesterday's")
        XCTAssertEqual(NotificationPlan.make(tasks: [item], now: at(9), calendar: cal).requests.map(\.triggerDate), [at(21)])
    }

    func testAnUntimedSwitchNeverReminds() throws {
        let floss = try Flipboard.createSwitch(title: "Floss", rule: .daily, in: context)
        XCTAssertTrue(NotificationPlan.make(tasks: [NotificationPlan.Item(floss)], now: Date(), calendar: cal).requests.isEmpty)
    }
}
