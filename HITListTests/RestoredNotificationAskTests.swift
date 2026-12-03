import XCTest
import SwiftData
import UserNotifications
@testable import HITList

/// Brief 209 (review item 6): a phone restored from another device's backup has reminders on in its settings while
/// the system was never asked here, so nothing ever went off. It asks once, when a save made here leaves a task to
/// remind and the app is in front; never at launch or as the app comes forward. A fake centre: never the real one.
@MainActor
final class RestoredNotificationAskTests: XCTestCase {
    private final class FakeCenter: NotificationScheduler.PermissionAsking, @unchecked Sendable {
        var status: UNAuthorizationStatus = .notDetermined
        var answer = true
        /// The status stays undecided after an answer (a question dismissed by the app ending, say), so only the
        /// latch stops a second question.
        var keepsUndecided = false
        var requests = 0
        var reads = 0
        func authorizationStatus() async -> UNAuthorizationStatus { reads += 1; return status }
        func requestAuthorization() async -> Bool {
            requests += 1
            if !keepsUndecided { status = answer ? .authorized : .denied }
            return answer
        }
    }

    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var center: FakeCenter!
    private var latch: NotificationScheduler.OnceLatch!
    private var inFront = true

    override func setUp() {
        container = ModelContainerFactory.preview()
        center = FakeCenter()
        latch = NotificationScheduler.OnceLatch()
        inFront = true
        switchedOff = 0
    }

    override func tearDown() {
        container = nil
    }

    private func addTimedTask() throws {
        let task = TaskItem(title: "Dentist", dueDate: Date().addingTimeInterval(3_600))
        task.hasDueTime = true
        context.insert(task)
        try context.save()
    }

    @discardableResult
    private func ask(_ reason: String, remindersOn: Bool = true) async -> Bool {
        await NotificationScheduler.askOnRestoredDeviceIfNeeded(context: context, reason: reason, center: center,
                                                                latch: latch, remindersOn: remindersOn,
                                                                inFront: { [unowned self] in inFront },
                                                                refused: { [unowned self] in switchedOff += 1 })
    }

    /// Review 6 of brief 209: the latch alone holds the question to once a run, with a centre whose status does not.
    func testTheLatchAloneKeepsItToOnceARun() async throws {
        try addTimedTask()
        center.keepsUndecided = true
        var asked = await ask("local change")
        XCTAssertTrue(asked)
        asked = await ask("local change")
        XCTAssertFalse(asked, "still undecided, and asked once this run already")
        XCTAssertEqual(center.requests, 1)
    }

    /// Review 6 of brief 209: the questions a reschedule puts first include the restored device's, with the setting as
    /// it is (the wiring; `reschedule` itself passes the system's centre, so no test calls it).
    func testTheReschedulesFirstStepAsksTheRestoredDevice() async throws {
        let before = AppGroup.defaults.object(forKey: NotificationScheduler.enabledKey)
        defer { AppGroup.defaults.set(before, forKey: NotificationScheduler.enabledKey) }
        try addTimedTask()
        NotificationScheduler.isEnabled = true
        await NotificationScheduler.askBeforeReschedule(context: context, reason: "local change", center: center, latch: latch)
        XCTAssertEqual(center.requests, 1, "reminders on, never asked here: the reschedule's first step asks")
        center.status = .notDetermined
        latch = NotificationScheduler.OnceLatch()
        center.answer = false
        center.keepsUndecided = true
        await NotificationScheduler.askBeforeReschedule(context: context, reason: "local change", center: center, latch: latch)
        XCTAssertEqual(center.requests, 2)
        XCTAssertFalse(NotificationScheduler.isEnabled, "a no switches Reminders off")
    }

    /// Times the refusal switched Reminders off.
    private var switchedOff = 0

    /// Review 5 of brief 209: a no switches Reminders off, as the Settings switch and the first reminder's question do;
    /// a yes leaves it on.
    func testANoSwitchesRemindersOffAndAYesLeavesThemOn() async throws {
        try addTimedTask()
        center.answer = false
        var asked = await ask("local change")
        XCTAssertTrue(asked)
        XCTAssertEqual(switchedOff, 1, "refused: Reminders off, so Settings no longer says on")
        latch = NotificationScheduler.OnceLatch()
        center.status = .notDetermined
        center.answer = true
        asked = await ask("local change")
        XCTAssertTrue(asked)
        XCTAssertEqual(switchedOff, 1, "allowed: Reminders stay on")
    }

    func testARestoredPhoneIsAskedOnceAtTheFirstSaveThatLeavesAReminder() async throws {
        try addTimedTask()
        var asked = await ask("launch")
        XCTAssertFalse(asked, "never at launch")
        asked = await ask("app")
        XCTAssertFalse(asked, "never as the app comes forward")
        asked = await ask("launch, local change")
        XCTAssertFalse(asked, "a save folded into the launch's pass is still the launch")
        asked = await ask("import")
        XCTAssertFalse(asked, "tasks from another device are not this person's moment")
        XCTAssertEqual(center.requests, 0)

        asked = await ask("local change")
        XCTAssertTrue(asked)
        XCTAssertEqual(center.requests, 1, "the system's question, once")
        asked = await ask("import, local change")
        XCTAssertFalse(asked)
        XCTAssertEqual(center.requests, 1, "once a run, and the system remembers the answer after that")
    }

    func testOnceTheSystemWasAskedHereItIsNeverAskedAgain() async throws {
        try addTimedTask()
        for status in [UNAuthorizationStatus.authorized, .denied, .provisional] {
            center.status = status
            let asked = await ask("local change")
            XCTAssertFalse(asked, "\(status.rawValue)")
        }
        XCTAssertEqual(center.requests, 0)
    }

    func testNothingIsAskedWithRemindersOffBehindOrWithNothingToRemind() async throws {
        var asked = await ask("local change")
        XCTAssertFalse(asked, "no task to remind")
        XCTAssertEqual(center.reads, 0, "the centre is not even read")
        context.insert(TaskItem(title: "Undated"))
        try context.save()
        asked = await ask("local change")
        XCTAssertFalse(asked, "an undated task reminds nothing")
        try addTimedTask()
        asked = await ask("local change", remindersOn: false)
        XCTAssertFalse(asked, "reminders off: the first reminder's own ask is the way (shouldAskAtFirstReminder)")
        inFront = false
        asked = await ask("local change")
        XCTAssertFalse(asked, "woken in the background nobody can answer")
        XCTAssertEqual(center.requests, 0)
        inFront = true
        asked = await ask("local change")
        XCTAssertTrue(asked)
    }

    func testATaskWithAReminderOfItsOwnCountsToo() async throws {
        let task = TaskItem(title: "Water the plants")
        task.reminderDate = Date().addingTimeInterval(600)
        context.insert(task)
        try context.save()
        let asked = await ask("local change")
        XCTAssertTrue(asked)
    }

    func testTheRule() {
        func rule(on: Bool = true, _ status: UNAuthorizationStatus = .notDetermined, front: Bool = true,
                  reason: String = "local change", something: Bool = true, asked: Bool = false) -> Bool {
            NotificationScheduler.shouldAskOnRestoredDevice(remindersOn: on, authorization: status, inFront: front,
                                                            reason: reason, hasSomethingToRemind: something,
                                                            askedThisRun: asked)
        }
        XCTAssertTrue(rule())
        XCTAssertFalse(rule(on: false))
        XCTAssertFalse(rule(.denied))
        XCTAssertFalse(rule(.authorized))
        XCTAssertFalse(rule(front: false))
        XCTAssertFalse(rule(reason: "launch"))
        XCTAssertFalse(rule(reason: "app"))
        XCTAssertFalse(rule(reason: "calendar changed"))
        XCTAssertFalse(rule(reason: "calendar changed, local change"), "the day's roll-over saves tasks by itself")
        XCTAssertFalse(rule(reason: "day changed, local change"))
        XCTAssertFalse(rule(reason: "sync save"), "the engine's own saves (review 1 of brief 209)")
        XCTAssertFalse(rule(reason: "local change without a task"), "a Group, a label, a filter, a deletion")
        XCTAssertTrue(rule(reason: "import, local change"))
        XCTAssertTrue(rule(reason: "local change, sync save"))
        XCTAssertFalse(rule(something: false))
        XCTAssertFalse(rule(asked: true))
        // The first reminder's own ask (a device that never chose) is untouched: it never sees reminders on.
        XCTAssertFalse(NotificationScheduler.shouldAskAtFirstReminder(everChosen: true, alreadyAsked: true,
                                                                      authorization: .notDetermined, hasOwnReminder: true))
    }
}

/// Brief 209, review 1: what each save is called, read on the posting thread inside `save()`.
@MainActor
final class SaveReasonTests: XCTestCase {
    func testOnlyAPersonsSaveOfATaskIsALocalChange() throws {
        let container = ModelContainerFactory.preview()
        var reasons: [String] = []
        let center = NotificationCenter.default
        let token = center.addObserver(forName: ModelContext.didSave, object: nil, queue: nil) { note in
            guard (note.object as? ModelContext)?.container === container else { return }
            reasons.append(NotificationScheduler.saveReason(note))
        }
        defer { center.removeObserver(token) }

        let engine = SwiftDataSyncStore.makeContext(container)
        engine.insert(TaskItem(title: "From iCloud"))
        try engine.save()
        let person = container.mainContext
        let task = TaskItem(title: "Typed in quick add")
        person.insert(task)
        try person.save()
        task.title = "Typed in quick add, then edited"
        try person.save()
        person.insert(TaskLabel(name: "errands"))
        try person.save()

        XCTAssertEqual(reasons, ["sync save", "local change", "local change", "local change without a task"])
    }
}

// MARK: - Reviewer of brief 209 (uncommitted): a save made by sync is not a person's save

@MainActor
final class Review209SyncSaveReasonTests: XCTestCase {
    /// The restored device's question waits for "a save made here" (`isAPersonsSave`): the reason the triggers give a
    /// `ModelContext.didSave`. The engine's own saves (tasks from iCloud) post the same notification; they must not read
    /// as a person's save, or the question comes seconds after launch with nobody having touched anything.
    func testTheEnginesSaveIsNotAPersonsSave() throws {
        let center = NotificationCenter()
        var reasons: [String] = []
        let tokens = NotificationScheduler.observeTriggers(in: center) { reasons.append($0) }
        defer { tokens.forEach(center.removeObserver) }
        let container = ModelContainerFactory.preview()
        let engine = SwiftDataSyncStore.makeContext(container)
        center.post(name: ModelContext.didSave, object: engine, userInfo: [:])
        XCTAssertEqual(reasons.count, 1)
        XCTAssertFalse(NotificationScheduler.isAPersonsSave(reasons.joined(separator: ", ")),
                       "the engine's save was read as \(reasons): the restored device would be asked with nobody acting")
    }
}

// MARK: - Reviewer of brief 209, round 2 (uncommitted)

@MainActor
final class Review209EverySaveReschedulesTests: XCTestCase {
    /// 0.9.21 rescheduled after every `ModelContext.didSave`. The triggers now read each save's reason on the posting
    /// thread; every kind of save, on the main thread or off it, must still reach the reschedule.
    func testEverySaveStillReachesTheReschedule() async throws {
        let container = ModelContainerFactory.preview()
        var handled: [String] = []
        let tokens = NotificationScheduler.observeTriggers { handled.append($0) }
        defer { tokens.forEach(NotificationCenter.default.removeObserver) }
        var saves = 0

        // The engine's own save, on a context of its own (on this thread).
        let engine = SwiftDataSyncStore.makeContext(container)
        engine.insert(TaskItem(title: "From iCloud"))
        try engine.save(); saves += 1
        // A person's insert, an edit, a sub-task added and ticked, a label only, a deletion only.
        let main = container.mainContext
        let task = TaskItem(title: "Dentist", dueDate: Date().addingTimeInterval(3_600))
        main.insert(task)
        try main.save(); saves += 1
        task.hasDueTime = true
        try main.save(); saves += 1
        let sub = TaskItem(title: "Bring the card")
        main.insert(sub)
        sub.parent = task
        try main.save(); saves += 1
        sub.isCompleted = true
        try main.save(); saves += 1
        main.insert(TaskLabel(name: "errands"))
        try main.save(); saves += 1
        main.delete(sub)
        try main.save(); saves += 1
        // A save off the main thread (a context of its own on another thread).
        try await Task.detached {
            let background = ModelContext(container)
            background.insert(TaskItem(title: "Said to Siri"))
            try background.save()
        }.value
        saves += 1
        for _ in 0..<100 where handled.count < saves { try await Task.sleep(for: .milliseconds(20)) }

        XCTAssertGreaterThanOrEqual(handled.count, saves, "every save reaches the reschedule: \(handled)")
        XCTAssertTrue(handled.contains("sync save") && handled.contains("local change")
                      && handled.contains("local change without a task"), "\(handled)")
    }
}
