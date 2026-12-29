import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// add_tasks and update_tasks (brief 222). The clock is Wednesday 2026-11-04 10:00 on this device.
@MainActor
final class ClaudeChangingTests: XCTestCase {
    private func moment(_ w: ClaudeToolsWorld, _ date: Date) -> JSONValue { .string(ClaudeDates.moment(date, calendar: w.calendar)) }

    // MARK: add_tasks

    func testATitleIsKeptAndItsFieldsAreItsOwn() throws {
        let w = ClaudeToolsWorld()
        let answer = w.add(["title": "Read “Tomorrow, and Tomorrow” p1 #books", "description": " Borrow it ", "due": "2026-11-12", "deadline": "2026-11-20", "priority": 2,
                            "labels": ["@home", "to read"], "group": "Reading", "location": "Library", "subtasks": ["Part one", "Part\ntwo"], "reminder_at": "tomorrow 9am"])
        XCTAssertFalse(answer.isError, answer.text)
        XCTAssertEqual(answer["added"], 1)
        XCTAssertNil(answer["failed"])
        XCTAssertEqual(answer["not_seen_before"], ["#Reading", "@home", "@to-read"])
        let task = try w.task(answer.rows.first)
        XCTAssertEqual(task.title, "Read “Tomorrow, and Tomorrow” p1 #books", "nothing is read out of a title")
        XCTAssertEqual(task.notes, "Borrow it")
        XCTAssertTrue(w.calendar.isDate(try XCTUnwrap(task.dueDate), inSameDayAs: w.day(8)))
        XCTAssertFalse(task.hasDueTime)
        XCTAssertTrue(w.calendar.isDate(try XCTUnwrap(task.deadline), inSameDayAs: w.day(16)))
        XCTAssertEqual(task.priority, 2)
        XCTAssertEqual(task.labelList.map(\.name), ["home", "to-read"], "one word, as the label editor has it")
        XCTAssertEqual(task.project?.name, "Reading")
        XCTAssertEqual(task.locationName, "Library")
        XCTAssertEqual(task.reminderDate, w.day(1, hour: 9))
        XCTAssertEqual(task.orderedSubtasks.map(\.title), ["Part one", "Part two"])
        XCTAssertEqual(try w.groups(), ["Reading"], "and no Group called books")
        XCTAssertEqual(answer.rows.first?["due"], "2026-11-12")
        XCTAssertEqual(answer.rows.first?["subtasks"], .array(task.orderedSubtasks.map { ["title": .string($0.title), "id": .string($0.id.uuidString)] }), "each with its id, to tick it by")
        XCTAssertEqual(w.logged.map(\.message), ["Claude added 1 task"])
        XCTAssertEqual(w.logged.first?.fields, ["tool": "add_tasks", "count": "1", "tasks": task.id.uuidString])
        XCTAssertEqual(w.writes, 1)
    }

    func testATextIsReadAsQuickAddReadsItAndAFieldWins() throws {
        let w = ClaudeToolsWorld()
        let answer = w.add(["text": "Call the dentist tomorrow 9am p2 #Health @phone remind me 1 hour before"],
                           ["text": "Pay rent friday p1 #Flat", "due": "2026-11-09T18:30", "priority": 3, "group": "Inbox", "labels": ["bills"]],
                           ["text": "Ring Sam 2026-11-05T15:00"], ["text": "Buy milk tomorrow", "due": "none"], "Buy eggs every friday")
        XCTAssertEqual(answer["added"], 5, answer.text)
        let dentist = try w.task("Call the dentist"), rent = try w.task("Pay rent"), sam = try w.task("Ring Sam"), milk = try w.task("Buy milk"), eggs = try w.task("Buy eggs")
        XCTAssertEqual(dentist.dueDate, w.day(1, hour: 9))
        XCTAssertEqual(dentist.priority, 2)
        XCTAssertEqual(dentist.project?.name, "Health")
        XCTAssertEqual(dentist.reminderOffsetMinutes, 60)
        XCTAssertEqual(rent.dueDate, w.day(5, hour: 18, minute: 30))
        XCTAssertTrue(rent.hasDueTime)
        XCTAssertEqual(rent.priority, 3)
        XCTAssertNil(rent.project)
        XCTAssertEqual(rent.labelList.map(\.name), ["bills"])
        XCTAssertEqual(sam.dueDate, w.day(1, hour: 15), "ISO 8601 in a line of quick add")
        XCTAssertNil(milk.dueDate)
        XCTAssertEqual(eggs.recurrenceRule?.typedWords, "every fri")
        XCTAssertEqual(try w.groups(), ["Health"], "the Group the field took the place of was not made")
    }

    /// Half of a batch is wrong: the other half is done, each has its own answer in its own place, and nothing is left of the
    /// ones that failed, no Group and no label of theirs either.
    func testABadItemStopsNoOtherAndLeavesNothing() throws {
        let w = ClaudeToolsWorld()
        let parent = try w.insert("Plan the trip"), sub = try w.insert("Book flights", under: parent)
        let before = try w.titles()
        let bad: [(JSONValue, String)] = [
            (["title": "A", "due": "someday maybe", "group": "New one"], "\"someday maybe\" can't be read as a date."),
            (["title": "B", "due": "tomorrow p1", "group": "New one"], "due is a date and nothing else"),
            (["title": "C", "due": "2026-02-30T10:00"], "can't be read as a date"),
            (["title": "D", "reminder_minutes_before": 10, "due": "tomorrow", "labels": ["new"]], "the task has none"),
            (["title": "E", "reminder_at": "yesterday 9am"], "which has gone by"),
            (["title": "F", "reminder_at": "tomorrow"], "with its time"),
            (["title": "G", "deadline": "friday 5pm"], "deadline is a day"),
            (["title": "H", "group": "Shared Tasks"], "Shared tasks can't be added"),
            (["text": "Buy wine #Shared"], "as item 9"),
            (["title": "I", "parent_id": .string(UUID().uuidString)], "parent_id: No task with that id."),
            (["title": "J", "parent_id": .string(sub.id.uuidString)], "sub-tasks go one level deep. Its task has the id \(parent.id.uuidString)."),
            (["title": "K", "parent_id": .string(parent.id.uuidString), "due": "tomorrow"], "A sub-task has only a title and a description: leave out due"),
            (["title": "L", "flips": 3], "flips is for a Flipboard switch"),
            (["title": "M", "switchboard": "Nowhere"], "No Switchboard is called “Nowhere”."),
            (["title": "N", "switchboard": "Flipboard", "due": "tomorrow"], "takes no day for it"),
            (["title": "O", "group": .string(UUID().uuidString)], "No Group with that id."),
            (["title": "P", "labels": [.string(UUID().uuidString)]], "No label with that id."),
            (["title": "Q", "content": "x"], "here it is title"),
            (["text": "tomorrow p1"], "all syntax"), (["title": "  "], "title is empty"), (7, "Each task is an object"),
        ]
        let items = [JSONValue.object(["title": "First"])] + bad.map(\.0) + [["title": "Last"]]
        let answer = w.call(ClaudeTools.addTasks, ["tasks": .array(items)])
        XCTAssertFalse(answer.isError, "two of them came to something")
        XCTAssertEqual(answer["added"], 2)
        XCTAssertEqual(answer["failed"], .int(bad.count))
        XCTAssertEqual(answer.rows.first?["title"], "First")
        XCTAssertEqual(answer.rows.last?["title"], "Last")
        for (index, (_, words)) in bad.enumerated() {
            XCTAssertTrue(answer.error(index + 1).contains(words), "\(index + 1): \(answer.rows[index + 1])")
            XCTAssertEqual(answer.rows[index + 1]["item"], .int(index + 2))
        }
        XCTAssertEqual(answer.rows[1]["title"], "A", "a failed one is known by the title it had")
        XCTAssertEqual(try w.titles(), (before + ["First", "Last"]).sorted())
        XCTAssertEqual(try w.groups(), [], "nothing was made for one that failed")
        XCTAssertEqual(try w.labels(), [])
        XCTAssertNil(answer["not_seen_before"])
        XCTAssertEqual(w.logged.count, 1, "one line for the call")
        XCTAssertEqual(w.writes, 1, "the reminders are planned once")

        let none = w.call(ClaudeTools.addTasks, ["tasks": .array(bad.map(\.0))])
        XCTAssertTrue(none.isError, "nothing worked")
        XCTAssertEqual(none["added"], 0)
        XCTAssertEqual(w.writes, 1, "and nothing was written")
        XCTAssertEqual(w.logged.count, 1)
    }

    func testABatchIsFiftyAtTheMost() throws {
        let w = ClaudeToolsWorld()
        let answer = w.call(ClaudeTools.addTasks, ["tasks": .array((0..<51).map { .object(["title": .string("Task \($0)")]) })])
        XCTAssertTrue(answer.isError)
        XCTAssertEqual(answer.text, "At most 50 tasks to a call, and 51 were given. Nothing was changed: send them in several calls.")
        XCTAssertEqual(try w.titles(), [])
        XCTAssertTrue(w.call(ClaudeTools.addTasks, ["tasks": []]).isError)
        XCTAssertTrue(w.call(ClaudeTools.addTasks, [:]).text.contains("add_tasks needs \"tasks\""))
        XCTAssertEqual(w.call(ClaudeTools.addTasks, ["tasks": .array((0..<50).map { .object(["title": .string("Task \($0)")]) })])["added"], 50)
        XCTAssertEqual(w.writes, 1)
    }

    func testASubtaskIsAddedUnderItsTask() throws {
        let w = ClaudeToolsWorld(), trip = try w.insert("Plan the trip", group: "Travel")
        let id = JSONValue.string(trip.id.uuidString)
        let answer = w.add(["title": "Book flights", "description": "Window seat", "parent_id": id], ["text": "Pack the bags", "parent_id": id], ["title": "Pack tomorrow p1", "parent_id": id],
                           ["text": "Pack tomorrow #Home p1", "parent_id": id])
        XCTAssertEqual(answer["added"], 3, answer.text)
        XCTAssertEqual(trip.orderedSubtasks.map(\.title), ["Book flights", "Pack the bags", "Pack tomorrow p1"], "a title is kept as it is")
        // A line with a date in it is neither kept as a title that says so, nor shorn of it.
        XCTAssertTrue(answer.error(3).contains("this line says more (tomorrow, #Home, p1): give its words as title"), answer.error(3))
        XCTAssertEqual(trip.orderedSubtasks.first?.notes, "Window seat")
        XCTAssertEqual(trip.orderedSubtasks.first?.project?.name, "Travel")
        XCTAssertEqual(answer.rows.first?["parent"]?["title"], "Plan the trip")
        XCTAssertEqual(w.add(["title": "Tickets", "parent_id": .string(trip.id.uuidString), "priority": 4, "labels": [], "subtasks": []])["added"], 1, "what says nothing is in nobody's way")
        TaskActions.toggleCompletion(trip, in: w.context, now: w.now)
        XCTAssertTrue(w.add(["title": "Late", "parent_id": .string(trip.id.uuidString)]).error().contains("reopen_tasks opens that again first"))
    }

    func testANewSwitch() throws {
        let w = ClaudeToolsWorld()
        let board = try Flipboard.createSwitchboard(name: "Before Bed", in: w.context)
        let answer = w.add(["title": "Take meds", "due": "every day 9pm", "switchboard": "before bed", "priority": 1, "description": "With water", "labels": ["health"], "group": "Me"],
                           ["title": "Floss", "switchboard": .string(board.id.uuidString)], ["title": "Gym", "switchboard": "Flipboard", "due": "every week", "flips": 3],
                           ["text": "Water plants every 3 days @flipboard"], ["title": "Shave", "labels": ["flipboard"]])
        XCTAssertEqual(answer["added"], 5, answer.text)
        XCTAssertEqual(answer["not_seen_before"], ["#Me", "@health"], "the Flipboard's own label is no news")
        let meds = try w.task("Take meds")
        XCTAssertTrue(Flipboard.isMember(meds))
        XCTAssertEqual(meds.switchboard?.id, board.id)
        XCTAssertEqual(Flipboard.time(of: meds), PickerTime(hour: 21, minute: 0))
        XCTAssertEqual(meds.priority, 1)
        XCTAssertEqual(meds.notes, "With water")
        XCTAssertEqual(Set(meds.labelList.map(\.name)), ["flipboard", "health"])
        XCTAssertEqual(meds.project?.name, "Me")
        XCTAssertEqual(try w.task("Floss").recurrenceRule, .daily, "the board's cadence")
        XCTAssertEqual(try w.task("Floss").switchboard?.id, board.id)
        XCTAssertEqual(try w.task("Gym").flipTarget, 3)
        XCTAssertNil(try w.task("Gym").switchboard)
        XCTAssertTrue(Flipboard.isMember(try w.task("Water plants")))
        XCTAssertEqual(try w.task("Shave").recurrenceRule, Flipboard.defaultRule, "given what a switch needs, as Add to Flipboard gives it")
        XCTAssertEqual(answer.rows.map { $0["switch"] }, Array(repeating: "due", count: 5))
        XCTAssertEqual(try w.context.fetch(FetchDescriptor<TaskLabel>()).filter { $0.name == "flipboard" }.map(\.id), [Flipboard.labelID])
    }

    func testWhatIsCutIsSaid() throws {
        let w = ClaudeToolsWorld()
        let answer = w.add(["title": .string(String(repeating: "x", count: 600)), "description": .string(String(repeating: "y", count: 100_001))])
        XCTAssertEqual(try w.context.fetch(FetchDescriptor<TaskItem>()).first?.title.count, 500)
        XCTAssertNotNil(answer.rows.first?["title_cut"])
        XCTAssertEqual(answer.rows.first?["description_cut"], .string(ClaudeToolHandler.descriptionCut))
    }

    func testWhatClaudeAddsStaysInItsSightUnlessItIsPrivate() throws {
        let w = ClaudeToolsWorld(.onlyShared)
        let answer = w.add(["title": "Draft", "labels": ["work"]], ["title": "Diary", "labels": ["private"]], ["title": "Meds", "switchboard": "Flipboard"])
        XCTAssertEqual(answer["added"], 3)
        XCTAssertEqual(Set(try w.task("Draft").labelList.map(\.name)), ["work", "claude"])
        XCTAssertEqual(try w.task("Diary").labelList.map(\.name), ["private"])
        XCTAssertEqual(answer.rows[1]["note"], "It has the label @private, so you do not see it from now on.")
        XCTAssertEqual(Set(try w.task("Meds").labelList.map(\.name)), ["flipboard", "claude"])
        XCTAssertEqual(w.call(ClaudeTools.findTasks).titles, ["Draft"])
        XCTAssertEqual(answer["not_seen_before"], ["@work"], "the labels the rule goes by are not told")
    }

    // MARK: update_tasks: what is named changes, and nothing else

    /// "Move everything overdue to tomorrow": the times, the repeats and the reminders stay. Moved with a day alone by the old
    /// tool, a task at 3 PM was one without a time or a reminder.
    func testADayAloneKeepsTheTimeTheRepeatAndTheReminder() throws {
        let w = ClaudeToolsWorld()
        let call = try w.insert("Call the dentist", due: w.day(-3, hour: 15), timed: true)
        call.reminderOffsetMinutes = 30
        let rent = try w.insert("Pay rent", ["bills"], due: w.day(-1), group: "Flat", priority: 1, repeats: RecurrenceRule(frequency: .monthly, place: .day(3)), notes: "IBAN in the drawer")
        rent.deadline = w.day(2)
        try w.context.save()
        let overdue = w.call(ClaudeTools.findTasks, ["filter": "overdue"]).rows.compactMap { $0["id"] }
        let answer = w.call(ClaudeTools.updateTasks, ["tasks": .array(overdue.map { ["id": $0, "due": "tomorrow"] })])
        XCTAssertEqual(answer["updated"], 2, answer.text)
        XCTAssertEqual(call.dueDate, w.day(1, hour: 15))
        XCTAssertTrue(call.hasDueTime)
        XCTAssertEqual(call.reminderOffsetMinutes, 30)
        XCTAssertTrue(w.calendar.isDate(try XCTUnwrap(rent.dueDate), inSameDayAs: w.day(1)))
        XCTAssertFalse(rent.hasDueTime)
        XCTAssertEqual(rent.recurrenceRule?.typedWords, "every month on the 3rd")
        XCTAssertEqual(rent.notes, "IBAN in the drawer")
        XCTAssertEqual(rent.priority, 1)
        XCTAssertEqual(rent.project?.name, "Flat")
        XCTAssertEqual(rent.labelList.map(\.name), ["bills"])
        XCTAssertTrue(w.calendar.isDate(try XCTUnwrap(rent.deadline), inSameDayAs: w.day(2)))
        XCTAssertEqual(answer.rows.first?["previous"], ["due": moment(w, w.day(-3, hour: 15))])
        XCTAssertEqual(answer.rows.first?["due"], moment(w, w.day(1, hour: 15)))
        XCTAssertEqual(w.logged.last?.fields["fields"], "due", "which fields, never what is in them")
        XCTAssertEqual(w.logged.last?.fields["count"], "2")
        XCTAssertEqual(w.writes, 1)
    }

    func testWhatTheWordsOfDueSay() throws {
        let w = ClaudeToolsWorld()
        // The task as it is, what is said, and what comes of it: its date, its time, its repeat.
        let thursday = w.day(1), timed = w.day(1, hour: 15)
        let cases: [(Date?, Bool, RecurrenceRule?, String, Date?, Bool, String?)] = [
            (thursday, false, nil, "2026-11-20", w.day(16), false, nil),
            (timed, true, nil, "2026-11-20", w.day(16, hour: 15), true, nil),
            (timed, true, nil, "2026-11-20T09:30", w.day(16, hour: 9, minute: 30), true, nil),
            (timed, true, nil, "5pm", w.day(1, hour: 17), true, nil),
            (thursday, false, nil, "5pm", w.day(1, hour: 17), true, nil),
            (nil, false, nil, "5pm", w.day(0, hour: 17), true, nil),
            (timed, true, nil, "no time", thursday, false, nil),
            (timed, true, nil, "friday, no time", w.day(2), false, nil),
            (timed, true, nil, "in 2 hours", w.day(0, hour: 12), true, nil),
            (timed, true, .weekly, "friday", w.day(2, hour: 15), true, "every week"),
            (timed, true, .weekly, "no repeat", timed, true, nil),
            (timed, true, .weekly, "friday no repeat", w.day(2, hour: 15), true, nil),
            (timed, true, .weekly, "none", nil, false, nil),
            (timed, true, .weekly, "no date", nil, false, nil),
            // A repeat with days of its own is due on the first of them; one without stays on the day the task has.
            (timed, true, nil, "every monday", w.day(5, hour: 15), true, "every mon"),
            (timed, true, nil, "every monday 9am", w.day(5, hour: 9), true, "every mon"),
            (thursday, false, nil, "every thursday", thursday, false, "every thu"),
            (thursday, false, nil, "every 2 weeks", thursday, false, "every 2 weeks"),
            (w.day(11), false, nil, "every month", w.day(11), false, "every month"),
            (thursday, false, nil, "every month on the last day", w.day(26), false, "every month on the last day"),
            (thursday, false, nil, "every monday 2026-11-11", w.day(7), false, "every mon"),
            (nil, false, nil, "every monday", w.day(5), false, "every mon"),
            (nil, false, nil, "every day", w.day(0), false, "every day"),
            (thursday, false, .daily, "every week starting monday", w.day(5), false, "every week"),
        ]
        for (due, hasTime, repeats, words, newDue, newHasTime, newRepeat) in cases {
            let task = try w.insert("Task", due: due, timed: hasTime, repeats: repeats?.timed(to: due, hasTime: hasTime))
            let answer = w.update(task, ["due": .string(words)])
            let what = "\(due.map { ClaudeDates.moment($0, calendar: w.calendar) } ?? "none") \(hasTime) \(repeats?.typedWords ?? "-") + “\(words)”: \(answer.text)"
            XCTAssertFalse(answer.isError, what)
            if newHasTime { XCTAssertEqual(task.dueDate, newDue, what) } else {
                XCTAssertEqual(task.dueDate.map { w.calendar.startOfDay(for: $0) }, newDue, what)
            }
            XCTAssertEqual(task.hasDueTime, newHasTime, what)
            XCTAssertEqual(task.recurrenceRule?.typedWords, newRepeat, what)
            if let rule = task.recurrenceRule { XCTAssertEqual(rule.time != nil, newHasTime, "the repeat keeps the task's time: \(what)") }
        }
    }

    /// A repeat given alone starts from today, never from a date gone by: rent overdue since the 1st, now "every month on the last
    /// day", is due on the last day of this month. The clock is Wednesday the 4th, 10:00.
    func testWhereARepeatGivenAloneStarts() throws {
        let w = ClaudeToolsWorld()
        // The date it has, its time, the words, and the date it gets.
        let cases: [(Int?, Int?, String, Int, Int?)] = [
            // Days of its own: the first from today, however late the task is, or far ahead.
            (-3, nil, "every month on the last day", 26, nil), (-34, nil, "every month on the 15th", 11, nil), (-10, nil, "every monday", 5, nil), (-1, nil, "every weekday", 0, nil),
            (20, nil, "every monday", 5, nil), (40, nil, "every month on the last day", 26, nil), (-400, nil, "every year on may 4", 181, nil), (-3, nil, "every 2 weeks on tue and thu", 1, nil),
            // Unless the date it has is still to come and one of them.
            (12, nil, "every monday", 12, nil), (0, nil, "every wednesday", 0, nil), (56, nil, "every month on the 30th", 56, nil), (1, nil, "every weekday", 1, nil),
            // None of its own: the date it has if it is still to come, else today.
            (-3, nil, "every 3 days", 0, nil), (-3, nil, "every month", 0, nil), (6, nil, "every 3 days", 6, nil), (0, nil, "every week", 0, nil), (nil, nil, "every 3 days", 0, nil), (nil, nil, "every friday", 2, nil),
            // Its time stays. Where that has gone by today, the next.
            (-3, 15, "every 3 days", 0, 15), (-3, 9, "every weekday", 1, 9), (-3, 9, "every 3 days", 3, 9), (-7, 9, "every wednesday", 7, 9), (0, 9, "every weekday", 0, 9), (-3, 15, "every weekday 8am", 1, 8),
            // A day said with it wins.
            (-3, nil, "every monday 2026-11-11", 7, nil), (6, nil, "every 3 days starting friday", 2, nil), (-3, nil, "every month on the last day starting 2026-12-10", 57, nil),
        ]
        for (due, hour, words, day, newHour) in cases {
            let task = try w.insert("Task", due: due.map { w.day($0, hour: hour) }, timed: hour != nil), answer = w.update(task, ["due": .string(words)])
            let what = "\(due.map(String.init) ?? "-") \(hour ?? -1) “\(words)”: \(answer.text)"
            XCTAssertEqual(task.dueDate.map { newHour == nil ? w.calendar.startOfDay(for: $0) : $0 }, w.day(day, hour: newHour), what)
            XCTAssertEqual(task.hasDueTime, newHour != nil, what)
            XCTAssertNotNil(task.recurrenceRule, what)
            let back = w.update(task, try XCTUnwrap(answer.rows.first?["previous"]?.objectValue))
            XCTAssertEqual(task.dueDate.map(w.calendar.startOfDay), due.map { w.day($0) }, "back: \(back.text)")
            XCTAssertNil(task.recurrenceRule)
        }
        // "Every month" goes on from the day it starts on, not from the one that has gone by.
        let bill = try w.insert("Bill", due: w.day(-35))
        w.update(bill, ["due": "every month"])
        TaskActions.toggleCompletion(bill, in: w.context, now: w.now, calendar: w.calendar)
        XCTAssertEqual(bill.dueDate.map { ClaudeDates.day($0, calendar: w.calendar) }, "2026-12-04")
    }

    /// "Rent on the last working day": whether the wording or the idea is the trouble is said, and which repeats there are.
    func testARepeatThatCannotBeIsAnsweredWithThoseThereAre() throws {
        let w = ClaudeToolsWorld(), rent = try w.insert("Pay rent", due: w.day(1))
        for words in ["every month on the last weekday", "every month on the 1st and 15th", "every 2 hours", "every day until jan 5", "monthly on payday", "hourly", "every blue moon"] {
            let error = w.update(rent, ["due": .string(words)]).error()
            XCTAssertTrue(error.hasPrefix("\"\(words)\" can't be read as a repeat. There are: every day, every 3 days,"), "\(words): \(error)")
            XCTAssertTrue(error.hasSuffix("There is none on the last working day, on two days of a month (two tasks do that), by the hour or with an end."))
        }
        XCTAssertNil(rent.recurrenceRule)
        // Those that are named are there.
        for words in ["every day", "every 3 days", "every weekday", "every mon and thu", "every week", "every 2 weeks on tue", "every month", "every month on the 15th", "every month on the last day",
                      "every month on the second friday", "every month on the last friday", "every 3 months", "every year on may 4", "every 3 months 9am"] {
            XCTAssertFalse(w.update(rent, ["due": .string(words)]).isError, words)
            XCTAssertEqual(rent.recurrenceRule.map(ClaudeDates.words), words.replacingOccurrences(of: " 9am", with: ""))
        }
        XCTAssertTrue(w.update(rent, ["due": "whenever"]).error().contains("can't be read as a date"))
    }

    /// Those there are fill six lines: once in an answer is enough.
    func testTheRepeatsThereAreAreSaidOnceInAnAnswer() throws {
        let w = ClaudeToolsWorld()
        let answer = w.add(["title": "A", "due": "every 2 hours"], ["title": "B", "due": "tomorrow"], ["title": "C", "due": "every blue moon"], ["title": "D", "due": "every 2 hours"], ["title": "E", "due": "hourly"])
        XCTAssertEqual(answer["added"], 1)
        XCTAssertTrue(answer.error(0).hasSuffix("by the hour or with an end."), answer.error(0))
        XCTAssertEqual(answer.error(2), "\"every blue moon\" can't be read as a repeat. Item 1 says which there are.")
        XCTAssertEqual(answer.error(3), "as item 1")
        XCTAssertEqual(answer.error(4), "\"hourly\" can't be read as a repeat. Item 1 says which there are.")
    }

    /// "Every Monday from January 4": quick add has one word for it, `due` takes them all.
    func testARepeatStartsOnTheDayThatIsSaid() throws {
        let w = ClaudeToolsWorld()
        let first = moment(w, try XCTUnwrap(w.calendar.date(from: DateComponents(year: 2027, month: 1, day: 4, hour: 9))))
        for words in ["every monday 9am starting jan 4", "every monday 9am from jan 4", "every monday 9am, beginning 2027-01-04", "every monday 9am as of 4 jan", "every monday starting on 2027-01-04T09:00"] {
            let row = try XCTUnwrap(w.add(["title": "Standup", "due": .string(words)]).rows.first)
            XCTAssertEqual(row["due"], first, "\(words): \(row)")
            XCTAssertEqual(row["repeats"], "every mon", words)
            let task = try w.insert("Old", due: w.day(-2), repeats: .daily), changed = w.update(task, ["due": .string(words)])
            XCTAssertEqual(changed.rows.first?["due"], first, "\(words): \(changed.text)")
            XCTAssertEqual(changed.rows.first?["repeats"], "every mon", words)
        }
        XCTAssertTrue(w.add(["title": "X", "due": "from jan 4"]).error().contains("can't be read as a date"), "without a repeat they are words like any other")
    }

    /// The rent, due on the 31st, was moved to the 29th, and once it was paid came back on the 31st.
    func testARepeatMovedToAnotherDaySaysTheDayAfter() throws {
        let w = ClaudeToolsWorld(), rent = try w.insert("Pay rent", due: w.day(26), repeats: RecurrenceRule(frequency: .monthly, place: .lastDay))
        let moved = try XCTUnwrap(w.update(rent, ["due": "2026-11-27"]).rows.first)
        XCTAssertEqual(moved["due"], "2026-11-27")
        XCTAssertEqual(moved["next"], "2026-11-30")
        XCTAssertTrue(w.update(rent, ["due": "2026-11-28"]).text.contains(#""repeats":"every month on the last day","next":"2026-11-30""#), "beside its repeat")
        TaskActions.toggleCompletion(rent, in: w.context, now: w.now, calendar: w.calendar)
        XCTAssertEqual(rent.dueDate.map { ClaudeDates.day($0, calendar: w.calendar) }, "2026-11-30", "as it is")
        let water = try w.insert("Water plants", due: w.day(0, hour: 8), timed: true, repeats: .daily)
        XCTAssertEqual(w.update(water, ["due": "friday"]).rows.first?["next"], moment(w, w.day(3, hour: 8)), "Saturday, after the Friday")
        // Not where the day is as it was, nor of what doesn't repeat, nor of a switch, whose days are its flips'.
        let vacuum = try Flipboard.createSwitch(title: "Vacuum", rule: .weekly, in: w.context, now: w.now), milk = try w.insert("Milk", due: w.day(0))
        for (task, change) in [(water, ["due": "9am"]), (water, ["title": "Water"]), (water, ["due": "every 3 days"]), (milk, ["due": "friday"]), (vacuum, ["due": "every 3 days"]), (water, ["due": "friday no repeat"])] as [(TaskItem, [String: JSONValue])] {
            let answer = w.update(task, change)
            XCTAssertFalse(answer.isError, answer.text)
            XCTAssertNil(answer.rows.first?["next"], "\(change): \(answer.text)")
        }
    }

    /// Due today at eight, two hours before, said at ten past six. What is said of it is what the plan of the reminders does.
    func testAReminderWhoseMomentHasGoneIsSaidToHave() throws {
        let w = ClaudeToolsWorld()
        w.now = w.day(0, hour: 18).addingTimeInterval(600)
        let gone = "The moment of its reminder, \(ClaudeDates.moment(w.day(0, hour: 18), calendar: w.calendar)), has gone by", now = JSONValue.string(gone + ": the user is notified now.")
        let answer = w.add(["title": "Film", "due": "today 8pm", "reminder_minutes_before": 120], ["text": "Play today 8pm !2hb"], ["title": "Swim", "due": "every day 8pm", "reminder_minutes_before": 120],
                           ["title": "Lunch", "due": "2026-11-04T18:05", "reminder_minutes_before": 5], ["title": "Pills", "due": "every day 6pm starting 2026-11-04", "reminder_minutes_before": 0],
                           ["title": "Other", "due": "today 8pm", "reminder_minutes_before": 60], ["title": "None", "due": "2026-11-04T18:00"])
        XCTAssertEqual(answer["added"], 7, answer.text)
        XCTAssertEqual(answer.rows.map { $0["note"] }, [now, now, now, .string(gone + ", and its due time too: it will not ring."), .string(gone + ", and its due time too: it will not ring this time."), nil, nil], answer.text)
        let items = try w.context.fetch(FetchDescriptor<TaskItem>()).map { NotificationPlan.Item($0, now: w.now, calendar: w.calendar) }
        // ("in 1 hr 50 min · Film")
        func titles(_ requests: [NotificationPlan.Request]) -> [String] { requests.compactMap { $0.title.components(separatedBy: " · ").last }.sorted() }
        let plan = NotificationPlan.make(tasks: items, now: w.now, calendar: w.calendar, everyTimedTask: false)
        XCTAssertEqual(titles(plan.requests.filter { $0.triggerDate == w.now }), ["Film", "Play", "Swim"], "at once, and those alone")
        XCTAssertEqual(titles(plan.requests.filter { $0.triggerDate != w.now }), ["Other"])
        // Given to a task there is, or carried there by its due date; and not said again of one that is left as it was.
        let film = try w.insert("Dinner", due: w.day(0, hour: 20), timed: true)
        XCTAssertEqual(w.update(film, ["reminder_minutes_before": 120]).rows.first?["note"], now)
        XCTAssertNil(w.update(film, ["priority": 1]).rows.first?["note"])
        XCTAssertNil(w.update(film, ["due": "tomorrow"]).rows.first?["note"])
        XCTAssertEqual(w.update(film, ["due": "today"]).rows.first?["note"], now)
        XCTAssertNil(w.update(film, ["reminder_minutes_before": "none"]).rows.first?["note"])
        // Asked before and done after: by the clock it is then.
        w.cameAt = w.day(0, hour: 19)
        XCTAssertEqual(w.add(["title": "Late", "due": "today 6:30pm", "reminder_minutes_before": 30]).rows.first?["note"], .string(gone + ", and its due time too: it will not ring."))
    }

    /// A second one is added, as it may be meant, and said to be one.
    func testATaskOfTheSameTitleIsNamed() throws {
        let w = ClaudeToolsWorld(), milk = try w.insert("Buy milk", group: "Shop"), trip = try w.insert("Trip"), socks = try w.insert("Socks", under: trip)
        try w.insert("Buy eggs", doneAt: w.day(-1))
        try w.insert("Gift for G", ["private"])
        let same = JSONValue.string("An open task with this title was there already: its id is \(milk.id.uuidString).")
        let answer = w.add(["title": " buy  MILK "], ["text": "Buy eggs tomorrow"], ["title": "Gift for G"], ["title": "Socks"], ["title": "Socks", "parent_id": .string(trip.id.uuidString)], ["title": "Tea"], ["title": "Tea"])
        XCTAssertEqual(answer["added"], 7)
        XCTAssertEqual(answer.rows.map { $0["note"] }, [same, nil, nil, nil, .string("An open sub-task with this title was there already: its id is \(socks.id.uuidString)."), nil,
                                                        .string("An open task with this title was there already: its id is \(answer.rows[5]["id"]?.stringValue ?? "").")], "one that is done, one that is hidden and one of another place are none")
        XCTAssertTrue(w.add(["title": "Buy milk"]).rows.first?["note"]?.stringValue?.hasPrefix("2 open tasks with this title were there already: ") ?? false)
        XCTAssertEqual(try w.titles().filter { $0.lowercased().hasPrefix("buy") && $0.lowercased().hasSuffix("milk") }.count, 3)
    }

    // MARK: Words after a description

    /// One more line of a long description cost all of it twice, and put it at risk.
    func testWordsAreAddedToADescription() throws {
        let w = ClaudeToolsWorld(), long = String(repeating: "Lisbon. ", count: 600)
        let trip = try w.insert("Trip", notes: long), short = try w.insert("Short", notes: "Two words"), bare = try w.insert("Bare"), line = try w.insert("Line", notes: "A", under: trip)
        let answer = w.update(trip, ["add_to_description": "Ask Dana.\nAnd Sam."])
        XCTAssertEqual(trip.notes, long + "\nAsk Dana.\nAnd Sam.")
        XCTAssertNil(answer.rows.first?["previous"], "nothing was replaced")
        XCTAssertEqual(answer.rows.first?["note"], "The words are after the 4800 characters its description had, which are as they were. To take them back, give description all of it without them: get_tasks has it.")
        XCTAssertLessThan(answer.text.count, 1_000)
        for (task, notes, before) in [(short, "Two words\nMore", "Two words"), (bare, "More", "none"), (line, "A\nMore", "A")] {
            let answer = w.update(task, ["add_to_description": "More"])
            XCTAssertEqual(task.notes, notes)
            XCTAssertEqual(answer.rows.first?["previous"], ["description": .string(before)], "a short one is given back")
            XCTAssertNil(answer.rows.first?["note"])
            w.update(task, try XCTUnwrap(answer.rows.first?["previous"]?.objectValue))
            XCTAssertEqual(task.notes, before == "none" ? "" : before)
        }
        // Twice in a call, and then replaced: what it had is given back whole, once.
        let id = JSONValue.string(trip.id.uuidString), had = trip.notes
        let twice = w.call(ClaudeTools.updateTasks, ["tasks": [["id": id, "add_to_description": "B"], ["id": id, "add_to_description": "C"], ["id": id, "description": "New"]]])
        XCTAssertEqual(twice.rows.map { $0["previous"]?["description"]?.stringValue }, [nil, nil, had])
        XCTAssertEqual(trip.notes, "New")
        // More than a task keeps is not cut: nothing of it is added.
        trip.notes = String(repeating: "x", count: 99_998)
        XCTAssertEqual(w.update(trip, ["add_to_description": "yy"]).error(), "With these words its description would have 100001 characters, and HITList keeps 100000. Nothing changed.")
        XCTAssertFalse(w.update(trip, ["add_to_description": "y"]).isError)
        XCTAssertEqual(trip.notes.count, 100_000)
    }

    /// Null is a field left alone. Beside a change that was made it would pass for "taken away".
    func testNullIsSaidToHaveChangedNothing() throws {
        let w = ClaudeToolsWorld(), task = try w.insert("Buy milk", ["errand"], due: w.day(0), notes: "Oat")
        let one = w.update(task, ["title": "Buy oat milk", "due": .null, "deadline": .null])
        XCTAssertEqual(one.rows.first?["note"], "due was null, which leaves it as it is: \"none\" takes it away.", "of what it holds, and no more")
        XCTAssertEqual(w.update(task, ["title": "Milk", "due": .null, "description": .null, "labels": .null]).rows.first?["note"],
                       "description, due and labels were null, which leaves them as they are: \"none\" takes them away.")
        XCTAssertNotNil(task.dueDate)
        XCTAssertNil(w.update(try w.insert("Bare"), ["title": "Barer", "due": .null, "group": .null]).rows.first?["note"])
        w.update(task, ["due": "none", "description": "none", "labels": "none"])
        XCTAssertNil(task.dueDate)
        XCTAssertEqual(task.notes, "")
        XCTAssertEqual(task.labelList, [])
    }

    /// A description as a list shows it, given back with a line added, would take the rest of it away.
    func testACutDescriptionIsNotWrittenBack() throws {
        let w = ClaudeToolsWorld(), whole = (1...80).map { "Step \($0): turn the page." }.joined(separator: "\n"), task = try w.insert("Manual", notes: whole)
        let row = try XCTUnwrap(w.call(ClaudeTools.findTasks).rows.first), shown = try XCTUnwrap(row["description"]?.stringValue)
        XCTAssertEqual(row["description_cut"], .string("the first 200 of \(whole.count) characters: get_tasks has it whole"))
        for given in [shown + "\nAsk Dana.", shown, String(shown.dropLast()), String(whole.prefix(900)) + "… and more"] {
            let answer = w.update(task, ["description": .string(given), "priority": 1])
            XCTAssertTrue(answer.error().contains("and the rest would be lost: get_tasks has it whole. Nothing changed."), answer.text)
            XCTAssertEqual(task.notes, whole)
            XCTAssertEqual(task.priority, 4)
        }
        // Somebody's own words, dots and all.
        for own in ["Step 1… and so on", "Start over", String(whole.prefix(300)), whole + "\nAsk Dana."] {
            XCTAssertFalse(w.update(task, ["description": .string(own)]).isError, own)
            XCTAssertEqual(task.notes, own)
            w.update(task, ["description": .string(whole)])
        }
        XCTAssertNil(w.call(ClaudeTools.getTasks, on: task).rows.first?["description_cut"])
        XCTAssertNil(w.update(try w.insert("Short", notes: "Few words"), ["priority": 1]).rows.first?["description_cut"])
    }

    func testAChangeToACompletedTaskSaysThatItStaysSo() throws {
        let w = ClaudeToolsWorld(), done = try w.insert("Done", doneAt: w.day(-1))
        XCTAssertEqual(w.update(done, ["due": "tomorrow"]).rows.first?["note"], "It is completed and stays so: reopen_tasks opens it.")
        XCTAssertTrue(done.isCompleted)
        XCTAssertNil(w.update(done, ["due": "tomorrow"]).rows.first?["note"], "nothing changed, nothing to say")
    }

    /// One task named by two items of a call: what each field was before the call is in the first `previous` that has it, so both
    /// together put the task back, in either order.
    func testATaskTwiceInACallIsPutBackWhole() throws {
        let w = ClaudeToolsWorld(), task = try w.insert("Call Sam", ["phone"], due: w.day(0)), before = Held(task), id = JSONValue.string(task.id.uuidString)
        for backwards in [false, true] {
            let answer = w.call(ClaudeTools.updateTasks, ["tasks": [["id": id, "due": "tomorrow", "title": "Call Samuel"], ["id": id, "due": "friday", "add_labels": ["urgent"]]]])
            XCTAssertEqual(answer.rows.map { $0["previous"] }, [["title": "Call Sam", "due": "2026-11-04"], ["labels": ["phone"]]])
            let back = answer.rows.compactMap { row in row["previous"]?.objectValue.map { JSONValue.object($0.merging(["id": id]) { $1 }) } }
            w.call(ClaudeTools.updateTasks, ["tasks": .array(backwards ? back.reversed() : back)])
            XCTAssertEqual(Held(task), before)
        }
    }

    /// The whole of it given back: `previous` in the next call puts a task back as it was, whatever was changed.
    func testPreviousPutsATaskBack() throws {
        let w = ClaudeToolsWorld()
        let board = try Flipboard.createSwitchboard(name: "Before Bed", in: w.context)
        func fresh() throws -> TaskItem {
            let task = try w.insert("Plan the trip", ["home", "away"], due: w.day(1, hour: 15), timed: true, group: "Travel", priority: 2,
                                    repeats: RecurrenceRule.weekdays.timed(to: w.day(1, hour: 15), hasTime: true), notes: "Lisbon\n“Porto”")
            task.reminderOffsetMinutes = 10
            task.reminderDate = w.day(1, hour: 8)
            task.deadline = w.day(9)
            task.locationName = "Lisbon"
            try w.context.save()
            return task
        }
        let changes: [[String: JSONValue]] = [
            ["title": "Plan"], ["description": "none"], ["description": "Rome"], ["due": "none"], ["due": "2026-11-20"], ["due": "every month"], ["due": "no time"], ["due": "no repeat"],
            ["due": "monday 8am no repeat"], ["deadline": "none"], ["deadline": "2026-12-01"], ["priority": 4], ["labels": []], ["labels": ["x"]], ["add_labels": ["x"]],
            ["remove_labels": ["home"]], ["group": "Inbox"], ["group": "Other"], ["reminder_minutes_before": "none"], ["reminder_minutes_before": 0], ["reminder_at": "none"],
            ["reminder_at": "friday 8am"], ["location": "none"], ["location": "Porto"], ["switchboard": "Flipboard"], ["switchboard": "Before Bed"],
            ["title": "Plan", "due": "none", "priority": 1, "labels": [], "group": "none", "description": "none", "deadline": "none", "location": "none", "reminder_at": "none"],
        ]
        for change in changes {
            let task = try fresh(), before = Held(task)
            let answer = w.update(task, change)
            XCTAssertNotEqual(Held(task), before, "\(change): \(answer.text)")
            let previous = try XCTUnwrap(answer.rows.first?["previous"]?.objectValue, "\(change): \(answer.text)")
            let back = w.update(task, previous)
            XCTAssertFalse(back.isError, "\(change), back with \(previous): \(back.text)")
            XCTAssertEqual(Held(task), before, "\(change), back with \(previous)")
        }
        // The other way: from nothing to something.
        for change in [["due": "2026-11-20T10:00"], ["due": "every week"], ["due": "tomorrow"], ["deadline": "friday"], ["location": "Rome"], ["group": "Rome"], ["priority": 1],
                       ["description": "x"], ["reminder_at": "friday 8am"], ["labels": ["x"]], ["due": "tomorrow 9am", "reminder_minutes_before": 5]] as [[String: JSONValue]] {
            let task = try w.insert("Bare"), before = Held(task)
            let previous = try XCTUnwrap(w.update(task, change).rows.first?["previous"]?.objectValue)
            w.update(task, previous)
            XCTAssertEqual(Held(task), before, "\(change), back with \(previous)")
        }
        // A switch.
        for change in [["due": "every 3 days"], ["due": "every 2 days 8pm"], ["due": "8am"], ["due": "no time"], ["flips": 4], ["switchboard": "Flipboard"], ["switchboard": "none"]] as [[String: JSONValue]] {
            let task = try Flipboard.createSwitch(title: "Meds", rule: .daily, time: PickerTime(hour: 21, minute: 0), board: board, in: w.context, now: w.now), before = Held(task)
            let previous = try XCTUnwrap(w.update(task, change).rows.first?["previous"]?.objectValue, "\(change)")
            let back = w.update(task, previous)
            XCTAssertEqual(Held(task), before, "\(change), back with \(previous): \(back.text)")
        }
    }

    /// What a repeat goes back to is not lost on the way: the 31st of a task that February has at the 28th.
    func testPreviousKeepsTheDayARepeatGoesBackTo() throws {
        let w = ClaudeToolsWorld()
        w.now = try XCTUnwrap(w.calendar.date(from: DateComponents(year: 2027, month: 2, day: 20, hour: 10)))
        let last = w.day(8)
        XCTAssertEqual(ClaudeDates.day(last, calendar: w.calendar), "2027-02-28")
        for (rule, words) in [(RecurrenceRule(frequency: .monthly, anchorDay: 31), "every month on the 31st"), (RecurrenceRule(frequency: .yearly, anchorDay: 29), "every year on feb 29"),
                              (RecurrenceRule(frequency: .monthly, anchorDay: 28), "every month")] {
            let task = try w.insert("Pay", due: last, repeats: rule)
            // Moved, it is the same repeat, and only the date is told.
            let moved = w.update(task, ["due": "2027-03-05"])
            XCTAssertEqual(moved.rows.first?["previous"], ["due": "2027-02-28"])
            w.update(task, try XCTUnwrap(moved.rows.first?["previous"]?.objectValue))
            XCTAssertEqual(task.recurrence, rule.encoded)
            let cleared = w.update(task, ["due": "none"])
            XCTAssertEqual(cleared.rows.first?["previous"], ["due": .string("2027-02-28 " + words)])
            w.update(task, try XCTUnwrap(cleared.rows.first?["previous"]?.objectValue))
            TaskActions.toggleCompletion(task, in: w.context, now: w.now, calendar: w.calendar)
            let next = rule.rolledOver(from: last, hasTime: false, now: w.now, calendar: w.calendar).due
            XCTAssertEqual(task.dueDate.map(w.calendar.startOfDay), w.calendar.startOfDay(for: next), words)
        }
        // Weeks apart, on days of their own.
        let odd = RecurrenceRule(frequency: .weekly, interval: 2, weekdays: [3, 5]), task = try w.insert("Odd", due: last, repeats: odd)
        let previous = w.update(task, ["due": "none"]).rows.first?["previous"]
        XCTAssertEqual(previous, ["due": "2027-02-28 every 2 weeks on tue and thu"])
        w.update(task, try XCTUnwrap(previous?.objectValue))
        XCTAssertEqual(task.recurrence, odd.encoded)
        XCTAssertEqual(ClaudeDates.day(try XCTUnwrap(task.dueDate), calendar: w.calendar), "2027-02-28")
    }

    /// A call that changes nothing leaves the task's moment of change alone: newer, it would win over what another device wrote.
    func testNothingChangedIsNothingWritten() throws {
        let w = ClaudeToolsWorld()
        let task = try w.insert("Plan the trip", ["home"], due: w.day(1), group: "Travel", priority: 2, repeats: .weekly, notes: "Lisbon")
        let stamp = task.updatedAt
        for change in [["title": "Plan the trip"], ["due": "tomorrow"], ["due": "2026-11-05"], ["due": "every week"], ["due": "no time"], ["description": "Lisbon"], ["priority": 2],
                       ["labels": ["home"]], ["labels": ["@Home"]], ["add_labels": ["home"]], ["remove_labels": ["away"]], ["group": "travel"], ["deadline": "none"], ["location": "none"],
                       ["parent_id": "none"], ["switchboard": "none"], ["reminder_at": "none"], ["reminder_minutes_before": "none"], ["description": " ", "due": "tomorrow"]] as [[String: JSONValue]] {
            if change["description"] == " " { task.notes = ""; try w.context.save() }
            let answer = w.update(task, change)
            XCTAssertFalse(answer.isError, "\(change): \(answer.text)")
            XCTAssertEqual(answer.rows.first?["unchanged"], true, "\(change)")
            XCTAssertEqual(answer["updated"], 0)
            XCTAssertEqual(answer["unchanged"], 1)
            XCTAssertEqual(task.updatedAt, stamp, "\(change)")
        }
        XCTAssertEqual(w.writes, 0)
        XCTAssertTrue(w.logged.isEmpty)
        XCTAssertFalse(w.context.hasChanges)
    }

    func testABadFieldChangesNothingOfItsTask() throws {
        let w = ClaudeToolsWorld()
        let task = try w.insert("Buy milk", ["errand"], due: w.day(0), notes: "Oat"), before = Held(task)
        let other = try w.insert("Call Sam")
        let bad: [([String: JSONValue], String)] = [
            (["title": "X", "due": "whenever"], "can't be read as a date"), (["title": "X", "priority": 9], "priority is a number"), (["title": "X", "due": ""], "due is empty"),
            (["title": "X", "description": ""], "description is empty: \"none\" erases"), (["title": "X", "group": "Shared"], "Shared tasks"),
            (["title": "X", "reminder_minutes_before": 5], "the task has none"), (["due": "tomorrow 9am !10mb p1"], "due is a date and nothing else"),
            (["title": "X", "flips": 2], "flips is for a Flipboard switch"), (["title": "X", "parent_id": .string(task.id.uuidString)], "HITList can't put it under that task"),
            (["parent_id": .string(other.id.uuidString), "priority": 1], "give parent_id without priority"), (["labels": "@"], "A label needs a name"),
            (["title": "X", "notes": "y"], "here it is description"), ([:], "Nothing to change"), (["title": "X", "switchboard": "Evenings"], "No Switchboard is called “Evenings”."),
        ]
        for (fields, words) in bad {
            let answer = w.update(task, fields)
            XCTAssertTrue(answer.isError, "\(fields): \(answer.text)")
            XCTAssertTrue(answer.error().contains(words), "\(fields): \(answer.text)")
            XCTAssertEqual(Held(task), before, "\(fields)")
        }
        XCTAssertEqual(w.writes, 0)
        XCTAssertFalse(w.context.hasChanges)
        XCTAssertEqual(try w.groups(), [])
        // In the middle of a batch, the others are done.
        let id = JSONValue.string(task.id.uuidString), otherID = JSONValue.string(other.id.uuidString)
        let answer = w.call(ClaudeTools.updateTasks, ["tasks": [["id": otherID, "priority": 2], ["id": id, "title": "X", "due": "whenever"], ["id": .string(UUID().uuidString), "priority": 1], ["id": otherID, "due": "friday"]]])
        XCTAssertFalse(answer.isError)
        XCTAssertEqual(answer["updated"], 2)
        XCTAssertEqual(answer["failed"], 2)
        XCTAssertEqual(answer.rows[1]["id"], id)
        XCTAssertEqual(answer.rows[1]["item"], 2)
        XCTAssertEqual(Held(task), before)
        XCTAssertEqual(other.priority, 2)
        XCTAssertNotNil(other.dueDate)
        XCTAssertEqual(w.logged.map(\.fields["tasks"]), [other.id.uuidString], "named once, and only what was written to")
    }

    /// Words erased or replaced have no undo in HITList: they come back in the answer, whole, or they are not replaced.
    func testADescriptionIsErasedOnlyWhenItSaysSoAndComesBackWhole() throws {
        let w = ClaudeToolsWorld()
        let long = String(repeating: "Line \"one\"\n", count: 9_000)
        let task = try w.insert("Notes", notes: long)
        let answer = w.update(task, ["description": "none"])
        XCTAssertEqual(task.notes, "")
        XCTAssertEqual(answer.rows.first?["previous"]?["description"], .string(long), "99,000 characters")
        XCTAssertLessThanOrEqual(ClaudeAnswer.length(answer.text), ClaudeAnswer.limit)
        // Two such in one call don't fit in its answer: the second is left as it was, and says what to do.
        let one = try w.insert("One", notes: String(long.prefix(70_000))), two = try w.insert("Two", notes: String(long.prefix(70_000)))
        let both = w.call(ClaudeTools.updateTasks, ["tasks": [["id": .string(one.id.uuidString), "description": "x"], ["id": .string(two.id.uuidString), "title": "Second", "description": "x"]]])
        XCTAssertEqual(one.notes, "x")
        XCTAssertEqual(two.notes.count, 70_000)
        XCTAssertEqual(two.title, "Two")
        XCTAssertTrue(both.error(1).contains("in a call of its own"), both.error(1))
        XCTAssertLessThanOrEqual(ClaudeAnswer.length(both.text), ClaudeAnswer.limit)
        XCTAssertFalse(w.update(two, ["description": "x"]).isError)
        // One that no answer can hold.
        let huge = try w.insert("Huge", notes: String(repeating: "\n", count: 100_000))
        XCTAssertTrue(w.update(huge, ["description": "x"]).error().contains("The user can change it in HITList"))
        XCTAssertEqual(huge.notes.count, 100_000)
    }

    /// Fifty tasks of the longest titles, each replaced: the answer keeps to its limit and gives every one of them back.
    func testFiftyLongTitlesReplacedComeBackUnderTheLimit() throws {
        let w = ClaudeToolsWorld(), long = String(repeating: "\"é", count: 250)
        let tasks = try (0..<50).map { _ in try w.insert(long, [String(repeating: "l", count: 200)], notes: long) }
        let answer = w.call(ClaudeTools.updateTasks, ["tasks": .array(tasks.map { ["id": .string($0.id.uuidString), "title": .string(String(long.reversed())), "location": .string(long), "labels": []] })])
        XCTAssertEqual(answer["updated"], 50, answer.text)
        XCTAssertLessThanOrEqual(ClaudeAnswer.length(answer.text), ClaudeAnswer.limit)
        XCTAssertEqual(answer.rows.map { $0["previous"]?["title"]?.stringValue }, Array(repeating: long, count: 50))
        XCTAssertNotNil(answer.rows.first?["id"])
    }

    /// Made-up changes to made-up tasks (six hundred in a whole run): what is not named is as it was, one that fails changes nothing, and what
    /// `previous` says puts back everything that was.
    func testRandomChangesTouchOnlyWhatIsNamed() throws {
        let w = ClaudeToolsWorld()
        var random = TaskActions.SeedRandom(seed: 2_220)
        func one<T>(_ choices: [T]) -> T { choices[random.next(choices.count)] }
        let board = try Flipboard.createSwitchboard(name: "Before Bed", in: w.context)
        let parent = try w.insert("Parent", group: "Travel")
        let dues: [JSONValue] = ["tomorrow", "2026-11-20", "2026-11-20T09:30", "5pm", "none", "no time", "no repeat", "every monday", "every 2 weeks", "every month on the last day", "every day 7am",
                                 "friday no repeat", "saturday 8am no time", "every weekday starting 2026-11-16", "in 3 hours", "fri 6pm !30mb", "whenever", "tomorrow p1", "yesterday", ""]
        let values: [String: [JSONValue]] = [
            "title": ["Renamed", "Buy milk tomorrow p1", " "], "description": ["none", "Words", "Two\nlines", ""], "due": dues, "deadline": ["friday", "2026-12-01", "none", "friday 5pm"],
            "priority": [1, 2, 3, 4, 5], "labels": [[], ["a"], ["a", "b", "c d"], ["flipboard", "a"]], "add_labels": [["x"], ["a"], ["flipboard"]], "remove_labels": [["a"], ["b", "nothing"], ["flipboard"]],
            "group": ["Work", "Inbox", "none", "New one", "Shared"], "subtasks": [["One"], ["One", "Two"]], "reminder_minutes_before": [0, 15, "none"], "reminder_at": ["tomorrow 8am", "none", "yesterday 8am"],
            "location": ["Lisbon", "none"], "switchboard": ["Before Bed", "Flipboard", "none", "Nowhere"], "flips": [1, 4], "parent_id": ["none", .string(parent.id.uuidString)],
        ]
        var failed = 0, unchanged = 0, putBack = 0
        for round in 0..<TestDepth.of(150, whole: 600) {
            let timed = random.next(2) == 0, dated = timed || random.next(2) == 0
            let due = dated ? w.day(random.next(20) - 5, hour: timed ? 6 + random.next(12) : nil) : nil
            let rule: RecurrenceRule? = dated && random.next(2) == 0 ? one([.daily, .weekly, .weekdays, RecurrenceRule(frequency: .monthly, place: .lastDay), RecurrenceRule(frequency: .daily, interval: 3)]) : nil
            let task = try w.insert("Task \(round)", one([[], ["a"], ["a", "b"]]), due: due, timed: timed, group: one([nil, "Work", "Travel"]), priority: 1 + random.next(4), repeats: rule?.timed(to: due, hasTime: timed),
                                    notes: one(["", "Words", "“Quoted”\nand more"]))
            if timed, random.next(2) == 0 { task.reminderOffsetMinutes = one([0, 10]) }
            if random.next(3) == 0 { task.reminderDate = w.day(1, hour: 7) }
            if random.next(3) == 0 { task.deadline = w.day(6) }
            if random.next(3) == 0 { task.locationName = "Porto" }
            if random.next(4) == 0 { try w.insert("Line", under: task) }
            if random.next(4) == 0 {
                try Flipboard.add(task, in: w.context, now: w.now)
                if random.next(2) == 0 { Flipboard.move(task, to: board, in: w.context, now: w.now) }
            }
            try w.context.save()
            var fields: [String: JSONValue] = [:]
            for _ in 0...random.next(4) {
                let name = one(values.keys.sorted())
                fields[name] = one(values[name]!)
            }
            let before = Held(task), stamp = task.updatedAt, lines = task.orderedSubtasks.map(\.title)
            let answer = w.update(task, fields), after = Held(task)
            let what = "round \(round), \(before), \(JSONValue.object(fields).prettyString()): \(answer.text)"
            guard !answer.isError else {
                failed += 1
                XCTAssertEqual(after, before, what)
                XCTAssertEqual(task.updatedAt, stamp, what)
                XCTAssertFalse(w.context.hasChanges, what)
                continue
            }
            let becomesASubtask = after.parent != nil, isPutOnOrOff = before.isSwitch != after.isSwitch
            func same<T: Equatable>(_ value: KeyPath<Held, T>, unless names: String...) {
                guard names.allSatisfy({ fields[$0] == nil }), !becomesASubtask else { return }
                XCTAssertEqual(after[keyPath: value], before[keyPath: value], "\(names): \(what)")
            }
            same(\.title, unless: "title")
            same(\.notes, unless: "description")
            if !isPutOnOrOff, before.board == after.board {
                same(\.due, unless: "due", "flips")
                same(\.hasTime, unless: "due")
                same(\.repeats, unless: "due")
            }
            same(\.deadline, unless: "deadline")
            same(\.priority, unless: "priority")
            same(\.labels, unless: "labels", "add_labels", "remove_labels", "switchboard")
            same(\.group, unless: "group")
            same(\.minutes, unless: "reminder_minutes_before", "due")
            same(\.moment, unless: "reminder_at", "due")
            same(\.place, unless: "location")
            same(\.isSwitch, unless: "switchboard", "labels", "add_labels", "remove_labels")
            same(\.board, unless: "switchboard", "labels", "remove_labels")
            same(\.flips, unless: "flips")
            same(\.subtasks, unless: "subtasks")
            XCTAssertEqual(Array(task.orderedSubtasks.map(\.title).prefix(lines.count)), lines, what)
            if before == after {
                unchanged += 1
                XCTAssertEqual(task.updatedAt, stamp, what)
                XCTAssertEqual(answer.rows.first?["unchanged"], true, what)
                continue
            }
            // A task put under another stays there, and lines that were added are its own to delete.
            guard !becomesASubtask, var previous = answer.rows.first?["previous"]?.objectValue else { continue }
            previous["id"] = nil
            let back = w.update(task, previous)
            XCTAssertFalse(back.isError, "\(what), back with \(previous): \(back.text)")
            var restored = Held(task)
            restored.subtasks = before.subtasks
            // A switch's day is not given back: the app's own rule for a new interval has moved it, and moves it again.
            if before.isSwitch, after.isSwitch { restored.due = before.due }
            XCTAssertEqual(restored, before, "\(what), back with \(JSONValue.object(previous).prettyString()): \(back.text)")
            putBack += 1
        }
        XCTAssertGreaterThan(failed, TestDepth.of(15, whole: 60))
        XCTAssertGreaterThan(unchanged, TestDepth.of(2, whole: 10))
        XCTAssertGreaterThan(putBack, TestDepth.of(40, whole: 250))
    }

    // MARK: Labels and Groups

    func testLabelsAreReplacedAddedAndTakenOff() throws {
        let w = ClaudeToolsWorld()
        w.context.insert(TaskLabel(name: "Not urgent"))
        let task = try w.insert("Buy milk", ["errand", "home"])
        func labels() -> Set<String> { Set(task.labelList.map(\.name)) }
        w.update(task, ["add_labels": ["@shop", "not urgent"]])
        XCTAssertEqual(labels(), ["errand", "home", "shop", "Not urgent"], "as the person's own label spells it")
        w.update(task, ["remove_labels": ["ERRAND", "@notUrgent"], "add_labels": ["now"]])
        XCTAssertEqual(labels(), ["home", "shop", "now"])
        w.update(task, ["labels": ["x"], "add_labels": ["y"]])
        XCTAssertEqual(labels(), ["x", "y"])
        for none in [[], ["none"], "none"] as [JSONValue] {
            w.update(task, ["labels": "x, y"])
            XCTAssertEqual(labels(), ["x", "y"], "several in one string")
            w.update(task, ["labels": none])
            XCTAssertEqual(labels(), [], "\(none)")
        }
        let id = try XCTUnwrap(w.handler.labels().first { $0.name == "home" }).id
        w.update(task, ["add_labels": [.string(id.uuidString)]])
        XCTAssertEqual(labels(), ["home"], "by its id too")
    }

    /// In "Only tasks with @claude" a task stays in Claude's sight whatever list of labels it is given, and one given @private leaves it.
    func testTheLabelThatSharesATaskStays() throws {
        let w = ClaudeToolsWorld(.onlyShared), task = try w.insert("Draft", ["Claude", "work"])
        XCTAssertNil(w.update(task, ["labels": ["home"]]).rows.first?["note"])
        XCTAssertEqual(Set(task.labelList.map(\.name)), ["Claude", "home"])
        let kept = w.update(task, ["remove_labels": ["claude"]])
        XCTAssertEqual(kept.rows.first?["unchanged"], true)
        XCTAssertEqual(kept.rows.first?["note"], "It keeps the label @Claude: that is what lets you see it.")
        let hidden = w.update(task, ["add_labels": ["private"]])
        XCTAssertEqual(hidden.rows.first?["note"], "It has the label @private, so you do not see it from now on.")
        XCTAssertTrue(w.update(task, ["priority": 1]).isError, "no task with that id")
        XCTAssertEqual(task.priority, 4)
    }

    func testATaskMovesToAGroupWithItsSubtasks() throws {
        let w = ClaudeToolsWorld(), trip = try w.insert("Plan the trip"), flights = try w.insert("Book flights", under: trip)
        let empty = Project(name: "Two words")
        w.context.insert(empty)
        try w.context.save()
        XCTAssertNil(w.update(trip, ["group": "#\"two words\""])["not_seen_before"])
        XCTAssertEqual(trip.project?.id, empty.id)
        XCTAssertEqual(flights.project?.id, empty.id)
        XCTAssertEqual(w.update(trip, ["group": "Holidays"])["not_seen_before"], ["#Holidays"])
        w.update(trip, ["group": .string(empty.id.uuidString)])
        XCTAssertEqual(trip.project?.id, empty.id)
        w.update(trip, ["group": "inbox"])
        XCTAssertNil(trip.project)
        XCTAssertNil(flights.project)
        XCTAssertEqual(try w.groups(), ["Two words", "Holidays"])
    }

    // MARK: Sub-tasks

    func testATaskBecomesASubtaskAndSaysWhatWent() throws {
        let w = ClaudeToolsWorld(), trip = try w.insert("Plan the trip", group: "Travel")
        try w.insert("Book flights", under: trip)
        let hotel = try w.insert("Book the hotel", ["home"], due: w.day(1, hour: 9), timed: true, priority: 1, repeats: .daily, notes: "Near the river")
        let answer = w.update(hotel, ["parent_id": .string(trip.id.uuidString), "title": "Book a hotel"])
        XCTAssertFalse(answer.isError, answer.text)
        XCTAssertEqual(trip.orderedSubtasks.map(\.title), ["Book flights", "Book a hotel"])
        XCTAssertEqual(hotel.notes, "Near the river")
        XCTAssertNil(hotel.dueDate)
        // What can be put back, and what is lost: update_tasks would take none of that for a sub-task.
        XCTAssertEqual(answer.rows.first?["previous"], ["title": "Book the hotel"])
        XCTAssertEqual(answer.rows.first?["gone"], ["due": .string(ClaudeDates.moment(w.day(1, hour: 9), calendar: w.calendar) + " every day"), "priority": 1, "labels": ["home"]])
        XCTAssertEqual(answer.rows.first?["note"], "HITList can't make it a task of its own again.")
        XCTAssertTrue(w.update(hotel, ["parent_id": "none"]).error().contains("HITList can't turn a sub-task into a task of its own"))
        XCTAssertTrue(w.update(hotel, ["due": "tomorrow", "priority": 1]).error().contains("due, priority are its task's"))
        XCTAssertFalse(w.update(hotel, ["title": "Hotel", "description": "By the sea"]).isError)
        // To another task, and back with what the answer says.
        let other = try w.insert("Summer")
        let moved = w.update(hotel, ["parent_id": .string(other.id.uuidString)])
        XCTAssertEqual(hotel.parent?.id, other.id)
        XCTAssertEqual(moved.rows.first?["previous"], ["parent_id": .string(trip.id.uuidString)])
        XCTAssertNil(moved.rows.first?["gone"])
        w.update(hotel, try XCTUnwrap(moved.rows.first?["previous"]?.objectValue))
        XCTAssertEqual(hotel.parent?.id, trip.id)
        for refused in [w.update(trip, ["parent_id": .string(other.id.uuidString)]), w.update(trip, ["parent_id": .string(trip.id.uuidString)])] {
            XCTAssertTrue(refused.error().contains("only a task without sub-tasks goes under another"), refused.text)
        }
        XCTAssertTrue(w.update(other, ["parent_id": .string(hotel.id.uuidString)]).error().contains("sub-tasks go one level deep"))
    }

    func testSubtasksAreAddedAfterThoseThereAre() throws {
        let w = ClaudeToolsWorld(), trip = try w.insert("Plan the trip"), flights = try w.insert("Book flights", under: trip)
        let answer = w.update(trip, ["subtasks": ["Pack", "Lock up"]])
        XCTAssertEqual(trip.orderedSubtasks.map(\.title), ["Book flights", "Pack", "Lock up"])
        XCTAssertEqual(trip.orderedSubtasks.first?.id, flights.id)
        XCTAssertEqual(answer.rows.first?["subtasks"], "0 of 3 done")
        XCTAssertEqual(answer.rows.first?["added_subtasks"], .array(trip.orderedSubtasks.dropFirst().map { ["title": .string($0.title), "id": .string($0.id.uuidString)] }), "the new ones, with the ids they are ticked by")
        XCTAssertNil(w.update(trip, ["priority": 2]).rows.first?["added_subtasks"])
        XCTAssertNil(answer.rows.first?["previous"], "nothing was replaced")
        XCTAssertNil(answer.rows.first?["unchanged"])
        TaskActions.toggleCompletion(trip, in: w.context, now: w.now)
        XCTAssertTrue(w.update(trip, ["subtasks": ["Late"]]).error().contains("It is completed"))
    }

    // MARK: Switches

    /// Moved to tomorrow, a red switch would be green with nothing done (brief 196's rule for every row in the app).
    func testASwitchTakesItsRepeatAndItsTimeButNoDay() throws {
        let w = ClaudeToolsWorld(), board = try Flipboard.createSwitchboard(name: "Before Bed", in: w.context)
        let meds = try Flipboard.createSwitch(title: "Take meds", rule: .daily, board: board, in: w.context, now: w.now), due = meds.dueDate
        for words in ["tomorrow", "2026-11-09", "friday 9pm", "every day starting friday"] {
            XCTAssertTrue(w.update(meds, ["due": .string(words)]).error().contains("takes no day for it"), words)
        }
        for words in ["none", "no repeat"] { XCTAssertTrue(w.update(meds, ["due": .string(words)]).error().contains("keeps its repeat"), words) }
        XCTAssertEqual(meds.dueDate, due)
        w.update(meds, ["due": "9pm"])
        XCTAssertEqual(Flipboard.time(of: meds), PickerTime(hour: 21, minute: 0))
        XCTAssertEqual(meds.recurrenceRule, .daily)
        w.update(meds, ["due": "every 3 days", "flips": 2, "priority": 2])
        XCTAssertEqual(meds.recurrenceRule?.typedWords, "every 3 days")
        XCTAssertEqual(Flipboard.time(of: meds), PickerTime(hour: 21, minute: 0), "its time stays")
        XCTAssertEqual(meds.flipTarget, 2)
        XCTAssertEqual(meds.priority, 2)
        XCTAssertEqual(Flipboard.side(of: meds, now: w.now), .red)
        w.update(meds, ["due": "every day 8pm !10 minutes before"])
        XCTAssertEqual(meds.reminderOffsetMinutes, 10)
        let labelled = w.update(meds, ["labels": ["health"]])
        XCTAssertTrue(Flipboard.isMember(meds), "a list of labels that leaves the Flipboard's out does not take it off")
        XCTAssertEqual(labelled.rows.first?["note"], "It keeps the label @flipboard, which makes it a switch: remove_labels takes that off.")
        w.update(meds, ["remove_labels": ["flipboard"]])
        XCTAssertFalse(Flipboard.isMember(meds))
        XCTAssertNil(meds.switchboard, "a board holds switches only")
        XCTAssertNotNil(meds.recurrenceRule)
    }

    func testATaskIsPutOnTheFlipboardAndTakenOff() throws {
        let w = ClaudeToolsWorld(), daily = try Flipboard.createSwitchboard(name: "Before Bed", in: w.context), other = try Flipboard.createSwitchboard(name: "Deep Clean", cadence: .weekly, in: w.context)
        let floss = try w.insert("Floss"), water = try w.insert("Water plants", due: w.day(2), repeats: RecurrenceRule(frequency: .daily, interval: 3))
        w.update(floss, ["switchboard": "Before Bed"])
        XCTAssertEqual(floss.recurrenceRule, .daily, "the board's cadence, for one without a repeat")
        XCTAssertEqual(floss.switchboard?.id, daily.id)
        w.update(water, ["switchboard": "Before Bed"])
        XCTAssertEqual(water.recurrenceRule?.typedWords, "every 3 days", "its own")
        w.update(floss, ["switchboard": .string(other.id.uuidString)])
        XCTAssertEqual(floss.switchboard?.id, other.id)
        w.update(floss, ["switchboard": "flipboard"])
        XCTAssertTrue(Flipboard.isMember(floss))
        XCTAssertNil(floss.switchboard)
        w.update(floss, ["switchboard": "none"])
        XCTAssertFalse(Flipboard.isMember(floss))
        w.update(floss, ["add_labels": ["flipboard"]])
        XCTAssertTrue(Flipboard.isMember(floss))
        for fields in [["remove_labels": ["flipboard"], "switchboard": "Flipboard", "flips": 4], ["labels": ["flipboard"], "switchboard": "none"]] as [[String: JSONValue]] {
            XCTAssertTrue(w.update(floss, fields).error().contains("say opposite things"), "\(fields)")
        }
        XCTAssertTrue(w.add(["title": "X", "labels": ["flipboard"], "switchboard": "none"]).error().contains("say opposite things"))
        XCTAssertEqual(floss.flipTarget, 1)
        XCTAssertTrue(w.update(floss, ["parent_id": .string(water.id.uuidString)]).error().contains("switchboard \"none\" takes it off"))
        let done = try w.insert("Done", doneAt: w.now)
        XCTAssertTrue(w.update(done, ["switchboard": "Flipboard"]).error().contains("reopen_tasks opens it again first"))
        XCTAssertTrue(done.isCompleted)
        // One that has the label and no repeat is no switch, and an edit of something else doesn't make it one.
        let loose = try w.insert("Loose", ["flipboard"])
        w.update(loose, ["priority": 1])
        XCTAssertFalse(Flipboard.isMember(loose))
        XCTAssertEqual(loose.labelList.map(\.name), ["flipboard"])
    }

    // MARK: Reminders

    func testRemindersAreHonestAboutTheTime() throws {
        let w = ClaudeToolsWorld(), task = try w.insert("Call Sam", due: w.day(1))
        XCTAssertTrue(w.update(task, ["reminder_minutes_before": 10]).isError)
        w.update(task, ["due": "9am", "reminder_minutes_before": 10])
        XCTAssertEqual(task.reminderOffsetMinutes, 10)
        w.update(task, ["due": "no time"])
        XCTAssertNil(task.reminderOffsetMinutes, "nothing to count from")
        w.update(task, ["due": "friday 6pm !30mb"])
        XCTAssertEqual(task.reminderOffsetMinutes, 30)
        w.update(task, ["due": "saturday", "reminder_minutes_before": 0])
        XCTAssertEqual(task.reminderOffsetMinutes, 0, "at the time itself")
        XCTAssertEqual(task.dueDate, w.day(3, hour: 18))
        w.update(task, ["reminder_at": "2026-11-05T08:00"])
        XCTAssertEqual(task.reminderDate, w.day(1, hour: 8))
        w.update(task, ["reminder_at": "in 2 hours"])
        XCTAssertEqual(task.reminderDate, w.day(0, hour: 12))
        XCTAssertTrue(w.update(task, ["reminder_at": "2026-11-04T09:00"]).error().contains("has gone by"))
        XCTAssertTrue(w.update(task, ["reminder_at": "every day 9am"]).error().contains("one moment"))
        w.update(task, ["reminder_at": "none", "reminder_minutes_before": "none"])
        XCTAssertNil(task.reminderDate)
        XCTAssertNil(task.reminderOffsetMinutes)
    }

    // MARK: Another time zone

    /// An ISO time without an offset is the clock where the person is; with one it is that moment there.
    func testISOTimesWhereThePersonIs() throws {
        for zone in ["Asia/Tokyo", "America/Los_Angeles", "UTC", "Asia/Kathmandu"] {
            let w = ClaudeToolsWorld()
            w.calendar = Calendar(identifier: .gregorian)
            w.calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
            w.now = try XCTUnwrap(w.calendar.date(from: DateComponents(year: 2026, month: 11, day: 4, hour: 10)))
            let answer = w.add(["title": "Here", "due": "2026-11-05T15:00"], ["title": "There", "due": "2026-11-05T15:00Z"], ["title": "Berlin", "due": "2026-11-05T15:00:00+01:00"])
            XCTAssertEqual(try w.task("Here").dueDate, w.day(1, hour: 15), zone)
            let there = Date(timeIntervalSince1970: 1_793_890_800)
            XCTAssertEqual(ClaudeDates.moment(there, calendar: ClaudeToolsWorldUTC.calendar), "2026-11-05T15:00+00:00")
            XCTAssertEqual(try w.task("There").dueDate, there, zone)
            XCTAssertEqual(try w.task("Berlin").dueDate, there.addingTimeInterval(-3600), zone)
            XCTAssertEqual(answer.rows[0]["due"], moment(w, w.day(1, hour: 15)))
            let task = try w.task("Here")
            w.update(task, ["due": "2026-11-06T23:30"])
            XCTAssertEqual(task.dueDate, w.day(2, hour: 23, minute: 30), zone)
        }
    }

    private enum ClaudeToolsWorldUTC {
        static var calendar: Calendar {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "UTC")!
            return calendar
        }
    }
}
