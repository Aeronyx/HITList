import Foundation
import SwiftData
import HITListCore

/// Runs the connector's tools on the app's main context, through `TaskActions`, as a tap would.
/// The privacy rule comes first: every tool works on the visible tasks only, so a hidden task can't be
/// listed, counted, searched, read, completed or changed, and asking for one by id gets the same answer
/// as an id that never existed. Task ids are the snapshot JSON's (`TaskItem.id`).
///
/// This file holds what they share and the seven tools of 0.6.0 to 1.0.0 (brief 43), which Ask HITList is made of and which
/// still answer to their names. The eleven of brief 222 are in the files beside it: `+Finding`, `+Changing`, `+Completing`,
/// `+Organizing`, and `+Rows`, how a task is told.
@MainActor
struct ClaudeToolHandler {
    let context: ModelContext
    let rule: ClaudeAccessRule
    /// The moment Claude asked: "tomorrow" is the day after it, and what is done is done as of then. For a call that waited to
    /// be answered (ROUND-42's `askedAt`) whoever runs it sets that moment.
    var now: Date = Date()
    var calendar: Calendar = .current
    var weekStart: Int = Preferences.weekStartWeekday()
    /// Each write, for the sync log: a message and fields (ids, never task text).
    var log: (_ message: String, _ fields: [String: String]) -> Void = { _, _ in }
    /// After any write (reminders are rescheduled).
    var didWrite: () -> Void = {}
    /// After a completion, so the app can offer its Undo toast.
    var didComplete: (CompletedTask) -> Void = { _ in }
    /// "Let Claude delete and organize", which the last four of the eleven tools need (`ClaudeSettings.mayOrganize`).
    var mayOrganize = false
    /// What delete_tasks deleted here, for restore_tasks.
    var deleted: ClaudeDeletedTasks = .live
    /// When a call by way of the relay came to this device (`wasAsked`): later than `now`, when it was asked, by what it had to wait.
    var cameAt: Date?
    /// A reminder that fell due while its change waited (`remindIfMissed`).
    var remindLate: (NotificationPlan.Arrival) -> Void = { _ in }

    struct ToolError: Error {
        let message: String
        /// What helps with every trouble of the kind, and is said once in an answer (`batch`).
        let help: String?
        init(_ message: String, help: String? = nil) { (self.message, self.help) = (message, help) }
        static let noTask = ToolError("No task with that id. List tasks to get current ids.")
        static let onlySyntax = ToolError("That text is all syntax: give the task a title too.")
        static let alreadyFlipped = ToolError("That Flipboard switch is already done for now.")
        static let sharedTasks = ToolError("Shared tasks can't be added or filed from here: the user does that in HITList. Nothing changed.")
        static let notOnlyADate = ToolError("due is a date and nothing else: give a priority, labels or a Group in their own fields. Nothing changed.")

        // The eleven tools' (brief 222).
        static let noTaskThere = ToolError("No task with that id. find_tasks gives the ids there are.")
        static let dateAndMore = ToolError("due is a date and nothing else: priority, labels and group are fields of their own.")
        static let reminderWithoutATime = ToolError("reminder_minutes_before counts from a due time, and the task has none: give due a "
            + "time, such as \"tomorrow 3pm\", or use reminder_at.")
        static let parentIsCompleted = ToolError("The task it would go under is completed: reopen_tasks opens that again first.")
        static let staysASubtask = ToolError("HITList can't turn a sub-task into a task of its own: add_tasks can add one with its "
            + "title, and the sub-task be completed or deleted.")
        static let flipsWithoutASwitch = ToolError("flips is for a Flipboard switch: give switchboard too, a Switchboard's name or "
            + "\"Flipboard\".")
        static let switchBothWays = ToolError("switchboard and the label @flipboard say opposite things here: one puts it on the "
            + "Flipboard, the other takes it off. Give one of them.")
        static let switchHasNoDay = ToolError("A Flipboard switch is due by its repeat, and moves on when it is flipped (complete_tasks), "
            + "so due takes no day for it: only a repeat and a time, such as \"every 3 days\" or \"every day 9pm\".")
        static let switchNeedsItsRepeat = ToolError("A Flipboard switch keeps its repeat: switchboard \"none\" takes it off the "
            + "Flipboard, and then its date and repeat can go.")
        static let notAllowed = ToolError("The user has not allowed Claude to delete and organize on this device. They can allow it in "
            + "HITList: Settings, Claude, \"Let Claude delete and organize\". Nothing was changed.")

        static func noList(_ kind: ClaudeListFields.Kind) -> ToolError {
            ToolError("No \(kind.word) with that id. get_overview gives those there are.")
        }
    }

    /// Said in a reply's `description_cut` when a description was longer than a task keeps (brief 200, review round 1,
    /// finding 8), so Claude never tells the person the whole of it was saved.
    static let descriptionCut = "The description was longer than HITList keeps, so only its first 100,000 characters were saved."

    func call(_ tool: String, _ arguments: [String: JSONValue]) -> MCPToolResult {
        do {
            if !Self.questions.contains(tool) { try settle() }
            switch tool {
            case ClaudeTools.getOverview: return try getOverview(arguments)
            case ClaudeTools.findTasks: return try findTasks(arguments)
            case ClaudeTools.getTasks: return try getTasks(arguments)
            case ClaudeTools.addTasks: return try addTasks(arguments)
            case ClaudeTools.updateTasks: return try updateTasks(arguments)
            case ClaudeTools.completeTasks: return try completeTasks(arguments)
            case ClaudeTools.reopenTasks: return try reopenTasks(arguments)
            case ClaudeTools.deleteTasks: return try deleteTasks(arguments)
            case ClaudeTools.restoreTasks: return try restoreTasks(arguments)
            case ClaudeTools.saveLists: return try saveLists(arguments)
            case ClaudeTools.deleteLists: return try deleteLists(arguments)
            case ClaudeTools.listTasks: return try listTasks(arguments)
            case ClaudeTools.getTask: return .json(json(try task(arguments["id"]), full: true))
            case ClaudeTools.addTask: return try kept { try addTask(arguments) }
            case ClaudeTools.completeTask: return try completeTask(arguments)
            case ClaudeTools.updateTask: return try kept { try updateTask(arguments) }
            case ClaudeTools.listGroups: return try listGroups()
            case ClaudeTools.listLabels: return try listLabels()
            default: return .error("Unknown tool: \(tool)")
            }
        } catch {
            return .error(Self.message(of: error))
        }
    }

    // MARK: What is said is what is stored

    /// The tools that change nothing.
    private static let questions: Set<String> = [ClaudeTools.getOverview, ClaudeTools.findTasks, ClaudeTools.getTasks, ClaudeTools.listTasks, ClaudeTools.getTask,
                                                 ClaudeTools.listGroups, ClaudeTools.listLabels]

    /// What the person has pending goes in first, as autosave would have it a moment later: from here on all that is pending is
    /// Claude's, and can be taken back.
    private func settle() throws {
        guard context.hasChanges else { return }
        do { try context.save() } catch { throw ToolError("HITList can't save on this device just now, so nothing was changed: \(error.localizedDescription)") }
    }

    /// Does a call's work and saves it once, or takes all of it back. The app's own actions keep a save that failed to themselves: a
    /// view shows what is in memory, and the next save stores it. An answer said "completed" of what was not stored, and "couldn't" of
    /// a task that was stored after all with the next save, beside the one Claude then added again (the review of round 42).
    func kept<T>(_ work: () throws -> T) throws -> T {
        do {
            let result = try TaskActions.savingOnce(work)
            if context.hasChanges { try context.save() }
            return result
        } catch {
            if context.hasChanges {
                // New rows by hand first: a `rollback` alone leaves them on the Group they were put in, and the next save writes them as
                // blank tasks (`TodoistImporter`).
                for model in context.insertedModelsArray { context.delete(model) }
                context.rollback()
            }
            throw error
        }
    }

    static func message(of error: Error) -> String {
        switch error {
        case let error as ToolError: error.help.map { error.message + " " + $0 } ?? error.message
        case let error as ClaudeInputError: error.message
        default: "HITList couldn't do that: \(error.localizedDescription)"
        }
    }

    // MARK: Visibility

    static func labelNames(_ task: TaskItem) -> [String] { (task.labels ?? []).map(\.name) }

    func isVisible(_ task: TaskItem) -> Bool {
        rule.isVisible(task, labelNames: Self.labelNames, parent: { $0.parent })
    }

    /// Every task Claude may see, subtasks included; `openOnly` leaves the completed ones in the store, most of it after
    /// an import, unread. What the rule asks of each, and a row says, comes in the same fetch.
    func visibleTasks(openOnly: Bool = false) throws -> [TaskItem] {
        var wanted = FetchDescriptor<TaskItem>()
        if openOnly {
            wanted.predicate = #Predicate { !$0.isCompleted }
            wanted.relationshipKeyPathsForPrefetching = [\.labels, \.parent, \.project, \.subtasks]
        }
        return rule.visible(try context.fetch(wanted), labelNames: Self.labelNames, parent: { $0.parent })
    }

    /// The tasks Claude may see that were completed at `moment` or later, by whoever completed them, the last one first.
    func visibleTasks(doneSince moment: Date) throws -> [TaskItem] {
        var wanted = FetchDescriptor<TaskItem>(predicate: #Predicate { $0.isCompleted }, sortBy: [SortDescriptor(\.completedAt, order: .reverse)])
        // More than anyone completes in the hour this is asked for.
        wanted.fetchLimit = 300
        let done = try context.fetch(wanted).filter { $0.completedAt.map { $0 >= moment } ?? false }
        return rule.visible(done, labelNames: Self.labelNames, parent: { $0.parent })
    }

    /// The visible task with this id; a hidden one is "no task", exactly like a missing one.
    func task(_ argument: JSONValue?) throws -> TaskItem {
        guard let text = argument?.stringValue?.trimmingCharacters(in: .whitespaces), let id = UUID(uuidString: text) else {
            throw ToolError("Give the task's id: a UUID from list_tasks.")
        }
        let matches = try context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id }))
        guard let task = matches.first(where: isVisible) else { throw ToolError.noTask }
        return task
    }

    // MARK: Reading

    private func listTasks(_ arguments: [String: JSONValue]) throws -> MCPToolResult {
        let filter = arguments["filter"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var source = filter.isEmpty ? "all" : filter
        if arguments["include_completed"]?.boolValue == true { source = "(\(source)) & (completed | !completed)" }
        let query: FilterQuery
        do {
            query = try FilterQuery(source, calendar: calendar, now: now)
        } catch let error as FilterQueryError {
            throw ToolError("The filter didn't parse: \(error.message). Example: \"(today | overdue) & p1\" or \"#Work & 7 days\".")
        }
        // `apply` leaves out subtasks (they come inside their task) and completed tasks unless asked.
        // Claude sees every Flipboard switch, green ones too, as the task it is (brief 59).
        let matched = query.apply(to: try visibleTasks(openOnly: !query.mentionsCompleted), now: now, calendar: calendar, flipboardRule: false)
        let limit = min(max(arguments["limit"]?.intValue ?? ClaudeTools.defaultLimit, 1), ClaudeTools.maxLimit)
        let shown = matched.prefix(limit)
        return .json([
            "today": .string(dayString(now)),
            "filter": .string(filter.isEmpty ? "(every open task)" : filter),
            "total": .int(matched.count),
            "returned": .int(shown.count),
            "tasks": .array(shown.map { json($0, full: false) }),
        ])
    }

    private func listGroups() throws -> MCPToolResult {
        let visible = try visibleTasks()
        let visibleIDs = Set(visible.map(\.persistentModelID))
        let projects = try context.fetch(FetchDescriptor<Project>()).sorted { ($0.sortOrder, $0.name) < ($1.sortOrder, $1.name) }
        var groups: [JSONValue] = [["name": "Inbox", "open_tasks": .int(visible.filter { $0.project == nil && Self.isOpenRow($0) }.count)]]
        for project in projects {
            let tasks = project.tasks ?? []
            guard rule.showsContainer(holding: tasks, labelNames: Self.labelNames, parent: { $0.parent }) else { continue }
            let open = tasks.filter { visibleIDs.contains($0.persistentModelID) && Self.isOpenRow($0) }.count
            groups.append(["name": .string(project.name), "open_tasks": .int(open)])
        }
        return .json(["groups": .array(groups)])
    }

    private func listLabels() throws -> MCPToolResult {
        let visibleIDs = Set(try visibleTasks().map(\.persistentModelID))
        let labels = try context.fetch(FetchDescriptor<TaskLabel>()).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        var out: [JSONValue] = []
        for label in labels {
            let tasks = label.tasks ?? []
            guard rule.showsContainer(holding: tasks, labelNames: Self.labelNames, parent: { $0.parent }) else { continue }
            let open = tasks.filter { visibleIDs.contains($0.persistentModelID) && Self.isOpenRow($0) }.count
            out.append(["name": .string(label.name), "open_tasks": .int(open)])
        }
        return .json(["labels": .array(out)])
    }

    /// An open task in its own right (what a list counts).
    private static func isOpenRow(_ task: TaskItem) -> Bool { !task.isCompleted && task.parent == nil }

    // MARK: Writing

    private func addTask(_ arguments: [String: JSONValue]) throws -> MCPToolResult {
        let text = TaskLimits.singleLine(arguments["text"]?.stringValue ?? "")
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { throw ToolError("add_task needs text: the task's title and any quick-add syntax.") }
        let lists = try lists()
        var parsed = try quickAdd(text, lists)
        // On the card "#Shared" is Shared Tasks, which the people in it see. A task from here is the person's alone.
        guard !isSharedTasks(parsed.projectName, lists) else { throw ToolError.sharedTasks }
        let unseen = unseenNames(of: parsed, lists)
        parsed.labelNames = asTheyAreSpelled(rule.labelsKeepingAccess(parsed.labelNames), lists)
        let task = try TaskActions.create(from: parsed, defaultProject: nil, defaultLabel: nil, in: context)
        var cut = false
        if let notes = arguments["description"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !notes.isEmpty {
            // Cut to the limit as every other way in is (brief 200): a pasted document never makes a record too big to sync.
            task.notes = TaskLimits.clampedNotes(notes)
            cut = task.notes.count < notes.count
            task.touch() // brief 143: the notes carry their own moment
        }
        try context.save()
        log("Claude added a task", ["tool": ClaudeTools.addTask, "task": task.id.uuidString])
        didWrite()
        var reply: [String: JSONValue] = ["added": json(task, full: true)]
        if cut { reply["description_cut"] = .string(Self.descriptionCut) }
        if !unseen.isEmpty { reply["not_seen_before"] = .array(unseen.map { .string($0) }) }
        if !isVisible(task) {
            reply["note"] = .string("It carries @\(rule.hiddenLabel), so it is hidden from you from now on.")
        }
        return .json(.object(reply))
    }

    /// "#1042", the punctuation of its sentence after it or not. In quotes ("#"2027"") it is a name.
    static func isANumber(_ token: String) -> Bool {
        token.wholeMatch(of: #/#\d+[.,;:!?)]*/#) != nil
    }

    /// Whether a Group, a label or a Switchboard with these tasks is one Claude may know of: it has none, or one Claude sees.
    func isSeen(_ tasks: [TaskItem]?) -> Bool {
        rule.showsContainer(holding: tasks ?? [], labelNames: Self.labelNames, parent: { $0.parent })
    }

    /// The Groups and labels there are as a call finds them, and which of them Claude may know of: read once, however many
    /// tasks the call has, and only of those that are asked about. What the call makes is added to them (`learn`).
    @MainActor
    final class Lists {
        private(set) var groups: [Project]
        private(set) var labels: [TaskLabel]
        private var seen: [UUID: Bool] = [:]
        private let isSeen: ([TaskItem]?) -> Bool

        init(groups: [Project], labels: [TaskLabel], isSeen: @escaping ([TaskItem]?) -> Bool) {
            self.groups = groups
            self.labels = labels
            self.isSeen = isSeen
        }

        func isSeen(_ group: Project) -> Bool { known(group.id) { group.tasks } }
        func isSeen(_ label: TaskLabel) -> Bool { known(label.id) { label.tasks } }

        private func known(_ id: UUID, _ tasks: () -> [TaskItem]?) -> Bool {
            if let known = seen[id] { return known }
            let known = isSeen(tasks())
            seen[id] = known
            return known
        }

        /// `task` was written to: its Group and labels may be new, and with a task Claude sees they are ones it may know of.
        func learn(_ task: TaskItem, isVisible: Bool) {
            if let group = task.project {
                if !groups.contains(where: { $0.id == group.id }) { groups.append(group) }
                if isVisible { seen[group.id] = true }
            }
            for label in task.labels ?? [] {
                if !labels.contains(where: { $0.id == label.id }) { labels.append(label) }
                if isVisible { seen[label.id] = true }
            }
        }
    }

    func lists() throws -> Lists {
        Lists(groups: try context.fetch(FetchDescriptor<Project>()), labels: try context.fetch(FetchDescriptor<TaskLabel>()),
              isSeen: isSeen)
    }

    /// Label names as the person's own labels spell them, where there is one ("NotforClaude" → "Not for Claude"), so that no
    /// second label is made of the same words. Of a label Claude sees no task of, nothing more is told than before.
    func asTheyAreSpelled(_ names: [String], _ lists: Lists) -> [String] {
        var kept = Set<String>()
        return names.map { name in
            if let own = lists.labels.first(where: { Self.isSame($0.name, name) }) { return own.name }
            let isTold = rule.goesBy(label: name)
            return lists.labels.first { ClaudeAccessRule.isSameLabel($0.name, name) && (isTold || lists.isSeen($0)) }?.name ?? name
        }.filter { kept.insert($0.lowercased()).inserted }
    }

    static func isSame(_ a: String, _ b: String?) -> Bool { b.map { a.caseInsensitiveCompare($0) == .orderedSame } ?? false }

    /// The Group and labels of a new task that Claude could not know of ("#Home", "@post"): made now, or there with
    /// nothing but hidden tasks in them. Which of the two is not told apart. The labels the rule itself goes by are left
    /// out. As they are spelled where they exist.
    func unseenNames(of parsed: QuickAddResult, _ lists: Lists) -> [String] {
        var names: [String] = []
        if let name = parsed.projectName, !InboxGroup.isNamed(name, groups: lists.groups.map(\.name)) {
            let own = lists.groups.first { Self.isSame($0.name, name) }
            if own.map({ !lists.isSeen($0) }) ?? true { names.append("#" + (own?.name ?? name)) }
        }
        for name in parsed.labelNames where !rule.goesBy(label: name) {
            let own = lists.labels.first { Self.isSame($0.name, name) }
            if own.map({ !lists.isSeen($0) }) ?? true { names.append("@" + (own?.name ?? name)) }
        }
        return names
    }

    private func completeTask(_ arguments: [String: JSONValue]) throws -> MCPToolResult {
        let task = try self.task(arguments["id"]), (completion, undo) = try kept { try complete(task) }
        log("Claude completed a task", ["tool": ClaudeTools.completeTask, "task": task.id.uuidString])
        didWrite()
        didComplete(undo)
        var reply: [String: JSONValue]
        switch completion {
        case .done: reply = ["completed": true]
        case .moved:
            reply = ["completed": false, "repeats": true, "next_due": dueJSON(task) ?? .null,
                     "note": "A repeating task moves to its next date instead of being marked done."]
        case .flipped, .counted:
            reply = ["completed": false, "flipped": true, "repeats": true, "next_due": dueJSON(task) ?? .null,
                     "note": "A Flipboard switch is flipped to done for now instead of being marked done."]
        }
        if case .counted(let flips, let target) = completion {
            reply["flips"] = .string("\(flips) of \(target)")
            reply["note"] = "This Flipboard switch takes several flips: one more is counted, and it is still due."
        }
        reply["task"] = json(task, full: false)
        return .json(.object(reply))
    }

    private func updateTask(_ arguments: [String: JSONValue]) throws -> MCPToolResult {
        let task = try self.task(arguments["id"])
        let fields = Set(arguments.keys).subtracting(["id"])
        guard !fields.isEmpty else { throw ToolError("Nothing to change: give title, description, due, priority, labels or group.") }
        if task.isSubtask, !fields.isSubset(of: ["title", "description", "clear_description"]) {
            throw ToolError("A subtask has only a title and a description; its date, priority, labels and Group are its task's.")
        }
        // Check everything before changing anything, so a bad field changes nothing.
        let title = try arguments["title"].map { value -> String in
            let title = TaskLimits.clampedTitle(TaskLimits.singleLine(value.stringValue ?? ""))
            guard !title.isEmpty else { throw ToolError("A task needs a title.") }
            return title
        }
        let clearNotes = try arguments["clear_description"].map { value -> Bool in
            guard let clear = value.boolValue else { throw ToolError("clear_description is true or false.") }
            return clear
        } ?? false
        var notesCut = false
        var notes = try arguments["description"].map { value -> String in
            guard let text = value.stringValue else { throw ToolError("description must be text.") }
            let whole = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let kept = TaskLimits.clampedNotes(whole)
            notesCut = kept.count < whole.count
            return kept
        }
        // Brief 159: no undo here, so words are erased only when asked for in so many words.
        if clearNotes {
            guard notes == nil else { throw ToolError("Give a description or clear_description, not both.") }
            notes = ""
        } else if notes == "", !task.notes.isEmpty {
            throw ToolError("That would erase the task's description, and HITList can't undo it. If the user asked for it gone, send clear_description: true.")
        }
        let due = try arguments["due"].map(parseDue)
        let priority = try arguments["priority"].map { value -> Int in
            guard let p = value.intValue ?? value.stringValue.flatMap({ Int($0.lowercased().replacingOccurrences(of: "p", with: "")) }),
                  (1...4).contains(p) else { throw ToolError("priority is 1 (most urgent) to 4 (none).") }
            return p
        }
        let labelNames = try arguments["labels"].map { value -> [String] in
            guard let items = value.arrayValue else { throw ToolError("labels is a list of names, e.g. [\"home\", \"errand\"].") }
            let names = items.compactMap(\.stringValue).map { ClaudeAccessRule.normalized($0, fallback: "") }.filter { !$0.isEmpty }
            return asTheyAreSpelled(rule.labelsKeepingAccess(names), try lists())
        }
        let groupName = try arguments["group"].map { value -> String? in
            guard let name = value.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) else { throw ToolError("group is a Group's name.") }
            let bare = name.hasPrefix("#") ? String(name.dropFirst()) : name
            guard !bare.isEmpty else { return nil }
            // The Inbox is no Group, and a task of the person's own can't be filed under Shared Tasks.
            let known = try context.fetch(FetchDescriptor<Project>()).filter { InboxGroup.isNamed($0.name, groups: []) || isSeen($0.tasks) }
            switch SharedTasksGroup.resolve(bare, groups: known.map(\.name)) {
            case nil: return nil
            case .sharedTasks: throw ToolError.sharedTasks
            case .group(let name): return name
            }
        }

        var previous: [String: JSONValue] = [:]
        if let title, title != task.title { previous["title"] = .string(task.title) }
        if let notes, notes != task.notes, !task.notes.isEmpty { previous["description"] = .string(task.notes) }
        if let title { task.title = title }
        if let notes { task.notes = notes }
        if let due {
            task.dueDate = due.date
            task.hasDueTime = due.date != nil && due.hasTime
            if let rule = due.recurrence { task.recurrenceRule = rule } else if due.date == nil { task.recurrence = nil }
            TaskActions.syncRepeatTime(of: task)
            // A reminder before the due time leans on the time (brief 127): with none it has nothing to count from,
            // and stored it would come back the day a time is set again. One typed in the phrase is read.
            if !task.hasDueTime { task.reminderOffsetMinutes = nil }
            // Zero ("!at time of task") is kept: at the time, the task's own (the review of brief 175).
            if let minutes = due.reminderOffsetMinutes { task.reminderOffsetMinutes = max(0, minutes) }
            if let at = due.reminderDate { task.reminderDate = at }
        }
        if let priority { task.priority = priority }
        if let labelNames {
            var labels: [TaskLabel] = []
            for name in labelNames where !labels.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                labels.append(try TaskActions.findOrCreateLabel(named: name, in: context))
            }
            task.labels = labels
        }
        task.touch()
        if let groupName {
            TaskActions.setProject(try groupName.map { try TaskActions.findOrCreateProject(named: $0, in: context) }, of: task, in: context)
        }
        try context.save()
        log("Claude changed a task", ["tool": ClaudeTools.updateTask, "task": task.id.uuidString,
                                      "fields": fields.sorted().joined(separator: ",")])
        didWrite()
        var reply: [String: JSONValue] = ["updated": json(task, full: true)]
        if notesCut { reply["description_cut"] = .string(Self.descriptionCut) }
        if !previous.isEmpty { reply["previous"] = .object(previous) }
        if !isVisible(task) {
            reply["note"] = .string("It now carries @\(rule.hiddenLabel), so it is hidden from you from now on.")
        }
        return .json(.object(reply))
    }

    struct Due {
        var date: Date?
        var hasTime: Bool
        var recurrence: RecurrenceRule?
        /// A reminder typed in the phrase ("fri 6pm !30mb", "fri !15m"): read as quick add reads it.
        var reminderOffsetMinutes: Int? = nil
        var reminderDate: Date? = nil
    }

    /// A date phrase as quick add reads it ("friday 5pm", "every weekday 9am"), or "none" / "" to clear.
    func parseDue(_ value: JSONValue) throws -> Due {
        guard let phrase = value.isNull ? "" : value.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            throw ToolError("due is a date phrase such as \"tomorrow 3pm\", or \"none\".")
        }
        if ["", "none", "no date", "clear", "remove"].contains(phrase.lowercased()) { return Due(date: nil, hasTime: false) }
        let parser = QuickAddParser(now: now, calendar: calendar, weekStart: weekStart)
        let parsed = parser.parse("x " + phrase)
        let kinds = Set(parsed.tokens.filter { !$0.isSuperseded }.map(\.kind))
        let isADate = parsed.dueDate != nil && !kinds.isDisjoint(with: [.date, .time, .recurrence])
        // "friday #Home p1": the Group and the priority were read, dropped and never spoken of (brief 216, second round).
        if isADate, !kinds.isDisjoint(with: [.project, .label, .priority]) { throw ToolError.notOnlyADate }
        guard let date = parsed.dueDate, isADate, parsed.title == "x" else {
            throw ToolError("Couldn't read \"\(phrase)\" as a date. Try \"tomorrow\", \"fri 5pm\", \"jan 6\", \"in 3 days\" or \"every monday\".")
        }
        return Due(date: date, hasTime: parsed.hasDueTime, recurrence: parsed.recurrence,
                   reminderOffsetMinutes: parsed.reminderOffsetMinutes, reminderDate: parsed.reminderDate)
    }

    /// Whether `task` is on `due` already, so that moving it there would change nothing.
    func isAlready(_ task: TaskItem, on due: Due) -> Bool {
        guard due.reminderOffsetMinutes == nil, due.reminderDate == nil else { return false }
        guard let date = due.date else { return task.dueDate == nil && task.recurrence == nil }
        guard let now = task.dueDate, task.hasDueTime == due.hasTime else { return false }
        if let rule = due.recurrence, rule.displayText != task.recurrenceRule?.displayText { return false }
        return due.hasTime ? now == date : calendar.isDate(now, inSameDayAs: date)
    }

    // MARK: JSON for Claude

    /// A task as Claude sees it. The list form keeps the description to its first 200 characters and the
    /// subtasks to a count; the full form has both in full.
    func json(_ task: TaskItem, full: Bool) -> JSONValue {
        var out: [String: JSONValue] = [
            "id": .string(task.id.uuidString),
            "title": .string(task.title),
            "priority": .int(task.priority),
            "group": .string(task.project?.name ?? "Inbox"),
            "labels": .array(task.labelList.map { .string($0.name) }),
            "completed": .bool(task.isCompleted),
        ]
        if !task.notes.isEmpty {
            out["description"] = .string(full || task.notes.count <= 200 ? task.notes : String(task.notes.prefix(200)) + "…")
        }
        if let due = dueJSON(task) { out["due"] = due }
        if let rule = task.recurrenceRule { out["repeats"] = .string(rule.displayText) }
        // A Flipboard switch: "green" (done for now) or "red" (due), its Switchboard, and whether it becomes a task
        // in Today once due (brief 72: off by default; a switch is a routine, not a to-do).
        if let side = Flipboard.side(of: task, now: now, calendar: calendar) {
            out["flipboard_switch"] = .string(side == .green ? "green" : "red")
            if let board = task.switchboard { out["switchboard"] = .string(board.name) }
            out["overdue_becomes_task"] = .bool(task.filterSwitchOptedIn)
        }
        if let deadline = task.deadline { out["deadline"] = .string(dayString(deadline)) }
        if let minutes = task.reminderOffsetMinutes, task.hasDueTime { out["reminder_minutes_before"] = .int(minutes) }
        if let at = task.reminderDate, !task.isCompleted, at > now { out["reminder_at"] = .string(timeString(at)) }
        if let location = task.locationName { out["location"] = .string(location) }
        if let completedAt = task.completedAt, task.isCompleted { out["completed_at"] = .string(timeString(completedAt)) }
        if let parent = task.parent {
            out["parent"] = ["id": .string(parent.id.uuidString), "title": .string(parent.title)]
            out.removeValue(forKey: "group")
            out.removeValue(forKey: "labels")
            out.removeValue(forKey: "priority")
        }
        // A sub-task that is @private itself is hidden under a task Claude sees (brief 157): not named here and not
        // counted (brief 216; until then its title was in its task's list).
        let subtasks = task.orderedSubtasks.filter(isVisible)
        if !subtasks.isEmpty {
            if full {
                out["subtasks"] = .array(subtasks.map {
                    ["id": .string($0.id.uuidString), "title": .string($0.title), "completed": .bool($0.isCompleted)]
                })
            } else {
                out["subtasks_done"] = .string(SubtaskProgress(done: subtasks.filter(\.isCompleted).count, total: subtasks.count).text)
            }
        }
        return .object(out)
    }

    /// "2026-11-05" for an all-day date, "2026-11-05T15:00:00-05:00" with a time.
    func dueJSON(_ task: TaskItem) -> JSONValue? {
        guard let due = task.dueDate else { return nil }
        return .string(task.hasDueTime ? timeString(due) : dayString(due))
    }

    private func dayString(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.timeZone = calendar.timeZone
        f.formatOptions = [.withFullDate]
        return f.string(from: date)
    }

    private func timeString(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.timeZone = calendar.timeZone
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: date)
    }
}
