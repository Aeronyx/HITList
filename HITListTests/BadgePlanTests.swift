import AVFoundation
import SwiftUI
import UserNotifications
import XCTest
import HITListCore
@testable import HITList

/// Round 45: the number on the icon. How many tasks are due today, on by default; the overdue ones only when asked for; right at
/// midnight, at a switch's time and at a Switchboard's reset without the app (requests that carry the number and nothing else).
/// Nothing here reaches the device's notification center or its icon.
@MainActor
final class BadgePlanTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    /// Wednesday 2026-10-28 09:00 in New York.
    private lazy var now = at(0, 9)

    private func at(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: 28 + day, hour: hour, minute: minute))!
    }

    private func item(_ due: Date?, timed: Bool = false, done: Bool = false, isSwitch: Bool = false, optedIn: Bool = false,
                      board: SwitchboardSchedule? = nil) -> NotificationPlan.Item {
        NotificationPlan.Item(id: UUID(), title: "t", projectName: nil, priority: .p4, dueDate: due, hasDueTime: timed,
                              isCompleted: done, updatedAt: at(-9), isSwitch: isSwitch, switchOptedIn: optedIn, switchboard: board)
    }

    private func plan(_ tasks: [NotificationPlan.Item], overdue: Bool = false, now: Date? = nil) -> BadgePlan {
        BadgePlan.make(tasks: tasks, now: now ?? self.now, includingOverdue: overdue, calendar: calendar)
    }

    // MARK: The number

    func testItCountsWhatIsDueTodayAndTheOverdueOnesOnlyWhenAsked() {
        let tasks = [item(at(-3)), item(at(-1, 18), timed: true), item(at(0)), item(at(0, 7), timed: true),
                     item(at(0, 22), timed: true), item(at(0), done: true), item(at(1)), item(at(5, 9), timed: true), item(nil)]
        XCTAssertEqual(plan(tasks).count, 3, "due today, a time gone by included")
        XCTAssertEqual(plan(tasks, overdue: true).count, 5)
        XCTAssertEqual(plan([]), .none)
    }

    /// On unless somebody switched it off; whatever anybody chose stays.
    func testItIsOnByDefaultAndAChoiceStays() throws {
        let name = "BadgePlanTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        func isOn() -> Bool { defaults.object(forKey: Preferences.showBadge) as? Bool ?? Preferences.showBadgeDefault }
        XCTAssertTrue(isOn())
        defaults.set(false, forKey: Preferences.showBadge)
        XCTAssertFalse(isOn())
    }

    // MARK: Ahead

    func testAtMidnightTheNumberIsTomorrows() {
        let tasks = [item(at(0)), item(at(0)), item(at(0, 20), timed: true), item(at(1)), item(at(1, 8), timed: true), item(at(3))]
        XCTAssertEqual(plan(tasks), BadgePlan(count: 3, changes: [
            .init(at: at(1), count: 2, isWallClock: true),
            .init(at: at(2), count: 0, isWallClock: true),
            .init(at: at(3), count: 1, isWallClock: true),
            .init(at: at(4), count: 0, isWallClock: true),
        ]))
        XCTAssertEqual(plan(tasks, overdue: true).changes.map(\.count), [5, 6], "what is left undone is added to, and nothing changes on Friday")
        XCTAssertEqual(plan(tasks, overdue: true).changes.map(\.at), [at(1), at(3)])
    }

    /// The number planned for a moment is the number the app would show at that moment.
    func testEveryChangeAheadIsWhatTheAppWouldCountThen() {
        let evening = SwitchboardSchedule(cadence: .daily, resetMinutes: 4 * 60)
        let weekly = SwitchboardSchedule(cadence: .weekly, resetMinutes: 6 * 60, resetWeekday: 6)
        let tasks = (-3...12).flatMap { day in (0...(day + 3) % 4).map { _ in item(at(day)) } } + [
            item(at(0, 21), timed: true, isSwitch: true, optedIn: true),
            item(at(2), isSwitch: true, optedIn: true),
            item(at(1), isSwitch: true, optedIn: true, board: evening),
            item(at(1, 1, 30), timed: true, isSwitch: true, optedIn: true, board: evening),
            item(at(2), isSwitch: true, optedIn: true, board: weekly),
            item(at(0, 12), timed: true, isSwitch: true),
        ]
        for overdue in [false, true] {
            let made = plan(tasks, overdue: overdue)
            XCTAssertEqual(made.changes.count, BadgePlan.limit)
            XCTAssertEqual(made.changes.map(\.at), made.changes.map(\.at).sorted())
            // Every five minutes up to the last change: the number planned is the number then.
            var moment = now
            while moment < made.changes.last!.at {
                let planned = made.changes.last { $0.at <= moment }?.count ?? made.count
                XCTAssertEqual(planned, plan(tasks, overdue: overdue, now: moment).count, "\(moment), overdue \(overdue)")
                moment += 5 * 60
            }
        }
    }

    func testASwitchThatBecomesATaskCountsFromItsTimeAndABoardsFromItsReset() {
        let meds = item(at(0, 21), timed: true, isSwitch: true, optedIn: true)
        XCTAssertEqual(plan([meds]), BadgePlan(count: 0, changes: [.init(at: at(0, 21), count: 1, isWallClock: false)]),
                       "from 9 PM on, and still at midnight: it stays until it is flipped")
        let floss = item(at(1), isSwitch: true, optedIn: true, board: SwitchboardSchedule(cadence: .daily))
        XCTAssertEqual(plan([floss]).changes.first, .init(at: at(1, 4), count: 1, isWallClock: true), "the board resets at 4 AM")
        XCTAssertEqual(plan([item(at(0, 21), timed: true, isSwitch: true)]), .none, "one that never becomes a task")
    }

    /// On another continent the same tasks fall on that place's days, from its own midnight.
    func testMidnightIsThePlacesOwn() {
        var tokyo = calendar
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        let day = DayAnchor.anchor(of: .init(year: 2026, month: 10, day: 29))
        let made = BadgePlan.make(tasks: [item(day)], now: now, includingOverdue: false, calendar: tokyo)
        XCTAssertEqual(made.changes.map(\.at), [tokyo.date(from: DateComponents(year: 2026, month: 10, day: 29))!,
                                                tokyo.date(from: DateComponents(year: 2026, month: 10, day: 30))!])
        XCTAssertEqual(made.changes.map(\.count), [1, 0])
        // Where a day starts at 1 AM (the clocks jump at midnight), its number comes then.
        var santiago = calendar
        santiago.timeZone = TimeZone(identifier: "America/Santiago")!
        let before = santiago.date(from: DateComponents(year: 2026, month: 9, day: 5, hour: 12))!
        let sunday = DayAnchor.anchor(of: .init(year: 2026, month: 9, day: 6))
        let jump = BadgePlan.make(tasks: [item(sunday)], now: before, includingOverdue: false, calendar: santiago)
        XCTAssertEqual(jump.changes.first?.at, santiago.date(from: DateComponents(year: 2026, month: 9, day: 6, hour: 1))!)
    }

    // MARK: The requests

    func testARequestCarriesTheNumberAndNothingElse() throws {
        let requests = NotificationPlan.badgeRequests(plan([item(at(0)), item(at(1)), item(at(1))]))
        XCTAssertEqual(requests.map(\.badge), [2, 0])
        XCTAssertEqual(Set(requests.map(\.identifier)).count, 2)
        for request in requests {
            XCTAssertTrue(NotificationPlan.isBadgeOnly(request.identifier))
            XCTAssertNil(request.ledgerKey)
            let made = NotificationScheduler.systemRequest(for: request, now: now, calendar: calendar)
            XCTAssertEqual(made.content.badge?.intValue, request.badge)
            XCTAssertEqual(made.content.title + made.content.subtitle + made.content.body, "")
            // iOS keeps no request that brings only a 0; this one brings our silence too, which passive does not even play.
            XCTAssertEqual(made.content.sound, request.badge == 0 ? UNNotificationSound(named: .init(NotificationScheduler.silence)) : nil)
            XCTAssertEqual(made.content.categoryIdentifier, "")
            XCTAssertEqual(made.content.interruptionLevel, .passive)
            XCTAssertEqual(made.content.userInfo[NotificationScheduler.fingerprintKey] as? String, request.fingerprint)
            let trigger = try XCTUnwrap(made.trigger as? UNCalendarNotificationTrigger)
            XCTAssertNil(trigger.dateComponents.timeZone, "midnight wherever the iPhone is by then")
            XCTAssertEqual([trigger.dateComponents.hour, trigger.dateComponents.minute], [0, 0])
            XCTAssertFalse(trigger.repeats)
        }
        let meds = NotificationPlan.badgeRequests(plan([item(at(0, 21), timed: true, isSwitch: true, optedIn: true)]))[0]
        let trigger = NotificationScheduler.systemRequest(for: meds, now: now, calendar: calendar).trigger as? UNCalendarNotificationTrigger
        XCTAssertEqual(trigger?.dateComponents.timeZone, calendar.timeZone, "a switch's time is one moment, everywhere")
    }

    /// Were it ever played: nothing. (A name iOS does not find in the app would play the system's sound.)
    func testTheSoundThatTakesTheNumberOffIsSilent() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "silence", withExtension: "caf"))
        XCTAssertEqual(url.lastPathComponent, NotificationScheduler.silence)
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        XCTAssertGreaterThan(buffer.frameLength, 0)
        let samples = UnsafeBufferPointer(start: try XCTUnwrap(buffer.floatChannelData)[0], count: Int(buffer.frameLength))
        XCTAssertTrue(samples.allSatisfy { $0 == 0 })
    }

    /// iOS keeps 64 pending requests and drops the latest without a word: with everything at its most there is one to spare for
    /// Settings' test.
    func testTheyAndTheRemindersStayUnderTheSystemsLimit() {
        let badge = plan((0..<20).map { item(at($0)) } + (0..<20).filter { $0 % 2 == 0 }.map { item(at($0)) })
        let requests = NotificationPlan.badgeRequests(badge)
        XCTAssertEqual(requests.count, BadgePlan.limit)
        let timed = (1...90).map { item(at(0, 10, $0), timed: true) }
        let plan = NotificationScheduler.reminderPlan(tasks: timed, settings: .init(remindersOn: true, everyTimedTask: true), now: now,
                                                      limit: NotificationPlan.defaultLimit - requests.count, calendar: calendar)
        XCTAssertEqual(plan.requests.count, 60 - BadgePlan.limit + 1, "the soonest, and the one that says how many more")
        XCTAssertLessThanOrEqual(plan.requests.count + requests.count + 1 /* the morning summary */ + 1 /* the test */, 64)
    }

    func testAnUnchangedPlanChangesNothingAndANewNumberReplacesTheOld() {
        let today = item(at(0)), tomorrow = item(at(1))
        func made(_ tasks: [NotificationPlan.Item]) -> NotificationPlan {
            NotificationPlan(requests: NotificationPlan.badgeRequests(plan(tasks)), droppedCount: 0)
        }
        let first = made([today, tomorrow, item(at(1))])
        let pending = Dictionary(uniqueKeysWithValues: first.requests.map { ($0.identifier, $0.fingerprint) })
        XCTAssertEqual(first.diff(pending: pending), .init(add: [], remove: []))
        // One of tomorrow's two is done: the same midnight, another number.
        let after = made([today, tomorrow]).diff(pending: pending)
        XCTAssertEqual(after.add.map(\.badge), [], "one today and one tomorrow: nothing changes at midnight")
        XCTAssertEqual(after.remove, [first.requests[0].identifier])
        // The switch is off, or nobody may be told: none is left.
        XCTAssertEqual(NotificationPlan(requests: [], droppedCount: 0).diff(pending: pending).remove, pending.keys.sorted())
    }

    func testWithHITListInFrontOnlyTheNumberChanges() {
        let id = NotificationPlan.badgeRequests(plan([item(at(1))]))[0].identifier
        XCTAssertEqual(NotificationResponder.presentation(of: id), [.badge])
        XCTAssertEqual(NotificationResponder.presentation(of: UUID().uuidString), [.banner, .sound])
        XCTAssertEqual(NotificationResponder.presentation(of: NotificationPlan.morningSummaryIdentifier), [.banner, .sound])
    }

    // MARK: What the system lets it show

    func testWhatTheSystemSaysAboutTheNumber() {
        #if os(macOS)
        XCTAssertEqual(IconBadge.standing(.notDetermined, badges: .notSupported), .shows, "the Dock asks nobody")
        #else
        XCTAssertEqual(IconBadge.standing(.notDetermined, badges: .notSupported), .notAsked)
        #endif
        XCTAssertEqual(IconBadge.standing(.authorized, badges: .enabled), .shows)
        XCTAssertEqual(IconBadge.standing(.provisional, badges: .enabled), .shows)
        XCTAssertEqual(IconBadge.standing(.authorized, badges: .disabled), .badgesOff)
        XCTAssertEqual(IconBadge.standing(.denied, badges: .disabled), .refused)
        XCTAssertNil(BadgeSettingsRows.line(for: .shows))
        XCTAssertEqual(BadgeSettingsRows.line(for: .notAsked)?.asks, true, "iOS can still be asked from here")
        for standing in [IconBadge.Standing.refused, .badgesOff] {
            let line = BadgeSettingsRows.line(for: standing)
            XCTAssertEqual(line?.asks, false, "only the system's page can change it")
            XCTAssertEqual(line?.subtitle.contains(NotificationStatus.systemSettingsName), true)
        }
    }

    /// The rows in each state, kept in the .xcresult.
    func testPicturesOfTheRows() throws {
        let page = VStack(spacing: HITSpacing.xl) {
            ForEach([IconBadge.Standing.shows, .notAsked, .refused, .badgesOff], id: \.self) { standing in
                HITGroup { BadgeSettingsRows(shown: standing) }
            }
        }
        .padding(HITSpacing.l)
        #if os(macOS)
        .frame(width: 620)
        #else
        .frame(width: 393)
        #endif
        .background(Theme.background)
        .foregroundStyle(HITColor.text)
        .environment(\.colorScheme, .dark)
        .modelContainer(ModelContainerFactory.preview())
        for (size, name) in [(DynamicTypeSize.large, "ordinary"), (.accessibility2, "large text")] {
            let renderer = ImageRenderer(content: page.environment(\.dynamicTypeSize, size))
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.cgImage)
            #if os(macOS)
            let attachment = XCTAttachment(image: NSImage(cgImage: image, size: .zero))
            #else
            let attachment = XCTAttachment(image: UIImage(cgImage: image))
            #endif
            attachment.name = "The badge's rows, \(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}
