#if os(iOS)
import ActivityKit
import SwiftData
import XCTest
import HITListCore
@testable import HITList

/// ActivityKit as a test has it: a list, and what was asked of it. No test starts a real activity.
@MainActor
final class PretendLiveTaskScreen: LiveTaskScreen {
    var isAllowed = true
    var entries: [LiveTaskEntry] {
        get { reads += 1; return list }
        set { list = newValue }
    }
    private var list: [LiveTaskEntry] = []
    var reads = 0
    /// How many iOS would take, shown and planned together.
    var room = 5
    private(set) var asked: [String] = []
    /// What a card said as it ended, and until when it stays.
    private(set) var farewells: [(state: LiveTaskAttributes.ContentState, until: Date?)] = []
    private var count = 0

    func start(_ attributes: LiveTaskAttributes, _ state: LiveTaskAttributes.ContentState, appearsAt: Date?) throws(LiveTaskRefusal) {
        guard entries.filter({ $0.phase != .over }).count < room else {
            asked.append("refused \(state.title)")
            throw .full
        }
        count += 1
        entries.append(LiveTaskEntry(id: "\(count)", attributes: attributes, phase: appearsAt == nil ? .shown : .planned, state: state))
        asked.append(appearsAt == nil ? "start \(state.title)" : "plan \(state.title)")
        if let appearsAt { appearances[state.title] = appearsAt }
    }
    private(set) var appearances: [String: Date] = [:]

    func update(_ id: String, to state: LiveTaskAttributes.ContentState) async {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let old = entries[index]
        entries[index] = LiveTaskEntry(id: id, attributes: old.attributes, phase: old.phase, state: state)
        asked.append("update \(state.title)")
    }

    func end(_ id: String, last: LiveTaskAttributes.ContentState?, until: Date?) async {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        asked.append("end \(entries[index].state.title)")
        if let last { farewells.append((last, until)) }
        entries.remove(at: index)
    }

    /// A planned one's time has come, with HITList asleep.
    func appear() {
        entries = entries.map { LiveTaskEntry(id: $0.id, attributes: $0.attributes, phase: .shown, state: $0.state) }
    }

    /// iOS ends one after eight hours and leaves it lying there.
    func endedByIOS() {
        entries = entries.map { LiveTaskEntry(id: $0.id, attributes: $0.attributes, phase: .over, state: $0.state) }
    }

    func clearAsked() { asked = [] }
}

/// Brief 236, items 3 and 4: what may be on the Lock Screen, how it follows its task, and what comes by itself.
@MainActor
final class LiveTaskTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var screen: PretendLiveTaskScreen!
    private var center: LiveTaskCenter!
    private var defaults: UserDefaults!
    private let suite = "LiveTaskTests"
    /// Wednesday 11 November 2026, 10:00, in the zone of whoever runs the tests.
    private var now = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 11, hour: 10))!
    private var inFront = true
    private var byThemselves = false

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        screen = PretendLiveTaskScreen()
        center = LiveTaskCenter(container: container, screen: screen, defaults: defaults, clock: { self.now },
                                isInFront: { self.inFront }, themeID: { "slate" }, appearByThemselves: { self.byThemselves })
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        center = nil
        screen = nil
        container = nil
    }

    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 0) -> Date {
        let start = Calendar.current.startOfDay(for: Calendar.current.date(byAdding: .day, value: day, to: now)!)
        return Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: start)!
    }

    @discardableResult
    private func add(_ title: String, due: Date? = nil, hasTime: Bool = false, reminds: Int? = nil,
                     repeats: RecurrenceRule? = nil) throws -> TaskItem {
        let task = TaskItem(title: title, dueDate: due, hasDueTime: hasTime, recurrence: repeats)
        task.reminderOffsetMinutes = reminds
        context.insert(task)
        try context.save()
        return task
    }

    // MARK: Which tasks

    func testNotForWhatIsDoneNorForSwitchesAndSubtasks() throws {
        let open = try add("Open")
        XCTAssertTrue(LiveTaskRules.canShow(open))
        let done = try add("Done")
        done.isCompleted = true
        XCTAssertFalse(LiveTaskRules.canShow(done))
        let part = try add("Part")
        part.parent = open
        XCTAssertFalse(LiveTaskRules.canShow(part))
        let flipped = try add("Switch", due: at(0), repeats: .daily)
        let label = TaskLabel(name: Flipboard.labelName)
        context.insert(label)
        flipped.labels = [label]
        XCTAssertTrue(Flipboard.isMember(flipped))
        XCTAssertFalse(LiveTaskRules.canShow(flipped))
    }

    func testATestHostNeverHasTheRealOne() {
        XCTAssertNil(LiveTaskCenter.shared)
        LiveTaskCenter.start(container: container)
        XCTAssertNil(LiveTaskCenter.shared, "nothing here may put anything on a Lock Screen")
        XCTAssertFalse(LiveTaskCenter.mayRun(ownsDeviceState: true, hostsTests: true))
        XCTAssertTrue(LiveTaskCenter.mayRun(ownsDeviceState: true, hostsTests: false))
    }

    /// Every save and every return to the app asks: where nobody uses it, that costs one question to iOS and no fetch.
    func testWithNothingThereALookIsOneQuestion() async throws {
        try add("Post the parcel", due: at(15), hasTime: true, reminds: 0)
        screen.reads = 0
        await center.look()
        XCTAssertEqual(screen.reads, 1)
        XCTAssertEqual(screen.asked, [])
    }

    // MARK: Following its task

    func testShownOnceThenItFollowsEveryEdit() async throws {
        let task = try add("Post the parcel", due: at(15), hasTime: true)
        try await center.show(task.id)
        try await center.show(task.id)
        XCTAssertEqual(screen.asked, ["start Post the parcel"])
        XCTAssertTrue(center.shown.contains(task.id))

        screen.clearAsked()
        await center.look()
        XCTAssertEqual(screen.asked, [], "nothing changed: iOS is asked for nothing")

        task.title = "Post both parcels"
        task.priorityValue = .p1
        task.dueDate = at(16)
        let group = Project(name: "Errands", colorHex: "#5E81F4")
        context.insert(group)
        task.project = group
        try context.save()
        await center.look()
        XCTAssertEqual(screen.asked, ["update Post both parcels"])
        let state = try XCTUnwrap(screen.entries.first?.state)
        XCTAssertEqual(state.due, at(16))
        XCTAssertEqual(state.priority, 1)
        XCTAssertEqual(state.groupName, "Errands")
        XCTAssertEqual(state.changesAt, at(16), "red at its new time")
    }

    func testDoneItShowsItsCheckAndGoes() async throws {
        let task = try add("Post the parcel")
        try await center.show(task.id)
        TaskActions.toggleCompletion(task, in: context, now: now)
        await center.look()
        XCTAssertTrue(screen.entries.isEmpty)
        let last = try XCTUnwrap(screen.farewells.first)
        XCTAssertTrue(last.state.isDone)
        XCTAssertEqual(last.until, now.addingTimeInterval(LiveTaskCenter.farewell))
    }

    func testDeletedOrMadeASwitchItGoesAtOnce() async throws {
        let task = try add("Post the parcel")
        try await center.show(task.id)
        context.delete(task)
        try context.save()
        await center.look()
        XCTAssertTrue(screen.entries.isEmpty)
        XCTAssertTrue(screen.farewells.isEmpty)
    }

    func testARepeatingTaskGoesWhenItRollsOnAndFollowsAnyOtherDate() async throws {
        let task = try add("Water the plants", due: at(18), hasTime: true, repeats: .weekly)
        try await center.show(task.id)
        task.dueDate = at(20)
        task.touch()
        try context.save()
        await center.look()
        XCTAssertEqual(screen.entries.first?.state.due, at(20), "moved to this evening: an edit, which it follows")

        // Checked off in the app or on another device: it cannot be told from a move, so it shows no check.
        TaskActions.toggleCompletion(task, in: context, now: now)
        XCTAssertFalse(task.isCompleted)
        await center.look()
        XCTAssertTrue(screen.entries.isEmpty)
        XCTAssertTrue(screen.farewells.isEmpty)
    }

    func testARepeatingTaskCheckedOffOnTheCardShowsItsCheck() async throws {
        let task = try add("Water the plants", due: at(9), hasTime: true, repeats: .daily)
        try await center.show(task.id)
        TaskActions.toggleCompletion(task, in: context, now: now)
        await center.look(tapped: task.id)
        XCTAssertTrue(screen.entries.isEmpty)
        XCTAssertEqual(screen.farewells.first?.state.isDone, true)
        XCTAssertEqual(screen.farewells.first?.state.due, at(9), "what was checked off, not its next date")
    }

    func testUndoPutsItBackAndLaterNothingDoes() async throws {
        let task = try add("Post the parcel", due: at(15), hasTime: true)
        try await center.show(task.id)
        TaskActions.toggleCompletion(task, in: context, now: now)
        await center.look()
        XCTAssertFalse(center.shown.contains(task.id))
        now += 3
        TaskActions.toggleCompletion(task, in: context, now: now)
        await center.look()
        XCTAssertTrue(center.shown.contains(task.id), "Undo in the toast: back on the Lock Screen as well")

        TaskActions.toggleCompletion(task, in: context, now: now)
        await center.look()
        now += LiveTaskCenter.undoLasts + 1
        TaskActions.toggleCompletion(task, in: context, now: now)
        await center.look()
        XCTAssertFalse(center.shown.contains(task.id), "opened again an hour later it is a new decision")
    }

    func testRemovedByHandItStaysAway() async throws {
        let task = try add("Post the parcel", due: at(10, 30), hasTime: true, reminds: 0)
        byThemselves = true
        await center.look()
        XCTAssertTrue(center.shown.contains(task.id), "less than an hour to go: at once")
        await center.remove(task.id)
        await center.look()
        XCTAssertFalse(center.shown.contains(task.id))
    }

    func testOneThatIOSEndedMayBeShownAgain() async throws {
        let task = try add("Post the parcel")
        try await center.show(task.id)
        screen.endedByIOS()
        await center.look()
        XCTAssertFalse(center.shown.contains(task.id))
        try await center.show(task.id)
        XCTAssertEqual(screen.entries.map(\.phase), [.shown], "and the old one is not left beside it")
    }

    // MARK: When iOS refuses

    func testRefusalsInPlainWords() async throws {
        let task = try add("Post the parcel")
        screen.isAllowed = false
        do {
            try await center.show(task.id)
            XCTFail("it is switched off")
        } catch {
            XCTAssertEqual(error, .switchedOff)
        }
        XCTAssertEqual(LiveTaskRefusal(ActivityAuthorizationError.denied), .switchedOff)
        XCTAssertEqual(LiveTaskRefusal(ActivityAuthorizationError.unsupported), .notOnThisDevice)
        XCTAssertEqual(LiveTaskRefusal(ActivityAuthorizationError.targetMaximumExceeded), .full)
        XCTAssertEqual(LiveTaskRefusal(ActivityAuthorizationError.globalMaximumExceeded), .full)
        XCTAssertEqual(LiveTaskRefusal(ActivityAuthorizationError.visibility), .other)
        typealias Notice = LiveTaskNotices.Notice
        XCTAssertEqual(Notice.refused(.switchedOff).message, "Live Activities off")
        XCTAssertEqual(Notice.refused(.switchedOff).action, "Settings")
        XCTAssertEqual(Notice.refused(.full).message, "Lock Screen is full")
        XCTAssertEqual(Notice.refused(.full).action, "OK")
        XCTAssertEqual(Notice.shown(task.id).message, "On Lock Screen")
        for symbol in [LiveTaskButton.symbol, "lock.ipad", "lock.slash", "platter.filled.bottom.iphone", Notice.refused(.other).symbol] {
            XCTAssertNotNil(UIImage(systemName: symbol), symbol)
        }
    }

    func testWhatIsAskedForNowTakesThePlaceOfWhatWaits() async throws {
        screen.room = 2
        try add("Far", due: at(20), hasTime: true, reminds: 0)
        try add("Near", due: at(12), hasTime: true, reminds: 0)
        byThemselves = true
        await center.look()
        XCTAssertEqual(Set(screen.entries.map(\.state.title)), ["Near", "Far"])
        let now = try add("Now")
        try await center.show(now.id)
        XCTAssertEqual(Set(screen.entries.map(\.state.title)), ["Near", "Now"])
        let more = try add("More")
        try await center.show(more.id)
        let last = try add("Last")
        do {
            try await center.show(last.id)
            XCTFail("two are shown and iOS allows two")
        } catch {
            XCTAssertEqual(error, .full)
        }
    }

    // MARK: By itself

    func testOnlyATaskWithATimeAndAReminderComesByItself() async throws {
        try add("A time alone", due: at(15), hasTime: true)
        try add("A day and nothing more", due: at(0), reminds: 15)
        try add("Remind me", due: at(14), hasTime: true, reminds: 15)
        let moment = try add("Remind me at three", due: at(16), hasTime: true)
        moment.reminderDate = at(15)
        try add("Past", due: at(9), hasTime: true, reminds: 0)
        try add("In two days", due: at(9, day: 2), hasTime: true, reminds: 0)
        try context.save()
        await center.look()
        XCTAssertEqual(screen.asked, [], "off until switched on")

        byThemselves = true
        await center.look()
        XCTAssertEqual(screen.asked, ["plan Remind me", "plan Remind me at three"])
        XCTAssertEqual(screen.appearances["Remind me"], at(13), "an hour before")
        XCTAssertEqual(screen.entries.first?.state.changesAt, at(14), "and red at its time")

        screen.clearAsked()
        await center.look()
        XCTAssertEqual(screen.asked, [], "planned once")

        byThemselves = false
        await center.look()
        XCTAssertTrue(screen.entries.isEmpty, "switched off, what waits is taken back")
        byThemselves = true
        await center.look()
        XCTAssertEqual(screen.entries.count, 2, "and comes back with the switch")
    }

    func testThreeAtMostTheSoonest() async throws {
        byThemselves = true
        for hour in [20, 14, 18, 16] { try add("At \(hour)", due: at(hour), hasTime: true, reminds: 0) }
        await center.look()
        XCTAssertEqual(screen.entries.map(\.state.title), ["At 14", "At 16", "At 18"])
        try add("At 13", due: at(13), hasTime: true, reminds: 0)
        await center.look()
        XCTAssertEqual(Set(screen.entries.map(\.state.title)), ["At 13", "At 14", "At 16"], "a sooner one takes the last one's place")
    }

    func testAPlannedOneFollowsItsTaskAndGoesWithIt() async throws {
        byThemselves = true
        let task = try add("Haircut", due: at(14), hasTime: true, reminds: 15)
        await center.look()
        task.dueDate = at(17)
        try context.save()
        await center.look()
        XCTAssertEqual(screen.appearances["Haircut"], at(16), "planned anew for the new time")
        XCTAssertEqual(screen.entries.count, 1)

        // Moved on the Mac while the iPhone sleeps: taken back now, and planned when HITList is opened next.
        inFront = false
        task.dueDate = at(19)
        try context.save()
        await center.look()
        XCTAssertTrue(screen.entries.isEmpty)
        inFront = true
        await center.look()
        XCTAssertEqual(screen.appearances["Haircut"], at(18))

        task.reminderOffsetMinutes = nil
        try context.save()
        await center.look()
        XCTAssertTrue(screen.entries.isEmpty, "without its reminder it does not come by itself")
    }

    func testOneThatAppearedAndWasSwipedAwayDoesNotComeBack() async throws {
        byThemselves = true
        let task = try add("Haircut", due: at(14), hasTime: true, reminds: 15)
        await center.look()
        now = at(13, 5)
        screen.appear()
        await center.look()
        XCTAssertTrue(center.shown.contains(task.id))
        XCTAssertEqual(screen.entries.count, 1, "it is there, so none is planned beside it")
        screen.entries = []
        await center.look()
        XCTAssertTrue(screen.entries.isEmpty)
        // A new time is a new decision.
        task.dueDate = at(18)
        try context.save()
        await center.look()
        XCTAssertEqual(screen.appearances["Haircut"], at(17))
    }

    func testDoneBeforeItsTimeItNeverAppears() async throws {
        byThemselves = true
        let task = try add("Haircut", due: at(14), hasTime: true, reminds: 15)
        await center.look()
        inFront = false
        TaskActions.toggleCompletion(task, in: context, now: now)
        await center.look()
        XCTAssertTrue(screen.entries.isEmpty)
        XCTAssertTrue(screen.farewells.isEmpty, "nothing was there to say goodbye")
    }

    // MARK: Review 236

    /// iOS ends a card after eight hours and leaves it on the Lock Screen for up to four more. Done, deleted or moved in those
    /// hours, its task's card may not go on lying there open.
    func testReviewOneThatIOSEndedStillGoesWhenItsTaskIsDone() async throws {
        let done = try add("Post the parcel", due: at(18), hasTime: true)
        try await center.show(done.id)
        now = at(18, 5)
        screen.endedByIOS()
        await center.look()
        TaskActions.toggleCompletion(done, in: context, now: now)
        await center.look()
        XCTAssertEqual(screen.entries.map(\.state.title), [], "done at 18:05, it lies on the Lock Screen unchecked until 22:00")
    }

    func testReviewOneThatIOSEndedStillGoesWhenItsTaskIsDeleted() async throws {
        let task = try add("Post the parcel")
        try await center.show(task.id)
        screen.endedByIOS()
        context.delete(task)
        try context.save()
        await center.look()
        XCTAssertEqual(screen.entries.map(\.state.title), [], "the task is gone and its card is not")
    }

    /// Show on Lock Screen, then the toast's Undo: as if nothing had been tapped, so what was to appear by itself still does.
    func testReviewUndoOfShowLeavesWhatComesByItself() async throws {
        byThemselves = true
        let task = try add("Haircut", due: at(14), hasTime: true, reminds: 15)
        await center.look()
        XCTAssertEqual(screen.entries.map(\.phase), [.planned])
        try await center.show(task.id)
        await center.remove(task.id) // what the toast's Undo does (`LiveTaskNotices.act`)
        await center.look()
        XCTAssertEqual(screen.entries.map(\.phase), [.planned], "it was to appear at 13:00, and no longer does")
    }

    /// Three that were there and have been swiped away take nobody's place.
    func testReviewSwipedOnesDoNotKeepTheNextOneOut() async throws {
        byThemselves = true
        for minute in [20, 30, 40] { try add("At 10:\(minute)", due: at(10, minute), hasTime: true, reminds: 0) }
        try add("At 12", due: at(12), hasTime: true, reminds: 0)
        await center.look()
        screen.entries = [] // all swiped away
        await center.look()
        XCTAssertEqual(screen.appearances["At 12"], at(11), "nothing is on the Lock Screen or waits for it, and the noon task is not planned")
    }

    /// An overdue daily task moved to today by hand is an edit, not a completion.
    func testReviewAnOverdueDailyTaskMovedToTodayKeepsItsCard() async throws {
        let task = try add("Water the plants", due: at(18, day: -2), hasTime: true, repeats: .daily)
        try await center.show(task.id)
        TaskActions.move(task, to: at(18), in: context)
        await center.look()
        XCTAssertEqual(screen.entries.first?.state.due, at(18), "moved to 18:00 today, its card has gone from the Lock Screen")
    }

    // MARK: What it is made of

    /// iOS refuses more than 4 KB: attributes and content together, with the longest a store could hold.
    func testTheLongestTaskStaysUnderFourKilobytes() throws {
        for letter in ["a", "é", "語", "\"", "\u{1}", "👩‍👩‍👧‍👦"] {
            let state = LiveTaskAttributes.ContentState(title: String(repeating: letter, count: 500), priority: 1, due: now, hasTime: true,
                                                        isRecurring: true, groupName: String(repeating: letter, count: 200),
                                                        groupColorHex: "#5E81F4", themeID: "graphite", now: now.addingTimeInterval(-60))
            let encoder = JSONEncoder()
            let bytes = try encoder.encode(state).count
                + encoder.encode(LiveTaskAttributes(taskID: UUID(), plannedFor: now)).count
            XCTAssertLessThan(bytes, 4096 - 100, letter)
            XCTAssertFalse(state.title.isEmpty)
            let back = try JSONDecoder().decode(LiveTaskAttributes.ContentState.self, from: encoder.encode(state))
            XCTAssertEqual(back, state)
        }
    }

    private func state(_ due: Date?, hasTime: Bool, repeats: Bool = false, now: Date) -> LiveTaskAttributes.ContentState {
        .init(title: "Haircut", priority: 4, due: due, hasTime: hasTime, isRecurring: repeats, groupName: nil, groupColorHex: nil,
              themeID: "slate", now: now)
    }

    /// iOS draws a card again once by itself, at `changesAt`; every word on it has to hold until then.
    func testItTurnsRedAtItsTimeWithoutTheApp() throws {
        let card = state(at(15), hasTime: true, now: now)
        XCTAssertEqual(card.changesAt, at(15))
        let before = try XCTUnwrap(LiveTaskWhen(card, now: card.moment(clock: at(14, 59), isStale: false)))
        XCTAssertFalse(before.isLate)
        XCTAssertEqual(before.tint, HITColor.dueToday)
        // iOS may draw what comes after ahead of time, with the clock still before it.
        let after = try XCTUnwrap(LiveTaskWhen(card, now: card.moment(clock: at(10), isStale: true)))
        XCTAssertTrue(after.isLate)
        XCTAssertEqual(after.tint, HITColor.dueOverdue)
        XCTAssertEqual(after.text, before.text)
    }

    func testADayWithoutATimeChangesAtMidnight() throws {
        let card = state(at(0), hasTime: false, now: now)
        XCTAssertEqual(card.changesAt, at(0, day: 1))
        XCTAssertEqual(LiveTaskWhen(card, now: now)?.text, "Today")
        XCTAssertEqual(LiveTaskWhen(card, now: now)?.short, "Today")
        let after = try XCTUnwrap(LiveTaskWhen(card, now: card.moment(clock: now, isStale: true)))
        XCTAssertEqual(after.text, "Yesterday")
        XCTAssertTrue(after.isLate)
        XCTAssertNil(state(nil, hasTime: false, now: now).changesAt, "no date, nothing to change")
        XCTAssertNil(LiveTaskWhen(state(nil, hasTime: false, now: now), now: now))
    }

    /// Put there at eleven at night for nine the next morning: midnight passes with nobody to draw it again, so it may not say
    /// "Tomorrow".
    func testATimeAcrossMidnightNamesNoDay() throws {
        let night = at(23)
        let nine = at(9, day: 1)
        let card = state(nine, hasTime: true, now: night)
        XCTAssertEqual(card.changesAt, nine)
        XCTAssertEqual(LiveTaskWhen(card, now: night)?.text, DueFormatter.timeText(for: nine))
        // Further off than a card can last, the day is named, and midnight is what changes it.
        let late = state(at(18, day: 1), hasTime: true, now: night)
        XCTAssertEqual(late.changesAt, at(0, day: 1))
        let when = try XCTUnwrap(LiveTaskWhen(late, now: night))
        XCTAssertEqual(when.text, DueFormatter.text(for: at(18, day: 1), hasTime: true, now: night))
        XCTAssertEqual(when.brief, "\(when.short) \(DueFormatter.timeText(for: at(18, day: 1)))", "with less room, still its time")
    }

    func testTheOneWhoseTimeComesFirstIsInTheIsland() {
        let scores = [state(at(12), hasTime: true, now: now), state(at(15), hasTime: true, now: now), state(at(0), hasTime: false, now: now),
                      state(nil, hasTime: false, now: now)].map(SystemLiveTaskScreen.score)
        XCTAssertEqual(scores, scores.sorted(by: >))
    }

    /// The card's check says what it showed, so a task moved since is left alone (`WidgetCompletion.verdict`).
    func testItsCheckIsTheWidgetsOwn() throws {
        let id = UUID()
        let request = try XCTUnwrap(WidgetCompletionIntent(taskID: id, due: at(15), hasTime: true, action: .complete,
                                                           widget: LiveTaskWords.widget).request(at: now))
        XCTAssertEqual(request.taskID, id)
        XCTAssertEqual(request.seenDue, at(15))
        XCTAssertEqual(request.widget, "lock screen")
    }
}
#endif
