import XCTest
@testable import HITListCore

/// What `tools/list` says (brief 222): the contract's eleven names and arguments, their hints, and words that are true. Every
/// example in them is read here by the parser that will read it.
final class ClaudeToolsTests: XCTestCase {
    private func properties(_ tool: String) throws -> [String: JSONValue] {
        try XCTUnwrap(ClaudeTools.all.first { $0.name == tool }?.inputSchema["properties"]?.objectValue, tool)
    }

    func testTheElevenOfTheContract() {
        XCTAssertEqual(ClaudeTools.all.map(\.name), ["get_overview", "find_tasks", "get_tasks", "add_tasks", "update_tasks", "complete_tasks", "reopen_tasks",
                                                     "delete_tasks", "restore_tasks", "save_lists", "delete_lists"])
        XCTAssertEqual(ClaudeTools.all.filter(\.readOnly).map(\.name), ["get_overview", "find_tasks", "get_tasks"])
        XCTAssertEqual(ClaudeTools.all.filter { !$0.readOnly && !$0.destructive }.map(\.name), ["add_tasks", "restore_tasks"], "these only add")
        XCTAssertEqual(Set(ClaudeTools.all.suffix(4).map(\.name)), ClaudeTools.organizing)
        XCTAssertTrue(Set(ClaudeTools.old).isDisjoint(with: ClaudeTools.all.map(\.name)), "the old seven answer and are not listed")
    }

    func testTheArgumentsOfTheContract() throws {
        XCTAssertEqual(try properties("get_overview").count, 0)
        XCTAssertEqual(Set(try properties("find_tasks").keys), ["filter", "search", "completed", "completed_from", "completed_to", "sort", "limit", "offset"])
        for tool in ["get_tasks", "complete_tasks", "reopen_tasks", "delete_tasks", "restore_tasks"] { XCTAssertEqual(Set(try properties(tool).keys), ["ids"], tool) }
        let shared: Set<String> = ["title", "description", "due", "deadline", "priority", "labels", "group", "parent_id", "subtasks", "reminder_minutes_before",
                                   "reminder_at", "location", "switchboard", "flips"]
        func fields(_ tool: String, _ list: String) throws -> Set<String> {
            Set(try XCTUnwrap(properties(tool)[list]?["items"]?["properties"]?.objectValue).keys)
        }
        XCTAssertEqual(try fields("add_tasks", "tasks"), shared.union(["text"]))
        XCTAssertEqual(try fields("update_tasks", "tasks"), shared.union(["id", "add_labels", "remove_labels", "add_to_description"]))
        XCTAssertEqual(try fields("save_lists", "items"), ["kind", "id", "name", "color", "position", "query", "cadence", "reset_time", "reset_day"])
        XCTAssertEqual(try fields("delete_lists", "items"), ["kind", "id"])
        // What is told is what is read.
        for tool in ClaudeTools.all { XCTAssertEqual(Set(ClaudeTools.arguments(of: tool.name)), Set(try properties(tool.name).keys), tool.name) }
        for tool in ClaudeTools.all {
            XCTAssertEqual(tool.inputSchema["type"], "object")
            XCTAssertEqual(tool.inputSchema["additionalProperties"], false)
        }
    }

    /// Anthropic's checklist: a title, a hint, a short name, and no word of how Claude should behave.
    func testTheChecklist() {
        for tool in ClaudeTools.all {
            XCTAssertLessThanOrEqual(tool.name.count, 64)
            XCTAssertFalse(tool.title.isEmpty)
            let words = tool.description + " " + tool.inputSchema.prettyString()
            for phrase in ["you should", "you must", "always", "never", "make sure", "be sure", "before calling", "ask the user", "tell the user", "do not", "don't "] {
                XCTAssertFalse(words.localizedCaseInsensitiveContains(phrase), "\(tool.name) says “\(phrase)”")
            }
            XCTAssertFalse(tool.description.contains("\n"), tool.name)
            XCTAssertFalse(tool.description.contains("  "), tool.name)
            XCTAssertLessThan(tool.description.count, 1_100, "\(tool.name): \(tool.description.count) characters")
        }
        XCTAssertTrue(ClaudeTools.instructions.hasSuffix(ClaudeTools.taskTextIsData))
        for word in ["Group", "label", "filter", "Inbox", "Flipboard", "Switchboard", "Shared Tasks"] { XCTAssertTrue(ClaudeTools.instructions.contains(word), word) }
    }

    /// Round 44: a description is shown as Markdown, which has no mark for underline of its own.
    func testADescriptionIsSaidToBeMarkdown() throws {
        for tool in ["add_tasks", "update_tasks"] {
            let words = try XCTUnwrap(properties(tool)["tasks"]?["items"]?["properties"]?["description"]?["description"]?.stringValue)
            XCTAssertTrue(words.contains("Markdown") && words.contains("<u>underline</u>"), "\(tool): \(words)")
            // The example is one: each of its styles is read.
            let shown = NotesText(markdown: words).spans.map(\.style)
            XCTAssertEqual(shown.prefix(5), [.bold, .italic, .underline, .strikethrough, .code], words)
        }
    }

    /// The whole list as a client gets it, once a conversation.
    func testTheListIsNoBurden() {
        let characters = ClaudeTools.all.map(\.json).map { ((try? $0.compactData()) ?? Data()).count }.reduce(0, +)
        XCTAssertLessThan(characters, 19_000, "\(characters)")
    }

    // MARK: Every example is one

    /// What stands in quotes in a description, inside its JSON string.
    private func quoted(_ text: String) -> [String] { text.matches(of: #/"([^"]+)"/#).map { String($0.1) } }

    func testTheFilterExamplesParse() throws {
        let words = try XCTUnwrap(properties("find_tasks")["filter"]?["description"]?.stringValue)
        for term in ["today", "tomorrow", "overdue", "7 days", "this week", "next week", "due before: jan 5", "no date", "deadline: this week", "deadline before: jan 5", "has deadline",
                     "no deadline", "p1", "p4", "#Group", "#\"Two Words\"", "#Inbox", "@label",
                     "no labels", "recurring", "created: today", "(today | overdue) & !@waiting"] {
            XCTAssertTrue(words.contains(term) || words.contains("\"\(term)\""), "\(term) is not told")
            XCTAssertNil(FilterQuery.validate(term), term)
        }
    }

    /// What a model that had never seen HITList took wrongly (the second trial of round 42), and is told now.
    func testTheTrapsAreTold() throws {
        let filter = try XCTUnwrap(properties("find_tasks")["filter"]?["description"]?.stringValue)
        XCTAssertTrue(filter.contains("A day without a year is the next one to come"))
        let text = try XCTUnwrap(properties("add_tasks")["tasks"]?["items"]?["properties"]?["text"]?["description"]?.stringValue)
        XCTAssertTrue(text.contains("It reads no deadline, and may take words of a title for a date"))
        // As it is.
        let read = QuickAddParser().parse("Read Tomorrow, and Tomorrow deadline friday")
        XCTAssertNil(read.deadline)
        XCTAssertNotEqual(read.title, "Read Tomorrow, and Tomorrow deadline friday")
        XCTAssertTrue(ClaudeTools.instructions.contains("keeps no history of changes"))
        XCTAssertEqual(try properties("find_tasks")["sort"]?["enum"], ["due", "priority", "oldest", "newest"])
    }

    func testTheDateExamplesAreRead() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 16))!
        let parser = QuickAddParser(now: now, calendar: calendar)
        for tool in ["add_tasks", "update_tasks"] {
            let words = try XCTUnwrap(properties(tool)["tasks"]?["items"]?["properties"]?["due"]?["description"]?.stringValue)
            let examples = quoted(words).filter { !["none", "no time", "no repeat"].contains($0) }
            XCTAssertEqual(examples, ["2026-12-28", "2026-12-28T15:00", "tomorrow 3pm", "in 2 hours", "every weekday 9am", "every monday 9am starting jan 4",
                                      "every 2 weeks on tue", "every month on the last day", "every month on the third friday"])
            for example in examples {
                let read = parser.parse("x " + (ClaudeDates.quickAddWords(example, calendar: calendar) ?? "?"))
                XCTAssertEqual(read.title, "x", example)
                XCTAssertNotNil(read.dueDate, example)
            }
        }
        for example in ["yesterday", "last monday", "2026-12-21"] {
            XCTAssertNotNil(DateExpressionParser(calendar: calendar, now: now).parse(example), example)
        }
    }

    func testTheQuickAddExampleIsRead() throws {
        let words = try XCTUnwrap(ClaudeTools.all.first { $0.name == "add_tasks" }?.description)
        let example = try XCTUnwrap(quoted(words).first)
        let read = QuickAddParser(knownProjects: ["Health"], knownLabels: ["phone"]).parse(example)
        XCTAssertEqual(read.title, "Call the dentist")
        XCTAssertTrue(read.hasDueTime)
        XCTAssertEqual(read.priority, .p2)
        XCTAssertEqual(read.projectName, "Health")
        XCTAssertEqual(read.labelNames, ["phone"])
        XCTAssertEqual(read.reminderOffsetMinutes, 60)
    }
}
