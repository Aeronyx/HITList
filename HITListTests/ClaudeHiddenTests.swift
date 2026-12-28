import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// What is hidden from Claude is not there, whatever it asks (brief 222). Two stores alike but that one has hidden tasks,
/// sub-tasks, Groups, labels, filters and Switchboards too are asked the same of every tool, in both modes, and every answer of
/// the one is the other's, letter for letter. So nothing hidden is listed, counted, named, changed or hinted at.
@MainActor
final class ClaudeHiddenTests: XCTestCase {
    /// The rule tests' hidden names, and those of what else is hidden here.
    private static let hidden = ["Session notes", "Gift for G", "Wrap it", "Therapy", "private", "Hide the ring", "Old secret", "Sealed", "Hush", "Whisper", "Quiet hours", "Stretch in secret"]

    private static func id(_ number: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", number))! }
    private static func id(_ number: Int) -> JSONValue { .string((id(number) as UUID).uuidString) }

    /// The store both have, and in one what Claude may not see. Ids 1 to 99 are seen, 100 and more are hidden.
    private func world(_ mode: ClaudeAccessRule.Mode, withHidden: Bool) throws -> ClaudeToolsWorld {
        let w = ClaudeToolsWorld(mode), seen = mode == .onlyShared ? ["claude"] : []
        @discardableResult
        func add(_ number: Int, _ title: String, _ labels: [String] = [], due: Date? = nil, group: String? = nil, repeats: RecurrenceRule? = nil, doneAt: Date? = nil, under parent: TaskItem? = nil) throws -> TaskItem {
            let task = try w.insert(title, (parent == nil ? labels : labels), due: due, group: group, repeats: repeats, doneAt: doneAt, under: parent)
            task.id = Self.id(number)
            task.createdAt = w.now.addingTimeInterval(Double(number) - 1_000_000)
            return task
        }
        // Seen in this mode.
        try add(1, "Buy milk", seen + ["errand"], due: w.day(0))
        let trip = try add(2, "Plan trip", seen, due: w.day(-1), group: "Travel")
        try add(3, "Book flights", under: trip)
        try add(4, "Report", seen, group: "Work")
        try add(5, "Water plants", seen, due: w.day(0), repeats: .daily)
        try add(6, "Old thing", seen, group: "Work", doneAt: w.day(-2))
        let evening = try Flipboard.createSwitchboard(name: "Evening", in: w.context)
        evening.id = Self.id(50)
        let meds = try add(7, "Take meds", seen + ["flipboard"], due: w.day(0), repeats: .daily)
        meds.switchboard = evening
        for (number, name, query) in [(63, "Focus", "p1 | today"), (64, "Work soon", "#Work & 7 days")] {
            let filter = SavedFilter(name: name, query: query, sortOrder: number - 63)
            filter.id = Self.id(number)
            w.context.insert(filter)
        }
        for (number, name) in [(60, "Travel"), (61, "Work")] { try XCTUnwrap(w.handler.groups().first { $0.name == name }).id = Self.id(number) }
        try XCTUnwrap(w.handler.labels().first { $0.name == "errand" }).id = Self.id(62)
        try w.context.save()
        guard withHidden else { return w }

        // Hidden in both modes by @private; in "Only tasks with @claude" also by having no label at all.
        let secret = mode == .onlyShared ? ["claude", "private"] : ["private"], bare = mode == .onlyShared ? [] : ["private"]
        try add(100, "Session notes", secret, due: w.day(0), group: "Therapy").deadline = w.day(2)
        try add(101, "Gift for G", bare + ["Whisper"], due: w.day(-1), group: "Travel")
        try add(102, "Wrap it", under: try w.task("Gift for G"))
        try add(103, "Hide the ring", ["private"], under: trip)
        try add(104, "Old secret", bare, group: "Therapy", doneAt: w.day(-2))
        try add(105, "Sealed", bare, group: "Hush", doneAt: w.day(-40))
        try add(106, "Private errand", secret + ["errand"], due: w.day(0), group: "Work")
        let quiet = try Flipboard.createSwitchboard(name: "Quiet hours", in: w.context)
        quiet.id = Self.id(150)
        for (number, title, board) in [(107, "Stretch in secret", quiet), (108, "Hidden meds", evening)] {
            let hidden = try add(number, title, bare + ["flipboard"], due: w.day(0), repeats: .daily)
            hidden.switchboard = board
        }
        for (index, filter) in [("Mine", "@private"), ("Notes", "#Hush & today"), ("Hush, now", "today"), ("All of them", "#Hus*"), ("Loud", "search: hush"), ("Both", "#Travel & @private"), ("Which", "@errand | #Hush")].enumerated() {
            let filter = SavedFilter(name: filter.0, query: filter.1, sortOrder: index + 2)
            filter.id = Self.id(160 + index)
            w.context.insert(filter)
        }
        for (number, name) in [(170, "Therapy"), (171, "Hush")] {
            let group = try XCTUnwrap(w.handler.groups().first { $0.name == name })
            group.id = Self.id(number)
            // Hush among those Claude sees, so that a place it asks for counts only those; Therapy last, where one just made is.
            group.sortOrder = name == "Hush" ? 0 : 9
        }
        try XCTUnwrap(w.handler.labels().first { $0.name == "Whisper" }).id = Self.id(172)
        try w.context.save()
        return w
    }

    /// Ids made on the way are new in each store, and what was hidden and is used has its own in one: none of them is compared.
    private func plain(_ text: String) -> String {
        text.replacing(#/[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}/#) { match in
            match.0.hasPrefix("00000000-0000-4000-8000-0000000000") ? String(match.0) : "<new>"
        }
    }

    /// Everything Claude can ask, with the hidden ones' own ids and names among it.
    private static var questions: [(String, [String: JSONValue])] {
        let all: JSONValue = .array(((1...7).map { $0 } + (100...108).map { $0 }).map { id($0) as JSONValue })
        let hiddenTasks: JSONValue = .array((100...108).map { id($0) as JSONValue })
        var questions: [(String, [String: JSONValue])] = [
            ("get_overview", [:]), ("find_tasks", [:]), ("find_tasks", ["limit": 1]), ("find_tasks", ["completed": "any", "limit": 200]), ("find_tasks", ["completed": "completed"]),
            ("find_tasks", ["completed_from": "2026-11-01", "completed_to": "today"]), ("get_tasks", ["ids": all]), ("get_tasks", ["ids": hiddenTasks]),
        ]
        for sort in ["oldest", "newest", "priority"] { questions.append(("find_tasks", ["sort": .string(sort), "completed": "any"])) }
        for filter in ["today", "overdue", "overdue, today", "#Therapy, @private", "has deadline", "deadline: this week", "today | overdue", "all", "p4", "no date", "#Therapy", "#Hush", "#Travel", "#Work & @errand", "@private", "@Whisper", "@flipboard", "!@private",
                       "#Inbox", "#Travel & #Therapy", "due before: oct 5", "completed", "completed & #Work", "completed & #Therapy", "search: session", "\"gift\"", "recurring", "#Ther*", "@*"] {
            questions.append(("find_tasks", ["filter": .string(filter)]))
            questions.append(("find_tasks", ["filter": .string(filter), "completed": "any"]))
        }
        for words in ["session", "gift", "wrap", "ring", "secret", "a", "o", "meds", "private"] { questions.append(("find_tasks", ["search": .string(words)])) }
        // The seven old names.
        questions += [("list_tasks", [:]), ("list_tasks", ["include_completed": true, "filter": "@private | #Therapy | all"]), ("list_groups", [:]), ("list_labels", [:]),
                      ("get_task", ["id": id(2)]), ("get_task", ["id": id(103)]), ("complete_task", ["id": id(100)]), ("update_task", ["id": id(101), "title": "Mine"])]
        // Changes that are refused or come to nothing.
        questions += [
            ("complete_tasks", ["ids": hiddenTasks]), ("reopen_tasks", ["ids": hiddenTasks]), ("delete_tasks", ["ids": hiddenTasks]), ("restore_tasks", ["ids": hiddenTasks]), ("restore_tasks", ["ids": []]),
            ("update_tasks", ["tasks": .array((100...108).map { ["id": id($0), "title": "Changed", "due": "none"] })]),
            ("update_tasks", ["tasks": [["id": id(4), "parent_id": id(100)], ["id": id(4), "group": id(170)], ["id": id(4), "add_labels": [id(172)]], ["id": id(4), "switchboard": "Quiet hours"], ["id": id(4), "switchboard": id(150)]]]),
            ("add_tasks", ["tasks": [["title": "Under", "parent_id": id(101)], ["title": "On", "switchboard": "Quiet hours"]]]),
            ("save_lists", ["items": [["kind": "group", "id": "Therapy", "name": "Mine"], ["kind": "group", "id": "Hush", "color": "red"], ["kind": "label", "id": "@Whisper", "name": "loud"],
                                      ["kind": "switchboard", "id": "Quiet hours", "cadence": "weekly"], ["kind": "filter", "id": "Mine", "query": "p1"], ["kind": "filter", "name": "X", "query": "today, #Therapy"]]]),
            ("delete_lists", ["items": [["kind": "group", "id": "Therapy"], ["kind": "group", "id": "hush"], ["kind": "label", "id": "Whisper"], ["kind": "switchboard", "id": "quiet hours"], ["kind": "filter", "id": "Mine"]]]),
            ("save_lists", ["items": .array([["kind": "group", "id": id(170), "name": "Mine"], ["kind": "group", "id": id(171), "position": 1], ["kind": "label", "id": id(172), "color": "red"], ["kind": "switchboard", "id": id(150), "name": "Mine"]]
                + (160...166).map { ["kind": "filter", "id": id($0), "name": "Mine"] })]),
            ("delete_lists", ["items": .array([["kind": "group", "id": id(170)], ["kind": "group", "id": id(171)], ["kind": "label", "id": id(172)], ["kind": "switchboard", "id": id(150)]] + (160...166).map { ["kind": "filter", "id": id($0)] })]),
        ]
        // Changes that are made. A Group or a label with only hidden tasks in it is told as one just made, and from then on is one
        // that Claude sees a task of.
        questions += [
            ("add_tasks", ["tasks": [["title": "Call", "group": "Therapy", "labels": ["Whisper"]], ["text": "Send flowers #Travel @errand tomorrow"], ["title": "Read", "subtasks": ["One", "Two"]]]]),
            ("add_task", ["text": "Buy tea @errand"]), ("get_overview", [:]), ("list_groups", [:]),
            ("update_tasks", ["tasks": [["id": id(2), "due": "tomorrow", "subtasks": ["Pack"]], ["id": id(1), "group": "Work", "labels": ["home"]], ["id": id(4), "description": "Draft", "priority": 1]]]),
            ("complete_tasks", ["ids": [id(2), id(3), id(5), id(7), id(103)]]), ("find_tasks", ["search": "meds", "completed": "any"]), ("get_tasks", ["ids": all]),
            ("reopen_tasks", ["ids": [id(2), id(7), id(6)]]), ("get_tasks", ["ids": all]), ("complete_task", ["id": id(4)]), ("update_task", ["id": id(2), "group": "Work"]),
            ("save_lists", ["items": [["kind": "group", "id": id(61), "position": 1], ["kind": "group", "id": id(60), "name": "Trips", "position": 9], ["kind": "group", "name": "Garden", "position": 2],
                                      ["kind": "filter", "id": id(63), "position": 3], ["kind": "filter", "name": "Mine", "query": "today & #Nope & @Nobody", "position": 1], ["kind": "switchboard", "name": "Quiet hours", "position": 1],
                                      ["kind": "label", "id": id(62), "name": "errands"]]]),
            ("get_overview", [:]), ("find_tasks", ["filter": "@errands | #Trips"]),
            ("delete_tasks", ["ids": [id(2), id(1)]]), ("restore_tasks", ["ids": []]), ("restore_tasks", ["ids": [id(2), id(103)]]), ("get_tasks", ["ids": all]),
            // Its filters follow a Group, those too that Claude doesn't see; and titles that hidden tasks have, beside them.
            ("save_lists", ["items": [["kind": "group", "id": id(61), "name": "Job"], ["kind": "filter", "id": id(64), "color": "teal"]]]), ("get_overview", [:]),
            ("save_lists", ["items": [["kind": "group", "id": id(61), "name": "Work"]]]),
            ("add_tasks", ["tasks": [["title": "Session notes"], ["title": "Gift for G"], ["title": "Hide the ring", "parent_id": id(2)], ["title": "Read"]]]),
            ("find_tasks", ["search": "e", "completed_from": "2026-01-01"]),
            // A Group with hidden tasks in it, for which it stays; and then the filter that asks for it, as the answer names it.
            ("delete_lists", ["items": [["kind": "group", "id": id(61)], ["kind": "label", "id": id(62)], ["kind": "switchboard", "id": id(50)], ["kind": "filter", "id": id(63)]]]),
            ("get_overview", [:]), ("find_tasks", ["filter": "#Work | @errands", "completed": "any"]), ("find_tasks", ["completed": "any", "limit": 200]),
            ("save_lists", ["items": [["kind": "filter", "id": "Work soon", "query": "7 days"], ["kind": "filter", "id": id(64), "query": "#Work & 7 days", "color": "red"]]]),
            ("delete_lists", ["items": [["kind": "filter", "id": "Work soon"]]]),
            // Last, as a Group with only hidden tasks in it stays out of sight once it is "made", and a filter that names it too.
            ("save_lists", ["items": [["kind": "filter", "name": "Quiet", "query": "#Hush & p1"], ["kind": "group", "name": "Sheds"], ["kind": "group", "name": "Hush", "color": "red", "position": 1]]]),
        ]
        return questions
    }

    func testEveryAnswerIsTheOneOfAStoreWithNothingHidden() throws {
        for mode in ClaudeAccessRule.Mode.allCases {
            for allowed in [true, false] {
                let with = try world(mode, withHidden: true), without = try world(mode, withHidden: false)
                (with.mayOrganize, without.mayOrganize) = (allowed, allowed)
                var asked = Set<String>(), unspoken = Self.hidden
                for (index, (tool, arguments)) in Self.questions.enumerated() {
                    let one = with.call(tool, arguments), other = without.call(tool, arguments)
                    let question = "\(mode), \(allowed ? "allowed" : "not allowed"), question \(index): \(tool) \(JSONValue.object(arguments).prettyString())"
                    asked.insert(tool)
                    XCTAssertEqual(plain(one.text), plain(other.text), question)
                    XCTAssertEqual(one.isError, other.isError)
                    // And the plain way to look: none of the names, but for those Claude has spoken itself.
                    unspoken.removeAll { JSONValue.object(arguments).prettyString().localizedCaseInsensitiveContains($0) }
                    for name in unspoken { XCTAssertFalse(one.text.localizedCaseInsensitiveContains(name), "“\(name)” in \(one.text), \(question)") }
                }
                XCTAssertEqual(asked, Set(ClaudeTools.all.map(\.name) + ClaudeTools.old), "every tool")
                // Counted and logged alike, too.
                XCTAssertEqual(with.logged.map(\.message), without.logged.map(\.message))
                XCTAssertEqual(with.writes, without.writes)
            }
        }
    }

    /// The hidden ones are as they were, but for what the app itself does to a sub-task with its task, and a Group's or a label's
    /// deletion to all that was in it.
    func testWhatIsHiddenIsNeverChanged() throws {
        for mode in ClaudeAccessRule.Mode.allCases {
            let w = try world(mode, withHidden: true)
            func hidden() throws -> [Held] { try (100...108).map { Held(try XCTUnwrap(TaskActions.task(withID: Self.id($0), in: w.context), "\($0)")) } }
            func stamps() throws -> [Date] { try (100...108).map { try XCTUnwrap(TaskActions.task(withID: Self.id($0), in: w.context)).updatedAt } }
            let before = try hidden(), stampsBefore = try stamps()
            for (tool, arguments) in Self.questions.prefix(while: { !($0.0 == "add_tasks" && $0.1["tasks"]?.arrayValue?.count == 3) }) { w.call(tool, arguments) }
            XCTAssertEqual(try hidden(), before, mode.rawValue)
            XCTAssertEqual(try stamps(), stampsBefore, mode.rawValue)
            XCTAssertEqual(w.writes, 0)
            for (name, number) in [("Therapy", 170), ("Hush", 171)] { XCTAssertEqual(try w.handler.groups().first { $0.name == name }?.id, Self.id(number)) }
        }
    }

    /// A task's hidden sub-task goes where its task goes, as in the app: deleted with it, it comes back with it, and nobody is told.
    func testAHiddenSubtaskComesBackWithItsTask() throws {
        for mode in ClaudeAccessRule.Mode.allCases {
            let w = try world(mode, withHidden: true)
            w.call("delete_tasks", ["ids": [Self.id(2)]])
            XCTAssertNil(TaskActions.task(withID: Self.id(103), in: w.context))
            XCTAssertTrue(w.call("restore_tasks", ["ids": [Self.id(103)]]).error().hasPrefix("Nothing with that id was deleted"))
            XCTAssertEqual(w.call("restore_tasks", ["ids": [Self.id(2)]])["restored"], 1)
            let ring = try XCTUnwrap(TaskActions.task(withID: Self.id(103), in: w.context))
            XCTAssertEqual(ring.parent?.id, Self.id(2))
            XCTAssertEqual(ring.labelList.map(\.name), ["private"])
            XCTAssertFalse(w.handler.isVisible(ring))
        }
    }

    /// Hidden since it was deleted, by the person's choice of rule: it doesn't come back through Claude.
    func testWhatWasDeletedUnderAnotherRuleIsNotSpokenOf() throws {
        let w = ClaudeToolsWorld(.allExceptHidden), milk = try w.insert("Milk", ["home"]), id = JSONValue.string(milk.id.uuidString)
        w.call("delete_tasks", ["ids": [id]])
        for rule in [ClaudeAccessRule(mode: .onlyShared), ClaudeAccessRule(mode: .allExceptHidden, hiddenLabel: "home")] {
            w.rule = rule
            XCTAssertEqual(w.call("restore_tasks", ["ids": []])["restorable"], 0)
            XCTAssertTrue(w.call("restore_tasks", ["ids": [id]]).isError)
        }
        w.rule = ClaudeAccessRule(mode: .allExceptHidden)
        XCTAssertEqual(w.call("restore_tasks", ["ids": [id]])["restored"], 1)
    }

    /// Which filters a call may speak of is settled as it begins. What the call does on the way changes what they speak of: a Group it
    /// deletes stays for hidden tasks, or one it makes is there already with only hidden ones in it. "No such filter", or a name that is
    /// taken by one Claude can't see, told of those.
    func testTheFiltersOfACallAreSettledAsItBegins() throws {
        let calls: [(String, [JSONValue])] = [
            (ClaudeTools.deleteLists, [["kind": "group", "id": "Work"], ["kind": "filter", "id": "Work soon"], ["kind": "label", "id": "errand"], ["kind": "filter", "id": "Shopping"], ["kind": "group", "id": "work"]]),
            (ClaudeTools.deleteLists, [["kind": "filter", "id": "Work soon"], ["kind": "group", "id": "Work"], ["kind": "label", "id": "errand"]]),
            (ClaudeTools.saveLists, [["kind": "group", "name": "Hush"], ["kind": "filter", "name": "Quiet", "query": "p1"], ["kind": "group", "id": "Work", "name": "Job"], ["kind": "filter", "id": "Work soon", "query": "#Job"]]),
            (ClaudeTools.saveLists, [["kind": "filter", "id": "Work soon", "query": "#Hush"], ["kind": "filter", "id": "Work soon", "color": "red", "position": 2], ["kind": "group", "id": "Work", "name": "Job"]]),
        ]
        for mode in ClaudeAccessRule.Mode.allCases {
            for (number, (tool, items)) in calls.enumerated() {
                let answers = try [true, false].map { withHidden -> ClaudeToolsWorld.Answer in
                    let w = ClaudeToolsWorld(mode), seen = mode == .onlyShared ? ["claude", "errand"] : ["errand"]
                    try w.insert("Report", seen, group: "Work")
                    if withHidden { try w.insert("Secret", ["private", "errand"], group: "Work") }
                    if withHidden { try w.insert("Sealed", ["private"], group: "Hush") }
                    for (order, filter) in [("Work soon", "#Work & 7 days"), ("Shopping", "@errand")].enumerated() { w.context.insert(SavedFilter(name: filter.0, query: filter.1, sortOrder: order)) }
                    if withHidden { w.context.insert(SavedFilter(name: "Quiet", query: "#Hush", sortOrder: 2)) }
                    try w.context.save()
                    return w.call(tool, ["items": .array(items)])
                }
                XCTAssertEqual(plain(answers[0].text), plain(answers[1].text), "\(mode), call \(number)")
                let failed = number == 0 ? 1 : 0
                XCTAssertEqual(answers[0]["failed"] ?? 0, .int(failed), "\(mode), call \(number): \(answers[0].text)")
                // One that goes in the same call isn't named as left behind.
                if number == 1 { XCTAssertEqual(answers[0].rows.map { $0["filters_naming_it"] }, [nil, nil, ["Shopping"]]) }
            }
        }
    }

    /// The name of a list that stayed is known for as long as what was deleted is, and to the account it was deleted under.
    func testTheFiltersOfAListThatStayedAreStillThereToBeMended() throws {
        for kind in ["group", "label", "both"] {
            let w = ClaudeToolsWorld()
            w.account = "acct1:one"
            try w.insert("Report", ["errand"], group: "Work")
            try w.insert("Secret", ["private", "errand"], group: "Work")
            try w.insert("Sealed", ["private", "Whisper"], group: "Therapy")
            for (name, query) in [("Mine", "#Work | @errand"), ("Work & more", "#Work & #Therapy"), ("Errands @Whisper", "@errand")] { w.context.insert(SavedFilter(name: name, query: query)) }
            try w.context.save()
            func filters() -> [JSONValue?] { w.call(ClaudeTools.getOverview)["filters"]?.arrayValue?.map { $0["name"] } ?? [] }
            XCTAssertEqual(filters(), ["Mine"])
            var lists: [JSONValue] = [["kind": "group", "id": "Work"], ["kind": "label", "id": "errand"]]
            if kind != "both" { lists.removeAll { $0["kind"] != .string(kind) } }
            let answer = w.call(ClaudeTools.deleteLists, ["items": .array(lists)])
            XCTAssertEqual(answer.rows.map { $0["filters_naming_it"] }, lists.map { _ in ["Mine"] })
            XCTAssertEqual(filters(), ["Mine"], "\(kind): and none that names what Claude never saw")
            w.account = "acct1:two"
            XCTAssertEqual(filters(), [])
            w.account = "acct1:one"
            // The label that hides now is hidden, whatever was deleted.
            w.rule = ClaudeAccessRule(mode: .allExceptHidden, hiddenLabel: "errand")
            XCTAssertFalse(filters().contains("Mine"))
            w.rule = ClaudeAccessRule(mode: .allExceptHidden)
            w.now = w.now.addingTimeInterval(30 * 86_400 - 60)
            XCTAssertEqual(filters(), ["Mine"])
            w.now = w.now.addingTimeInterval(120)
            XCTAssertEqual(filters(), [])
            XCTAssertTrue(FileManager.default.fileExists(atPath: w.deletedURL.path))
            ClaudeDeletedTasks(url: w.deletedURL, account: nil).clearOld(now: w.now)
            XCTAssertFalse(FileManager.default.fileExists(atPath: w.deletedURL.path), "and at a launch it goes from the file")
        }
        // A Group of the name of a label that stayed is another thing.
        let w = ClaudeToolsWorld()
        try w.insert("Report", ["work"])
        try w.insert("Secret", ["private", "work"], group: "Work")
        w.context.insert(SavedFilter(name: "Mine", query: "#Work"))
        try w.context.save()
        XCTAssertEqual(w.call(ClaudeTools.deleteLists, ["items": [["kind": "label", "id": "work"]]])["deleted"], 1)
        XCTAssertNil(w.call(ClaudeTools.getOverview)["filters"])
    }

    /// Nothing is said of what repeats where all that repeats is hidden.
    func testANoteTellsNothingOfWhatIsHidden() throws {
        let w = ClaudeToolsWorld()
        try w.insert("Done", doneAt: w.day(-1))
        try w.insert("Hidden meds", ["private"], due: w.day(0), repeats: .daily)
        let trip = try w.insert("Hidden trip", ["private"])
        try w.insert("Hidden step", doneAt: w.day(-1), under: trip)
        XCTAssertNil(w.call(ClaudeTools.findTasks, ["completed": "completed"])["note"])
        XCTAssertEqual(w.call(ClaudeTools.findTasks, ["completed": "completed"])["total"], 1)
    }

    /// The names a hidden Group or label has can't be given to another: refused without a reason.
    func testARenameToAHiddenNameSaysNoReason() throws {
        let w = try world(.allExceptHidden, withHidden: true)
        for (kind, number, name) in [("group", 61, "Therapy"), ("label", 62, "whisper")] {
            let answer = w.call("save_lists", ["items": [["kind": .string(kind), "id": Self.id(number), "name": .string(name)]]])
            XCTAssertTrue(answer.error().hasPrefix("“\(name)” can't be the name of this"), answer.text)
        }
    }

    // MARK: The copy

    func testTheExportHoldsNothingHidden() throws {
        for mode in ClaudeAccessRule.Mode.allCases {
            let w = try world(mode, withHidden: true)
            let text = try ClaudeExport.text(from: w.context, rule: w.rule)
            for name in Self.hidden where name != "private" && name != "Whisper" { XCTAssertFalse(text.contains(name), "\(mode) \(name)") }
            let without = try world(mode, withHidden: false)
            XCTAssertEqual(plain(try ClaudeExport.copy(from: w.handler)), plain(try ClaudeExport.copy(from: without.handler)), "nor the connector's copy")
        }
    }
}
