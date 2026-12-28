import XCTest
import SwiftData
import SQLite3
import HITListCore
@testable import HITList

/// The review of Claude's eleven tools (brief 226): what was lost, changed, said or seen that nobody asked for. Each of these failed
/// before its mend. The clock is Wednesday 2026-11-04 10:00 on this device.
@MainActor
final class ClaudeReviewTests: XCTestCase {
    private func id(_ task: TaskItem) -> JSONValue { .string(task.id.uuidString) }
    private func id(_ list: any SharedIDModel) -> JSONValue { .string(list.id.uuidString) }

    /// Every field of these tasks as a backup has them, their moment of change too.
    private func records(_ w: ClaudeToolsWorld, _ ids: [UUID]) throws -> [Snapshot.TaskRecord] {
        try SnapshotBuilder.build(from: w.context, deviceName: "").tasks.filter { ids.contains($0.id) }.sorted { $0.id.uuidString < $1.id.uuidString }.map { record in
            var record = record
            record.labelIDs.sort { $0.uuidString < $1.uuidString }
            return record
        }
    }

    // MARK: Deleting a list

    /// A Group, a label and a Switchboard with a task or two of Claude's and others it doesn't see. Deleted, they took the hidden tasks to
    /// the Inbox, out of their label and off their board: Claude was not told, so nobody could have put them back.
    func testADeletedListLeavesTheTasksClaudeDoesNotSeeAsTheyWere() throws {
        for mode in ClaudeAccessRule.Mode.allCases {
            var answers: [String] = []
            for withHidden in [true, false] {
                let w = ClaudeToolsWorld(mode), seen = mode == .onlyShared ? ["claude", "errand"] : ["errand"], unseen = mode == .onlyShared ? ["errand"] : ["errand", "private"]
                let board = try Flipboard.createSwitchboard(name: "Evening", in: w.context)
                let report = try w.insert("Report", seen, due: w.day(1), group: "Work"), draft = try w.insert("Draft", under: report)
                let meds = try w.insert("Meds", seen + ["flipboard"], due: w.day(0), group: "Work", repeats: .daily)
                meds.switchboard = board
                var hidden: [UUID] = []
                if withHidden {
                    let secret = try w.insert("Secret", unseen, due: w.day(0), group: "Work"), old = try w.insert("Old secret", unseen, group: "Work", doneAt: w.day(-9))
                    let line = try w.insert("Line", under: secret), quiet = try w.insert("Quiet", unseen + ["flipboard"], due: w.day(0), group: "Work", repeats: .daily)
                    quiet.switchboard = board
                    hidden = [secret, old, line, quiet].map(\.id)
                }
                try w.context.save()
                let work = try XCTUnwrap(w.handler.groups().first), errand = try XCTUnwrap(w.handler.labels().first { $0.name == "errand" }), before = try records(w, hidden)
                let lists: [JSONValue] = [["kind": "group", "id": id(work)], ["kind": "label", "id": id(errand)], ["kind": "switchboard", "id": id(board)], ["kind": "group", "id": id(work)]]
                let answer = w.call(ClaudeTools.deleteLists, ["items": .array(lists)])
                XCTAssertEqual(answer["deleted"], 3, answer.text)
                XCTAssertEqual(answer.error(3), "No Group with that id. get_overview gives those there are.", "named twice")
                XCTAssertEqual(try records(w, hidden), before, "\(mode): not even their moment of change")
                for task in [report, draft, meds] { XCTAssertNil(task.project, "\(mode)") }
                XCTAssertFalse((report.labelList + meds.labelList).contains { $0.name == "errand" })
                XCTAssertNil(meds.switchboard)
                XCTAssertTrue(Flipboard.isMember(meds))
                // In the app they stay for the tasks that are in them, and the log says why; without any, they are gone.
                XCTAssertEqual(try w.groups(), withHidden ? ["Work"] : [])
                XCTAssertEqual(try w.labels().contains("errand"), withHidden)
                XCTAssertEqual(try Flipboard.switchboards(in: w.context).count, withHidden ? 1 : 0)
                XCTAssertEqual(w.logged.last?.fields["stayedForHiddenTasks"], withHidden ? "3" : nil)
                // To Claude they are gone in both, and there is nothing to tell the two apart.
                let overview = w.call(ClaudeTools.getOverview)
                for name in ["Work", "errand", "Evening"] { XCTAssertFalse(overview.text.contains(name), "\(mode): \(overview.text)") }
                answers.append((answer.text + overview.text).replacing(#/[0-9A-F-]{36}/#, with: "<id>"))
            }
            XCTAssertEqual(answers[0], answers[1], mode.rawValue)
        }
    }

    /// What there is to say of a deleted list beside it, its filters and its place, is the same whether it stays for hidden tasks or is gone.
    func testNothingTellsAListThatStayedFromOneThatIsGone() throws {
        for mode in ClaudeAccessRule.Mode.allCases {
            let answers = try [true, false].map { withHidden -> String in
                let w = ClaudeToolsWorld(mode), seen = mode == .onlyShared ? ["claude"] : []
                for name in ["Home", "Work", "Garden"] { try w.insert("In \(name)", seen + ["errand"], group: name) }
                if withHidden { try w.insert("Secret", ["private", "errand"], group: "Work") }
                for (index, query) in ["#Work & 7 days", "@errand | p1", "today"].enumerated() { w.context.insert(SavedFilter(name: "F\(index)", query: query, sortOrder: index)) }
                try w.context.save()
                let answer = w.call(ClaudeTools.deleteLists, ["items": [["kind": "group", "id": "Work"], ["kind": "label", "id": "errand"], ["kind": "group", "id": "work"]]])
                XCTAssertEqual(answer.rows.map { $0["filters_naming_it"] }, [["F0"], ["F1"], nil], answer.text)
                XCTAssertEqual(answer.rows[0]["position"], 2)
                XCTAssertEqual(answer.error(2), "No Group is called “work”. get_overview gives those there are.")
                // Made again under the name, it is told as new, in both.
                let again = w.call(ClaudeTools.saveLists, ["items": [["kind": "group", "name": "Work", "color": "red", "position": 1]]])
                XCTAssertEqual(again.rows.first?["result"], "made")
                return (answer.text + again.text).replacing(#/[0-9A-F-]{36}/#, with: "<id>")
            }
            XCTAssertEqual(answers[0], answers[1], mode.rawValue)
        }
    }

    /// "Delete the Group and its filter", in one call. A Group that stays for its hidden tasks goes out of Claude's sight, and the filter
    /// that names it went with it before its turn came: it was not deleted, and "no filter with that id" gave away that something is there.
    func testAFilterGoesInTheSameCallAsWhatItNames() throws {
        var answers: [String] = []
        for withHidden in [true, false] {
            let w = ClaudeToolsWorld()
            try w.insert("Report", ["errand"], group: "Work")
            if withHidden { try w.insert("Secret", ["errand", "private"], group: "Work") }
            let office = SavedFilter(name: "Office", query: "#Work & today", sortOrder: 0), out = SavedFilter(name: "Out", query: "@errand", sortOrder: 1)
            for filter in [office, out] { w.context.insert(filter) }
            try w.context.save()
            let work = try XCTUnwrap(w.handler.groups().first), errand = try XCTUnwrap(w.handler.labels().first { $0.name == "errand" })
            var items: [JSONValue] = [["kind": "group", "id": id(work)], ["kind": "label", "id": id(errand)]]
            items += [office, out, office].map { ["kind": "filter", "id": id($0)] }
            let answer = w.call(ClaudeTools.deleteLists, ["items": .array(items)])
            XCTAssertEqual(answer["deleted"], 4, answer.text)
            XCTAssertEqual(answer.error(4), "No filter with that id. get_overview gives those there are.", "named twice")
            XCTAssertEqual(try w.handler.filters().count, 0)
            answers.append(answer.text.replacing(#/[0-9A-F-]{36}/#, with: "<id>"))
        }
        XCTAssertEqual(answers[0], answers[1])
    }

    /// "unchanged", said of a list that was dated anew all the same: a Switchboard was, whatever it was given.
    func testAListThatStaysAsItIsIsNotDatedAnew() throws {
        let w = ClaudeToolsWorld()
        try w.insert("Report", ["errand"], group: "Work")
        w.context.insert(SavedFilter(name: "Focus", query: "p1"))
        let clean = try Flipboard.createSwitchboard(name: "Deep Clean", cadence: .weekly, in: w.context)
        let work = try XCTUnwrap(w.handler.groups().first), errand = try XCTUnwrap(w.handler.labels().first), focus = try XCTUnwrap(w.handler.filters().first), stamp = w.day(-3)
        (work.updatedAt, errand.updatedAt, focus.updatedAt, clean.updatedAt) = (stamp, stamp, stamp, stamp)
        try w.context.save()
        let same: [JSONValue] = [["kind": "group", "id": id(work), "name": "Work", "position": 1], ["kind": "label", "id": id(errand), "name": "errand"], ["kind": "filter", "id": id(focus), "query": "p1", "position": 1],
                                 ["kind": "switchboard", "id": id(clean), "position": 1], ["kind": "switchboard", "id": id(clean), "name": "Deep Clean", "cadence": "weekly", "reset_time": "04:00", "reset_day": "monday"]]
        let answer = w.call(ClaudeTools.saveLists, ["items": .array(same)])
        XCTAssertEqual(answer["unchanged"], 5, answer.text)
        XCTAssertEqual([work.updatedAt, errand.updatedAt, focus.updatedAt, clean.updatedAt], [stamp, stamp, stamp, stamp])
        XCTAssertEqual(clean.resetWeekday, 0, "it still follows the start of the week")
        XCTAssertEqual(w.call(ClaudeTools.saveLists, ["items": [["kind": "switchboard", "id": id(clean), "reset_day": "tuesday"]]])["saved"], 1)
        XCTAssertEqual(clean.resetWeekday, 3)
    }

    // MARK: Coming back

    /// The very Group, board and labels are gone, and others of their names are there: two devices' became one on the mirror, or they were
    /// deleted and made again. It came back in the Inbox, on no board and without its labels, "gone" as they were said to be.
    func testWhatWasDeletedComesBackToTheListsOfItsLists() throws {
        let w = ClaudeToolsWorld(), board = try Flipboard.createSwitchboard(name: "Evening", in: w.context)
        let trip = try w.insert("Trip", ["home", "Not urgent"], group: "Travel"), flights = try w.insert("Flights", under: trip)
        let floss = try Flipboard.createSwitch(title: "Floss", rule: .daily, board: board, in: w.context, now: w.now)
        let ids = [id(trip), id(floss)], flightsID = flights.id
        w.call(ClaudeTools.deleteTasks, ["ids": .array(ids)])
        for group in try w.handler.groups() { w.context.delete(group) }
        for label in try w.handler.labels() where label.name != "flipboard" { w.context.delete(label) }
        w.context.delete(board)
        try w.context.save()
        for item in [["kind": "group", "name": "travel"], ["kind": "label", "name": "HOME"], ["kind": "switchboard", "name": "evening"]] as [JSONValue] { w.call(ClaudeTools.saveLists, ["items": [item]]) }
        let back = w.call(ClaudeTools.restoreTasks, ["ids": .array(ids)])
        XCTAssertEqual(back["restored"], 2, back.text)
        XCTAssertEqual(back.rows.first?["note"], "No longer a label: @Not urgent.", "that one is gone, and only that is said")
        XCTAssertEqual(try w.task("Trip").project?.name, "travel")
        XCTAssertEqual(TaskActions.task(withID: flightsID, in: w.context)?.project?.name, "travel", "its sub-tasks with it")
        XCTAssertEqual(try w.task("Trip").labelList.map(\.name), ["HOME"])
        XCTAssertNil(back.rows.last?["note"])
        XCTAssertEqual(try w.task("Floss").switchboard?.name, "evening")
    }

    /// The label that hid a sub-task went meanwhile, or became another device's of the same name: it came back seen.
    func testAHiddenSubtaskNeverComesBackSeen() throws {
        for madeAgain in [true, false] {
            for mode in ClaudeAccessRule.Mode.allCases {
                let w = ClaudeToolsWorld(mode), trip = try w.insert("Trip", ["claude"]), ring = try w.insert("Hide the ring", ["private"], under: trip), tripID = id(trip), ringID = ring.id
                w.call(ClaudeTools.deleteTasks, ["ids": [tripID]])
                for label in try w.handler.labels() where label.name == "private" { w.context.delete(label) }
                if madeAgain { w.context.insert(TaskLabel(name: "Private")) }
                try w.context.save()
                XCTAssertFalse(w.call(ClaudeTools.restoreTasks, ["ids": [tripID]]).text.contains("ring"))
                let back = try XCTUnwrap(TaskActions.task(withID: ringID, in: w.context))
                XCTAssertFalse(w.handler.isVisible(back), "\(mode), \(madeAgain)")
                XCTAssertFalse(w.call(ClaudeTools.getTasks, ["ids": [tripID]]).text.contains("ring"))
                XCTAssertEqual(try w.context.fetch(FetchDescriptor<TaskLabel>()).filter { ClaudeAccessRule.isSameLabel($0.name, "private") }.count, 1)
            }
        }
    }

    /// Deleted here while it was changed on another device, a task is back by itself, and its sub-tasks are not. "Not deleted", said the
    /// tool, and kept them.
    func testTheSubtasksOfATaskThatIsBackAreStillToBeHad() throws {
        let w = ClaudeToolsWorld(), trip = try w.insert("Trip", group: "Travel"), tripID = trip.id
        try w.insert("Flights", notes: "Window seat", under: trip)
        try w.insert("Passport", doneAt: w.day(-1), under: trip)
        w.call(ClaudeTools.deleteTasks, on: trip)
        // As the engine brings back one that was changed after the deletion (`RecordMerge`, M9).
        let there = TaskItem(title: "The trip", project: try TaskActions.findOrCreateProject(named: "Summer", in: w.context))
        there.id = tripID
        w.context.insert(there)
        try w.context.save()
        XCTAssertEqual(w.call(ClaudeTools.restoreTasks, ["ids": []]).titles, ["Trip"])
        let back = w.call(ClaudeTools.restoreTasks, ["ids": [.string(tripID.uuidString)]])
        XCTAssertEqual(back["restored"], 1, back.text)
        XCTAssertEqual(back.rows.first?["note"], "It was here already, without all the sub-tasks that were deleted with it: they are back under it.")
        XCTAssertEqual(there.title, "The trip", "the later change stands")
        XCTAssertEqual(there.orderedSubtasks.map(\.title), ["Flights", "Passport"])
        XCTAssertEqual(there.orderedSubtasks.map(\.notes), ["Window seat", ""])
        XCTAssertEqual(there.orderedSubtasks.map(\.isCompleted), [false, true])
        XCTAssertEqual(there.orderedSubtasks.map { $0.project?.name }, ["Summer", "Summer"], "where their task is now")
        XCTAssertEqual(try w.titles().filter { $0 != "The trip" }, ["Flights", "Passport"], "once")
        XCTAssertEqual(w.call(ClaudeTools.restoreTasks, ["ids": []])["restorable"], 0)
        // Of a hidden one nothing is said: the task is there, as far as Claude can tell. It comes back when the task is asked for.
        let v = ClaudeToolsWorld(), other = try v.insert("Other"), otherID = other.id
        try v.insert("Ring", ["private"], under: other)
        v.call(ClaudeTools.deleteTasks, on: other)
        let here = TaskItem(title: "Other")
        here.id = otherID
        v.context.insert(here)
        try v.context.save()
        XCTAssertEqual(v.call(ClaudeTools.restoreTasks, ["ids": []])["restorable"], 0)
        XCTAssertEqual(v.call(ClaudeTools.restoreTasks, ["ids": [id(here)]]).rows.first?["result"], "not deleted")
        XCTAssertEqual(here.orderedSubtasks.map(\.title), ["Ring"])
    }

    /// A repeating task done by mistake: its next date begins with its list open and without its reminder, and "give update_tasks the
    /// date it had" brought neither back. Which they were is said, and with that all of it can be put back.
    func testWhatARepeatLosesWhenItIsDoneIsSaid() throws {
        let w = ClaudeToolsWorld(), clean = try w.insert("Clean", due: w.day(0), repeats: .weekly)
        let hall = try w.insert("Hall", doneAt: w.day(-1), under: clean), stairs = try w.insert("Stairs", under: clean), cellar = try w.insert("Cellar", doneAt: w.day(0, hour: 9), under: clean)
        try w.insert("Safe", ["private"], doneAt: w.day(-1), under: clean)
        clean.reminderDate = w.day(0, hour: 18)
        try w.context.save()
        let row = try XCTUnwrap(w.call(ClaudeTools.completeTasks, on: clean).rows.first)
        XCTAssertEqual(row["subtasks_were_done"], [id(hall), id(cellar)], "not the hidden one")
        XCTAssertEqual(row["reminder_was_at"], .string(ClaudeDates.moment(w.day(0, hour: 18), calendar: w.calendar)))
        w.update(clean, ["due": try XCTUnwrap(row["was_due"]), "reminder_at": try XCTUnwrap(row["reminder_was_at"])])
        w.call(ClaudeTools.completeTasks, ["ids": try XCTUnwrap(row["subtasks_were_done"])])
        XCTAssertEqual(clean.dueDate.map(w.calendar.startOfDay), w.day(0))
        XCTAssertEqual(clean.reminderDate, w.day(0, hour: 18))
        XCTAssertEqual([hall, stairs, cellar].map(\.isCompleted), [true, false, true])
        // Nothing of it where nothing went.
        let water = try w.insert("Water", due: w.day(0), repeats: .daily), trip = try w.insert("Trip")
        try w.insert("Flights", doneAt: w.day(-1), under: trip)
        for row in w.call(ClaudeTools.completeTasks, on: water, trip).rows { XCTAssertNil(row["subtasks_were_done"] ?? row["reminder_was_at"], "\(row)") }
    }

    // MARK: What `previous` says

    /// A switch that went to another board, or takes fewer flips, may move its day, which `due` can't put back. `previous` had an
    /// empty `due` for it, and with that the whole of it was refused.
    func testPreviousPutsASwitchBackOnItsBoardAndToItsFlips() throws {
        let w = ClaudeToolsWorld(), daily = try Flipboard.createSwitchboard(name: "Before Bed", in: w.context)
        try Flipboard.createSwitchboard(name: "Deep Clean", cadence: .weekly, in: w.context)
        func make(_ kind: Int) throws -> TaskItem {
            switch kind {
            case 0: return try Flipboard.createSwitch(title: "Vacuum", rule: .weekly, board: try XCTUnwrap(Flipboard.switchboards(in: w.context).last), in: w.context, now: w.now)
            case 1:
                let gym = try Flipboard.createSwitch(title: "Gym", rule: .weekly, flipTarget: 3, in: w.context, now: w.now)
                Flipboard.flip(gym, in: w.context, now: w.now)
                Flipboard.flip(gym, in: w.context, now: w.now)
                return gym
            case 2: return try Flipboard.createSwitch(title: "Shave", rule: .weekly, in: w.context, now: w.now.addingTimeInterval(-20 * 86_400))
            case 3: return try Flipboard.createSwitch(title: "Meds", rule: .daily, time: PickerTime(hour: 21, minute: 0), board: daily, in: w.context, now: w.now)
            default:
                let new = try Flipboard.createSwitch(title: "Never flipped", rule: .weekly, in: w.context, now: w.now)
                new.dueDate = nil
                try w.context.save()
                return new
            }
        }
        for kind in 0..<5 {
            for change in [["switchboard": "Before Bed"], ["switchboard": "Deep Clean"], ["switchboard": "Flipboard"], ["flips": 1], ["flips": 2], ["due": "9am"], ["due": "every 3 days"], ["due": "every 2 days 7pm", "flips": 4]] as [[String: JSONValue]] {
                let task = try make(kind), before = Held(task), answer = w.update(task, change), what = "\(task.title) \(change): \(answer.text)"
                XCTAssertFalse(answer.isError, what)
                guard let previous = answer.rows.first?["previous"]?.objectValue else { continue }
                XCTAssertNotEqual(previous["due"], "", what)
                let back = w.update(task, previous)
                XCTAssertFalse(back.isError, "\(what), back with \(previous): \(back.text)")
                XCTAssertEqual(task.switchboard?.name, before.board, what)
                XCTAssertEqual(Flipboard.clampedTarget(task.flipTarget), before.flips, what)
                XCTAssertEqual(task.recurrenceRule, before.repeats.flatMap(RecurrenceRule.init(encoded:)), what)
                XCTAssertEqual(task.hasDueTime, before.hasTime, what)
            }
        }
    }

    /// "every month", said of a task that is due every month, on the 31st: in November that is the 30th, and the 30th it would have
    /// been from then on, with a `previous` that said nothing of it.
    func testARepeatSaidAgainKeepsTheDayItGoesBackTo() throws {
        let w = ClaudeToolsWorld(), rule = RecurrenceRule(frequency: .monthly, anchorDay: 31)
        for words in ["every month", "2026-11-30 every month"] {
            let rent = try w.insert("Pay rent", due: w.day(26), repeats: rule), answer = w.update(rent, ["due": .string(words)])
            XCTAssertEqual(rent.recurrence, rule.encoded, words)
            XCTAssertEqual(answer.rows.first?["unchanged"], true, answer.text)
            w.now = w.day(26, hour: 12)
            TaskActions.toggleCompletion(rent, in: w.context, now: w.now, calendar: w.calendar)
            XCTAssertEqual(ClaudeDates.day(try XCTUnwrap(rent.dueDate), calendar: w.calendar), "2026-12-31", words)
            w.now = ClaudeToolsWorld.now
        }
        // On another day it goes on from there, and another repeat is another.
        let moved = try w.insert("Pay rent", due: w.day(26), repeats: rule)
        w.update(moved, ["due": "2026-12-05 every month"])
        XCTAssertEqual(moved.recurrenceRule?.anchorDay, 5)
        let timed = try w.insert("Pay rent", due: w.day(26), repeats: rule)
        w.update(timed, ["due": "every month 9am"])
        XCTAssertEqual(timed.recurrence, RecurrenceRule(frequency: .monthly, anchorDay: 31).withTime(hour: 9, minute: 0).encoded)
        let yearly = try w.insert("Pay rent", due: w.day(26), repeats: rule)
        w.update(yearly, ["due": "every year"])
        XCTAssertEqual(yearly.recurrenceRule?.anchorDay, 30)
    }
}

// MARK: - One save, and what is said is what is stored

@MainActor
final class ClaudeSavingTests: XCTestCase {
    private var folder: URL!
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var completed: [CompletedTask] = []
    private var writes = 0

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "ClaudeSaving-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        container = ModelContainerFactory.open(schema: HITListSchema.schema, url: folder.appending(path: "HITList.store"), useCloudKit: false).container
        (completed, writes) = ([], 0)
    }

    override func tearDown() async throws {
        container = nil
        try FileManager.default.removeItem(at: folder)
    }

    private func call(_ tool: String, _ arguments: [String: JSONValue]) -> (isError: Bool, json: JSONValue) {
        let handler = ClaudeToolHandler(context: context, rule: ClaudeAccessRule(mode: .allExceptHidden), didWrite: { self.writes += 1 }, didComplete: { self.completed.append($0) },
                                        mayOrganize: true, deleted: ClaudeDeletedTasks(url: folder.appending(path: "deleted.json"), account: nil))
        let result = handler.call(tool, arguments)
        return (result.isError, (try? JSONValue.decode(Data(result.text.utf8))) ?? .string(result.text))
    }

    private func ids(_ tasks: [TaskItem]) -> [String: JSONValue] { ["ids": .array(tasks.map { .string($0.id.uuidString) })] }

    // MARK: One save

    /// However many tasks a call has, it is saved once: every save draws the lists on screen anew before it returns, and fifty tasks
    /// completed one by one held the app for five seconds with a store grown for years.
    func testACallIsSavedOnce() throws {
        var saves = 0
        let token = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: context, queue: nil) { _ in saves += 1 }
        defer { NotificationCenter.default.removeObserver(token) }
        func count(_ tool: String, _ arguments: [String: JSONValue], most: Int = 1) -> JSONValue {
            saves = 0
            let answer = call(tool, arguments)
            XCTAssertFalse(answer.isError, "\(tool): \(answer.json)")
            XCTAssertNil(answer.json["failed"], "\(tool): \(answer.json)")
            XCTAssertGreaterThan(saves, 0, tool)
            XCTAssertLessThanOrEqual(saves, most, tool)
            XCTAssertFalse(context.hasChanges, tool)
            return answer.json
        }
        // In typed steps: one long expression is more than GitHub's compiler checks.
        func each(_ numbers: Range<Int>, _ item: (Int) -> [String: JSONValue]) -> [JSONValue] { numbers.map { .object(item($0)) } }
        var lists = each(0..<10) { ["kind": "group", "name": .string("Group \($0)"), "position": 1] }
        lists += [["kind": "switchboard", "name": "Evening"], ["kind": "label", "name": "x"], ["kind": "filter", "name": "F", "query": "today", "position": 1]]
        _ = count("save_lists", ["items": .array(lists)])
        var new = each(0..<20) { number in
            let labels: JSONValue = ["x", .string("y\(number)")]
            return ["title": .string("Task \(number)"), "description": "Words", "due": "tomorrow 9am", "group": "Group 1", "labels": labels, "subtasks": ["a", "b"]]
        }
        new += each(0..<5) { ["title": .string("Switch \($0)"), "switchboard": "Evening", "flips": 2] }
        new += each(0..<5) { ["text": .string("Water \($0) every day #Group 2 @x"), "description": "More"] }
        _ = count("add_tasks", ["tasks": .array(new)])
        let all = try context.fetch(FetchDescriptor<TaskItem>()), tasks = all.filter { $0.parent == nil }
        let changes = tasks.map { task -> JSONValue in
            let id = JSONValue.string(task.id.uuidString)
            guard !Flipboard.isMember(task) else { return ["id": id, "switchboard": "Flipboard", "due": "every 3 days 8pm", "flips": 3] }
            return ["id": id, "title": "New", "description": "none", "due": "friday", "priority": 1, "group": "Group 3", "add_labels": ["z"], "subtasks": ["c"]]
        }
        _ = count("update_tasks", ["tasks": .array(changes)])
        _ = count("complete_tasks", ids(tasks))
        _ = count("reopen_tasks", ids(tasks.filter(\.isCompleted)))
        _ = count("delete_tasks", ids(tasks))
        let kept = call("restore_tasks", ["ids": []]).json["tasks"]?.arrayValue?.compactMap { $0["id"] } ?? []
        _ = count("restore_tasks", ["ids": .array(kept)])
        let groups: [JSONValue] = try context.fetch(FetchDescriptor<Project>()).map { ["kind": "group", "id": .string($0.id.uuidString)] }
        let boards: [JSONValue] = try context.fetch(FetchDescriptor<Switchboard>()).map { ["kind": "switchboard", "id": .string($0.id.uuidString)] }
        _ = count("delete_lists", ["items": .array(groups + boards)])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<TaskItem>()), all.count + 25, "none lost on the way, and one sub-task more for each of twenty-five")
    }

    // MARK: A save that fails

    /// The store's file refuses a row of this kind, as a full disk refuses any.
    private func refuse(_ name: String, _ when: String) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(folder.appending(path: "HITList.store").path, &db, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        defer { sqlite3_close(db) }
        // An error in the middle of the statement, not a broken constraint.
        XCTAssertEqual(sqlite3_exec(db, "create trigger \(name) before \(when) begin select abs(-9223372036854775807 - 1); end;", nil, nil, nil), SQLITE_OK)
    }

    private func allow(_ name: String) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(folder.appending(path: "HITList.store").path, &db, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, "drop trigger \(name);", nil, nil, nil), SQLITE_OK)
    }

    /// What the app shows, and what a launch would find in the file.
    private func check(_ expected: [String], groups: [String], _ what: String) throws {
        func told(_ context: ModelContext) throws -> [String] {
            try context.fetch(FetchDescriptor<TaskItem>()).map { "\($0.title) \($0.priority) \($0.isCompleted ? "done" : "open") \($0.project?.name ?? "-") \(($0.labels ?? []).count) \(($0.subtasks ?? []).count)" }.sorted()
        }
        // (`hasChanges` stays true after a `rollback` until the next save, with nothing to save.)
        XCTAssertTrue(context.insertedModelsArray.isEmpty && context.changedModelsArray.isEmpty && context.deletedModelsArray.isEmpty, "\(what): nothing waits for the next save")
        XCTAssertEqual(try told(context), expected, what)
        XCTAssertEqual(try context.fetch(FetchDescriptor<Project>()).map(\.name).sorted(), groups, what)
        let anew = ModelContainerFactory.open(schema: HITListSchema.schema, url: folder.appending(path: "HITList.store"), useCloudKit: false).container
        XCTAssertEqual(try told(anew.mainContext), expected, "\(what), opened anew")
        XCTAssertEqual(try anew.mainContext.fetch(FetchDescriptor<Project>()).map(\.name).sorted(), groups, "\(what), opened anew")
    }

    /// Three of four adds were "couldn't", were on screen all the same and in the store with the next save, beside the ones Claude added
    /// again; three completions were "completed" of which the store had one.
    func testWhatCannotBeSavedIsSaidAndTakenBack() throws {
        let home = Project(name: "Home"), errand = TaskLabel(name: "errand")
        context.insert(home)
        for title in ["One", "Two", "Three"] { context.insert(TaskItem(title: title, project: home, labels: [errand])) }
        try context.save()
        let two = try XCTUnwrap(context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.title == "Two" })).first)
        try TaskActions.addSubtasks(["a", "b"], to: two, in: context)
        let tasks = try context.fetch(FetchDescriptor<TaskItem>()).filter { $0.parent == nil }.sorted { $0.title < $1.title }
        let before = ["One 4 open Home 1 0", "Three 4 open Home 1 0", "Two 4 open Home 1 2", "a 4 open Home 0 0", "b 4 open Home 0 0"]
        try check(before, groups: ["Home"], "to begin with")
        func none(_ tool: String, _ arguments: [String: JSONValue], rows name: String = "tasks") throws {
            let answer = call(tool, arguments)
            XCTAssertTrue(answer.isError, "\(tool): \(answer.json)")
            // One trouble with several is told in full once, and of the others by the item that has it.
            let told = answer.json[name]?.arrayValue?.map { $0["error"]?.stringValue ?? "none" } ?? []
            let errors = told.map { words in words.wholeMatch(of: #/as item (\d+)/#).flatMap { Int($0.1) }.map { told[$0 - 1] } ?? words }
            XCTAssertTrue(!errors.isEmpty && errors.allSatisfy { $0.hasPrefix("HITList couldn't do that") }, "\(tool): \(answer.json)")
            try check(before, groups: ["Home"], tool)
        }
        try refuse("no_new", "insert on ZTASKITEM when NEW.ZTITLE = 'No'")
        try none("add_tasks", ["tasks": [["title": "Good", "group": "New"], ["title": "No", "group": "Newer", "labels": ["fresh"]], ["title": "After", "group": "Home", "subtasks": ["x"]]]])
        XCTAssertTrue(call("add_task", ["text": "No #New @fresh"]).isError)
        try check(before, groups: ["Home"], "add_task")
        try refuse("no_change", "update on ZTASKITEM when NEW.ZTITLE = 'No' or (OLD.ZTITLE = 'Two' and NEW.ZISCOMPLETED = 1)")
        try none("update_tasks", ["tasks": [["id": .string(tasks[0].id.uuidString), "priority": 1, "group": "New"], ["id": .string(two.id.uuidString), "title": "No", "labels": [], "due": "friday", "subtasks": ["c"]]]])
        try none("complete_tasks", ids(tasks))
        XCTAssertTrue(call("complete_task", ["id": .string(two.id.uuidString)]).isError)
        try check(before, groups: ["Home"], "complete_task")
        try refuse("no_delete", "delete on ZTASKITEM when OLD.ZTITLE = 'Two'")
        try none("delete_tasks", ids(tasks))
        XCTAssertEqual(call("restore_tasks", ["ids": []]).json["restorable"], 0, "nothing is gone")
        try refuse("no_group", "delete on ZPROJECT")
        try none("delete_lists", ["items": [["kind": "group", "id": .string(home.id.uuidString)]]], rows: "items")
        XCTAssertEqual(writes, 0, "nothing was done")
        XCTAssertTrue(completed.isEmpty, "and there is nothing to undo")
        // With room again, all of it works, and once.
        for name in ["no_new", "no_change", "no_delete", "no_group"] { try allow(name) }
        XCTAssertFalse(call("add_tasks", ["tasks": [["title": "No"]]]).isError)
        XCTAssertFalse(call("complete_tasks", ids(tasks)).isError)
        XCTAssertEqual(completed.count, 3)
        try check(["No 4 open - 0 0", "One 4 done Home 1 0", "Three 4 done Home 1 0", "Two 4 done Home 1 2", "a 4 done Home 0 0", "b 4 done Home 0 0"], groups: ["Home"], "with room again")
        // What was deleted and can't be brought back is still to be had.
        XCTAssertFalse(call("delete_tasks", ids([two])).isError)
        try refuse("no_two", "insert on ZTASKITEM when NEW.ZTITLE = 'Two'")
        XCTAssertTrue(call("restore_tasks", ids([tasks[2]])).isError)
        XCTAssertTrue(context.insertedModelsArray.isEmpty)
        try allow("no_two")
        XCTAssertEqual(call("restore_tasks", ["ids": []]).json["restorable"], 1)
        XCTAssertEqual(call("restore_tasks", ["ids": .array([call("restore_tasks", ["ids": []]).json["tasks"]?.arrayValue?.first?["id"] ?? .null])]).json["restored"], 1)
    }

    /// What the person has just written and autosave has not saved yet is not Claude's to take back.
    func testWhatThePersonHasPendingIsKept() throws {
        let task = TaskItem(title: "Mine")
        context.insert(task)
        try context.save()
        try refuse("no_new", "insert on ZTASKITEM when NEW.ZTITLE = 'No'")
        task.title = "Mine, and being typed"
        XCTAssertTrue(call("add_tasks", ["tasks": [["title": "No"]]]).isError)
        XCTAssertEqual(task.title, "Mine, and being typed")
        try check(["Mine, and being typed 4 open - 0 0"], groups: [], "the person's own")
        // And when even that can't be saved, it stays as it is, and nothing of Claude's is begun.
        context.insert(TaskItem(title: "No"))
        let answer = call("add_tasks", ["tasks": [["title": "Fine"]]])
        XCTAssertTrue(answer.isError)
        XCTAssertTrue(answer.json.stringValue?.hasPrefix("HITList can't save on this device just now, so nothing was changed") ?? false, "\(answer.json)")
        XCTAssertEqual(try context.fetch(FetchDescriptor<TaskItem>()).map(\.title).sorted(), ["Mine, and being typed", "No"])
        XCTAssertFalse(call("find_tasks", [:]).isError, "a question needs no save")
    }
}

// MARK: - A change that waited

@MainActor
final class ClaudeWaitingTests: XCTestCase {
    /// Asked at 10:00 on Wednesday, 2026-11-04, and done at 15:00.
    private func waited(_ mode: ClaudeAccessRule.Mode = .allExceptHidden) -> ClaudeToolsWorld {
        let w = ClaudeToolsWorld(mode)
        w.cameAt = w.day(0, hour: 15)
        return w
    }

    /// The person does something at noon.
    private func atNoon(_ w: ClaudeToolsWorld, _ rows: any SharedIDModel..., do work: () throws -> Void) rethrows {
        try work()
        for row in rows { row.updatedAt = w.day(0, hour: 12) }
        try? w.context.save()
    }

    func testOnlyOneAskedLongAgoHasWaited() {
        let w = ClaudeToolsWorld(), clock = Date()
        for (seconds, isWaiting) in [(0.0, false), (55, false), (110, false), (130, true), (3 * 86_400, true)] {
            var handler = w.handler
            handler.wasAsked(at: clock.addingTimeInterval(-seconds), clock: clock)
            XCTAssertEqual(handler.hasWaited, isWaiting, "\(seconds) s")
            XCTAssertEqual(handler.now, clock.addingTimeInterval(-seconds))
        }
    }

    /// "Done", said to Claude at ten of a daily task; ticked by the person at noon, as it was still open; and at three the phone woke
    /// and ticked tomorrow's. The same for a switch that takes several flips, a task moved to another day, and one put off by editing.
    func testWhatThePersonDidSinceStands() throws {
        let w = waited()
        let water = try w.insert("Water plants", due: w.day(0), repeats: .daily), rent = try w.insert("Pay rent", due: w.day(0)), report = try w.insert("Report", group: "Work")
        let gym = try Flipboard.createSwitch(title: "Gym", rule: .weekly, flipTarget: 3, in: w.context, now: w.now), trip = try w.insert("Trip"), flights = try w.insert("Flights", under: trip)
        let done = try w.insert("Done", doneAt: w.day(-1)), other = try w.insert("Other", due: w.day(0), repeats: .daily), call = try w.insert("Call Sam")
        gym.updatedAt = w.day(0, hour: 9)
        atNoon(w, water, gym, rent, report, flights, done) {
            TaskActions.toggleCompletion(water, in: w.context, now: w.day(0, hour: 12))
            Flipboard.flip(gym, in: w.context, now: w.day(0, hour: 12))
            TaskActions.reschedule(rent, to: w.day(5), in: w.context)
            report.notes = "The person's own words"
            TaskActions.toggleCompletion(done, in: w.context, now: w.day(0, hour: 11))
            TaskActions.toggleCompletion(done, in: w.context, now: w.day(0, hour: 12))
        }
        let before = [water, gym, rent, report, flights, done].map(Held.init)
        let ticked = w.call(ClaudeTools.completeTasks, on: water, gym, trip, other)
        XCTAssertEqual(ticked["completed"], 1, ticked.text)
        XCTAssertEqual(ticked.error(0), "This had to wait for HITList, and was asked for at \(ClaudeDates.moment(w.now, calendar: w.calendar)). It has been changed since, at "
            + "\(ClaudeDates.moment(w.day(0, hour: 12), calendar: w.calendar)), so it was left as it is: look at it now, and ask again if this still holds.")
        XCTAssertFalse(trip.isCompleted, "a sub-task of it was changed")
        XCTAssertEqual(other.dueDate.map(w.calendar.startOfDay), w.day(1), "one nobody touched")
        let changes: [JSONValue] = [["id": .string(rent.id.uuidString), "due": "tomorrow"], ["id": .string(report.id.uuidString), "description": "Claude's"], ["id": .string(call.id.uuidString), "priority": 1]]
        XCTAssertEqual(w.call(ClaudeTools.updateTasks, ["tasks": .array(changes)])["updated"], 1)
        XCTAssertEqual(call.priority, 1)
        XCTAssertEqual(w.call(ClaudeTools.deleteTasks, on: report, trip)["deleted"], 0)
        XCTAssertTrue(w.call(ClaudeTools.reopenTasks, on: done).isError, "ticked again since")
        XCTAssertEqual([water, gym, rent, report, flights, done].map(Held.init), before)
        XCTAssertEqual(w.call(ClaudeTools.restoreTasks, ["ids": []])["restorable"], 0)
        // What is as it was asked for already is said so, whoever did it.
        let milk = try w.insert("Milk")
        atNoon(w, milk) { TaskActions.toggleCompletion(milk, in: w.context, now: w.day(0, hour: 12)) }
        XCTAssertEqual(w.call(ClaudeTools.completeTasks, on: milk).rows.first?["result"], "already completed")
        // Asked just now, nothing of this holds.
        w.cameAt = nil
        XCTAssertEqual(w.call(ClaudeTools.completeTasks, on: water, gym, trip)["completed"], 3)
        XCTAssertFalse(w.update(rent, ["due": "tomorrow"]).isError)
    }

    func testAListChangedSinceStands() throws {
        let w = waited()
        try w.insert("Report", ["errand"], group: "Work")
        try w.insert("Shed", ["home"], group: "Garden")
        w.context.insert(SavedFilter(name: "Focus", query: "p1"))
        let board = try Flipboard.createSwitchboard(name: "Evening", in: w.context), groups = try w.handler.groups(), labels = try w.handler.labels(), filter = try XCTUnwrap(w.context.fetch(FetchDescriptor<SavedFilter>()).first)
        for list in groups { list.updatedAt = w.day(-1) }
        for list in labels { list.updatedAt = w.day(-1) }
        filter.updatedAt = w.day(-1)
        board.updatedAt = w.day(-1)
        let work = try XCTUnwrap(groups.first { $0.name == "Work" }), garden = try XCTUnwrap(groups.first { $0.name == "Garden" }), errand = try XCTUnwrap(labels.first { $0.name == "errand" }), home = try XCTUnwrap(labels.first { $0.name == "home" })
        // A task put into the Garden at noon, and the rest renamed.
        atNoon(w, work, errand, filter, board) { (work.name, errand.name, filter.name, board.name) = ("Job", "shop", "Now", "Night") }
        let rake = try w.insert("Rake", ["home"], group: "Garden")
        atNoon(w, rake) {}
        func item(_ kind: String, _ list: any SharedIDModel, _ more: [String: JSONValue] = [:]) -> JSONValue { .object(more.merging(["kind": .string(kind), "id": .string(list.id.uuidString)]) { $1 }) }
        var changes = [item("group", work, ["name": "Office"]), item("label", errand, ["color": "red"]), item("filter", filter, ["query": "today"])]
        changes += [item("switchboard", board, ["cadence": "weekly"]), item("group", garden, ["color": "green"])]
        let saved = w.call(ClaudeTools.saveLists, ["items": .array(changes)])
        XCTAssertEqual(saved["saved"], 1, saved.text)
        XCTAssertEqual(saved["failed"], 4)
        XCTAssertEqual(garden.updatedAt, w.now, "dated when it was asked for")
        let gone = [item("group", work), item("label", errand), item("filter", filter), item("switchboard", board), item("group", garden), item("label", home)]
        let deleted = w.call(ClaudeTools.deleteLists, ["items": .array(gone)])
        XCTAssertEqual(deleted["deleted"], 0, deleted.text)
        XCTAssertEqual(try w.groups().sorted(), ["Garden", "Job"])
        XCTAssertEqual(rake.project?.name, "Garden", "put there since, it is not in the Inbox")
    }

    /// Two that waited, one after the other: the first makes a Group and a label on the way, the second names them. Dated when they
    /// were made, they had been "changed since" the second was asked for.
    func testWhatAWaitingChangeMadeIsThereForTheNext() throws {
        let w = waited()
        for name in ["A", "B"] { try w.insert(name, group: name) }
        for group in try w.handler.groups() { group.updatedAt = w.day(-1) }
        let filter = SavedFilter(name: "Soon", query: "@travel & 7 days")
        filter.updatedAt = w.day(-1)
        w.context.insert(filter)
        XCTAssertEqual(w.add(["title": "Pack", "group": "Trip", "labels": ["travel"], "subtasks": ["Socks"]])["added"], 1)
        w.now = w.now.addingTimeInterval(60)
        let lists: [JSONValue] = [["kind": "group", "id": "Trip", "color": "green", "position": 1], ["kind": "label", "id": "travel", "name": "trips"], ["kind": "group", "name": "New", "position": 2]]
        XCTAssertEqual(w.call(ClaudeTools.saveLists, ["items": .array(lists)])["saved"], 3)
        XCTAssertEqual(try w.groups(), ["Trip", "New", "A", "B"])
        XCTAssertEqual(try w.handler.groups().map(\.updatedAt), Array(repeating: w.now, count: 4), "those that made room are dated so too")
        XCTAssertEqual(filter.query, "@trips & 7 days")
        XCTAssertEqual(filter.updatedAt, w.now, "and a filter that followed")
        let pack = try w.task("Pack"), socks = try w.task("Socks"), other = try w.insert("Other"), stamp = other.updatedAt
        XCTAssertEqual(w.update(socks, ["parent_id": .string(other.id.uuidString)])["updated"], 1)
        XCTAssertEqual([pack.updatedAt, socks.updatedAt, other.updatedAt], [w.now.addingTimeInterval(-60), w.now, stamp], "the one that moved, and neither task it was under or is")
        XCTAssertEqual(w.call(ClaudeTools.deleteLists, ["items": [["kind": "group", "id": "New"], ["kind": "group", "id": "Trip"]]])["deleted"], 2)
    }

    /// What waited is dated when it was asked for, never before what the task was dated already: two that waited for one task are both
    /// done, and one asked just now is dated now.
    func testWhatWaitedIsDatedWhenItWasAsked() throws {
        let w = waited(), trip = try w.insert("Trip", group: "Travel"), flights = try w.insert("Flights", under: trip), water = try w.insert("Water plants", due: w.day(0), repeats: .daily)
        XCTAssertFalse(w.update(trip, ["title": "Plan the trip", "due": "tomorrow", "group": "Summer", "subtasks": ["Pack"]]).isError)
        XCTAssertEqual(ClaudeDates.day(try XCTUnwrap(trip.dueDate), calendar: w.calendar), "2026-11-05", "the day after it was asked for")
        XCTAssertEqual(trip.updatedAt, w.now)
        XCTAssertEqual(flights.updatedAt, w.now, "moved with it")
        w.now = w.now.addingTimeInterval(60)
        XCTAssertFalse(w.update(trip, ["priority": 1]).isError, "the second that waited")
        XCTAssertEqual(trip.updatedAt, w.now)
        w.call(ClaudeTools.completeTasks, on: trip, water)
        XCTAssertEqual(trip.completedAt, w.now)
        XCTAssertEqual([trip.updatedAt, flights.updatedAt, water.updatedAt], [w.now, w.now, w.now])
        w.call(ClaudeTools.reopenTasks, on: trip)
        XCTAssertEqual(trip.updatedAt, w.now)
        w.add(["title": "Tickets", "parent_id": .string(trip.id.uuidString)])
        XCTAssertEqual(trip.updatedAt, w.now)
        XCTAssertEqual(w.logged.first?.fields["asked"], ClaudeDates.moment(ClaudeToolsWorld.now, calendar: w.calendar), "the person's log says why it was done just now")
        XCTAssertFalse(w.context.hasChanges)
        // Unchanged, it is not dated anew.
        let still = try w.insert("Still"), stamp = still.updatedAt
        XCTAssertEqual(w.update(still, ["priority": 4]).rows.first?["unchanged"], true)
        XCTAssertEqual(still.updatedAt, stamp)
        w.cameAt = nil
        let start = Date()
        w.update(trip, ["priority": 2])
        XCTAssertGreaterThanOrEqual(trip.updatedAt, start.addingTimeInterval(-1))
        XCTAssertNil(w.logged.last?.fields["asked"])
    }

    /// "Remind me in ten minutes" that reached no device for five hours: the task had a reminder in the past, nothing ever rang, and
    /// the answer had it as one to come. Now it goes off as it comes, once, by the Stream ring's own rule.
    func testAReminderMissedOnTheWayGoesOffWhenItComes() throws {
        let w = waited()
        let answer = w.add(["title": "Oven", "reminder_at": "in 10 minutes"], ["text": "Call Sam today 11am !30mb"], ["title": "Later", "reminder_at": "today 6pm"], ["title": "Nothing", "due": "today 11am"])
        XCTAssertEqual(answer["added"], 4, answer.text)
        let late: JSONValue = "The moment of its reminder went by before this reached HITList: the user is notified now."
        XCTAssertEqual(answer.rows.map { $0["reminder_late"] }, [late, late, nil, nil], answer.text)
        XCTAssertEqual(w.late.map(\.taskID), [try w.task("Oven").id, try w.task("Call Sam").id])
        XCTAssertEqual(w.late.first, NotificationPlan.Arrival(taskID: try w.task("Oven").id, saidAt: w.now, arrivedAt: try XCTUnwrap(w.cameAt)))
        // An older task's, and what it had already is not Claude's to ring.
        let old = try w.insert("Old", due: w.day(0, hour: 11), timed: true), had = try w.insert("Had")
        had.reminderDate = w.day(0, hour: 12)
        XCTAssertEqual(w.update(old, ["reminder_minutes_before": 0]).rows.first?["reminder_late"], late)
        XCTAssertNil(w.update(had, ["priority": 1]).rows.first?["reminder_late"])
        XCTAssertEqual(w.late.count, 3)
        // The plan has them go off now, and those alone.
        let moment = try XCTUnwrap(w.cameAt).addingTimeInterval(2), items = try [w.task("Oven"), w.task("Call Sam"), old, w.task("Later")].map { task in
            task.updatedAt = min(task.updatedAt, w.now)
            return NotificationPlan.Item(task, now: moment, calendar: w.calendar)
        }
        let plan = NotificationPlan.make(tasks: items, now: moment, calendar: w.calendar, arrivals: Dictionary(uniqueKeysWithValues: w.late.map { ($0.taskID, $0) }), everyTimedTask: false)
        XCTAssertEqual(Set(plan.requests.filter { $0.triggerDate == moment }.map(\.title)), ["Oven", "Call Sam", "Old"], "\(plan.requests)")
        XCTAssertEqual(plan.requests.filter { $0.triggerDate != moment }.map(\.title), ["Later"])
        // "In a minute", asked of a phone that took longer to wake: no change that waited, and a reminder that did.
        let came = Date()
        (w.now, w.cameAt) = (came.addingTimeInterval(-75), came)
        XCTAssertFalse(w.handler.hasWaited)
        XCTAssertEqual(w.add(["title": "Kettle", "reminder_at": "in 1 minute"]).rows.first?["reminder_late"], late)
        let kettle = NotificationPlan.Item(try w.task("Kettle"), now: Date()), arrival = try XCTUnwrap(w.late.last)
        XCTAssertEqual(NotificationPlan.make(tasks: [kettle], now: Date(), arrivals: [arrival.taskID: arrival], everyTimedTask: false).requests.map(\.title), ["Kettle"])
        for came in [w.now.addingTimeInterval(1), nil] {
            w.cameAt = came
            XCTAssertNil(w.add(["title": "Now", "reminder_at": "in 1 minute"]).rows.first?["reminder_late"])
        }
    }

    /// How a change that waited ended is told in 1,500 characters (the relay's `NEWS_LINE`): a description it replaced would be lost.
    func testADescriptionIsNotReplacedByAChangeThatWaited() throws {
        let w = waited(), words = String(repeating: "Lisbon. ", count: 100), trip = try w.insert("Trip", notes: words), short = try w.insert("Short", notes: "Two words")
        for change in ["Porto", "none"] {
            let answer = w.update(trip, ["description": .string(change), "title": "Changed"])
            XCTAssertTrue(answer.error().contains("Ask for it again now. Nothing changed."), answer.text)
            XCTAssertEqual(trip.notes, words)
            XCTAssertEqual(trip.title, "Trip")
        }
        XCTAssertEqual(w.update(short, ["description": "Three"]).rows.first?["previous"], ["description": "Two words"], "one that is told whole")
        w.cameAt = nil
        XCTAssertEqual(w.update(trip, ["description": "Porto"]).rows.first?["previous"]?["description"], .string(words))
    }
}

// MARK: - What the other devices make of it

/// Two devices on one pretend iCloud (`SyncEngineTwoDeviceTests.Device`), with Claude's tools on the first.
@MainActor
final class ClaudeTwoDevicesTests: XCTestCase {
    private typealias Device = SyncEngineTwoDeviceTests.Device
    private var cloud: FakeCloud!
    private var devices: [Device] = []
    private var folder: URL!

    override func setUp() async throws {
        cloud = FakeCloud()
        folder = FileManager.default.temporaryDirectory.appending(path: "ClaudeTwoDevices-\(UUID().uuidString)")
    }

    override func tearDown() async throws {
        for device in devices { await device.engine.stop() }
        devices = []
        cloud = nil
        try? FileManager.default.removeItem(at: folder)
    }

    private func two() async -> (Device, Device) {
        devices = [Device("A", cloud: cloud), Device("B", cloud: cloud)]
        for device in devices { await device.start() }
        return (devices[0], devices[1])
    }

    /// `askedAt`: for a change that waited.
    @discardableResult
    private func claude(on device: Device, _ tool: String, _ arguments: [String: JSONValue], askedAt: Date? = nil) -> MCPToolResult {
        var handler = ClaudeToolHandler(context: device.context, rule: ClaudeAccessRule(mode: .allExceptHidden), mayOrganize: true,
                                        deleted: ClaudeDeletedTasks(url: folder.appending(path: "\(device.name).json"), account: nil))
        if let askedAt { handler.wasAsked(at: askedAt) }
        return handler.call(tool, arguments)
    }

    private func sync(_ order: Device...) async throws { for device in order { try await device.sync() } }

    /// All there is, by names, in one order.
    private func everything(_ device: Device) throws -> [String] {
        let store = try SnapshotBuilder.build(from: device.context, deviceName: "")
        let groups = Dictionary(uniqueKeysWithValues: store.projects.map { ($0.id, $0.name) }), labels = Dictionary(uniqueKeysWithValues: store.labels.map { ($0.id, $0.name) })
        return store.tasks.map { task in
            let names = task.labelIDs.map { labels[$0] ?? "?" }.sorted().joined(separator: ","), group = task.projectID.map { groups[$0] ?? "?" } ?? "-"
            return "\(task.id) \(task.title) p\(task.priority) \(task.notes) \(task.dueDate?.timeIntervalSince1970 ?? 0) \(task.recurrence ?? "-") \(task.isCompleted) \(group) [\(names)] under \(task.parentID?.uuidString ?? "-") on \(task.switchboardID?.uuidString ?? "-") \(task.sortOrder)"
        }.sorted()
    }

    /// Two tasks as they come, a switch on a board among them, the same on both devices and made yesterday.
    private func family(on a: Device, and b: Device) async throws -> (trip: UUID, floss: UUID) {
        let board = try Flipboard.createSwitchboard(name: "Evening", in: a.context), floss = try Flipboard.createSwitch(title: "Floss", rule: .daily, flipTarget: 2, board: board, in: a.context)
        let trip = try TaskActions.create(from: QuickAddParser(now: Date()).parse("Plan trip tomorrow 3pm #Travel @home p2"), defaultProject: nil, defaultLabel: nil, in: a.context)
        try TaskActions.addSubtasks(["Flights", "Hotel"], to: trip, in: a.context)
        for task in try a.tasks() { task.updatedAt = Date().addingTimeInterval(-86_400) }
        try a.save()
        try await sync(a, b)
        XCTAssertEqual(try everything(a), try everything(b))
        return (trip.id, floss.id)
    }

    /// Deleted by Claude and gone on both, brought back it is on both, whole and once.
    func testWhatIsRestoredLivesOnBothDevices() async throws {
        let (a, b) = await two(), (trip, floss) = try await family(on: a, and: b), before = try everything(a)
        let ids: [String: JSONValue] = ["ids": [.string(trip.uuidString), .string(floss.uuidString)]]
        for synced in [true, false] {
            XCTAssertFalse(claude(on: a, "delete_tasks", ids).isError)
            if synced {
                try await sync(a, b)
                XCTAssertEqual(try b.tasks().count, 0)
            }
            XCTAssertFalse(claude(on: a, "restore_tasks", ids).isError)
            try await sync(a, b, a, b)
            XCTAssertEqual(try everything(a), before, "synced: \(synced)")
            XCTAssertEqual(try everything(b), before, "synced: \(synced)")
        }
    }

    /// Asked five hours ago and done now, on a device that has not heard of what the person changed on the other an hour ago: Claude's
    /// title, dated now, won over theirs. Dated when it was asked for, theirs stands, and what only Claude changed holds too.
    func testALaterChangeOnAnotherDeviceWinsOverOneThatWaited() async throws {
        let (a, b) = await two(), (trip, _) = try await family(on: a, and: b), now = Date()
        let there = try XCTUnwrap(try b.task(trip))
        there.title = "The person's words"
        there.updatedAt = now.addingTimeInterval(-3600)
        try b.save()
        XCTAssertFalse(claude(on: a, "update_tasks", ["tasks": [["id": .string(trip.uuidString), "title": "Claude's words", "priority": 1]]], askedAt: now.addingTimeInterval(-5 * 3600)).isError)
        try await sync(b, a, b, a)
        for device in [a, b] {
            let task = try XCTUnwrap(try device.task(trip))
            XCTAssertEqual(task.title, "The person's words", device.name)
            XCTAssertEqual(task.priority, 1, device.name)
        }
        // Asked just now, Claude's is the later one.
        there.title = "Older words"
        there.touch()
        try b.save()
        try await Task.sleep(for: .milliseconds(20))
        claude(on: a, "update_tasks", ["tasks": [["id": .string(trip.uuidString), "title": "Claude's newer words"]]])
        try await sync(b, a, b, a)
        for device in [a, b] { XCTAssertEqual(try device.task(trip)?.title, "Claude's newer words", device.name) }
    }

    /// Deleted by the person on the other device since it was asked for: a change that waited brought it back on both.
    func testAChangeThatWaitedDoesNotBringBackWhatWasDeletedSince() async throws {
        let (a, b) = await two(), (trip, _) = try await family(on: a, and: b)
        TaskActions.delete(try XCTUnwrap(try b.task(trip)), in: b.context)
        try await sync(b)
        XCTAssertFalse(claude(on: a, "update_tasks", ["tasks": [["id": .string(trip.uuidString), "priority": 1]]], askedAt: Date().addingTimeInterval(-5 * 3600)).isError)
        try await sync(a, b, a)
        XCTAssertNil(try a.task(trip))
        XCTAssertNil(try b.task(trip))
    }

    /// Deleted by Claude here while the person changed it there: their change brings it back, and what is kept here its sub-tasks.
    func testAChangeElsewhereKeepsATaskAndTheRestComesBackWhenAsked() async throws {
        let (a, b) = await two(), (trip, _) = try await family(on: a, and: b)
        XCTAssertFalse(claude(on: a, "delete_tasks", ["ids": [.string(trip.uuidString)]]).isError)
        try await Task.sleep(for: .milliseconds(20))
        let there = try XCTUnwrap(try b.task(trip))
        there.notes = "Written on the train"
        there.touch()
        try b.save()
        try await sync(a, b, a, b)
        XCTAssertEqual(try a.task(trip)?.notes, "Written on the train")
        XCTAssertEqual(try a.task(trip)?.subtasks?.count, 0, "the engine's own limit: each sub-task was deleted for itself")
        XCTAssertFalse(claude(on: a, "restore_tasks", ["ids": [.string(trip.uuidString)]]).isError)
        try await sync(a, b, a, b)
        XCTAssertEqual(try everything(a), try everything(b))
        XCTAssertEqual(try b.task(trip)?.orderedSubtasks.map(\.title), ["Flights", "Hotel"])
        XCTAssertEqual(try b.task(trip)?.notes, "Written on the train")
    }
}
