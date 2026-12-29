import XCTest
@testable import HITListCore

/// The reading of what a tool is given (brief 222): a batch, a task's fields, a list's.
final class ClaudeFieldsTests: XCTestCase {
    private func trouble<T>(_ body: @autoclosure () throws -> T, file: StaticString = #filePath, line: UInt = #line) -> String {
        do {
            let read = try body()
            XCTFail("read as \(read)", file: file, line: line)
            return ""
        } catch let error as ClaudeInputError {
            return error.message
        } catch {
            XCTFail("\(error)", file: file, line: line)
            return ""
        }
    }

    private let id = "3F2504E0-4F89-41D3-9A0C-0305E82C3301"

    // MARK: Arguments

    func testAnArgumentThatIsNotThereIsNamed() throws {
        XCTAssertEqual(trouble(try ClaudeArguments.given(["query": "today"], to: ClaudeTools.findTasks)),
                       "find_tasks has no \"query\": it takes filter, search, completed, completed_from, completed_to, sort, limit, offset.")
        // All of them at once; and a task's fields given without the list round them are told what is missing.
        XCTAssertEqual(trouble(try ClaudeArguments.given(["due": "today", "id": "x", "title": "y"], to: ClaudeTools.updateTasks)),
                       "update_tasks has no \"due\", \"id\" or \"title\": it takes tasks (a list with one object for each task).")
        XCTAssertEqual(trouble(try ClaudeArguments.given(["filter": "today"], to: ClaudeTools.getOverview)),
                       "get_overview takes no arguments: \"filter\" was given.")
        XCTAssertEqual(try ClaudeArguments.given(["filter": "today", "search": .null], to: ClaudeTools.findTasks), ["filter": "today"], "a null is left out")
    }

    func testABatchIsAListHoweverItIsWritten() throws {
        func items(_ value: JSONValue?) throws -> [JSONValue] { try ClaudeArguments.items(value, of: "complete_tasks", "ids", "ids") }
        XCTAssertEqual(try items(["a", "b"]), ["a", "b"])
        XCTAssertEqual(try items("a"), ["a"])
        XCTAssertEqual(try items(#"["a","b"]"#), ["a", "b"], "a list as a string of JSON")
        XCTAssertEqual(try items(["id": "a"]), [["id": "a"]], "one item without its brackets")
        XCTAssertEqual(try items([]), [])
        XCTAssertEqual(trouble(try items(nil)), "complete_tasks needs \"ids\": a list of 1 to 50 ids.")
        XCTAssertEqual(trouble(try items(.array(Array(repeating: "a", count: 51)))),
                       "At most 50 ids to a call, and 51 were given. Nothing was changed: send them in several calls.")
    }

    // MARK: A task's fields

    func testEveryFieldIsRead() throws {
        let read = try ClaudeTaskFields([
            "id": .string(id), "title": " Pack\nthe bags ", "description": "  Two of them ", "due": "tomorrow 3pm", "deadline": "2026-12-30", "priority": "p2",
            "labels": ["@home"], "add_labels": ["errand"], "remove_labels": "away", "group": "Trip", "parent_id": "none", "subtasks": ["Socks", "Two\nshirts"],
            "reminder_minutes_before": 30, "reminder_at": "none", "location": "None", "switchboard": "Before Bed", "flips": .double(3),
        ], adding: false)
        XCTAssertEqual(read.id?.uuidString, id)
        XCTAssertEqual(read.title, "Pack the bags")
        XCTAssertEqual(read.description, .set("Two of them"))
        XCTAssertEqual(read.due, .set("tomorrow 3pm"))
        XCTAssertEqual(read.deadline, .set("2026-12-30"))
        XCTAssertEqual(read.priority, 2)
        XCTAssertEqual(read.labels, ["@home"])
        XCTAssertEqual(read.addLabels, ["errand"])
        XCTAssertEqual(read.removeLabels, ["away"])
        XCTAssertEqual(read.group, .set("Trip"))
        XCTAssertEqual(read.parent, .removed)
        XCTAssertEqual(read.subtasks, ["Socks", "Two shirts"])
        XCTAssertEqual(read.reminderMinutes, .set(30))
        XCTAssertEqual(read.reminderAt, .removed)
        XCTAssertEqual(read.location, .removed)
        XCTAssertEqual(read.switchboard, .set("Before Bed"))
        XCTAssertEqual(read.flips, 3)
        XCTAssertEqual(read.names.count, 16, "for the log: \(read.names)")
        XCTAssertFalse(read.names.contains("id"))
    }

    func testAFieldLeftOutOrNullIsNotThere() throws {
        let read = try ClaudeTaskFields(["id": .string(id), "due": "today", "description": .null, "labels": .null, "group": .null], adding: false)
        XCTAssertEqual(read.names, ["due"])
        XCTAssertNil(read.description)
        XCTAssertNil(read.labels)
        XCTAssertNil(read.group)
        XCTAssertEqual(read.nulls, ["description", "group", "labels"], "and told apart from one that is not there")
        XCTAssertEqual(trouble(try ClaudeTaskFields(["id": .string(id), "due": .null], adding: false)),
                       "Nothing to change: null leaves a field as it is, and \"none\" takes away what it holds.")
    }

    /// However a model lists them: a label is one word, so a comma is between two.
    func testLabelsAreReadHoweverTheyAreListed() throws {
        func labels(_ value: JSONValue) throws -> [String]? { try ClaudeTaskFields(["id": .string(id), "labels": value], adding: false).labels }
        XCTAssertEqual(try labels(["home", "errand"]), ["home", "errand"])
        XCTAssertEqual(try labels("home, @errand,"), ["home", "@errand"])
        XCTAssertEqual(try labels(["home, errand"]), ["home", "errand"])
        XCTAssertEqual(try labels("two words"), ["two words"])
        for none in ["none", ["None"], []] as [JSONValue] { XCTAssertEqual(try labels(none), [], "\(none)") }
        XCTAssertEqual(trouble(try labels(" ")), "labels is empty: give a list of names, [] or \"none\" for none, or leave labels out.")
        XCTAssertEqual(try ClaudeTaskFields(["id": .string(id), "add_labels": ["none"], "due": "today"], adding: false).addLabels, [])
    }

    /// Some models fill in a field they mean to leave alone with nothing. Nothing erases nothing.
    func testAnEmptyFieldNeverTakesAnythingAway() throws {
        XCTAssertEqual(trouble(try ClaudeTaskFields(["id": .string(id), "due": ""], adding: false)),
                       "due is empty: give a date such as \"2026-12-28\" or \"tomorrow 3pm\", \"none\" to take it away, or leave due out to keep it.")
        for name in ["deadline", "group", "reminder_at", "location", "switchboard"] {
            XCTAssertTrue(trouble(try ClaudeTaskFields(["id": .string(id), name: "  "], adding: false)).hasPrefix("\(name) is empty: "), name)
        }
        XCTAssertEqual(trouble(try ClaudeTaskFields(["id": .string(id), "title": " "], adding: false)), "title is empty: a task needs a title.")
        let read = try ClaudeTaskFields(["id": .string(id), "description": " "], adding: false)
        XCTAssertNil(read.description)
        XCTAssertTrue(read.isDescriptionEmpty, "the handler knows whether there was one")
    }

    /// The review of round 42: "none" takes away what every other field has, and of a list of labels it made one called “none”.
    func testNoneAloneInAListIsNone() throws {
        for none in ["none", " None ", ["none"], ["NONE"]] as [JSONValue] {
            let read = try ClaudeTaskFields(["id": .string(id), "labels": none, "add_labels": none, "remove_labels": none, "subtasks": none], adding: false)
            XCTAssertEqual(read.labels, [], "given, and none")
            XCTAssertEqual(read.addLabels + read.removeLabels + read.subtasks, [])
            XCTAssertEqual(try ClaudeTaskFields(["title": "A", "labels": none], adding: true).labels, [])
        }
        XCTAssertEqual(try ClaudeTaskFields(["id": .string(id), "labels": ["none", "home"]], adding: false).labels, ["none", "home"], "a name among others")
        XCTAssertEqual(try ClaudeTaskFields(["id": .string(id), "labels": "@none"], adding: false).labels, ["@none"], "a label of that name, said as one")
    }

    func testAnUnknownFieldIsNamedWithTheOneThatIsMeant() {
        for (name, here) in [("notes", "description"), ("content", "title"), ("due_date", "due"), ("dueString", "due"), ("project", "group"), ("recurrence", "due"),
                             ("parentId", "parent_id"), ("reminder", "reminder_minutes_before or reminder_at")] {
            for adding in [true, false] {
                let item: JSONValue = adding ? ["title": "A", name: "x"] : ["id": .string(id), name: "x"]
                XCTAssertEqual(trouble(try ClaudeTaskFields(item, adding: adding)), "There is no field \"\(name)\": here it is \(here).")
            }
        }
        XCTAssertTrue(trouble(try ClaudeTaskFields(["id": .string(id), "completed": true], adding: false)).contains("complete_tasks and reopen_tasks"))
        XCTAssertTrue(trouble(try ClaudeTaskFields(["id": .string(id), "text": "x"], adding: false)).contains("add_tasks"))
        XCTAssertTrue(trouble(try ClaudeTaskFields(["title": "x", "id": .string(id)], adding: true)).contains("update_tasks"))
        let all = trouble(try ClaudeTaskFields(["title": "x", "mood": "good"], adding: true))
        XCTAssertTrue(all.hasPrefix("There is no field \"mood\". The fields are title, text, description, due,"), all)
    }

    /// A task as another connector's tool takes it: one answer names everything that is called otherwise here.
    func testEveryUnknownFieldIsNamedAtOnce() {
        XCTAssertEqual(trouble(try ClaudeTaskFields(["content": "Buy milk", "dueString": "tomorrow", "projectId": "7", "labels": ["home"]], adding: true)),
                       "There is no field \"content\": here it is title. There is no field \"dueString\": here it is due. There is no field \"projectId\": here it is group.")
        let some = trouble(try ClaudeTaskFields(["title": "x", "mood": "good", "colour": "red", "content": "y"], adding: true))
        XCTAssertTrue(some.hasPrefix("There is no field \"content\": here it is title. There is no field \"colour\" or \"mood\". The fields are title,"), some)
    }

    /// What HITList has not is said, and never taken for something else: a "section" read as a Group moved the task out of its own.
    func testWhatHITListHasNotIsSaid() {
        for (name, words) in [("section", "HITList has no sections: a label can stand for one."), ("sectionId", "HITList has no sections: a label can stand for one."),
                              ("duration", "HITList has no durations: the description can say how long it takes."), ("assignee", "HITList has no assignees: the list is one person's."),
                              ("comment", "HITList has no comments: the description holds notes."), ("child_order", "The order of tasks sorted by hand is the user's own: it can't be read or set here.")] {
            XCTAssertEqual(trouble(try ClaudeTaskFields(["id": .string(id), name: "x"], adding: false)), words)
        }
        XCTAssertEqual(trouble(try ClaudeTaskFields(["title": "x", "section_id": "1", "sectionName": "A"], adding: true)), "HITList has no sections: a label can stand for one.", "said once")
    }

    func testValuesThatAreNoneSayWhatIsWanted() {
        for (name, value, words) in [("priority", 5, "1 (most urgent) to 4 (none)"), ("priority", "high", "1 (most urgent)"), ("flips", 0, "from 1 to 10"),
                                     ("reminder_minutes_before", "soon", "number of minutes"), ("reminder_minutes_before", -5, "number of minutes"),
                                     ("labels", [1], "list of names"), ("title", 3, "must be text"), ("parent_id", "the trip", "is not a parent task's id"),
                                     ("subtasks", ["A", ""], "one of them is empty")] as [(String, JSONValue, String)] {
            let message = trouble(try ClaudeTaskFields(["id": .string(id), name: value], adding: false))
            XCTAssertTrue(message.contains(words), "\(name): \(message)")
        }
        XCTAssertEqual(trouble(try ClaudeTaskFields(["title": "x"], adding: false)), "Give the task's id, from find_tasks.")
        XCTAssertEqual(trouble(try ClaudeTaskFields(["id": "7", "title": "x"], adding: false)),
                       "\"7\" is not a task's id. An id looks like 3F2504E0-4F89-41D3-9A0C-0305E82C3301, and find_tasks gives them.")
        XCTAssertTrue(trouble(try ClaudeTaskFields(["id": .string(id)], adding: false)).hasPrefix("Nothing to change: give one of title, description, add_to_description, due,"))
    }

    func testWordsAreAddedToADescription() throws {
        let read = try ClaudeTaskFields(["id": .string(id), "add_to_description": " Ask Dana.\nAnd Sam. "], adding: false)
        XCTAssertEqual(read.addToDescription, "Ask Dana.\nAnd Sam.")
        XCTAssertNil(read.description)
        XCTAssertEqual(read.names, ["add_to_description"])
        XCTAssertEqual(read.beyondASubtask, [], "a sub-task has a description")
        for nothing in ["", "  ", "none"] {
            XCTAssertEqual(trouble(try ClaudeTaskFields(["id": .string(id), "add_to_description": .string(nothing)], adding: false)), "add_to_description is empty: give the words to add, or leave it out.")
        }
        XCTAssertTrue(trouble(try ClaudeTaskFields(["id": .string(id), "add_to_description": "x", "description": "y"], adding: false)).hasPrefix("Give description or add_to_description, not both"))
        XCTAssertEqual(trouble(try ClaudeTaskFields(["title": "A", "add_to_description": "x"], adding: true)), "A new task has no description to add to: give it as description.")
        XCTAssertEqual(trouble(try ClaudeTaskFields(["id": .string(id), "append_description": "x"], adding: false)), "There is no field \"append_description\": here it is add_to_description.")
    }

    func testANewTaskHasATitleOrAText() throws {
        XCTAssertEqual(try ClaudeTaskFields("Buy milk tomorrow", adding: true).text, "Buy milk tomorrow", "a line alone is a text")
        XCTAssertEqual(try ClaudeTaskFields(["text": "Buy milk tomorrow"], adding: true).text, "Buy milk tomorrow")
        XCTAssertEqual(try ClaudeTaskFields(["title": "Buy milk tomorrow"], adding: true).title, "Buy milk tomorrow")
        XCTAssertEqual(trouble(try ClaudeTaskFields(["due": "tomorrow"], adding: true)), "add_tasks needs a title or a text for each task.")
        XCTAssertTrue(trouble(try ClaudeTaskFields(["title": "A", "text": "A"], adding: true)).hasPrefix("Give title or text, not both"))
        let long = try ClaudeTaskFields(["title": .string(String(repeating: "x", count: 700))], adding: true)
        XCTAssertEqual(long.title?.count, TaskLimits.titleCharacters)
        XCTAssertTrue(long.isTitleCut)
    }

    // MARK: A list's fields

    func testAListItemIsReadByItsKind() throws {
        let board = try ClaudeListFields(["kind": "Switchboard", "name": " Before Bed ", "cadence": "Weekly", "reset_time": "04:00", "reset_day": "Mon", "position": 2], deleting: false)
        XCTAssertEqual(board.kind, .switchboard)
        XCTAssertEqual(board.name, "Before Bed")
        XCTAssertEqual(board.cadence, .weekly)
        XCTAssertEqual(board.resetDay, 2)
        XCTAssertEqual(board.position, 2)
        XCTAssertEqual(try ClaudeListFields(["kind": "project", "name": "Trip"], deleting: false).kind, .group)
        let gone = try ClaudeListFields(["kind": "label", "id": .string(id)], deleting: true)
        XCTAssertEqual(gone.id?.uuidString, id)
        XCTAssertNil(gone.called)
        // By the name it has, as it is written in a filter too.
        for (kind, given, name) in [("group", "Work", "Work"), ("group", "#\"Two Words\"", "Two Words"), ("label", " @errand ", "errand"), ("filter", "#1 things", "#1 things"), ("switchboard", "Before Bed", "Before Bed")] {
            let read = try ClaudeListFields(["kind": .string(kind), "id": .string(given), "color": kind == "switchboard" ? .null : "red", "name": "New"], deleting: false)
            XCTAssertEqual(read.called, name)
            XCTAssertNil(read.id)
            XCTAssertFalse(read.isNew)
        }
        for (item, deleting, words) in [
            (["kind": "folder", "name": "x"], false, "kind is one of group, label, filter, switchboard."),
            (["name": "x"], false, "kind is one of"),
            (["kind": "group"], false, "A new Group needs a name."),
            (["kind": "filter", "name": "x"], false, "A new filter needs a query"),
            (["kind": "group", "name": " "], false, "A Group needs a name."),
            (["kind": "group", "name": "x", "query": "today"], false, "A Group has no query."),
            (["kind": "label", "name": "x", "position": 1], false, "Labels have no position"),
            (["kind": "switchboard", "name": "x", "color": "red"], false, "A Switchboard has no color."),
            (["kind": "switchboard", "name": "x", "cadence": "monthly"], false, "cadence is daily or weekly."),
            (["kind": "filter", "name": "x", "filter": "today"], false, "here it is query"),
            (["kind": "group", "id": .string(id)], false, "Nothing to change"),
            (["kind": "group"], true, "Give the Group's id, from get_overview, or its name."),
            (["kind": "switchboard", "name": "flipboard"], false, "“flipboard” can't be the name of a Switchboard: it means a switch that is on none."),
            (["kind": "group", "name": "None"], false, "“None” can't be a name: it means that there is none."),
            (["kind": "group", "name": "x", "newName": "y", "emoji": "z"], false, "There is no field \"newName\": here it is name. There is no field \"emoji\". The fields are kind,"),
            (["kind": "group", "id": .string(id), "name": "x"], true, "The fields are kind, id."),
        ] as [(JSONValue, Bool, String)] {
            let message = trouble(try ClaudeListFields(item, deleting: deleting))
            XCTAssertTrue(message.contains(words), "\(item): \(message)")
        }
    }

    // MARK: The names in a filter

    func testTheNamesInAFilter() throws {
        let names = try FilterQuery("(#Work | #\"Two Words\") & !@waiting & @Wait* & #Inbox & no labels & search: #Home").namesInIt
        XCTAssertEqual(names.groups, ["Work", "Two Words"])
        XCTAssertEqual(names.labels, ["waiting", "Wait*"])
        XCTAssertTrue(FilterQuery.isNamed("Waiting", by: "wait*"))
        XCTAssertFalse(FilterQuery.isNamed("Work", by: "Wor"))
    }

    /// "overdue, today" is "either" to whoever writes it, and "both" to HITList: nothing is ever both.
    func testACommaInAFilterIsFoundWhereItJoins() {
        for (filter, meant) in [("overdue, today", "overdue | today"), ("#Work,@errand , p1", "#Work |@errand  | p1"), ("(today, p1) & #A", "(today | p1) & #A")] {
            XCTAssertEqual(FilterQuery.withoutCommas(filter), meant)
            XCTAssertNil(FilterQuery.validate(meant), meant)
        }
        for filter in ["overdue | today", "#\"Milk, eggs\"", "\"a, b\"", "today &", ""] { XCTAssertNil(FilterQuery.withoutCommas(filter), filter) }
    }

    /// A task is in one Group at most, so "both" is nothing; with a wildcard two names may be one Group's.
    func testTwoGroupsAtOnce() throws {
        for (filter, groups) in [("#Work & #Home", ["#Work", "#Home"]), ("today & (#Work & p1) & #\"Two Words\"", ["#Work", "#\"Two Words\""]), ("p1 | (#A & #B & #a)", ["#A", "#B"]),
                                 ("#Inbox & #Work", ["#Inbox", "#Work"]), ("no project & #Work", ["#Inbox", "#Work"]), ("!(#A & #B)", ["#A", "#B"])] {
            XCTAssertEqual(try FilterQuery(filter).groupsAtOnce, groups, filter)
        }
        for filter in ["#Work | #Home", "#Work & @home", "#Work & #work", "#W* & #Work", "#Work & !#Home", "(#A | #B) & #C", "today"] { XCTAssertEqual(try FilterQuery(filter).groupsAtOnce, [], filter) }
    }

    func testASearchWithSignsBetweenItsWords() {
        for (search, filter) in [("milk | eggs", "search: milk | search: eggs"), ("milk|eggs", "search: milk | search: eggs"), ("oat milk || rye bread", "search: oat milk | search: rye bread"),
                                 ("salt & pepper", "search: salt & search: pepper"), ("| milk", "search: milk"), ("a | b & c", "search: a | search: b & search: c")] {
            XCTAssertEqual(FilterQuery.meant(bySearch: search), filter, search)
        }
        for search in ["R&D", "milk eggs", "Q&A today", "", "|", "&"] { XCTAssertNil(FilterQuery.meant(bySearch: search), search) }
    }

    func testWhichFiltersAskForDueDays() throws {
        for filter in ["today", "overdue & #Work", "!(p1 | due before: jan 5)", "7 days", "due after: today"] { XCTAssertTrue(try FilterQuery(filter).asksForDueDays, filter) }
        for filter in ["p1", "#Work & !@waiting", "no date", "created: today", "recurring", "search: today"] { XCTAssertFalse(try FilterQuery(filter).asksForDueDays, filter) }
    }

    func testTheLabelsTheRuleGoesBy() {
        let rule = ClaudeAccessRule(mode: .onlyShared, hiddenLabel: "private", sharedLabel: "For Claude")
        for name in ["Private", "@private", "pri vate", "for claude", "ForClaude"] { XCTAssertTrue(rule.goesBy(label: name), name) }
        for name in ["privately", "home", ""] { XCTAssertFalse(rule.goesBy(label: name), name) }
        XCTAssertTrue(rule.hides(label: "PRIVATE"))
        XCTAssertFalse(rule.hides(label: "For Claude"))
        XCTAssertFalse(ClaudeAccessRule(mode: .onlyShared, hiddenLabel: "mine", sharedLabel: "mine").hides(label: "mine"), "one name for both shares there")
    }
}
