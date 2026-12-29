import Foundation

/// What a tool was given that it can't take, in words that say what to give instead (brief 222).
public struct ClaudeInputError: Error, Equatable, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
}

/// A call's arguments, read before anything is looked up or changed (brief 222). The names each tool takes are its schema's
/// (`ClaudeTools`), so what is described is what is read, and a name that is not there is said to be wrong, never passed
/// over: "Changed" would else be said of a field that nobody read.
public enum ClaudeArguments {
    /// The arguments of `tool` that were given. A null is a field left out: some clients send one for each they don't use.
    public static func given(_ arguments: [String: JSONValue], to tool: String) throws -> [String: JSONValue] {
        let names = ClaudeTools.arguments(of: tool)
        let given = arguments.filter { !$0.value.isNull }
        let strangers = given.keys.sorted().filter { !names.contains($0) }
        guard strangers.isEmpty else {
            let quoted = Self.quoted(strangers)
            guard !names.isEmpty else { throw ClaudeInputError("\(tool) takes no arguments: \(quoted) was given.") }
            // One task's fields given without the list round them are the commonest of these.
            let shape = ["tasks": " (a list with one object for each task)", "items": " (a list with one object for each)"]
            throw ClaudeInputError("\(tool) has no \(quoted): it takes \(names.map { $0 + (shape[$0] ?? "") }.joined(separator: ", ")).")
        }
        return given
    }

    /// "a", "b" or "c".
    static func quoted(_ names: [String]) -> String {
        let quoted = names.map { "\"\($0)\"" }
        guard quoted.count > 1 else { return quoted.first ?? "" }
        return quoted.dropLast().joined(separator: ", ") + " or " + (quoted.last ?? "")
    }

    /// The items of a batch, 1 to `ClaudeTools.maxItems` of them. A list written as a string of JSON, or one item without
    /// its brackets, is the list it means.
    public static func items(_ value: JSONValue?, of tool: String, _ name: String, _ what: String) throws -> [JSONValue] {
        guard let items = list(value) else {
            throw ClaudeInputError("\(tool) needs \"\(name)\": a list of 1 to \(ClaudeTools.maxItems) \(what).")
        }
        guard items.count <= ClaudeTools.maxItems else {
            throw ClaudeInputError("At most \(ClaudeTools.maxItems) \(what) to a call, and \(items.count) were given. Nothing was "
                + "changed: send them in several calls.")
        }
        return items
    }

    /// Nil for no list at all.
    static func list(_ value: JSONValue?) -> [JSONValue]? {
        switch value {
        case nil, .null: return nil
        case .array(let items): return items
        case .string(let text):
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            if trimmed.hasPrefix("[") || trimmed.hasPrefix("{"), let read = try? JSONValue.decode(Data(trimmed.utf8)) { return list(read) }
            return [value!]
        case let one?: return [one]
        }
    }

    /// An id as an answer gave it.
    public static func id(_ value: JSONValue?, of what: String = "task", from tool: String = ClaudeTools.findTasks) throws -> UUID {
        guard let text = value?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            throw ClaudeInputError("Give the \(what)'s id, from \(tool).")
        }
        guard let id = UUID(uuidString: text) else {
            throw ClaudeInputError("\"\(shown(text))\" is not a \(what)'s id. An id looks like 3F2504E0-4F89-41D3-9A0C-0305E82C3301, "
                + "and \(tool) gives them.")
        }
        return id
    }

    /// Words given, as an answer repeats them: never a page of them.
    public static func shown(_ text: String) -> String {
        let line = TaskLimits.singleLine(text)
        return line.count > 80 ? String(line.prefix(80)) + "…" : line
    }

    /// A list of names or titles: strings, one of them alone too. "none", alone, is none, as in every other field: it made a
    /// label called “none” of a task that was to have no label (the review of round 42).
    static func strings(_ value: JSONValue, _ name: String, example: String) throws -> [String] {
        let strings = (list(value) ?? []).map(\.stringValue)
        guard !strings.contains(nil) else { throw ClaudeInputError("\(name) is a list of names, e.g. \(example).") }
        let names = strings.compactMap { $0 }
        return names.count == 1 && ClaudeTaskFields.isNone(names[0]) ? [] : names
    }

    /// Label names, however they are listed: "home, errand" is two, as a label is one word.
    static func labels(_ value: JSONValue, _ name: String, example: String) throws -> [String] {
        if let text = value.stringValue, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw ClaudeInputError("\(name) is empty: give a list of names, [] or \"none\" for none, or leave \(name) out.")
        }
        return try strings(value, name, example: example).flatMap { given -> [String] in
            let parts = given.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            return parts.isEmpty ? [given] : parts
        }
    }
}

/// One task's fields as add_tasks and update_tasks are given them.
public struct ClaudeTaskFields: Equatable, Sendable {
    /// What a field is set to, or that what it holds goes ("none"). Not called `none`: on an optional that is nil.
    public enum Change<Value: Equatable & Sendable>: Equatable, Sendable {
        case set(Value)
        case removed

        public var value: Value? { if case .set(let value) = self { return value }; return nil }
    }

    /// The task to change. Nil for a new one.
    public var id: UUID?
    /// A line of quick add, for a new task.
    public var text: String?
    /// One line, cut to its limit.
    public var title: String?
    /// The title was longer than a task keeps.
    public var isTitleCut = false
    /// As given, its ends trimmed. An empty one is `isDescriptionEmpty`: it erases nothing.
    public var description: Change<String>?
    public var isDescriptionEmpty = false
    /// Words to put after the description a task has.
    public var addToDescription: String?
    public var due: Change<String>?
    public var deadline: Change<String>?
    public var priority: Int?
    public var labels: [String]?
    public var addLabels: [String] = []
    public var removeLabels: [String] = []
    /// A name or an id; none is the Inbox.
    public var group: Change<String>?
    public var parent: Change<UUID>?
    /// Titles, one line each.
    public var subtasks: [String] = []
    public var reminderMinutes: Change<Int>?
    public var reminderAt: Change<String>?
    public var location: Change<String>?
    /// A Switchboard's name or id, `onFlipboard`, or none.
    public var switchboard: Change<String>?
    public var flips: Int?
    /// The names of the fields given but the id, in order: for the sync log, and to tell a sub-task what it can't have.
    public private(set) var names: [String] = []
    /// The fields given as null: left alone, and said so where there was something to leave.
    public private(set) var nulls: [String] = []

    /// The fields given that a sub-task has no place for: it has a title, a description and the task it is under. One that says
    /// nothing (priority 4, an empty list) is passed over: nothing of it is lost.
    public var beyondASubtask: [String] {
        names.filter { name in
            switch name {
            case "title", "text", "description", "add_to_description", "parent_id": false
            case "priority": priority != 4
            case "labels": labels?.isEmpty != true
            case "add_labels": !addLabels.isEmpty
            case "remove_labels": !removeLabels.isEmpty
            case "subtasks": !subtasks.isEmpty
            default: true
            }
        }
    }

    /// `switchboard` for a switch that is on no Switchboard.
    public static let onFlipboard = "Flipboard"
    public static let maxSubtasks = 50
    public static let maxFlips = 10

    public init() {}

    /// Reads the item of a batch. `adding`: for add_tasks, whose item may be a line of quick add alone.
    public init(_ item: JSONValue, adding: Bool) throws {
        let tool = adding ? ClaudeTools.addTasks : ClaudeTools.updateTasks
        if adding, let line = item.stringValue {
            self.text = line
            names = ["text"]
            return
        }
        guard let object = item.objectValue else {
            throw ClaudeInputError("Each task is an object with " + (adding ? "a title or a text." : "an id and the fields to change."))
        }
        let given = object.filter { !$0.value.isNull }
        let known = ClaudeTools.taskFields(adding: adding)
        let strangers = given.keys.sorted().filter { !known.contains($0) }
        guard strangers.isEmpty else { throw ClaudeInputError(Self.unknown(strangers, adding: adding)) }
        names = given.keys.filter { $0 != "id" }.sorted()
        nulls = object.filter { $0.value.isNull && known.contains($0.key) }.keys.sorted()
        if !adding {
            id = try ClaudeArguments.id(given["id"])
            guard !names.isEmpty else {
                guard nulls.isEmpty else {
                    throw ClaudeInputError("Nothing to change: null leaves a field as it is, and \"none\" takes away what it holds.")
                }
                throw ClaudeInputError("Nothing to change: give one of \(known.filter { $0 != "id" }.joined(separator: ", ")).")
            }
        }

        text = try given["text"].map { try Self.text($0, "text") }
        if let value = given["title"] {
            let whole = TaskLimits.singleLine(try Self.text(value, "title")).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !whole.isEmpty else { throw ClaudeInputError("title is empty: a task needs a title.") }
            title = TaskLimits.clampedTitle(whole)
            isTitleCut = whole.count > TaskLimits.titleCharacters
        }
        if adding {
            guard text != nil || title != nil else { throw ClaudeInputError("\(tool) needs a title or a text for each task.") }
            guard text == nil || title == nil else {
                throw ClaudeInputError("Give title or text, not both: title is kept as written, text is read as quick add reads it.")
            }
        }
        if let value = given["description"] {
            let words = try Self.text(value, "description").trimmingCharacters(in: .whitespacesAndNewlines)
            isDescriptionEmpty = words.isEmpty
            if !words.isEmpty { description = Self.isNone(words) ? .removed : .set(words) }
        }
        if let value = given["add_to_description"] {
            guard given["description"] == nil else {
                throw ClaudeInputError("Give description or add_to_description, not both: the one replaces all of it, the other adds to it.")
            }
            let words = try Self.text(value, "add_to_description").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !words.isEmpty, !Self.isNone(words) else {
                throw ClaudeInputError("add_to_description is empty: give the words to add, or leave it out.")
            }
            addToDescription = words
        }
        due = try Self.words(given["due"], "due", "a date such as \"2026-12-28\" or \"tomorrow 3pm\"")
        deadline = try Self.words(given["deadline"], "deadline", "a day such as \"2026-12-28\" or \"friday\"")
        priority = try given["priority"].map(Self.priority)
        labels = try given["labels"].map { try ClaudeArguments.labels($0, "labels", example: "[\"home\", \"errand\"]") }
        addLabels = try given["add_labels"].map { try ClaudeArguments.labels($0, "add_labels", example: "[\"errand\"]") } ?? []
        removeLabels = try given["remove_labels"].map { try ClaudeArguments.labels($0, "remove_labels", example: "[\"errand\"]") } ?? []
        group = try Self.words(given["group"], "group", "a Group's name, or \"Inbox\"")
        if let value = given["parent_id"] {
            if let words = value.stringValue, Self.isNone(words) {
                parent = .removed
            } else {
                parent = .set(try ClaudeArguments.id(value, of: "parent task"))
            }
        }
        if let value = given["subtasks"] {
            let titles = try ClaudeArguments.strings(value, "subtasks", example: "[\"Book flights\", \"Pack\"]")
                .map { TaskLimits.clampedTitle(TaskLimits.singleLine($0)) }
            guard titles.count <= Self.maxSubtasks else {
                throw ClaudeInputError("At most \(Self.maxSubtasks) sub-tasks at a time, and \(titles.count) were given.")
            }
            guard !titles.contains("") else { throw ClaudeInputError("A sub-task needs a title: one of them is empty.") }
            subtasks = titles
        }
        reminderMinutes = try given["reminder_minutes_before"].map(Self.minutes)
        reminderAt = try Self.words(given["reminder_at"], "reminder_at", "a moment such as \"2026-12-28T09:00\" or \"tomorrow 9am\"")
        location = try Self.words(given["location"], "location", "a place").map { change in
            switch change {
            case .set(let place): .set(TaskLimits.clampedTitle(TaskLimits.singleLine(place)))
            case .removed: .removed
            }
        }
        switchboard = try Self.words(given["switchboard"], "switchboard", "a Switchboard's name, or \"\(Self.onFlipboard)\"")
        flips = try given["flips"].map { value in
            guard let flips = value.intValue, (1...Self.maxFlips).contains(flips) else {
                throw ClaudeInputError("flips is a number from 1 to \(Self.maxFlips).")
            }
            return flips
        }
    }

    // MARK: One value

    private static func text(_ value: JSONValue, _ name: String) throws -> String {
        guard let text = value.stringValue else { throw ClaudeInputError("\(name) must be text.") }
        return text
    }

    public static func isNone(_ words: String) -> Bool {
        words.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare("none") == .orderedSame
    }

    /// Words, or "none". Empty ones are refused: they may mean either.
    private static func words(_ value: JSONValue?, _ name: String, _ what: String) throws -> Change<String>? {
        guard let value else { return nil }
        let words = try text(value, name).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else {
            throw ClaudeInputError("\(name) is empty: give \(what), \"none\" to take it away, or leave \(name) out to keep it.")
        }
        return isNone(words) ? .removed : .set(words)
    }

    private static func priority(_ value: JSONValue) throws -> Int {
        let named = value.stringValue.flatMap { Int($0.lowercased().replacingOccurrences(of: "p", with: "")) }
        guard let priority = value.intValue ?? named, (1...4).contains(priority) else {
            throw ClaudeInputError("priority is a number from 1 (most urgent) to 4 (none).")
        }
        return priority
    }

    private static func minutes(_ value: JSONValue) throws -> Change<Int> {
        if let words = value.stringValue, isNone(words) { return .removed }
        guard let minutes = value.intValue, (0...525_600).contains(minutes) else {
            throw ClaudeInputError("reminder_minutes_before is a number of minutes, 0 for the time itself, or \"none\".")
        }
        return .set(minutes)
    }

    // MARK: Names that are not there

    /// What another list calls a field, in small letters without "_", and what it is called here.
    private static let elsewhere: [String: String] = [
        "taskid": "id", "content": "title", "name": "title", "task": "title", "summary": "title",
        "notes": "description", "note": "description", "body": "description", "details": "description",
        "appenddescription": "add_to_description", "appendtodescription": "add_to_description", "adddescription": "add_to_description",
        "duedate": "due", "duestring": "due", "duedatetime": "due", "date": "due", "when": "due", "start": "due", "startdate": "due",
        "time": "due", "repeat": "due", "repeats": "due", "recurrence": "due", "recurring": "due", "rrule": "due",
        "deadlinedate": "deadline",
        "project": "group", "projectid": "group", "projectname": "group", "groupid": "group", "groupname": "group", "list": "group",
        "label": "labels", "tags": "labels", "tag": "labels", "labelids": "labels",
        "parent": "parent_id", "parentid": "parent_id", "children": "subtasks", "checklist": "subtasks",
        "reminder": "reminder_minutes_before or reminder_at", "reminders": "reminder_minutes_before or reminder_at",
        "remindat": "reminder_at", "place": "location", "board": "switchboard", "p": "priority",
    ]

    /// What another list has and HITList has not. Never read as something else: a "section" taken for a Group would move the task
    /// out of the one it is in.
    private static let absent: [String: String] = [
        "section": "sections: a label can stand for one", "sectionid": "sections: a label can stand for one",
        "sectionname": "sections: a label can stand for one", "duration": "durations: the description can say how long it takes",
        "durationunit": "durations", "assignee": "assignees: the list is one person's", "assigneeid": "assignees: the list is one person's",
        "responsibleuser": "assignees: the list is one person's", "comment": "comments: the description holds notes",
        "comments": "comments: the description holds notes",
    ]

    /// What is said of names that are no fields here: of all of them at once, so that one more call is enough.
    static func unknown(_ names: [String], adding: Bool) -> String {
        var words: [String] = [], strangers: [String] = []
        for name in names {
            let plain = name.lowercased().filter { $0 != "_" && $0 != "-" }
            if let other = elsewhereDone(name, plain, adding: adding) {
                if !words.contains(other) { words.append(other) }
            } else if let here = elsewhere[plain] {
                words.append("There is no field \"\(name)\": here it is \(here).")
            } else {
                strangers.append(name)
            }
        }
        if !strangers.isEmpty {
            let fields = ClaudeTools.taskFields(adding: adding).joined(separator: ", ")
            words.append("There is no field \(ClaudeArguments.quoted(strangers)). The fields are \(fields).")
        }
        return words.joined(separator: " ")
    }

    /// What is done by another tool, or not at all.
    private static func elsewhereDone(_ name: String, _ plain: String, adding: Bool) -> String? {
        switch (plain, adding) {
        case ("id", true): return "A new task gets its id when it is added: use \(ClaudeTools.updateTasks) to change the one with this id."
        case ("removelabels", true): return "A new task has no labels to take off: remove_labels is for \(ClaudeTools.updateTasks)."
        case ("addtodescription", true), ("appenddescription", true), ("appendtodescription", true), ("adddescription", true):
            return "A new task has no description to add to: give it as description."
        case ("text", false): return "text is for \(ClaudeTools.addTasks): give the fields to change by their names."
        case ("completed", _), ("done", _), ("iscompleted", _), ("checked", _), ("status", _):
            return "There is no field \"\(name)\": \(ClaudeTools.completeTasks) and \(ClaudeTools.reopenTasks) do that."
        case ("order", _), ("childorder", _), ("position", _):
            return "The order of tasks sorted by hand is the user's own: it can't be read or set here."
        default: return absent[plain].map { "HITList has no \($0)." }
        }
    }
}
