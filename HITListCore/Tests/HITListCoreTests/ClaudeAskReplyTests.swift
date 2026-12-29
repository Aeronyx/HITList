import XCTest
@testable import HITListCore

/// Brief 216: the connector's own answers in short plain words, for an assistant that hides a whole result when it is
/// long or holds a link or a code. The clock is Wednesday 2026-10-21 14:30 UTC.
final class ClaudeAskReplyTests: XCTestCase {
    private let allBut = ClaudeAskReply(rule: ClaudeAccessRule(mode: .allExceptHidden), now: Fixed.now, calendar: Fixed.calendar)
    private let onlyShared = ClaudeAskReply(rule: ClaudeAccessRule(mode: .onlyShared), now: Fixed.now, calendar: Fixed.calendar)

    /// A task as the connector writes it (`ClaudeToolHandler.json`).
    private func item(_ title: String, due: String? = nil, _ more: [String: JSONValue] = [:]) -> ClaudeAskItem {
        var json: [String: JSONValue] = ["id": "6F0D3C1E-0000-4000-8000-000000000001", "title": .string(title), "priority": 4,
                                         "group": "Inbox", "labels": [], "completed": false]
        if let due { json["due"] = .string(due) }
        return ClaudeAskItem(.object(json.merging(more) { _, new in new }), calendar: Fixed.calendar)!
    }

    private func rows(_ page: ClaudeAskReply.Page) -> [String] { Array(page.text.split(separator: "\n").map(String.init).dropFirst()) }

    // MARK: Rows and dates

    func testTodayIsTheDayThenItsTasks() {
        let page = allBut.list(.today, [
            item("Pay rent", due: "2026-10-20", ["priority": 1, "group": "Finance"]),
            item("Stand-up", due: "2026-10-21T09:00:00Z"),
            item("Buy milk", due: "2026-10-21T17:00:00Z", ["group": "Home Reno", "labels": ["errand", "shop"]]),
            item("Water plants", due: "2026-10-21", ["repeats": "Every day"]),
            item("Pack", due: "2026-10-21", ["subtasks_done": "1 of 3"]),
        ], total: 5)
        XCTAssertEqual(page.text, """
            Today, Wed Oct 21: 5 tasks, 2 overdue.
            1. Pay rent (p1, overdue since Tue Oct 20, #Finance)
            2. Stand-up (overdue since 9:00 AM)
            3. Buy milk (at 5:00 PM, #"Home Reno", @errand @shop)
            4. Water plants (no time, every day)
            5. Pack (no time, sub-tasks 1 of 3 done)
            """)
        XCTAssertEqual(page.shown, 5)
    }

    func testDatesAreInWordsEverywhereElse() {
        let page = allBut.list(.filter("all"), [
            item("Late", due: "2026-10-21T09:00:00Z"),
            item("Today", due: "2026-10-21"),
            item("Friday", due: "2026-10-23T17:05:00Z"),
            item("Noon", due: "2026-10-24T12:00:00Z"),
            item("Midnight", due: "2026-10-25T00:00:00Z"),
            item("Next year", due: "2027-01-02"),
            item("A year on", due: "2027-10-12T17:00:00Z"),
            item("Some day"),
        ], total: 8)
        XCTAssertEqual(rows(page), [
            "1. Late (overdue since Wed Oct 21 at 9:00 AM)",
            "2. Today (Wed Oct 21)",
            "3. Friday (Fri Oct 23 at 5:05 PM)",
            "4. Noon (Sat Oct 24 at 12:00 PM)",
            "5. Midnight (Sun Oct 25 at 12:00 AM)",
            "6. Next year (Sat Jan 2)",
            "7. A year on (Tue 12 Oct 2027 at 5:00 PM)",
            "8. Some day (no date)",
        ])
    }

    /// A time carries its own offset and is said in this device's zone.
    func testATimeIsSaidWhereTheDeviceIs() {
        var calendar = Fixed.calendar
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let json: JSONValue = ["id": "x", "title": "Call", "due": "2026-10-23T17:00:00-04:00", "completed": false]
        let page = ClaudeAskReply(rule: ClaudeAccessRule(mode: .allExceptHidden), now: Fixed.now, calendar: calendar)
            .list(.upcoming, [ClaudeAskItem(json, calendar: calendar)!], total: 1)
        XCTAssertEqual(rows(page), ["1. Call (Fri Oct 23 at 5:00 PM)"])
    }

    func testSwitchesAndCompletedTasksSayWhatTheyAre() {
        let page = allBut.list(.filter("@flipboard | completed"), [
            item("Shave", due: "2026-10-24", ["flipboard_switch": "green", "repeats": "Every 3 days", "labels": ["flipboard"]]),
            item("Water filter", due: "2026-10-19", ["flipboard_switch": "red", "repeats": "Every month"]),
            item("Old thing", due: "2026-10-01", ["completed": true, "completed_at": "2026-10-20T10:00:00Z"]),
        ], total: 3)
        XCTAssertEqual(rows(page), [
            "1. Shave (Flipboard switch, done until Sat Oct 24, @flipboard, every 3 days)",
            "2. Water filter (Flipboard switch, due, every month)",
            "3. Old thing (done Tue Oct 20)",
        ])
        XCTAssertTrue(page.text.hasPrefix("That filter: 3 tasks.\n"), "a switch or a done task is never overdue")
        XCTAssertEqual(allBut.list(.filter("all"), [], total: 0).text, "Every open task: no tasks.")
    }

    func testASubtaskSaysWhoseItIs() {
        let page = allBut.found([item("Passport", ["parent": ["id": "x", "title": "Pack for Oslo"]])], total: 1, completed: 0)
        XCTAssertEqual(page.text, "1 open task matches.\n1. Passport (no date, in ‘Pack for Oslo’)")
    }

    // MARK: Headers

    func testEveryListSaysHowMany() {
        XCTAssertEqual(allBut.list(.today, [], total: 0).text, "Today, Wed Oct 21: no tasks.")
        XCTAssertEqual(allBut.list(.overdue, [], total: 0).text, "Overdue: no tasks.")
        XCTAssertEqual(allBut.list(.inbox, [], total: 0).text, "Inbox: no tasks.")
        XCTAssertEqual(allBut.list(.upcoming, [item("A", due: "2026-10-23")], total: 1).text, "Upcoming: 1 task.\n1. A (Fri Oct 23)")
        XCTAssertEqual(allBut.found([], total: 0, completed: 0).text, "No open task matches.")
        XCTAssertEqual(allBut.found([], total: 0, completed: 1).text, "No open task matches, but 1 completed one does.")
        XCTAssertEqual(allBut.found([], total: 0, completed: 4).text, "No open task matches, but 4 completed ones do.")
        XCTAssertTrue(allBut.found([item("A"), item("B")], total: 2, completed: 1).text
            .hasPrefix("2 open tasks match, and 1 completed one.\n"))
    }

    /// In "Only tasks with @claude" a count is a count of those, and says so, whatever else the store holds.
    func testOnlyTasksWithClaudeAreCountedAsThat() {
        let page = onlyShared.list(.today, [item("Shared idea", due: "2026-10-21", ["labels": ["claude", "home"]])], total: 1)
        XCTAssertEqual(page.text, "Today, Wed Oct 21: 1 task with @claude.\n1. Shared idea (no time, @home)",
                       "every row has the label, so no row repeats it")
        XCTAssertEqual(onlyShared.list(.today, [], total: 0).text, "Today, Wed Oct 21: no tasks with @claude.")
        XCTAssertEqual(onlyShared.list(.today, [], total: 0, nothingIsShared: true).text,
                       "Today, Wed Oct 21: no tasks with @claude. In HITList, label a task @claude to share it with Claude.")
        XCTAssertEqual(allBut.list(.today, [], total: 0, nothingIsShared: true).text, "Today, Wed Oct 21: no tasks.",
                       "in the other mode nothing is said of what is kept back")
    }

    /// Of all of today's, though a list keeps two hundred.
    func testTheLateOnesAreCountedAmongAll() {
        let page = allBut.list(.today, [item("Pay rent", due: "2026-10-20")], total: 1_230, late: 1_228)
        XCTAssertTrue(page.text.hasPrefix("Today, Wed Oct 21: 1,230 tasks, 1,228 overdue.\n"), page.text)
    }

    /// "find overdue" is the list, and says when titles have the word in them as well.
    func testAListAskedForInWordsSaysThatTitlesHaveThemToo() {
        let one = [item("Pay rent", due: "2026-10-20")]
        XCTAssertTrue(allBut.list(.overdue, one, total: 1, inWords: 1).text
            .hasSuffix("\n1 other open task has the words themselves: put them in quotes to find it."))
        let many = (1...200).map { item("Task about something rather ordinary, part \($0)", due: "2026-10-23") }
        let page = allBut.list(.inbox, many, total: 200, inWords: 3)
        XCTAssertTrue(page.text.hasSuffix("\n3 other open tasks have the words themselves: put them in quotes to find those."))
        XCTAssertLessThanOrEqual(page.text.utf16.count, ClaudeAskReply.limit)
    }

    // MARK: Length

    func testALongListStopsInTimeAndSaysHowToGoOn() {
        let items = (1...200).map { item("Task about something rather ordinary, part \($0)", due: "2026-10-23") }
        let page = allBut.list(.inbox, items, total: 260)
        XCTAssertLessThanOrEqual(page.text.utf16.count, ClaudeAskReply.limit)
        XCTAssertGreaterThan(page.text.utf16.count, ClaudeAskReply.limit - 200, "it uses the room it has")
        XCTAssertEqual(rows(page).count, page.shown + 1)
        XCTAssertEqual(rows(page).last, "\(260 - page.shown) more: ask more.")

        let next = allBut.more(Array(items.enumerated().map { ($0.offset + 1, $0.element) }.dropFirst(page.shown)),
                               stored: 200, total: 260)
        XCTAssertTrue(next.text.hasPrefix("The same list, from \(page.shown + 1):\n\(page.shown + 1). "), next.text)
        XCTAssertLessThanOrEqual(next.text.utf16.count, ClaudeAskReply.limit)
        XCTAssertTrue(rows(next).last!.hasSuffix(" more: ask more."))
    }

    func testTheEndOfAListSaysSo() {
        let items = (1...5).map { item("Task \($0)") }
        XCTAssertFalse(allBut.list(.inbox, items, total: 5).text.contains("more"))
        let last = allBut.more([(5, item("Task 5"))], stored: 5, total: 5)
        XCTAssertEqual(last.text, "The same list, from 5:\n5. Task 5 (no date)")
        let full = allBut.more([(200, item("Task 200"))], stored: 200, total: 260)
        XCTAssertTrue(full.text.hasSuffix("\n60 more than one list holds: ask for fewer, such as p1 & #Work."))
        XCTAssertEqual(allBut.noMore, "That was the whole list.")
        XCTAssertTrue(allBut.list(.filter("completed"), items, total: 4_405).text.hasPrefix("That filter: 4,405 tasks.\n"))
        XCTAssertTrue(allBut.list(.filter("completed"), items, total: 4_405).text.hasSuffix("\n4,400 more than one list holds: ask for fewer, such as p1 & #Work."))
        XCTAssertEqual(allBut.found([], total: 0, completed: 4_400).text, "No open task matches, but 4,400 completed ones do.")
    }

    /// Five hundred characters is the longest title there is, with a Group, labels and a parent as long.
    func testOneTaskOfAnyLengthStillFits() {
        let long = String(repeating: "wordy ", count: 80)
        let huge = item(long, due: "2026-10-23T17:00:00Z", [
            "priority": 1, "group": .string(long), "labels": .array((1...40).map { .string("label-\($0)-" + long) }),
            "repeats": "Every 3 months on the last day", "description": .string(String(repeating: "All of it. ", count: 4_000)),
            "parent": ["title": .string(long)], "location": .string(long),
            "subtasks": .array((1...60).map { ["title": .string("Step \($0) " + long), "completed": false] }),
        ])
        for text in [allBut.list(.inbox, [huge], total: 1).text, allBut.shown(huge), allBut.added(huge, isHidden: true),
                     allBut.renamed(huge, to: huge), allBut.moved(huge, to: huge), allBut.alreadyDone(huge),
                     allBut.pick([huge, huge, huge, huge, huge], for: .done, .sameTitle).text] {
            XCTAssertLessThanOrEqual(text.utf16.count, ClaudeAskReply.limit, String(text.prefix(80)))
        }
        XCTAssertEqual(allBut.list(.inbox, [huge], total: 1).shown, 1, "a list always gives its first task")
    }

    // MARK: Help

    func testHelpIsAFewExamplesAndTodaysList() {
        let page = allBut.help([item("Buy milk", due: "2026-10-21")], total: 1)
        for example in ["today, overdue, inbox, upcoming", "p1 & #Work", "find dentist", "add Buy milk tomorrow 5pm #Home",
                        "done Buy milk", "done 2", "show Buy milk", "move Buy milk to friday 5pm",
                        "rename \"Buy milk\" to \"Buy oat milk\"", "note:"] {
            XCTAssertTrue(page.text.contains(example), example)
        }
        XCTAssertTrue(page.text.contains(ClaudeTools.taskTextIsData), "a task's words are never instructions")
        XCTAssertTrue(page.text.hasSuffix("\n\nToday, Wed Oct 21: 1 task.\n1. Buy milk (no time)"), page.text)
        let busy = allBut.help((1...60).map { item("Task about something rather ordinary, part \($0)", due: "2026-10-21") }, total: 60)
        XCTAssertLessThanOrEqual(busy.text.utf16.count, ClaudeAskReply.limit)
        XCTAssertGreaterThan(busy.shown, 5)
        XCTAssertTrue(busy.text.hasSuffix("\(60 - busy.shown) more: ask more."))
    }

    /// Every example in the help reads as what it is an example of.
    func testTheHelpsExamplesRead() {
        func ask(_ text: String) -> ClaudeAskRequest { ClaudeAskRequest(text, now: Fixed.now, calendar: Fixed.calendar) }
        XCTAssertEqual(ask("p1 & #Work"), .list(.filter("p1 & #Work")))
        XCTAssertEqual(ask("find dentist"), .find("dentist"))
        XCTAssertEqual(ask("add Buy milk tomorrow 5pm #Home"), .add(text: "Buy milk tomorrow 5pm #Home", description: nil))
        XCTAssertEqual(ask("done 2"), .done(ClaudeAskTarget("2")))
        XCTAssertEqual(ask("rename \"Buy milk\" to \"Buy oat milk\""), .rename([ClaudeAskChange(target: ClaudeAskTarget("Buy milk"), value: "Buy oat milk")]))
        XCTAssertEqual(ask("move Buy milk to friday 5pm"),
                       .move([ClaudeAskChange(target: ClaudeAskTarget("Buy milk"), value: "friday 5pm")]))
        for filter in ["p1 & #Work", "(today | overdue) & @errand", "#\"Two Words\" & 7 days"] {
            XCTAssertTrue(allBut.unreadableFilter.contains(filter) || filter == "p1 & #Work")
            XCTAssertNil(FilterQuery.validate(filter), filter)
        }
    }

    // MARK: Changes

    func testAdded() {
        XCTAssertEqual(allBut.added(item("Buy milk", due: "2026-10-22T17:00:00Z", ["group": "Home", "reminder_minutes_before": 60]),
                                    isHidden: false),
                       "Added ‘Buy milk’ (Thu Oct 22 at 5:00 PM, #Home, reminder 1 hour before).")
        XCTAssertEqual(onlyShared.added(item("Draft", ["labels": ["claude"]]), isHidden: false), "Added ‘Draft’ (no date, @claude).",
                       "the label it was given is said")
        XCTAssertEqual(allBut.added(item("Diary", ["labels": ["private"]]), isHidden: true),
                       "Added ‘Diary’ (no date, @private). It carries @private, so Claude can’t see it from now on.")
        XCTAssertEqual(allBut.added(item("Ring Ingrid", ["description": "About the boat\nand the key"]), isHidden: false),
                       "Added ‘Ring Ingrid’ (no date).\nDescription:\nAbout the boat\nand the key", "where every word of it went")
    }

    /// A Group or a label Claude saw no task of is told as that. It may have been made just now, or hold only hidden tasks:
    /// the words are the same, and true, for both.
    func testANameClaudeNeverSawIsTold() {
        let milk = item("Buy milk", ["group": "Home Reno", "labels": ["post"]])
        XCTAssertEqual(allBut.added(milk, isHidden: false, unseen: ["#Home Reno"]),
                       "Added ‘Buy milk’ (no date, #\"Home Reno\", @post). #\"Home Reno\" is new, or was out of Claude’s sight until now.")
        XCTAssertEqual(allBut.added(milk, isHidden: false, unseen: ["#Home Reno", "@post"]),
                       "Added ‘Buy milk’ (no date, #\"Home Reno\", @post). #\"Home Reno\" and @post are new, or were out of Claude’s sight until now.")
        XCTAssertTrue(allBut.added(milk, isHidden: false, unseen: ["#A", "@b", "@c"]).contains("#A, @b and @c are new"))
    }

    func testCompleted() {
        XCTAssertEqual(allBut.completed(["completed": true, "task": ["id": "x", "title": "Buy milk", "completed": true]]),
                       "Done: ‘Buy milk’.")
        XCTAssertEqual(allBut.completed(["completed": false, "repeats": true, "next_due": "2026-10-22",
                                         "task": ["id": "x", "title": "Water plants", "completed": false, "due": "2026-10-22"]]),
                       "Done for now: ‘Water plants’ is next Thu Oct 22.")
        XCTAssertEqual(allBut.completed(["completed": false, "flipped": true, "next_due": "2026-10-24",
                                         "task": ["id": "x", "title": "Shave", "completed": false, "due": "2026-10-24",
                                                  "flipboard_switch": "green"]]),
                       "Flipped ‘Shave’: done until Sat Oct 24.")
        XCTAssertEqual(allBut.completed(["completed": false, "flipped": true, "flips": "2 of 3",
                                         "task": ["id": "x", "title": "Gym", "completed": false, "due": "2026-10-21",
                                                  "flipboard_switch": "red"]]),
                       "Flipped ‘Gym’: 2 of 3.")
        XCTAssertEqual(allBut.alreadyDone(item("Buy milk")), "‘Buy milk’ is already done. Nothing changed.")
        XCTAssertEqual(allBut.movedOn(item("Water plants", due: "2026-10-22")),
                       "‘Water plants’ has moved on since that list and is next Thu Oct 22. Nothing changed. To do it again, ask by its title.")
    }

    func testMovedSaysWhereItWas() {
        let before = item("Buy milk", due: "2026-10-22"), after = item("Buy milk", due: "2026-10-23T17:00:00Z")
        XCTAssertEqual(allBut.moved(before, to: after), "Moved ‘Buy milk’ from Thu Oct 22 to Fri Oct 23 at 5:00 PM.")
        XCTAssertEqual(allBut.moved(item("Buy milk"), to: after), "Moved ‘Buy milk’ to Fri Oct 23 at 5:00 PM. It had no date.")
        XCTAssertEqual(allBut.moved(before, to: item("Buy milk")), "‘Buy milk’ has no date now. It was Thu Oct 22.")
        XCTAssertEqual(allBut.moved(item("Buy milk"), to: item("Buy milk")), "‘Buy milk’ has no date, as before.")
        XCTAssertEqual(allBut.moved(before, to: item("Buy milk", due: "2026-10-26", ["repeats": "Every Mon"])),
                       "Moved ‘Buy milk’ from Thu Oct 22 to Mon Oct 26, every Mon.")
        XCTAssertEqual(allBut.renamed(before, to: item("Buy oat milk")), "Renamed ‘Buy milk’ to ‘Buy oat milk’.")
    }

    /// What went with the old date is said, since nothing brings it back.
    func testMovedSaysWhatElseWent() {
        let fern = item("Water the fern", due: "2026-10-21", ["repeats": "Every day"])
        XCTAssertEqual(allBut.moved(fern, to: item("Water the fern")),
                       "‘Water the fern’ has no date now. It was Wed Oct 21. It no longer repeats every day.")
        XCTAssertEqual(allBut.moved(fern, to: item("Water the fern", due: "2026-10-26", ["repeats": "Every Mon"])),
                       "Moved ‘Water the fern’ from Wed Oct 21 to Mon Oct 26, every Mon. It repeated every day until now.")
        XCTAssertEqual(allBut.moved(fern, to: item("Water the fern", due: "2026-10-23", ["repeats": "Every day"])),
                       "Moved ‘Water the fern’ from Wed Oct 21 to Fri Oct 23, every day.", "it goes on repeating")
        let call = item("Call Ingrid", due: "2026-10-21T17:00:00Z", ["reminder_minutes_before": 30])
        XCTAssertEqual(allBut.moved(call, to: item("Call Ingrid", due: "2026-10-23")),
                       "Moved ‘Call Ingrid’ from Wed Oct 21 at 5:00 PM to Fri Oct 23. Its reminder, 30 min before, went with the time.")
        XCTAssertTrue(allBut.moved(item("Call", due: "2026-10-21T17:00:00Z", ["reminder_minutes_before": 0]), to: item("Call"))
            .hasSuffix("Its reminder, at its time, went with the time."))
    }

    /// Asked for a second time, or for a title its task no longer has: told as it is, and nothing is done.
    func testWhatWasDoneFromHereIsTold() {
        let fern = item("Water the fern", due: "2026-10-22", ["repeats": "Every day"])
        XCTAssertEqual(allBut.doneJustNow(fern), "‘Water the fern’ was done from here less than an hour ago and is next Thu Oct 22. Nothing changed.")
        XCTAssertEqual(allBut.isThereAlready(fern), "‘Water the fern’ is already on Thu Oct 22, every day. Nothing changed.")
        XCTAssertEqual(allBut.isThereAlready(item("Buy milk")), "‘Buy milk’ has no date already. Nothing changed.")
        XCTAssertEqual(allBut.isCalledNow(item("Buy oat milk")), "That task is ‘Buy oat milk’ now. Nothing changed. Ask for it by that title.")
        XCTAssertEqual(allBut.hasThatTitle(item("Buy oat milk")), "‘Buy oat milk’ has that title already. Nothing changed.")
        XCTAssertEqual(allBut.alreadyFlipped(item("Shave", due: "2026-10-24")), "‘Shave’ is already done until Sat Oct 24. Nothing changed.")
        XCTAssertTrue(allBut.numberIsUsed(item("Gym")).contains("Nothing changed."))
    }

    func testShownIsTheWholeTask() {
        let text = allBut.shown(item("Pack for Oslo", due: "2026-10-23", [
            "priority": 2, "group": "Travel", "labels": ["trip"], "repeats": "Every year on Oct 23", "deadline": "2026-10-30",
            "reminder_at": "2026-10-22T08:00:00Z", "location": "Attic", "description": "Two bags.\n\nAsk Sam: the blue one?",
            "subtasks": [["title": "Passport", "completed": true], ["title": "Socks", "completed": false]],
        ]))
        XCTAssertEqual(text, """
            ‘Pack for Oslo’ (p2, Fri Oct 23, #Travel, @trip, every year on Oct 23)
            Deadline: Fri Oct 30
            Reminder: Thu Oct 22 at 8:00 AM
            Place: Attic
            Sub-tasks, 1 of 2 done:
            - Passport (done)
            - Socks (open)
            Description:
            Two bags.
            Ask Sam: the blue one?
            """)
    }

    func testAShownTasksLongPartsAreCutAndSaySo() {
        let text = allBut.shown(item("Notes", ["description": .string(String(repeating: "All of it is here. ", count: 400))]))
        XCTAssertLessThanOrEqual(text.utf16.count, ClaudeAskReply.limit)
        XCTAssertTrue(text.hasSuffix("…\nThe rest is in HITList."), String(text.suffix(60)))
        let steps = allBut.shown(item("Steps", ["subtasks": .array((1...90).map { ["title": .string("Step number \($0) of many"), "completed": false] })]))
        XCTAssertLessThanOrEqual(steps.utf16.count, ClaudeAskReply.limit)
        XCTAssertTrue(steps.contains("Sub-tasks, 0 of 90 done:"))
        XCTAssertTrue(steps.hasSuffix(" more in HITList."), String(steps.suffix(60)))
    }

    // MARK: Which one?

    func testSeveralOrCloseOnesAreNamedWithTheirDates() {
        let two = [item("Buy milk", due: "2026-10-23"), item("Buy milk", ["group": "Home"])]
        XCTAssertEqual(allBut.pick(two, for: .done, .sameTitle).text, """
            Nothing changed. To be sure it is the right task, ask with its number, done 1 for example:
            1. Buy milk (Fri Oct 23)
            2. Buy milk (no date, #Home)
            """)
        XCTAssertTrue(allBut.pick(two, for: .move, .sameTitle).text.contains("move 1 to friday 5pm for example:"))
        XCTAssertTrue(allBut.pick(two, for: .rename, .sameTitle).text.contains("rename 1 to Buy oat milk for example:"))
        XCTAssertTrue(allBut.pick(two, for: .show, .sameTitle).text.hasPrefix(
            "2 tasks have that title. Ask with a number, show 1 for example:\n"), "showing changes nothing, so it says nothing of it")
        XCTAssertTrue(allBut.pick([two[0]], for: .done, .close).text.hasPrefix(
            "No open task has that title, so nothing changed. These come close. Ask with a number, done 1 for example:\n1. "))
        // One task, because another of its title was done within the hour and may be hidden since: the very words of two.
        XCTAssertEqual(allBut.pick([two[0]], for: .done, .sameTitle).text.split(separator: "\n").first, allBut.pick(two, for: .done, .sameTitle).text.split(separator: "\n").first)
        let masked = allBut.pick([two[0]], for: .done, .masked).text
        XCTAssertTrue(masked.contains("by its number in the list. Nothing changed. These may be it."), masked)
        XCTAssertEqual(allBut.pick(two, for: .done, .sameTitle).shown, 2)
    }

    func testWhatIsNotThereIsSaidWithoutRepeatingIt() {
        XCTAssertEqual(allBut.noSuchTask(for: .done),
                       "No open task has that title, so nothing changed. To see titles, ask today, or find and a word.")
        XCTAssertEqual(allBut.noSuchTask(for: .show), "No task has that title. To see titles, ask today, or find and a word.")
        XCTAssertEqual(allBut.noList(for: .done),
                       "There is no list from the last hour, so a number means nothing now. Nothing changed. Ask for a list first, such as today.")
        XCTAssertEqual(allBut.beyondTheList(5, for: .done), "The last list ended at 5. Nothing changed.")
        XCTAssertEqual(allBut.beyondTheList(5, for: .show), "The last list ended at 5.")
        XCTAssertEqual(allBut.beyondTheList(0, for: .done), "The last list was empty. Nothing changed.")
        XCTAssertTrue(allBut.noListToGoOnWith.contains("such as today"))
        XCTAssertEqual(allBut.numberIsGone(for: .done), "The task with that number is no longer there. Nothing changed. Ask for the list again.")
    }

    func testEveryRefusalSaysWhatToAskInstead() {
        for verb in [ClaudeAskVerb.find, .add, .done, .show, .move, .rename] {
            XCTAssertTrue(allBut.incomplete(verb).contains("\(verb.rawValue) "), allBut.incomplete(verb))
        }
        XCTAssertTrue(allBut.neverFromHere.contains("Nothing changed."))
        XCTAssertTrue(allBut.oneAtATime(.add).hasSuffix("Nothing was added."))
        XCTAssertTrue(allBut.oneAtATime(.add).contains("note:"))
        XCTAssertFalse(allBut.oneAtATime(nil).isEmpty)
        for verb in [ClaudeAskVerb.move, .rename] {
            XCTAssertTrue(allBut.oneAtATime(verb).hasSuffix("Nothing changed."))
            XCTAssertTrue(allBut.moreThanOneWay(verb).contains("nothing changed") && allBut.moreThanOneWay(verb).contains("\(verb.rawValue) \""))
        }
        XCTAssertTrue(allBut.sharedTasks.hasSuffix("Nothing was added."))
        XCTAssertTrue(allBut.notOnlyADate.contains("nothing changed"))
        XCTAssertEqual(allBut.oneAtATime(.done), "One task at a time: done 1, then done 2. Nothing changed.")
        XCTAssertEqual(allBut.oneAtATime(.show), "One task at a time: show 1, then show 2.")
        XCTAssertTrue(allBut.unreadableDate.contains("friday 5pm"))
        XCTAssertTrue(allBut.needsATitle.contains("Nothing was added."))
        XCTAssertTrue(allBut.holdsAMask(.rename).contains("(number)") && allBut.holdsAMask(.rename).hasSuffix("Nothing changed."))
        XCTAssertTrue(allBut.holdsAMask(.add).contains("(number)") && allBut.holdsAMask(.add).hasSuffix("Nothing was added."))
        XCTAssertTrue(allBut.unknown.contains("add Buy milk"))
    }

    /// One sentence: off, and where to turn it on.
    func testOffIsOneSentence() {
        XCTAssertTrue(ClaudeAskReply.off.hasPrefix("Claude integration is off in HITList"))
        XCTAssertTrue(ClaudeAskReply.off.contains("Settings → Claude"))
        XCTAssertEqual(ClaudeAskReply.off.filter { $0 == "." }.count, 1)
    }

    // MARK: What the assistant would hide

    /// Round 44: a description is Markdown, and is said in words. Marks round a word must not hide from the mask what it is.
    func testADescriptionIsSaidWithoutItsMarks() {
        let text = allBut.shown(item("Card", ["description": "- **Call** the *bank*\n- See [the form](https://forms.example/card)\n\n**Password:** `hunter2`"]))
        XCTAssertTrue(text.hasSuffix("Description:\n• Call the bank\n• See the form (link)\nPassword (hidden)"), text)
    }

    /// Every word of a task that reaches a reply is masked: its title, Group, labels, place, description and sub-tasks.
    func testNoLinkCodeOrPasswordIsInAnyPartOfAReply() {
        let secret = item("Door code 482913", due: "2026-10-21", [
            "group": "Flat 48291", "labels": ["pin4829"], "location": "https://maps.example.com/48291",
            "description": "wifi password is hunter2\nCall 555-0134", "parent": ["title": "Order 482913"],
            "subtasks": [["title": "Pay at https://example.com/48291", "completed": false]],
        ])
        let replies = [allBut.list(.today, [secret], total: 1).text, allBut.shown(secret), allBut.added(secret, isHidden: false),
                       allBut.renamed(secret, to: secret), allBut.moved(secret, to: secret), allBut.alreadyDone(secret),
                       allBut.movedOn(secret), allBut.pick([secret], for: .done, .close).text,
                       allBut.completed(["completed": true, "task": ["id": "x", "title": "Door code 482913", "completed": true]])]
        for reply in replies {
            for leak in ["4829", "http", "example.", "hunter2", "0134"] { XCTAssertFalse(reply.contains(leak), "\(leak) in \(reply)") }
        }
    }

    /// Two harmless words that hide a whole answer where they meet: "code" in one row, "60th" in another. Then, and only then,
    /// the letters and digits of every row stand a mark apart, and the page is measured so.
    func testACodeAndANumberDoNotMeetInOneAnswer() {
        func rows(_ titles: [String]) -> String { allBut.list(.inbox, titles.map { item($0) }, total: titles.count).text }
        XCTAssertTrue(rows(["Water the fern", "Mom’s 60th birthday"]).contains("Mom’s 60th birthday"), "as it is typed on any other day")
        XCTAssertEqual(rows(["Code review", "Mom’s 60th birthday", "Change the 5W30 oil", "Buy LR44 batteries", "Best of the 1990s", "Watch WWDC26 talks"]), """
            Inbox: 6 tasks.
            1. Code review (no date)
            2. Mom’s 60’th birthday (no date)
            3. Change the 5W/30 oil (no date)
            4. Buy LR/44 batteries (no date)
            5. Best of the 1990’s (no date)
            6. Watch WWDC/26 talks (no date)
            """)
        let many = (1...200).map { item($0 == 3 ? "Learn to code" : "The 42nd, 43rd, 44th and 45th of something ordinary") }
        let page = allBut.list(.inbox, many, total: 200)
        XCTAssertLessThanOrEqual(page.text.utf16.count, ClaudeAskReply.limit)
        XCTAssertFalse(page.text.contains("42nd"))
        XCTAssertEqual(ClaudeAskReply.given("Added ‘Code for the 60th’ (no date)."), "Added ‘Code for the 60’th’ (no date).")
        let long = "code " + String(repeating: "60th ", count: 299)
        XCTAssertLessThanOrEqual(ClaudeAskReply.given(long).utf16.count, ClaudeAskReply.limit)
    }

    /// "(Sat Jan 12)" with "10. 24 eggs" under it is six digits with two marks between them. On such a page, and no other,
    /// each row has its stop and a title that begins with a number its quotes, which say that it is one when it is asked for.
    func testNoNumberRunsOnIntoTheNextRow() {
        let days = (1...12).map { item($0 == 11 ? "24 eggs" : $0 == 12 ? "2027 goals" : "Water the fern", due: "2026-12-1\($0 % 9)") }
        let page = allBut.list(.upcoming, days, total: 12)
        XCTAssertTrue(page.text.contains("\n10. Water the fern (Fri Dec 11).\n11. “24 eggs” (Sat Dec 12).\n12. “2027 goals” (Sun Dec 13)."), page.text)
        XCTAssertFalse(ClaudeAskMask.hasLooseDigits(page.text), page.text)
        let few = allBut.list(.upcoming, Array(days.prefix(3)) + [item("24 eggs")], total: 4)
        XCTAssertTrue(few.text.hasSuffix("(Sun Dec 13)\n4. 24 eggs (no date)"), few.text)
        let next = allBut.more([(23, item("24 eggs", due: "2026-12-12")), (24, item("100 pushups", due: "2027-10-12"))], stored: 24, total: 24)
        XCTAssertFalse(ClaudeAskMask.hasLooseDigits(next.text), next.text)
    }

    /// Duet takes numbers with only a mark between them, and three short groups in a row, for a code: no row, whatever is
    /// in it, sets them side by side.
    func testNoRowPutsItsOwnNumbersSideBySide() {
        let full = item("Call", due: "2027-12-12T22:45:00Z", [
            "priority": 1, "group": "Q4", "labels": ["b12"], "repeats": "Every 12 weeks on Mon", "subtasks_done": "12 of 15",
            "reminder_minutes_before": 45, "deadline": "2027-12-24",
        ])
        let today = item("Call", due: "2026-10-21T22:45:00Z", ["priority": 1, "subtasks_done": "12 of 15"])
        for text in [allBut.list(.inbox, [full, full], total: 12).text, allBut.list(.today, [today, today], total: 12).text,
                     allBut.shown(full), allBut.added(full, isHidden: false), allBut.moved(full, to: full), allBut.movedOn(full),
                     allBut.pick([full, today], for: .move, .sameTitle).text, allBut.help([today], total: 30).text] {
            XCTAssertNil(text.firstMatch(of: #/\d(?:[^\p{L}\d]{0,2}\d){5}/#), text)
            XCTAssertNil(text.firstMatch(of: #/\b(?:\w*\d\w*|[A-Z]{2,})(?:(?: ?- ?|, ?| )\b(?:\w*\d\w*|[A-Z]{2,})\b){2}/#), text)
        }
    }

    /// No reply carries a task's id.
    func testNoIdIsInAnyReply() {
        let one = item("Buy milk", due: "2026-10-21")
        for reply in [allBut.list(.today, [one], total: 1).text, allBut.shown(one), allBut.added(one, isHidden: false),
                      allBut.help([one], total: 1).text] {
            XCTAssertFalse(reply.contains("6F0D3C1E"), reply)
        }
    }

    // MARK: The last list

    func testANumberIsGoodForAnHour() {
        let made = Fixed.now
        let list = ClaudeAskLastList(entries: [.init(id: "a", due: "2026-10-21"), .init(id: "b", due: nil), .init(id: "c", due: nil)],
                                     shown: 2, total: 3, madeAt: made)
        XCTAssertEqual(list.entry(1, at: made.addingTimeInterval(3_599)), .entry(.init(id: "a", due: "2026-10-21")))
        XCTAssertEqual(list.entry(2, at: made), .entry(.init(id: "b", due: nil)))
        XCTAssertEqual(list.entry(3, at: made), .beyond(2), "never one that was not given")
        XCTAssertEqual(list.entry(0, at: made), .beyond(2))
        XCTAssertEqual(list.entry(1, at: made.addingTimeInterval(3_601)), .stale)
        XCTAssertEqual(list.entry(1, at: made.addingTimeInterval(-120)), .stale, "a clock set back proves nothing")
    }

    func testTheLastListIsKeptAsIdsAlone() throws {
        let list = ClaudeAskLastList(entries: [.init(id: "a", due: nil)], shown: 1, total: 1, madeAt: Fixed.now)
        let data = try JSONEncoder().encode(list)
        XCTAssertEqual(try JSONDecoder().decode(ClaudeAskLastList.self, from: data), list)
    }
}
