import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// get_overview, find_tasks and get_tasks (brief 222). The clock is Wednesday 2026-11-04 10:00 on this device.
@MainActor
final class ClaudeFindingTests: XCTestCase {
    private func find(_ w: ClaudeToolsWorld, _ arguments: [String: JSONValue] = [:]) -> ClaudeToolsWorld.Answer { w.call(ClaudeTools.findTasks, arguments) }

    // MARK: get_overview

    func testTheOverviewHasTheMomentTheCountsAndEveryListWithItsId() throws {
        let w = ClaudeToolsWorld()
        try w.insert("Pay rent", ["bills"], due: w.day(-1), group: "Flat", priority: 1)
        try w.insert("Buy milk", due: w.day(0))
        try w.insert("Write a book", group: "Someday")
        try w.insert("Old thing", group: "Flat", doneAt: w.day(-5, hour: 9))
        let board = try Flipboard.createSwitchboard(name: "Deep Clean", cadence: .weekly, resetMinutes: 9 * 60, resetWeekday: 7, in: w.context)
        try Flipboard.createSwitch(title: "Vacuum", rule: .weekly, board: board, in: w.context, now: w.now)
        w.context.insert(SavedFilter(name: "Focus", query: "p1 & overdue"))
        try w.context.save()

        let answer = w.call(ClaudeTools.getOverview)
        XCTAssertFalse(answer.isError, answer.text)
        XCTAssertEqual(answer["now"], .string(ClaudeDates.moment(w.now, calendar: w.calendar)))
        XCTAssertEqual(answer["weekday"], "Wednesday")
        XCTAssertEqual(answer["time_zone"], .string(w.calendar.timeZone.identifier))
        XCTAssertEqual(answer["week_starts"], "Monday")
        XCTAssertEqual(answer["open_tasks"], ["total": 3, "overdue": 1, "due_today": 1, "no_date": 1])
        XCTAssertEqual(answer["flipboard"], ["due": 1, "done_for_now": 0])
        XCTAssertNil(answer["you_see"], "in this mode there is nothing to say of it")
        XCTAssertEqual(answer["may_delete_and_organize"], true)
        XCTAssertEqual(answer["groups"]?.arrayValue?.first, ["name": "Inbox", "open": 1], "first, and no Group: no id")
        let flat = try XCTUnwrap(w.handler.groups().first { $0.name == "Flat" })
        XCTAssertEqual(answer["groups"]?.arrayValue?[1], ["name": "Flat", "open": 1, "color": "red", "id": .string(flat.id.uuidString)])
        XCTAssertNil(answer["labels"]?.arrayValue?.first?["color"], "the gray of a new one is none")
        try XCTUnwrap(w.handler.labels().first { $0.name == "bills" }).colorHex = "#5E81F4"
        try w.context.save()
        XCTAssertEqual(w.call(ClaudeTools.getOverview)["labels"]?.arrayValue?.first?["color"], "blue")
        XCTAssertEqual(answer["filters"]?.arrayValue?.first?["color"], "purple")
        XCTAssertEqual(answer["labels"]?.arrayValue?.compactMap { $0["name"]?.stringValue }, ["bills", "flipboard"])
        XCTAssertEqual(answer["filters"]?.arrayValue?.first?["query"], "p1 & overdue")
        XCTAssertEqual(answer["switchboards"], [["name": "Deep Clean", "cadence": "weekly", "reset_time": "09:00", "reset_day": "saturday", "switches": 1, "due": 1,
                                                "id": .string(board.id.uuidString)]])
        XCTAssertTrue(answer.text.hasPrefix(#"{"now":"2026-11-04T10:00"#), "the moment first, on one line")
        XCTAssertTrue(w.logged.isEmpty)
        XCTAssertEqual(w.writes, 0)
    }

    func testAnEmptyStoreHasAnOverview() {
        XCTAssertEqual(ClaudeToolsWorld().call(ClaudeTools.getOverview)["open_tasks"], ["total": 0, "overdue": 0, "due_today": 0, "no_date": 0])
        let shared = ClaudeToolsWorld(.onlyShared)
        XCTAssertTrue(shared.call(ClaudeTools.getOverview)["you_see"]?.stringValue?.hasSuffix("what you add gets it. No open task has it yet") ?? false)
        shared.mayOrganize = false
        XCTAssertEqual(shared.call(ClaudeTools.getOverview)["may_delete_and_organize"], false)
    }

    /// Three tasks are not told as four: one due at 9 this morning is overdue, and not one more that is due today.
    func testNoTaskIsCountedTwiceAndANearDeadlineIsTold() throws {
        let w = ClaudeToolsWorld()
        try w.insert("Pay rent", due: w.day(-1))
        try w.insert("Stand-up", due: w.day(0, hour: 9), timed: true)
        try w.insert("Call Sam", due: w.day(0, hour: 17), timed: true)
        try w.insert("Buy milk", due: w.day(0))
        XCTAssertEqual(w.call(ClaudeTools.getOverview)["open_tasks"], ["total": 4, "overdue": 2, "due_today": 2, "no_date": 0], "and of deadlines nothing, where there are none")
        for (title, day) in [("Tax", -3), ("Visa", 0), ("Passport", 7), ("Visit", 8), ("Hidden", 1)] {
            let task = try w.insert(title, title == "Hidden" ? ["private"] : [])
            task.deadline = w.day(day)
        }
        try w.insert("Done", doneAt: w.now).deadline = w.day(-1)
        try w.context.save()
        XCTAssertEqual(w.call(ClaudeTools.getOverview)["open_tasks"], ["total": 8, "overdue": 2, "due_today": 2, "no_date": 4, "deadline_passed": 1, "deadline_within_7_days": 2])
        XCTAssertEqual(find(w, ["filter": "deadline before: today"]).titles, ["Tax"])
        XCTAssertEqual(Set(find(w, ["filter": "deadline: today..+7 days"]).titles), ["Visa", "Passport"])
    }

    /// Each count is the total find_tasks gives for the filter it is named for, on a store with everything in it.
    func testEveryCountIsWhatFindTasksFinds() throws {
        for mode in ClaudeAccessRule.Mode.allCases {
            let w = ClaudeToolsWorld(mode)
            try Self.fill(w)
            func total(_ filter: String) -> JSONValue? { find(w, ["filter": .string(filter), "limit": 1])["total"] }
            let overview = w.call(ClaudeTools.getOverview)
            for (name, filter) in [("total", "all"), ("overdue", "overdue"), ("due_today", "today & !overdue"), ("no_date", "no date")] {
                XCTAssertEqual(overview["open_tasks"]?[name], total(filter), "\(mode) \(name)")
            }
            XCTAssertEqual(find(w, ["limit": 1])["total"], total("all"), "with no filter at all, too")
            for group in try XCTUnwrap(overview["groups"]?.arrayValue) {
                XCTAssertEqual(group["open"], total("#\"\(group["name"]?.stringValue ?? "")\""), "\(mode) \(group)")
            }
            for label in try XCTUnwrap(overview["labels"]?.arrayValue) {
                XCTAssertEqual(label["open"], total("@\"\(label["name"]?.stringValue ?? "")\""), "\(mode) \(label)")
            }
        }
    }

    /// Some of everything: hidden and shared ones, sub-tasks, switches, repeats, completed ones.
    private static func fill(_ w: ClaudeToolsWorld) throws {
        try TaskActions.seedGrownStore(.init(open: 120, completed: 150), in: w.context, now: w.now)
        let secret = try TaskActions.findOrCreateLabel(named: "private", in: w.context), shared = try TaskActions.findOrCreateLabel(named: "claude", in: w.context)
        for (index, task) in try w.context.fetch(FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\.createdAt)])).enumerated() {
            if index % 7 == 0 { task.labels = (task.labels ?? []) + [secret] }
            if index % 3 == 0 { task.labels = (task.labels ?? []) + [shared] }
        }
        try w.context.save()
    }

    // MARK: find_tasks

    func testAListHasOpenTasksInTheFiltersOrderAndSaysNothingUsual() throws {
        let w = ClaudeToolsWorld()
        try w.insert("Later", due: w.day(9))
        let trip = try w.insert("Plan the trip", ["home"], due: w.day(1, hour: 15), timed: true, group: "Travel", priority: 2, notes: String(repeating: "word ", count: 100))
        try w.insert("Book flights", under: trip)
        try w.insert("Buy milk")
        try w.insert("Done", doneAt: w.day(-1))
        try Flipboard.createSwitch(title: "Water plants", rule: .daily, in: w.context, now: w.now)
        let answer = find(w)
        XCTAssertEqual(answer.titles, ["Plan the trip", "Later", "Buy milk"], "no sub-task, no switch, nothing done; by date")
        XCTAssertEqual(answer["total"], 3)
        XCTAssertEqual(answer["today"], "Wednesday 2026-11-04")
        XCTAssertNil(answer["next_offset"])
        let milk = try w.task("Buy milk")
        XCTAssertEqual(answer.rows[2], ["title": "Buy milk", "id": .string(milk.id.uuidString)], "nothing that is usual")
        let row = answer.rows[0]
        XCTAssertEqual(row["due"], .string(ClaudeDates.moment(w.day(1, hour: 15), calendar: w.calendar)))
        XCTAssertEqual(row["priority"], 2)
        XCTAssertEqual(row["group"], "Travel")
        XCTAssertEqual(row["labels"], ["home"])
        XCTAssertEqual(row["subtasks"], "0 of 1 done")
        XCTAssertEqual(row["description"]?.stringValue?.count, 201, "cut, with an ellipsis")
        XCTAssertFalse(answer.text.contains("\n"))
    }

    func testAFilterIsTheAppsOwn() throws {
        let w = ClaudeToolsWorld()
        try w.insert("Pay rent", due: w.day(-1), priority: 1)
        try w.insert("Stand-up", due: w.day(0, hour: 9), timed: true)
        try w.insert("Call Sam", due: w.day(0, hour: 17), timed: true)
        try w.insert("Someday", group: "Work")
        let meds = try Flipboard.createSwitch(title: "Take meds", rule: .daily, in: w.context, now: w.now)
        XCTAssertEqual(find(w, ["filter": "overdue"]).titles, ["Pay rent", "Stand-up"], "a time that has gone by is late")
        XCTAssertEqual(find(w, ["filter": "overdue"]).rows.map { $0["overdue"] }, [true, true])
        XCTAssertNil(find(w, ["filter": "today & !overdue"]).rows.first?["overdue"])
        XCTAssertEqual(find(w, ["filter": "today | overdue"]).titles, ["Pay rent", "Stand-up", "Call Sam"])
        XCTAssertEqual(find(w, ["filter": "#Work"]).titles, ["Someday"])
        XCTAssertEqual(find(w, ["filter": "#Inbox & no date"]).titles, [])
        // A switch is a routine: with the overdue tasks it would be moved to tomorrow, and be done for now with nothing done.
        XCTAssertEqual(find(w, ["filter": "@flipboard"]).titles, ["Take meds"])
        XCTAssertEqual(find(w, ["filter": "@flipboard"]).rows.first?["switch"], "due")
        Flipboard.setOverdueBecomesTask(true, for: meds, in: w.context)
        XCTAssertTrue(find(w, ["filter": "today"]).titles.contains("Take meds"), "one the person has listed in Today is in it, as in the app")
        for (filter, words) in [("today &", "Expected a term after '&'"), ("todya", "Did you mean 'today'?"), ("(p1", "Missing ')'"),
                                ("subtask", "a search finds them"), (String(repeating: "p1 | ", count: 500) + "p1", "at most 2,000 are read")] {
            let answer = find(w, ["filter": .string(filter)])
            XCTAssertTrue(answer.isError, filter)
            XCTAssertTrue(answer.text.contains(words), "\(filter): \(answer.text)")
        }
    }

    /// What the person speaks of is found wherever it is kept, or a second one is made of it.
    func testASearchFindsSubtasksAndSwitchesToo() throws {
        let w = ClaudeToolsWorld()
        let trip = try w.insert("Plan the trip", due: w.day(1), group: "Travel", notes: "Ask Maud about flights")
        let flights = try w.insert("Book FLIGHTS", under: trip)
        try w.insert("Flights of stairs", group: "Work")
        try Flipboard.createSwitch(title: "Check the flights board", rule: .daily, in: w.context, now: w.now)
        try w.insert("Flight home", doneAt: w.day(-2))
        let answer = find(w, ["search": "flights"])
        XCTAssertEqual(Set(answer.titles), ["Plan the trip", "Book FLIGHTS", "Flights of stairs", "Check the flights board"])
        let row = try XCTUnwrap(answer.rows.first { $0["title"] == "Book FLIGHTS" })
        XCTAssertEqual(row, ["title": "Book FLIGHTS", "parent": ["title": "Plan the trip", "id": .string(trip.id.uuidString)], "id": .string(flights.id.uuidString)])
        XCTAssertEqual(Set(find(w, ["search": "flights", "filter": "#Travel"]).titles), ["Plan the trip", "Book FLIGHTS"], "a sub-task is where its task is")
        for words in ["maud flights", "\"maud flights\"", "“Maud” 'flights'"] { XCTAssertEqual(find(w, ["search": .string(words)]).titles, ["Plan the trip"], "every word, in any order, quotes or not") }
        XCTAssertEqual(find(w, ["search": "FLIGHT home"])["total"], 0)
        XCTAssertEqual(find(w, ["search": "flight home"])["note"], "A completed task matches too: completed \"any\" lists it.")
        XCTAssertNil(find(w, ["search": "flight home", "completed": "open"])["note"], "asked for open ones, in so many words")
        XCTAssertEqual(find(w, ["search": "flight home", "completed": "any"]).titles, ["Flight home"])
        XCTAssertEqual(find(w, ["search": "  "])["total"], 2, "no words are no search")
    }

    func testCompletedTasksByWhenTheyWereCompleted() throws {
        let w = ClaudeToolsWorld()
        let done = [("Monday's", w.day(-9, hour: 0)), ("Sunday's", w.day(-3, hour: 23, minute: 59)), ("Just before", w.day(-9, hour: 0).addingTimeInterval(-1)),
                    ("Just after", w.day(-2)), ("This morning's", w.day(0, hour: 9))]
        for (title, at) in done { try w.insert(title, due: w.day(3), doneAt: at) }
        try w.insert("Still open")
        let undated = try w.insert("Done some time", doneAt: w.day(-1))
        undated.completedAt = nil
        try w.context.save()
        // "What did I finish last week?", asked on a Wednesday: Monday Oct 26 to Sunday Nov 1.
        let week = find(w, ["completed_from": "2026-10-26", "completed_to": "2026-11-01"])
        XCTAssertEqual([week["completed_from"], week["completed_to"]], ["2026-10-26", "2026-11-01"])
        XCTAssertEqual(week.titles, ["Sunday's", "Monday's"], "both days whole, the last completed first")
        XCTAssertEqual(week.rows.first?["completed_at"], .string(ClaudeDates.moment(w.day(-3, hour: 23, minute: 59), calendar: w.calendar)))
        XCTAssertEqual(find(w, ["completed_from": "yesterday"]).titles, ["This morning's"])
        XCTAssertEqual(find(w, ["completed_from": "2026-11-04T08:00", "completed_to": "2026-11-04T09:00"]).titles, ["This morning's"], "a time, its minute with it")
        XCTAssertEqual(find(w, ["completed_from": "last monday", "completed_to": "today"]).titles, ["This morning's", "Just after"])
        XCTAssertEqual(find(w, ["completed": "completed"])["total"], 6)
        XCTAssertEqual(find(w, ["completed": "completed"]).titles.last, "Done some time", "one with no moment is the oldest")
        XCTAssertEqual(find(w, ["completed": "completed"]).rows.last?["completed"], true)
        XCTAssertEqual(find(w, ["completed": "any"]).titles.first, "Still open", "open ones first")
        XCTAssertEqual(find(w, ["completed": "any"])["total"], 7)
        XCTAssertEqual(find(w, ["filter": "completed"])["total"], 6, "said in the filter's own word")
        XCTAssertEqual(find(w, ["filter": "completed & 7 days", "completed_from": "today"]).titles, ["This morning's"])
        // The days as they were read, for words that a reader may count otherwise.
        XCTAssertEqual(find(w, ["completed_from": "last monday"])["completed_from"], "2026-11-02")
        XCTAssertEqual(find(w, ["completed_from": "2026-11-04T08:00"])["completed_from"], .string(ClaudeDates.moment(w.day(0, hour: 8), calendar: w.calendar)))
        XCTAssertEqual(find(w, ["completed_from": "2026-11-01", "completed_to": "2026-11-30"])["completed_to"], "2026-11-30", "all of the month, though it is not over")
        for (arguments, words) in [(["completed_to": "nov 1"], "\"nov 1\" is 2027-11-01 here"), (["completed_from": "2026-11-05"], "completed_from is still to come"), (["completed_from": "friday"], "is 2026-11-06 here"),
                                   (["completed_from": "2026-11-02", "completed_to": "2026-11-01"], "completed_from is after completed_to."),
                                   (["completed_from": "last week"], "can't be read: \"last week\""), (["completed_from": "2026-02-30"], "can't be read"),
                                   (["completed": "open", "completed_from": "yesterday"], "are about completed tasks"), (["completed": "done"], "completed is \"open\", \"completed\" or \"any\".")] as [([String: JSONValue], String)] {
            let answer = find(w, arguments)
            XCTAssertTrue(answer.isError, "\(arguments)")
            XCTAssertTrue(answer.text.contains(words), "\(arguments): \(answer.text)")
        }
    }

    /// A repeating task that was done moved on, and is not among the completed: the tool says so, and it is so.
    func testARepeatingTaskIsNotAmongTheCompleted() throws {
        let w = ClaudeToolsWorld()
        let water = try w.insert("Water plants", due: w.day(0), repeats: .daily)
        w.call(ClaudeTools.completeTasks, on: water)
        let repeats = "Not in this list: tasks and switches that repeat (done, they move on, and HITList keeps no record of it)."
        XCTAssertEqual(find(w, ["completed_from": "today"])["total"], 0)
        XCTAssertEqual(find(w, ["completed_from": "today"])["note"], .string(repeats))
        // Sub-tasks are ticked on their own, and are rows only in a search: counted, so that no day looks empty that wasn't.
        let trip = try w.insert("Plan the trip", ["home"])
        for (title, day) in [("Flights", 0), ("Hotel", 0), ("Visa", -9)] { try w.insert(title, doneAt: w.day(day, hour: 8), under: trip) }
        try w.insert("Secret", ["private"], doneAt: w.day(0, hour: 8), under: trip)
        XCTAssertEqual(find(w, ["completed_from": "today"])["note"], "Not in this list: 2 completed sub-tasks (a search finds them), and tasks and switches that repeat (done, they move on, and HITList keeps no record of it).")
        XCTAssertEqual(find(w, ["completed_from": "today", "filter": "@home"])["note"]?.stringValue?.hasPrefix("Not in this list: 2 completed sub-tasks"), true, "by the task they are under")
        XCTAssertEqual(find(w, ["completed": "completed", "filter": "@errand"])["note"], .string(repeats))
        XCTAssertEqual(find(w, ["completed": "completed", "search": "flights"])["note"], .string(repeats), "a search has them")
        w.context.delete(water)
        try w.context.save()
        XCTAssertEqual(find(w, ["completed_to": "2026-10-31"])["note"], "Not in this list: 1 completed sub-task (a search finds it).")
        XCTAssertNil(find(w, ["completed_from": "yesterday", "completed_to": "yesterday"])["note"], "nothing of the kind, nothing said")
        XCTAssertNil(find(w, ["completed": "any"])["note"])
        // "What else did I get done today?": the switches that were flipped are on the Flipboard, done for now.
        let meds = try Flipboard.createSwitch(title: "Take meds", rule: .daily, in: w.context, now: w.now), asked: [String: JSONValue] = ["completed_from": "today", "search": "e"]
        XCTAssertEqual(find(w, asked)["note"], .string(repeats))
        Flipboard.flip(meds, in: w.context, now: w.now)
        XCTAssertEqual(find(w, asked)["note"], .string(repeats + " The filter @flipboard has the switches that are done for now."))
        XCTAssertEqual(find(w, ["filter": "@flipboard"]).rows.first?["switch"], "done for now")
        meds.labels = (meds.labels ?? []) + [try TaskActions.findOrCreateLabel(named: "private", in: w.context)]
        try w.context.save()
        XCTAssertNil(find(w, asked)["note"], "of a hidden one nothing")
    }

    /// "Overdue, today" is "either" elsewhere and "both" here. The app's own answer, and what was meant.
    func testACommaIsSaidToMeanAnd() throws {
        let w = ClaudeToolsWorld()
        try w.insert("Pay rent", due: w.day(-1), priority: 1)
        try w.insert("Buy milk", due: w.day(0))
        let answer = find(w, ["filter": "overdue, today"])
        XCTAssertEqual(answer["total"], 0)
        XCTAssertEqual(answer["note"], "A comma means \"and\" here. For \"or\" the filter is: overdue | today")
        XCTAssertEqual(find(w, ["filter": "overdue | today"])["total"], 2)
        XCTAssertNil(find(w, ["filter": "overdue | today"])["note"])
    }

    /// The days of a filter are due dates. Asked of completed tasks they find nothing that was done today.
    func testDaysInAFilterAreNotWhenATaskWasCompleted() throws {
        let w = ClaudeToolsWorld(), words = "A day in the filter is a due date: completed_from and completed_to ask for when a task was completed."
        try w.insert("Buy milk", due: w.day(-3), doneAt: w.day(0, hour: 9))
        for arguments in [["completed": "completed", "filter": "today"], ["completed": "any", "filter": "today"], ["filter": "completed & 7 days"]] as [[String: JSONValue]] {
            XCTAssertEqual(find(w, arguments)["total"], 0)
            XCTAssertEqual(find(w, arguments)["note"], .string(words), "\(arguments)")
        }
        for arguments in [["completed_from": "today"], ["completed": "completed", "filter": "p4"], ["filter": "today"], ["filter": "today", "completed_from": "today"]] as [[String: JSONValue]] {
            XCTAssertNil(find(w, arguments)["note"], "\(arguments)")
        }
    }

    /// "What's the oldest thing I still haven't done?"
    func testTheOldestAndTheNewest() throws {
        let w = ClaudeToolsWorld()
        for (title, added, due) in [("Third", -10, 1), ("First", -400, 9), ("Second", -30, -2), ("Last", 0, 3)] {
            let task = try w.insert(title, due: w.day(due))
            task.createdAt = w.day(added, hour: 8)
        }
        let done = try w.insert("Done long ago", doneAt: w.day(-1)), later = try w.insert("Done of late", doneAt: w.day(-2))
        (done.createdAt, later.createdAt) = (w.day(-500), w.day(-50))
        try w.context.save()
        let oldest = find(w, ["sort": "oldest"])
        XCTAssertEqual(oldest.titles, ["First", "Second", "Third", "Last"])
        XCTAssertEqual(oldest.rows.first?["added"], .string(ClaudeDates.day(w.day(-400), calendar: w.calendar)))
        XCTAssertEqual(find(w, ["sort": "newest", "limit": 2]).titles, ["Last", "Third"])
        XCTAssertEqual(find(w, ["sort": "oldest", "search": "t"]).titles, ["First", "Third", "Last"])
        XCTAssertEqual(find(w, ["sort": "oldest", "filter": "7 days | overdue"]).titles, ["Second", "Third", "Last"])
        XCTAssertEqual(find(w, ["sort": "due"]).titles, ["Second", "Third", "Last", "First"])
        XCTAssertNil(find(w, ["sort": "due"]).rows.first?["added"], "told only where it is the order")
        XCTAssertEqual(find(w, ["completed": "completed"]).titles, ["Done long ago", "Done of late"])
        XCTAssertEqual(find(w, ["completed": "completed", "sort": "newest"]).titles, ["Done of late", "Done long ago"])
        XCTAssertEqual(find(w, ["completed": "any", "sort": "oldest"]).titles, ["First", "Second", "Third", "Last", "Done long ago", "Done of late"], "open ones first all the same")
        XCTAssertTrue(find(w, ["sort": "title"]).text.contains("sort is \"due\", \"priority\", \"oldest\" or \"newest\"."))
    }

    func testTheMostUrgentFirst() throws {
        let w = ClaudeToolsWorld()
        for (title, priority, due) in [("Later", 1, 9), ("Usual", 4, -3), ("Soon", 1, 1), ("Third", 3, 0), ("Some day", 1, nil)] as [(String, Int, Int?)] { try w.insert(title, due: due.map { w.day($0) }, priority: priority) }
        for (title, priority, day) in [("Old", 2, -5), ("New", 2, -1), ("First", 1, -9)] {
            try w.insert(title, doneAt: w.day(day)).priority = priority
        }
        try w.context.save()
        let answer = find(w, ["sort": "priority"])
        XCTAssertEqual(answer.titles, ["Soon", "Later", "Some day", "Third", "Usual"], "then by due date")
        XCTAssertNil(answer.rows.first?["added"])
        XCTAssertEqual(find(w, ["sort": "Priority", "filter": "p1", "limit": 1, "offset": 1]).titles, ["Later"])
        XCTAssertEqual(find(w, ["sort": "priority", "completed": "completed"]).titles, ["First", "New", "Old"], "then the last completed")
        XCTAssertEqual(find(w, ["sort": "priority", "completed": "any"]).titles, answer.titles + ["First", "New", "Old"])
    }

    // MARK: What a filter or a search may have been meant as

    /// "Overdue and due before October 27", asked in December, was read as next year's and gave all that was overdue: the model nearly
    /// took the dates off fifty-two tasks.
    func testADayWithoutAYearIsSaidAsItWasRead() throws {
        let w = ClaudeToolsWorld()
        try w.insert("Pay rent", due: w.day(-3))
        let answer = find(w, ["filter": "overdue & due before: oct 27"])
        XCTAssertEqual(answer["total"], 1, "as the app has it")
        XCTAssertEqual(answer["note"], "\"oct 27\" is 2027-10-27 here: give the year for another.")
        XCTAssertEqual(find(w, ["filter": "due after: nov 1 & deadline before: 12/24"])["note"], "\"nov 1\" is 2027-11-01 and \"12/24\" is 2026-12-24 here: give the year for another.")
        XCTAssertEqual(find(w, ["filter": "october"])["note"], "\"October\" is 2027-10 here: give the year for another.")
        for filter in ["overdue & due before: 2026-10-27", "due before: oct 27 2026", "today", "monday", "created after: oct 31", "this week"] { XCTAssertNil(find(w, ["filter": .string(filter)])["note"], filter) }
        let saved = w.call(ClaudeTools.saveLists, ["items": [["kind": "filter", "name": "Old", "query": "overdue & due before: oct 27"], ["kind": "filter", "name": "Now", "query": "today"]]])
        XCTAssertEqual(saved.rows.map { $0["note"] }, ["\"oct 27\" is 2027-10-27 here: give the year for another.", nil])
        XCTAssertNil(w.call(ClaudeTools.saveLists, ["items": [["kind": "filter", "id": "Old", "color": "red"]]]).rows.first?["note"], "only of a query that was given")
    }

    func testTwoGroupsAtOnceAreSaidToBeNone() throws {
        let w = ClaudeToolsWorld()
        for group in ["Work", "Two Words"] { try w.insert("In \(group)", group: group) }
        let answer = find(w, ["filter": "#Work & #\"Two Words\""])
        XCTAssertEqual(answer["total"], 0)
        XCTAssertEqual(answer["note"], "A task is in one Group at most, so nothing matches #Work & #\"Two Words\": | is or, as in #Work | #\"Two Words\".")
        XCTAssertEqual(find(w, ["filter": "#Work | #\"Two Words\""])["total"], 2)
        XCTAssertNil(find(w, ["filter": "#Work | #\"Two Words\""])["note"])
        XCTAssertEqual(find(w, ["filter": "#Work, #Home"])["note"], "A comma means \"and\" here. For \"or\" the filter is: #Work | #Home", "said once")
    }

    func testSignsInASearchAreLetters() throws {
        let w = ClaudeToolsWorld()
        for title in ["Buy milk", "Buy eggs", "R&D plan", "Salt & pepper"] { try w.insert(title) }
        let answer = find(w, ["search": "milk | eggs"])
        XCTAssertEqual(answer["total"], 0)
        XCTAssertEqual(answer["note"], "In search, | and & are letters to look for. As a filter it is: search: milk | search: eggs")
        XCTAssertEqual(find(w, ["filter": "search: milk | search: eggs"])["total"], 2)
        for search in ["R&D", "salt & pepper", "milk", "bread"] { XCTAssertNil(find(w, ["search": .string(search)])["note"], search) }
    }

    func testThePagesOfAListAreTheList() throws {
        for mode in ClaudeAccessRule.Mode.allCases {
            let w = ClaudeToolsWorld(mode)
            try Self.fill(w)
            for asked in [[:], ["completed": "any"], ["completed": "completed"], ["completed": "any", "filter": "p1 | p2"], ["search": "grown", "completed": "any"],
                          ["filter": "@flipboard"]] as [[String: JSONValue]] {
                var ids: [String] = [], offset: Int? = 0, pages = 0
                while let next = offset, pages < 200 {
                    let page = find(w, asked.merging(["limit": 11, "offset": .int(next)]) { $1 })
                    ids += page.rows.compactMap { $0["id"]?.stringValue }
                    if let more = page["next_offset"]?.intValue { XCTAssertEqual(more, next + 11) }
                    offset = page["next_offset"]?.intValue
                    pages += 1
                }
                let whole = find(w, asked.merging(["limit": 200]) { $1 })
                XCTAssertEqual(ids.count, whole["total"]?.intValue, "\(mode) \(asked)")
                XCTAssertEqual(Set(ids).count, ids.count, "each once")
                XCTAssertEqual(Array(ids.prefix(200)), whole.rows.compactMap { $0["id"]?.stringValue }, "\(mode) \(asked)")
            }
        }
        let w = ClaudeToolsWorld()
        try w.insert("One")
        XCTAssertEqual(find(w, ["offset": 5]).rows.count, 0)
        XCTAssertEqual(find(w, ["offset": 5])["total"], 1)
        XCTAssertTrue(find(w, ["offset": -1]).isError)
        XCTAssertTrue(find(w, ["limit": 0]).isError)
        XCTAssertEqual(find(w, ["limit": 1000]).rows.count, 1, "as many as there may be")
    }

    /// "#Wrok" finds nothing, and "nothing" would be passed on. A hidden Group's name is told as one that never was.
    func testANameThatIsNotThereIsSaidToBeMissing() throws {
        let w = ClaudeToolsWorld()
        try w.insert("Report", ["errand"], group: "Work")
        try w.insert("Session notes", ["private"], group: "Therapy")
        XCTAssertEqual(find(w, ["filter": "#Wrok"])["not_found"], ["#Wrok"])
        XCTAssertEqual(find(w, ["filter": "#Therapy"])["not_found"], ["#Therapy"])
        XCTAssertEqual(find(w, ["filter": "(#Work | #Hou*) & @errands & @private"])["not_found"], ["#Hou*", "@errands", "@private"])
        XCTAssertNil(find(w, ["filter": "#work & @ERR* & !#Inbox"])["not_found"], "whatever its case, wildcards and the Inbox")
    }

    func testArgumentsThatAreNotThere() {
        let w = ClaudeToolsWorld()
        XCTAssertEqual(find(w, ["query": "today"]).text, "find_tasks has no \"query\": it takes filter, search, completed, completed_from, completed_to, sort, limit, offset.")
        XCTAssertTrue(w.call(ClaudeTools.getOverview, ["detail": true]).isError)
        XCTAssertFalse(find(w, ["filter": .null, "search": "", "completed_from": .null]).isError, "nothing given is nothing asked")
    }

    /// Never over 140,000 characters, whatever is in the tasks; and the next page goes on from the last row shown.
    func testAPageOfTheLongestTasksStaysUnderTheLimit() throws {
        let w = ClaudeToolsWorld()
        for index in 0..<230 {
            w.context.insert(TaskItem(title: String(repeating: "\"\u{1}☕", count: 160) + String(index), notes: String(repeating: "\"\\", count: 200), dueDate: w.day(index)))
        }
        try w.context.save()
        let first = find(w, ["limit": 200])
        XCTAssertLessThanOrEqual(ClaudeAnswer.length(first.text), ClaudeAnswer.limit)
        let shown = first.rows.count, next = try XCTUnwrap(first["next_offset"]?.intValue)
        XCTAssertGreaterThan(shown, 20)
        XCTAssertLessThan(shown, 200)
        XCTAssertEqual(next, shown)
        XCTAssertEqual(first["shown"], .string("1 to \(shown)"))
        XCTAssertEqual(find(w, ["limit": 200, "offset": .int(next)]).titles.first?.hasSuffix(String(shown)), true)
    }

    // MARK: Which completed tasks Claude sees, told from the rule's labels

    /// On random stores, whatever sits under whatever and has whatever label, `Seen` is the rule asked of every task.
    func testWhatIsSeenIsWhatTheRuleSays() throws {
        var random = TaskActions.SeedRandom(seed: 222)
        let names = ["private", "Private ", "claude", "Claude", "home", "pri vate"]
        for round in 0..<30 {
            let w = ClaudeToolsWorld(round % 2 == 0 ? .allExceptHidden : .onlyShared)
            if round % 5 == 0 { w.rule = ClaudeAccessRule(mode: w.rule.mode, hiddenLabel: "claude", sharedLabel: "claude") }
            let labels = names.map { TaskLabel(name: $0) }
            labels.forEach(w.context.insert)
            var tasks: [TaskItem] = []
            for index in 0..<60 {
                let task = TaskItem(title: "Task \(index)", labels: random.next(3) == 0 ? [] : [labels[random.next(labels.count)], labels[random.next(labels.count)]])
                w.context.insert(task)
                task.isCompleted = random.next(2) == 0
                if task.isCompleted { task.completedAt = w.now.addingTimeInterval(-Double(random.next(100_000))) }
                // Any depth: two devices make it, until the next tidying.
                if index > 10, random.next(3) == 0 { task.parent = tasks[random.next(tasks.count)] }
                tasks.append(task)
            }
            try w.context.save()
            let handler = w.handler, seen = try handler.seen()
            for task in tasks { XCTAssertEqual(seen.contains(task.persistentModelID), handler.isVisible(task), "round \(round) \(task.title) \(ClaudeToolHandler.labelNames(task))") }
        }
    }

    // MARK: get_tasks

    func testATaskWhole() throws {
        let w = ClaudeToolsWorld()
        let trip = try w.insert("Plan the trip", ["home"], due: w.day(2, hour: 9), timed: true, group: "Travel", priority: 2, repeats: RecurrenceRule(frequency: .weekly, interval: 2),
                                notes: String(repeating: "Lisbon. ", count: 100))
        trip.reminderOffsetMinutes = 0
        trip.reminderDate = w.day(1, hour: 8)
        trip.deadline = w.day(20)
        trip.locationName = "Lisbon"
        let flights = try w.insert("Book flights", notes: "Window seat", under: trip)
        let passport = try w.insert("Renew passport", doneAt: w.day(-3, hour: 12), under: trip)
        try w.context.save()
        let missing = UUID().uuidString
        let answer = w.call(ClaudeTools.getTasks, ["ids": [.string(trip.id.uuidString.lowercased()), .string(missing), "the trip", .string(flights.id.uuidString)]])
        XCTAssertFalse(answer.isError, "one that is not there stops no other")
        XCTAssertEqual(answer.rows[0], [
            "title": "Plan the trip", "due": .string(ClaudeDates.moment(w.day(2, hour: 9), calendar: w.calendar)), "repeats": "every 2 weeks",
            "deadline": .string(ClaudeDates.day(w.day(20), calendar: w.calendar)), "priority": 2, "group": "Travel", "labels": ["home"],
            "reminder_minutes_before": 0, "reminder_at": .string(ClaudeDates.moment(w.day(1, hour: 8), calendar: w.calendar)), "location": "Lisbon",
            "description": .string(trip.notes),
            "subtasks": [["title": "Book flights", "description": "Window seat", "id": .string(flights.id.uuidString)],
                         ["title": "Renew passport", "completed_at": .string(ClaudeDates.moment(w.day(-3, hour: 12), calendar: w.calendar)), "id": .string(passport.id.uuidString)]],
            "added": .string(ClaudeDates.moment(trip.createdAt, calendar: w.calendar)), "id": .string(trip.id.uuidString),
        ])
        XCTAssertEqual(answer.rows[1], ["id": .string(missing), "error": "No task with that id. find_tasks gives the ids there are."])
        XCTAssertTrue(answer.error(2).contains("\"the trip\" is not a task's id"))
        XCTAssertEqual(answer.rows[3]["parent"]?["title"], "Plan the trip")
        let none = w.call(ClaudeTools.getTasks, ["ids": [.string(missing)]])
        XCTAssertTrue(none.isError)
        XCTAssertTrue(w.call(ClaudeTools.getTasks, ["ids": []]).isError)
        XCTAssertTrue(w.call(ClaudeTools.getTasks, [:]).text.contains("get_tasks needs \"ids\""))
        XCTAssertTrue(w.call(ClaudeTools.getTasks, ["ids": .array(Array(repeating: "x", count: 51))]).text.hasPrefix("At most 50 ids"))
    }

    /// Fifty of the longest descriptions there may be: each is told as far as they all fit, and which were cut is said.
    func testManyLongDescriptionsAreCutToFit() throws {
        let w = ClaudeToolsWorld()
        let long = String(repeating: "A line of \"notes\".\n", count: 5_263)
        XCTAssertGreaterThan(long.count, 99_000)
        let tasks = try (0..<50).map { try w.insert("Task \($0)", notes: $0 == 7 ? "Short" : long) }
        let answer = w.call(ClaudeTools.getTasks, ["ids": .array(tasks.map { .string($0.id.uuidString) })])
        XCTAssertLessThanOrEqual(ClaudeAnswer.length(answer.text), ClaudeAnswer.limit)
        XCTAssertGreaterThan(ClaudeAnswer.length(answer.text), 100_000, "as much as there is room for")
        XCTAssertEqual(answer.rows.count, 50)
        XCTAssertEqual(answer.rows[7]["description"], "Short")
        XCTAssertNil(answer.rows[7]["description_cut"])
        XCTAssertTrue(answer.rows[8]["description_cut"]?.stringValue?.hasSuffix("of \(long.count) characters: ask for this task alone") ?? false, "\(answer.rows[8]["description_cut"] ?? .null)")
        XCTAssertEqual(w.call(ClaudeTools.getTasks, on: tasks[0]).rows.first?["description"], .string(long), "alone it is whole")
    }

    func testATaskWithHundredsOfSubtasksStaysUnderTheLimit() throws {
        let w = ClaudeToolsWorld(), parent = TaskItem(title: "Everything")
        w.context.insert(parent)
        for index in 0..<400 {
            let line = TaskItem(title: String(repeating: "x", count: 480) + "\(index)")
            w.context.insert(line)
            line.parent = parent
        }
        try w.context.save()
        let answer = w.call(ClaudeTools.getTasks, on: parent)
        XCTAssertLessThanOrEqual(ClaudeAnswer.length(answer.text), ClaudeAnswer.limit)
        XCTAssertTrue(answer.rows.first?["subtasks"]?.stringValue?.hasPrefix("400, too many") ?? false)
    }

    /// "What's on today?" has the routines of the Flipboard too, which no list shows: how many there are is said, and the filter
    /// that is said to have them has them.
    func testAListSaysWhichSwitchesItLeavesOut() throws {
        let w = ClaudeToolsWorld()
        try w.insert("Buy milk", due: w.day(0))
        try Flipboard.createSwitch(title: "Meds", rule: .daily, in: w.context, now: w.now)
        let stretch = try Flipboard.createSwitch(title: "Stretch", rule: .daily, in: w.context, now: w.now), gym = try Flipboard.createSwitch(title: "Gym", rule: .weekly, in: w.context, now: w.now)
        Flipboard.flip(stretch, in: w.context, now: w.now)
        try w.insert("Hidden", ["private", "flipboard"], due: w.day(0), repeats: .daily)
        for (filter, switches) in [("today", ["Meds", "Gym"]), ("today | overdue", ["Meds", "Gym"]), ("", ["Meds", "Gym", "Stretch"]), ("p1", []), ("#Inbox & tomorrow", ["Stretch"])] {
            let answer = find(w, ["filter": .string(filter)])
            XCTAssertFalse(answer.titles.contains("Meds"))
            guard !switches.isEmpty else { XCTAssertNil(answer["note"]); continue }
            let note = try XCTUnwrap(answer["note"]?.stringValue, filter)
            XCTAssertTrue(note.hasPrefix(switches.count == 1 ? "A Flipboard switch matches too" : "\(switches.count) Flipboard switches match too"), note)
            let theirs = try XCTUnwrap(note.firstMatch(of: #/the filter (.+) has (?:it|them)\./#)).1
            XCTAssertEqual(Set(find(w, ["filter": .string(String(theirs))]).titles), Set(switches), note)
        }
        XCTAssertNil(find(w, ["search": "milk"])["note"])
        XCTAssertNil(find(w, ["filter": "@flipboard"])["note"])
        XCTAssertNil(find(w, ["offset": 1])["note"], "said once, on the first page")
        gym.overdueBecomesTask = true
        try w.context.save()
        XCTAssertEqual(find(w, ["filter": "today"]).titles, ["Buy milk", "Gym"], "listed among today's tasks, as the person has it")
        XCTAssertTrue(find(w, ["filter": "today"])["note"]?.stringValue?.hasPrefix("A Flipboard switch matches too") == true)
    }

    // MARK: The copy for the connector

    /// What the relay answers from while no device can be asked: every open task, with the ids the other tools take.
    func testTheCopyIsTheOverviewAndEveryOpenTask() throws {
        let w = ClaudeToolsWorld()
        let trip = try w.insert("Plan the trip", ["home"], due: w.day(2), group: "Travel", priority: 2, notes: String(repeating: "Lisbon ", count: 100))
        try w.insert("Book flights", under: trip)
        try w.insert("Undated")
        try w.insert("Late", due: w.day(-1))
        try w.insert("Done", doneAt: w.day(-1))
        try w.insert("Secret", ["private"], due: w.day(0), group: "Hidden")
        try Flipboard.createSwitch(title: "Meds", rule: .daily, in: w.context, now: w.now)
        let text = try ClaudeExport.copy(from: w.handler), copy = try JSONValue.decode(Data(text.utf8))
        XCTAssertTrue(text.hasPrefix("{\"as_of\":\"\(ClaudeDates.moment(w.now, calendar: w.calendar))\",\"weekday\":\"Wednesday\""), text)
        let rows = try XCTUnwrap(copy["tasks"]?.arrayValue)
        XCTAssertEqual(rows.compactMap { $0["title"]?.stringValue }, ["Late", "Meds", "Plan the trip", "Undated"])
        XCTAssertEqual(rows[2]["id"], .string(trip.id.uuidString))
        XCTAssertEqual(rows[2]["subtasks"], "0 of 1 done")
        XCTAssertEqual(rows[2]["description"]?.stringValue?.count, ClaudeToolHandler.previewCharacters + 1)
        XCTAssertEqual(copy["open_tasks"]?["total"], 3)
        XCTAssertNil(copy["now"])
        for word in ["Secret", "Hidden", "private", "Done"] { XCTAssertFalse(text.contains(word), word) }
        // As the tools tell each of them.
        let listed = w.call(ClaudeTools.findTasks).rows
        XCTAssertEqual(rows.filter { $0["title"] != "Meds" }, listed)
    }

    func testTheCopyKeepsToAnAnswersLength() throws {
        let w = ClaudeToolsWorld()
        for index in 0..<1_500 {
            w.context.insert(TaskItem(title: "Task \(index) " + String(repeating: "é", count: 60), notes: String(repeating: "\"", count: 300), dueDate: index < 1_000 ? w.day(index) : nil))
        }
        try w.context.save()
        let text = try ClaudeExport.copy(from: w.handler), copy = try JSONValue.decode(Data(text.utf8)), rows = try XCTUnwrap(copy["tasks"]?.arrayValue)
        XCTAssertLessThanOrEqual(ClaudeAnswer.length(text), ClaudeAnswer.limit)
        XCTAssertGreaterThan(rows.count, 500)
        XCTAssertEqual(copy["tasks_left_out"], .int(1_500 - rows.count))
        XCTAssertNotNil(copy["descriptions"])
        XCTAssertTrue(rows[0]["title"]?.stringValue?.hasPrefix("Task 0 ") == true, "the first due are the ones kept")
        XCTAssertNil(rows[0]["description"])
    }
}
