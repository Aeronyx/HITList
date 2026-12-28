import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// complete_tasks, reopen_tasks, delete_tasks and restore_tasks (brief 222), and the app's Undo after them. The clock is
/// Wednesday 2026-11-04 10:00 on this device.
@MainActor
final class ClaudeCompletingTests: XCTestCase {
    private func results(_ answer: ClaudeToolsWorld.Answer) -> [String] { answer.rows.map { $0["result"]?.stringValue ?? $0["error"]?.stringValue ?? "" } }

    private func ids(_ tasks: TaskItem...) -> [String: JSONValue] { ["ids": .array(tasks.map { .string($0.id.uuidString) })] }

    // MARK: complete_tasks

    func testCompletingDoesWhatATapDoesAndSaysWhat() throws {
        let w = ClaudeToolsWorld()
        let trip = try w.insert("Plan the trip", group: "Travel"), flights = try w.insert("Book flights", under: trip)
        let water = try w.insert("Water plants", due: w.day(0), repeats: .daily), standup = try w.insert("Stand-up", due: w.day(-2, hour: 9), timed: true, repeats: .weekdays)
        let gym = try Flipboard.createSwitch(title: "Gym", rule: .weekly, flipTarget: 2, in: w.context, now: w.now), meds = try Flipboard.createSwitch(title: "Meds", rule: .daily, in: w.context, now: w.now)
        let old = try w.insert("Old thing", doneAt: w.day(-3))
        let answer = w.call(ClaudeTools.completeTasks, on: trip, water, standup, gym, meds, old)
        XCTAssertFalse(answer.isError)
        XCTAssertEqual(results(answer), ["completed", "moved to its next date", "moved to its next date", "one flip counted, still due", "flipped to done for now", "already completed"])
        XCTAssertEqual(answer["completed"], 5)
        XCTAssertEqual(answer["unchanged"], 1)
        XCTAssertTrue(trip.isCompleted)
        XCTAssertTrue(flights.isCompleted, "its open sub-tasks with it")
        XCTAssertEqual(answer.rows[0]["subtasks"], "1 of 1 done")
        XCTAssertFalse(water.isCompleted)
        XCTAssertEqual(answer.rows[1]["due"], .string(ClaudeDates.day(w.day(1), calendar: w.calendar)))
        XCTAssertEqual(answer.rows[1]["was_due"], .string(ClaudeDates.day(w.day(0), calendar: w.calendar)))
        XCTAssertNil(answer.rows[1]["note"])
        XCTAssertEqual(answer.rows[2]["was_due"], .string(ClaudeDates.moment(w.day(-2, hour: 9), calendar: w.calendar)))
        XCTAssertEqual(standup.dueDate, w.day(1, hour: 9), "the next one still to come")
        XCTAssertEqual(answer.rows[3]["flips"], "1 of 2")
        XCTAssertEqual(answer.rows[4]["switch"], "done for now")
        XCTAssertEqual(w.completed.map(\.title), ["Plan the trip", "Water plants", "Stand-up", "Gym", "Meds"], "each to the app's Undo")
        XCTAssertEqual(w.writes, 1)
        XCTAssertEqual(w.logged.map(\.message), ["Claude completed 5 tasks"])
        XCTAssertFalse("\(w.logged)".contains("Plan the trip"), "never a word of a task")
        XCTAssertFalse(w.call(ClaudeTools.completeTasks, on: old).isError, "it is as asked")
        XCTAssertEqual(w.writes, 1)
        // The switches the app lets be once they are done for now: one on a board, one that takes several flips.
        let board = try Flipboard.createSwitchboard(name: "Before Bed", in: w.context), floss = try Flipboard.createSwitch(title: "Floss", rule: .daily, board: board, in: w.context, now: w.now)
        w.call(ClaudeTools.completeTasks, on: floss, gym)
        let again = w.call(ClaudeTools.completeTasks, on: floss, gym)
        XCTAssertTrue(again.isError)
        XCTAssertEqual(results(again), ["That Flipboard switch is already done for now.", "as item 1"], "said once")
    }

    /// A repeat rolls on once for a call, however often it is named; and one done before its day says so, as the person may
    /// have ticked today's on another device since Claude looked.
    func testARepeatRollsOnOnce() throws {
        let w = ClaudeToolsWorld(), water = try w.insert("Water plants", due: w.day(0), repeats: .daily)
        let id = JSONValue.string(water.id.uuidString)
        let answer = w.call(ClaudeTools.completeTasks, ["ids": [id, .string(water.id.uuidString.lowercased()), id]])
        XCTAssertEqual(answer.rows.count, 1)
        XCTAssertEqual(water.dueDate.map(w.calendar.startOfDay), w.day(1))
        let ahead = w.call(ClaudeTools.completeTasks, ["ids": [id]])
        XCTAssertEqual(water.dueDate.map(w.calendar.startOfDay), w.day(2))
        XCTAssertEqual(ahead.rows.first?["note"], "It was not due before that day, which is the one now done.")
        XCTAssertEqual(ahead.rows.first?["was_due"], "2026-11-05")
    }

    /// A task and its sub-tasks named together, in any order: a repeating one starts its next date with its list open, and none
    /// of it is ticked for that date.
    func testASubtaskNamedWithItsTaskGoesWithIt() throws {
        for order in [[0, 1, 2], [2, 1, 0], [1, 0, 2]] {
            let w = ClaudeToolsWorld()
            let clean = try w.insert("Clean", due: w.day(0), repeats: .weekly), hall = try w.insert("Hall", under: clean), stairs = try w.insert("Stairs", doneAt: w.day(-1), under: clean)
            let named = [clean, hall, stairs]
            let answer = w.call(ClaudeTools.completeTasks, ["ids": .array(order.map { .string(named[$0].id.uuidString) })])
            XCTAssertFalse(hall.isCompleted, "\(order)")
            XCTAssertFalse(stairs.isCompleted, "\(order)")
            XCTAssertEqual(clean.dueDate.map(w.calendar.startOfDay), w.day(7))
            XCTAssertEqual(answer.rows.compactMap { $0["title"]?.stringValue }, order.map { named[$0].title }, "in the order asked")
            XCTAssertTrue(results(answer)[order.firstIndex(of: 1)!].hasPrefix("done with its task, which repeats"), "\(results(answer))")
            XCTAssertEqual(w.completed.map(\.title), ["Clean"])
            // And undone in one.
            let toast = try XCTUnwrap(w.completed.first)
            XCTAssertTrue(Flipboard.undo(toast, on: clean, in: w.context))
            XCTAssertTrue(stairs.isCompleted, "ticked before, ticked again")
            XCTAssertFalse(hall.isCompleted)
        }
        let w = ClaudeToolsWorld(), trip = try w.insert("Trip"), flights = try w.insert("Flights", under: trip)
        XCTAssertEqual(results(w.call(ClaudeTools.completeTasks, on: flights, trip)), ["completed with its task", "completed"])
        // Its task done already, a sub-task stands for itself.
        let late = try w.insert("Late", under: trip)
        XCTAssertEqual(results(w.call(ClaudeTools.completeTasks, on: trip, late)), ["already completed", "completed"])
        XCTAssertTrue(late.isCompleted)
    }

    func testIdsThatAreNone() throws {
        let w = ClaudeToolsWorld(), milk = try w.insert("Buy milk")
        for tool in [ClaudeTools.completeTasks, ClaudeTools.reopenTasks, ClaudeTools.deleteTasks] {
            XCTAssertTrue(w.call(tool, ["ids": []]).isError)
            XCTAssertTrue(w.call(tool, [:]).text.contains("needs \"ids\""), tool)
            XCTAssertTrue(w.call(tool, ["id": "x"]).text.contains("has no \"id\": it takes ids"), tool)
            let answer = w.call(tool, ["ids": ["Buy milk", .string(UUID().uuidString)]])
            XCTAssertTrue(answer.isError)
            XCTAssertTrue(answer.error(0).contains("is not a task's id"))
            XCTAssertEqual(answer.error(1), "No task with that id. find_tasks gives the ids there are.")
        }
        XCTAssertFalse(milk.isCompleted)
        XCTAssertEqual(w.writes, 0)
        let one = w.call(ClaudeTools.completeTasks, ["ids": .string(milk.id.uuidString)])
        XCTAssertEqual(results(one), ["completed"], "one id without its brackets")
    }

    // MARK: Undo in the app

    /// The toast's Undo puts back every completion of a batch, as it does a person's own.
    func testTheAppsUndoTakesBackABatch() throws {
        let w = ClaudeToolsWorld()
        let trip = try w.insert("Plan the trip"), flights = try w.insert("Book flights", under: trip), done = try w.insert("Passport", doneAt: w.day(-1), under: trip)
        let water = try w.insert("Water plants", due: w.day(0, hour: 9), timed: true, repeats: .daily)
        water.reminderDate = w.day(0, hour: 8)
        let meds = try Flipboard.createSwitch(title: "Meds", rule: .daily, in: w.context, now: w.now)
        try w.context.save()
        let before = [Held(trip), Held(water), Held(meds)]
        w.call(ClaudeTools.completeTasks, on: trip, water, meds)
        XCTAssertNotEqual([Held(trip), Held(water), Held(meds)], before)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "ClaudeCompletingTests")), center = NotificationCenter()
        let popouts = PopoutController(draftDefaults: defaults, center: center)
        for record in w.completed { center.post(name: .claudeDidCompleteTask, object: nil, userInfo: [ClaudeConnector.completedTaskKey: record]) }
        XCTAssertEqual(popouts.toast.message, "3 completed")
        popouts.undoCompletions(in: w.context)
        XCTAssertEqual([Held(trip), Held(water), Held(meds)], before)
        XCTAssertFalse(trip.isCompleted)
        XCTAssertFalse(flights.isCompleted)
        XCTAssertTrue(done.isCompleted, "one ticked before stays ticked")
        // One that Claude deleted meanwhile is passed over.
        w.call(ClaudeTools.completeTasks, on: trip)
        center.post(name: .claudeDidCompleteTask, object: nil, userInfo: [ClaudeConnector.completedTaskKey: try XCTUnwrap(w.completed.last)])
        w.call(ClaudeTools.deleteTasks, on: trip)
        popouts.undoCompletions(in: w.context)
        XCTAssertFalse(try w.titles().contains("Plan the trip"))
    }

    /// The app's own Undo of a move holds after a change of Claude's to another field, and lets a date Claude changed since be.
    func testTheAppsUndoOfAMoveAfterAChangeOfClaudes() throws {
        let w = ClaudeToolsWorld(), task = try w.insert("Call Sam", due: w.day(0))
        let move = try XCTUnwrap(TaskActions.move(task, to: w.day(3), in: w.context))
        w.update(task, ["priority": 1, "title": "Call Samuel"])
        XCTAssertTrue(TaskActions.undo(move, in: w.context))
        XCTAssertEqual(task.dueDate.map(w.calendar.startOfDay), w.day(0))
        XCTAssertEqual(task.title, "Call Samuel")
        let again = try XCTUnwrap(TaskActions.move(task, to: w.day(3), in: w.context))
        w.update(task, ["due": "2026-11-20"])
        XCTAssertFalse(TaskActions.undo(again, in: w.context))
        XCTAssertEqual(task.dueDate.map(w.calendar.startOfDay), w.day(16))
    }

    // MARK: reopen_tasks

    func testReopeningIsTheAppsOwnWayBack() throws {
        let w = ClaudeToolsWorld()
        let trip = try w.insert("Plan the trip"), flights = try w.insert("Book flights", under: trip), passport = try w.insert("Passport", doneAt: w.day(-1), under: trip)
        let water = try w.insert("Water plants", due: w.day(0), repeats: .daily), open = try w.insert("Open")
        let gym = try Flipboard.createSwitch(title: "Gym", rule: .weekly, in: w.context, now: w.now)
        w.call(ClaudeTools.completeTasks, on: trip, water, gym)
        let answer = w.call(ClaudeTools.reopenTasks, on: trip, water, gym, open)
        XCTAssertEqual(Array(results(answer).prefix(1)), ["open again"])
        XCTAssertTrue(answer.error(1).contains("give update_tasks the date it had"), answer.error(1))
        XCTAssertEqual(results(answer)[2...], ["flipped back to due", "already open"])
        XCTAssertFalse(trip.isCompleted)
        XCTAssertFalse(flights.isCompleted, "completed with its task, open with it")
        XCTAssertTrue(passport.isCompleted, "ticked on its own")
        XCTAssertEqual(Flipboard.side(of: gym, now: w.now), .red)
        XCTAssertEqual(answer["reopened"], 2)
        // What it says to do about the repeating one does it.
        w.update(water, ["due": "2026-11-04"])
        XCTAssertEqual(water.dueDate.map(w.calendar.startOfDay), w.day(0))
        XCTAssertEqual(water.recurrenceRule, .daily)

        w.call(ClaudeTools.completeTasks, on: trip)
        let alone = w.call(ClaudeTools.reopenTasks, on: flights)
        XCTAssertFalse(flights.isCompleted)
        XCTAssertTrue(trip.isCompleted)
        XCTAssertNotNil(alone.rows.first?["note"], "it is in a completed task")
        TaskActions.toggleCompletion(flights, in: w.context, now: w.now)
        XCTAssertEqual(results(w.call(ClaudeTools.reopenTasks, on: passport, flights, trip)), ["open again", "open again with its task", "open again"])
        XCTAssertFalse(passport.isCompleted, "named, so it opens too")
    }

    // MARK: delete_tasks and restore_tasks

    private func whole(_ w: ClaudeToolsWorld) throws -> TaskItem {
        let board = try Flipboard.createSwitchboard(name: "Before Bed", in: w.context)
        let task = try w.insert("Plan the trip", ["home", "away"], due: w.day(1, hour: 15), timed: true, group: "Travel", priority: 2, repeats: RecurrenceRule.weekly.timed(to: w.day(1, hour: 15), hasTime: true),
                                notes: "Lisbon\n“Porto”")
        task.reminderOffsetMinutes = 10
        task.reminderDate = w.day(1, hour: 8)
        task.deadline = w.day(9)
        task.locationName = "Lisbon"
        task.flipTarget = 3
        task.flipCount = 1
        task.flipPeriodStart = w.day(0)
        task.overdueBecomesTask = true
        task.switchboard = board
        try w.insert("Book flights", notes: "Window seat", under: task)
        try w.insert("Passport", doneAt: w.day(-1, hour: 12), under: task)
        try w.context.save()
        return task
    }

    /// Every field of a task and its sub-tasks, as a backup has them; the moment of change apart, which is now.
    private func records(_ w: ClaudeToolsWorld) throws -> [Snapshot.TaskRecord] {
        try SnapshotBuilder.build(from: w.context, deviceName: "").tasks.map { record in
            var record = record
            record.updatedAt = .distantPast
            record.labelIDs.sort { $0.uuidString < $1.uuidString }
            return record
        }.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    func testADeletedTaskComesBackWholeUnderItsOwnIds() throws {
        let w = ClaudeToolsWorld(), task = try whole(w), id = task.id, before = try records(w)
        let answer = w.call(ClaudeTools.deleteTasks, on: task)
        XCTAssertFalse(answer.isError, answer.text)
        XCTAssertEqual(answer["deleted"], 1)
        XCTAssertEqual(answer["restorable_until"], "2026-12-04")
        XCTAssertEqual(answer.rows.first?["description"], "Lisbon\n“Porto”")
        XCTAssertEqual(answer.rows.first?["subtasks"]?.arrayValue?.compactMap { $0["title"]?.stringValue }, ["Book flights", "Passport"])
        XCTAssertEqual(try w.titles(), [], "its sub-tasks with it")
        XCTAssertEqual(w.logged.last?.message, "Claude deleted 1 task")

        XCTAssertEqual(w.call(ClaudeTools.restoreTasks, ["ids": []]).titles, ["Plan the trip"])
        let start = Date(), back = w.call(ClaudeTools.restoreTasks, ["ids": [.string(id.uuidString)]])
        XCTAssertEqual(results(back), ["restored"], back.text)
        XCTAssertNil(back.rows.first?["note"])
        XCTAssertEqual(try records(w), before)
        let returned = try w.task("Plan the trip")
        XCTAssertGreaterThanOrEqual(returned.updatedAt, start.addingTimeInterval(-1), "an edit made now, or the deletion would win on the other devices")
        XCTAssertEqual(returned.project?.name, "Travel")
        XCTAssertFalse(FileManager.default.fileExists(atPath: w.deletedURL.path), "nothing is kept of what is back")
        XCTAssertEqual(w.call(ClaudeTools.restoreTasks, ["ids": []])["restorable"], 0)
        XCTAssertEqual(results(w.call(ClaudeTools.restoreTasks, ["ids": [.string(id.uuidString)]])), ["not deleted"])
    }

    func testDeletingABatch() throws {
        let w = ClaudeToolsWorld()
        let trip = try w.insert("Trip"), flights = try w.insert("Flights", under: trip), pack = try w.insert("Pack", under: trip), milk = try w.insert("Milk"), clean = try w.insert("Clean"), hall = try w.insert("Hall", under: clean)
        let flightsID = flights.id, tripID = trip.id, hallID = hall.id
        let answer = w.call(ClaudeTools.deleteTasks, ["ids": .array([flights, trip, milk, hall].map { .string($0.id.uuidString) } + [.string(UUID().uuidString), .string(milk.id.uuidString)])])
        XCTAssertEqual(answer["deleted"], 4)
        XCTAssertEqual(answer["failed"], 1)
        XCTAssertEqual(answer.rows.count, 5, "one named twice is one")
        XCTAssertEqual(answer.rows[0]["result"], "deleted with its task")
        XCTAssertEqual(answer.rows[0]["title"], "Flights")
        XCTAssertEqual(try w.titles(), ["Clean"])
        _ = pack
        // The one that went with its task comes back with it; the one deleted for itself, on its own.
        XCTAssertTrue(w.call(ClaudeTools.restoreTasks, ["ids": [.string(flightsID.uuidString)]]).error().contains("that task's id is \(tripID.uuidString)"))
        XCTAssertEqual(w.call(ClaudeTools.restoreTasks, ["ids": [.string(tripID.uuidString), .string(hallID.uuidString)]])["restored"], 2)
        XCTAssertEqual(try w.titles(), ["Clean", "Flights", "Hall", "Pack", "Trip"])
        XCTAssertEqual(try w.task("Flights").parent?.id, tripID)
        XCTAssertEqual(try w.task("Hall").parent?.id, clean.id)
        XCTAssertEqual(w.call(ClaudeTools.restoreTasks, ["ids": []]).titles, ["Milk"])
    }

    /// What it was in is gone since: it comes back all the same, and says where it is now.
    func testATaskComesBackWhereItsGroupItsLabelItsBoardAndItsTaskAreGone() throws {
        let w = ClaudeToolsWorld(), task = try whole(w), id = task.id
        w.call(ClaudeTools.deleteTasks, on: task)
        for group in try w.handler.groups() { w.context.delete(group) }
        for label in try w.handler.labels() where label.name == "away" { w.context.delete(label) }
        for board in try Flipboard.switchboards(in: w.context) { w.context.delete(board) }
        try w.context.save()
        let back = w.call(ClaudeTools.restoreTasks, ["ids": [.string(id.uuidString)]])
        XCTAssertEqual(back.rows.first?["note"], "Its Group “Travel” is gone, so it is in the Inbox. Its Switchboard “Before Bed” is gone, so it is on none. No longer a label: @away.")
        XCTAssertNil(try w.task("Plan the trip").project)
        XCTAssertEqual(try w.task("Plan the trip").labelList.map(\.name), ["home"])

        for mode in ClaudeAccessRule.Mode.allCases {
            let w = ClaudeToolsWorld(mode), trip = try w.insert("Trip", ["claude"]), flights = try w.insert("Flights", under: trip), id = flights.id
            w.call(ClaudeTools.deleteTasks, on: flights)
            w.call(ClaudeTools.deleteTasks, on: trip)
            let back = w.call(ClaudeTools.restoreTasks, ["ids": [.string(id.uuidString)]])
            XCTAssertEqual(back.rows.first?["note"], "The task it was under is gone, so it is a task of its own.", mode.rawValue)
            XCTAssertTrue(w.handler.isVisible(try w.task("Flights")), "still in Claude's sight: \(mode)")
        }
    }

    /// "Delete the Personal Group and everything in it. No wait, bring that back": the Group made again is the one it was in.
    func testATaskComesBackIntoWhatWasMadeAgain() throws {
        let w = ClaudeToolsWorld(), task = try whole(w), id = JSONValue.string(task.id.uuidString)
        try Flipboard.add(task, in: w.context, now: w.now)
        let before = Held(task)
        w.call(ClaudeTools.deleteTasks, on: task)
        for (kind, name) in [("group", "Travel"), ("label", "away"), ("switchboard", "Before Bed")] {
            XCTAssertEqual(w.call(ClaudeTools.deleteLists, ["items": [["kind": .string(kind), "id": .string(name)]]])["deleted"], 1)
            XCTAssertEqual(w.call(ClaudeTools.saveLists, ["items": [["kind": .string(kind), "name": .string(name)]]])["saved"], 1)
        }
        let back = w.call(ClaudeTools.restoreTasks, ["ids": [id]])
        XCTAssertNil(back.rows.first?["note"], back.text)
        XCTAssertEqual(Held(try w.task("Plan the trip")), before)
        XCTAssertEqual(try w.task("Book flights").project?.name, "Travel", "its sub-tasks with it")
        // A sub-task comes back to where its task is by now.
        let flights = try w.task("Book flights"), flightsID = JSONValue.string(flights.id.uuidString)
        w.call(ClaudeTools.deleteTasks, on: flights)
        w.update(try w.task("Plan the trip"), ["group": "Holidays"])
        XCTAssertNil(w.call(ClaudeTools.restoreTasks, ["ids": [flightsID]]).rows.first?["note"])
        XCTAssertEqual(try w.task("Book flights").project?.name, "Holidays")
        // One of the name that holds only hidden tasks is told as none.
        w.call(ClaudeTools.deleteTasks, on: try w.task("Plan the trip"))
        w.call(ClaudeTools.deleteLists, ["items": [["kind": "group", "id": "Holidays"]]])
        try w.insert("Secret", ["private"], group: "Holidays")
        XCTAssertEqual(w.call(ClaudeTools.restoreTasks, ["ids": [id]]).rows.first?["note"], "Its Group “Holidays” is gone, so it is in the Inbox.")
    }

    func testWhatWasDeletedIsKeptThirtyDaysForThisAccountAlone() throws {
        let w = ClaudeToolsWorld(), milk = try w.insert("Milk"), id = JSONValue.string(milk.id.uuidString)
        w.account = "acct1:one"
        w.call(ClaudeTools.deleteTasks, on: milk)
        w.account = "acct1:two"
        XCTAssertEqual(w.call(ClaudeTools.restoreTasks, ["ids": []])["restorable"], 0, "another person's on the same Mac")
        XCTAssertTrue(w.call(ClaudeTools.restoreTasks, ["ids": [id]]).error().contains("Nothing with that id was deleted by Claude on this device in the last 30 days, and each device keeps only what it deleted itself."))
        w.account = "acct1:one"
        w.now = w.now.addingTimeInterval(30 * 86_400 - 60)
        XCTAssertEqual(w.call(ClaudeTools.restoreTasks, ["ids": []])["restorable"], 1)
        w.now = w.now.addingTimeInterval(120)
        XCTAssertEqual(w.call(ClaudeTools.restoreTasks, ["ids": []])["restorable"], 0)
        XCTAssertTrue(w.call(ClaudeTools.restoreTasks, ["ids": [id]]).isError)
        // The next delete takes the old ones out of the file.
        w.call(ClaudeTools.deleteTasks, on: try w.insert("Eggs"))
        XCTAssertFalse(try String(contentsOf: w.deletedURL, encoding: .utf8).contains("Milk"))
    }

    /// Nor does it wait for the next: what is too old goes at a launch, whoever deleted it, and the rest stays.
    func testWhatIsTooOldGoesAtALaunch() throws {
        let w = ClaudeToolsWorld()
        w.call(ClaudeTools.deleteTasks, on: try w.insert("Milk"))
        w.now = w.now.addingTimeInterval(20 * 86_400)
        w.call(ClaudeTools.deleteTasks, on: try w.insert("Eggs"))
        let kept = ClaudeDeletedTasks(url: w.deletedURL, account: "acct1:another")
        kept.clearOld(now: w.now)
        XCTAssertEqual(try String(contentsOf: w.deletedURL, encoding: .utf8).contains("Milk"), true)
        kept.clearOld(now: w.now.addingTimeInterval(11 * 86_400))
        let left = try String(contentsOf: w.deletedURL, encoding: .utf8)
        XCTAssertFalse(left.contains("Milk"))
        XCTAssertTrue(left.contains("Eggs"))
        kept.clearOld(now: w.now.addingTimeInterval(40 * 86_400))
        XCTAssertFalse(FileManager.default.fileExists(atPath: w.deletedURL.path))
        kept.clearOld() // with no file there is nothing to do
    }

    /// However many there are, all of them are listed; and where they are more than an answer holds, how many are not.
    func testAllThatCanBeRestoredIsListed() throws {
        let w = ClaudeToolsWorld(), tasks = try (0..<140).map { try w.insert("Task \($0)") }
        for start in stride(from: 0, to: 140, by: 50) {
            w.now = w.now.addingTimeInterval(60)
            w.call(ClaudeTools.deleteTasks, ["ids": .array(tasks[start..<min(start + 50, 140)].map { .string($0.id.uuidString) })])
        }
        let answer = w.call(ClaudeTools.restoreTasks, ["ids": []])
        XCTAssertEqual(answer["restorable"], 140)
        XCTAssertEqual(answer.rows.count, 140)
        XCTAssertNil(answer["not_listed"])
        XCTAssertEqual(answer.titles.first, "Task 100", "the last deleted first")
        let long = String(repeating: "x", count: 480)
        for _ in 0..<5 { w.call(ClaudeTools.deleteTasks, ["ids": .array(try (0..<50).map { _ in .string(try w.insert(long).id.uuidString) })]) }
        let some = w.call(ClaudeTools.restoreTasks, ["ids": []])
        XCTAssertLessThanOrEqual(ClaudeAnswer.length(some.text), ClaudeAnswer.limit)
        XCTAssertEqual(some["not_listed"], .int(390 - some.rows.count))
    }

    /// With no copy there is no way back, so there is no delete.
    func testNothingIsDeletedThatCannotBeKept() throws {
        let w = ClaudeToolsWorld(), milk = try w.insert("Milk")
        try FileManager.default.createDirectory(at: w.deletedURL, withIntermediateDirectories: true)
        let answer = w.call(ClaudeTools.deleteTasks, on: milk)
        XCTAssertTrue(answer.isError)
        XCTAssertTrue(answer.text.hasPrefix("HITList could not keep a copy of what would be deleted, so nothing was deleted"), answer.text)
        XCTAssertEqual(try w.titles(), ["Milk"])
        XCTAssertEqual(w.writes, 0)
    }

    /// A file a later build wrote is set aside, never written over.
    func testAFileThatCannotBeReadIsSetAside() throws {
        let w = ClaudeToolsWorld(), folder = w.deletedURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{\"version\":9}".utf8).write(to: w.deletedURL)
        XCTAssertEqual(w.call(ClaudeTools.deleteTasks, on: try w.insert("Milk"))["deleted"], 1)
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(files.count, 2, "\(files)")
        XCTAssertEqual(w.call(ClaudeTools.restoreTasks, ["ids": []]).titles, ["Milk"])
    }

    /// Never the real app's: a Mac's test host is in the real app's container.
    func testTheTestsKeepTheirOwnFile() {
        XCTAssertFalse(ClaudeDeletedTasks.live.url.path.contains("Application Support"), ClaudeDeletedTasks.live.url.path)
        XCTAssertTrue(ClaudeDeletedTasks.live.url.lastPathComponent.contains("HITList"))
        XCTAssertEqual(ClaudeDeletedTasks.live.url, ClaudeDeletedTasks.live.url, "one for the process")
        XCTAssertNotNil(ClaudeDeletedTasks.live.url.lastPathComponent.firstMatch(of: #/, [0-9A-F-]{36}\)\.json/#), "and no other process's: two test hosts restored each other's")
        XCTAssertFalse(AppGroup.containerURL.map { ClaudeDeletedTasks.live.url.path.hasPrefix($0.path) } ?? false)
    }

    // MARK: The permission

    func testTheLastFourAskThePermission() throws {
        let w = ClaudeToolsWorld(), milk = try w.insert("Milk", group: "Shop")
        w.mayOrganize = false
        let group = try XCTUnwrap(w.handler.groups().first)
        for (tool, arguments) in [(ClaudeTools.deleteTasks, ids(milk)), (ClaudeTools.restoreTasks, ["ids": []]), (ClaudeTools.saveLists, ["items": [["kind": "group", "name": "New"]]]),
                                  (ClaudeTools.deleteLists, ["items": [["kind": "group", "id": .string(group.id.uuidString)]]])] as [(String, [String: JSONValue])] {
            XCTAssertTrue(ClaudeTools.organizing.contains(tool))
            let answer = w.call(tool, arguments)
            XCTAssertTrue(answer.isError)
            XCTAssertEqual(answer.text, "The user has not allowed Claude to delete and organize on this device. They can allow it in HITList: Settings, Claude, \"Let Claude delete and organize\". Nothing was changed.")
        }
        XCTAssertEqual(try w.titles(), ["Milk"])
        XCTAssertEqual(try w.groups(), ["Shop"])
        XCTAssertEqual(w.writes, 0)
        for tool in [ClaudeTools.completeTasks, ClaudeTools.reopenTasks] { XCTAssertFalse(w.call(tool, ids(milk)).isError, "the other seven need none") }
        XCTAssertFalse(ClaudeToolHandler(context: w.context, rule: w.rule).mayOrganize, "off unless it is said")
    }

    func testThePermissionIsOffUntilItIsSetAndEachStoresOwn() throws {
        let suite = "ClaudeCompletingTests-\(UUID().uuidString)", defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let main = ClaudeSettings(defaults: defaults, storeSuffix: nil), debug = ClaudeSettings(defaults: defaults, storeSuffix: "Development")
        XCTAssertFalse(main.mayOrganize)
        main.isAllowed = true
        XCTAssertFalse(main.mayOrganize, "the integration alone allows no deleting")
        main.mayOrganize = true
        XCTAssertTrue(main.mayOrganize)
        XCTAssertFalse(debug.mayOrganize)
        XCTAssertEqual(main.mayOrganizeKey, "claude.mayOrganize")
        XCTAssertEqual(debug.mayOrganizeKey, "claude.mayOrganize.Development")
        let container = ModelContainerFactory.preview()
        XCTAssertFalse(ClaudeToolHandler.live(context: container.mainContext, rule: main.rule, mayOrganize: debug.mayOrganize).mayOrganize)
        // Asked at each call, as the rule is.
        let endpoint = ClaudeConnector(settings: main).makeEndpoint(token: "t", context: container.mainContext)
        func answer() throws -> MCPToolResult { endpoint.result(for: try JSONEncoder().encode(ClaudeWire.Request(token: "t", tool: ClaudeTools.restoreTasks, arguments: ["ids": []]))) }
        XCTAssertFalse(try answer().isError)
        main.mayOrganize = false
        XCTAssertEqual(try answer().text, ClaudeToolHandler.ToolError.notAllowed.message)
    }
}
