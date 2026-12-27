import Foundation

/// The one switch the preview shows.
public struct TodoistImportOptions: Equatable, Sendable {
    /// A Todoist section becomes a label named after it; off, the section's name goes in each task's notes.
    public var sectionsAsLabels: Bool
    public init(sectionsAsLabels: Bool = true) { self.sectionsAsLabels = sectionsAsLabels }
}

/// What is already in HITList, so the plan uses it and doubles nothing.
public struct TodoistExisting: Sendable {
    public struct OpenTask: Hashable, Sendable {
        public var title: String
        /// nil: the Inbox.
        public var groupName: String?
        /// Brief 188 (data review 1): the task's id here, so a Todoist task matched to it by title and Group is recorded
        /// against it. The plan matches by title and Group alone (its keys carry no id).
        public var id: String?
        /// Brief 218: the titles of its open checklist lines, so what Todoist's task of the same title holds and this one
        /// does not is said (`TodoistPlan.linesLeft`).
        public var lines: [String]
        public init(title: String, groupName: String?, id: String? = nil, lines: [String] = []) {
            self.title = title
            self.groupName = groupName
            self.id = id
            self.lines = lines
        }
    }
    /// A saved filter already here.
    public struct Filter: Hashable, Sendable {
        public var name: String
        public var query: String
        public init(name: String, query: String) { self.name = name; self.query = query }
    }
    /// What earlier connections to Todoist's API brought to this store (brief 187, rule 12: the device's own record,
    /// beside the receipt). Empty for the files.
    public struct Brought: Equatable, Sendable {
        /// Todoist item ids made tasks or checklist lines here, and still here.
        public var taskIDs: Set<String>
        /// Todoist filter ids made saved filters here, and still here.
        public var filterIDs: Set<String>
        /// Round 2 (data review B2): ones brought before and deleted here since. Not brought again, and counted apart.
        public var deletedTaskIDs: Set<String> = []
        public var deletedFilterIDs: Set<String> = []
        /// A Todoist project's id → the name its Group has now (renamed since, perhaps).
        public var groups: [String: String]
        /// A Todoist label's name (lowercased) → the name its label has now.
        public var labels: [String: String]
        /// Brief 188, rule 12: completions brought before (`TodoistCompletedEntry.key`), still here or deleted here since.
        /// Apart from `taskIDs`: an open task's id never hides its completions.
        public var completionKeys: Set<String> = []
        public var deletedCompletionKeys: Set<String> = []
        /// Brief 188 (data review 2): Todoist project ids whose Group, made or matched by an earlier connection, was
        /// deleted here since, and Todoist label names (lowercased) whose label was. Neither is made again, and nothing
        /// is filed into it (rules 6 and 7); the names go in the notes.
        public var deletedGroups: Set<String> = []
        public var deletedLabels: Set<String> = []
        /// Brief 188 (data review, second reading): on a record begun by 0.9.21, which matched tasks of his by title and
        /// never wrote it down, the moment of its last 0.9.21 run (every one matched). An open task Todoist made before it that the record does not
        /// name was there at that run, matched (or left), and is not brought now. Nil for a record begun by 0.9.22 or
        /// later, which names every match; `distantFuture` when no 0.9.21 run's moment can be found (the safe
        /// side: no task it does not name is brought).
        public var matchesUnrecordedBefore: Date?
        /// Todoist item ids a run brought and Undo took back: they may come again, whenever Todoist made them.
        public var undoneTaskIDs: Set<String> = []
        /// Brief 218: every import from Todoist's API made here has been undone (the app says so, from its receipts). What
        /// the record still names is his own or holds something of his, and the next import is a first one: completed
        /// tasks asked for come with the open ones, in one run (`leaveTheOpenPart` is for a device that holds an import).
        public var everyRunUndone = false
        /// Brief 218: a Todoist item id → the id of the open task (or checklist line) here the record ties it to. One task
        /// here stands in for one of Todoist's: tied to one still open there, it is not matched by title to another.
        public var rows: [String: String] = [:]
        /// The title each such task or line has here now, and, where an import here made it, the Todoist id it made it from.
        public var rowTitles: [String: String] = [:]
        public var madeFrom: [String: String] = [:]
        /// Of `rows`, the ones tied to a checklist line, which stands in for a sub-task only. (Not one an import here made,
        /// as a line or as a task he put under another: what came before stays as it is.)
        public var lineIDs: Set<String> = []
        /// With every import undone: the ids of the tasks here Undo kept because the person had added to them.
        public var kept: Set<String> = []
        public init(taskIDs: Set<String> = [], filterIDs: Set<String> = [], groups: [String: String] = [:],
                    labels: [String: String] = [:], deletedTaskIDs: Set<String> = [], deletedFilterIDs: Set<String> = [],
                    completionKeys: Set<String> = [], deletedCompletionKeys: Set<String> = [],
                    deletedGroups: Set<String> = [], deletedLabels: Set<String> = [], matchesUnrecordedBefore: Date? = nil,
                    undoneTaskIDs: Set<String> = []) {
            self.matchesUnrecordedBefore = matchesUnrecordedBefore
            self.undoneTaskIDs = undoneTaskIDs
            self.taskIDs = taskIDs
            self.filterIDs = filterIDs
            self.groups = groups
            self.labels = labels
            self.deletedTaskIDs = deletedTaskIDs
            self.deletedFilterIDs = deletedFilterIDs
            self.completionKeys = completionKeys
            self.deletedCompletionKeys = deletedCompletionKeys
            self.deletedGroups = deletedGroups
            self.deletedLabels = deletedLabels
        }
        /// This device has no record of an import from Todoist's API (round 2, data review B1).
        public var isEmpty: Bool {
            taskIDs.isEmpty && filterIDs.isEmpty && groups.isEmpty && labels.isEmpty && deletedTaskIDs.isEmpty && deletedFilterIDs.isEmpty
                && completionKeys.isEmpty && deletedCompletionKeys.isEmpty && deletedGroups.isEmpty && deletedLabels.isEmpty
        }
    }
    /// Brief 188, rule 14: a completed task here, by its title (as a person reads it: case and spaces around it do not
    /// count) and the second it was completed (`TodoistCompleted.second`).
    public struct CompletedTask: Hashable, Sendable {
        public var title: String
        public var second: Int64
        public init(title: String, second: Int64) { self.title = title; self.second = second }
        public init(title: String, completedAt: Date) {
            self.init(title: title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), second: TodoistCompleted.second(of: completedAt))
        }
    }
    public var groupNames: [String]
    public var labelNames: [String]
    /// Tasks not completed. Not their checklist lines: a line never stands in for a task (brief 218).
    public var openTasks: [OpenTask]
    public var filters: [Filter]
    public var brought: Brought
    /// Brief 188: the completed tasks here, for rule 14 (read only when completed tasks are planned).
    public var completedTasks: Set<CompletedTask> = []
    /// Brief 188 (data review, second reading, item 2): how many completed tasks here share a title and second, where
    /// more than one; each stands in for one completion only. Absent: one.
    public var completedTaskCounts: [CompletedTask: Int] = [:]
    /// Brief 218: an import from Todoist, its files or its account, is here to undo: this device has imported.
    public var hasImport = false
    public init(groupNames: [String] = [], labelNames: [String] = [], openTasks: [OpenTask] = [], filters: [Filter] = [],
                brought: Brought = Brought()) {
        self.groupNames = groupNames
        self.labelNames = labelNames
        self.openTasks = openTasks
        self.filters = filters
        self.brought = brought
    }
}

/// A task HITList will make.
public struct TodoistPlannedTask: Equatable, Sendable, Identifiable {
    public var id: Int
    public var title: String
    /// nil: the Inbox. Otherwise the Group's name as HITList has it (an existing Group's own spelling).
    public var groupName: String?
    public var labels: [String] = []
    public var priority: Priority = .p4
    public var due: Date?
    public var hasDueTime = false
    public var recurrence: RecurrenceRule?
    /// The start of its day.
    public var deadline: Date?
    public var notes = ""
    /// Sub-tasks with nothing of their own, as checklist lines in order ("Bread", "Bread › Sourdough").
    public var checklist: [String] = []
    /// The DATE words HITList could not read; the task comes in without a date.
    public var unreadDate: String?
    /// The Todoist project it came from.
    public var projectName: String

    // Brief 187: what Todoist's API gives and its files do not.
    /// Todoist's id, remembered on this device so a second connection brings nothing twice.
    public var todoistID: String?
    /// The Todoist ids of the sub-tasks that became its checklist lines.
    public var checklistTodoistIDs: [String] = []
    /// Minutes before its time (a task with a time only): Todoist's first relative reminder.
    public var reminderOffsetMinutes: Int?
    /// Todoist's first absolute reminder still to come.
    public var reminderDate: Date?
    /// The place of Todoist's first location reminder.
    public var locationName: String?
    /// The repeat's words HITList could not read: the task comes in on its date, not repeating.
    public var unreadRepeat: String?
    /// "every!": Todoist counted the repeat from completion (round 2: counted and copied).
    public var repeatFromCompletion = false
    /// "until": Todoist stopped the repeat on a day.
    public var repeatHasEnd = false

    // Brief 188: a completed task from Todoist's completed listing (`TodoistPlan.completed`).
    /// When it was completed, Todoist's moment exactly. Nil for an open task.
    public var completedAt: Date?
    /// When Todoist says it was added (`added_at`); nil when it did not say.
    public var addedAt: Date?
    /// What the device's record remembers it by (`TodoistCompletedEntry.keys`: its task's id and moment, and for a task
    /// that did not repeat its id too). Its `todoistID` is nil: the record of open tasks is never written for a
    /// completion. Empty for an open task.
    public var completionKeys: [String] = []
    /// One completion of a task that repeated: no date, no repeat.
    public var isRepeatCompletion = false
}

public struct TodoistPlan: Equatable, Sendable {
    public enum Destination: Equatable, Sendable {
        case inbox
        case newGroup(String)
        case existingGroup(String)
        /// A second Todoist project of the same name: it joins the Group the first is making (round 2, data review D).
        case joins(String)
        /// Brief 188 (data review 2): the Group an earlier connection made of it (or matched it to) was deleted here
        /// since, and none of its name is here now: not made again; its new tasks come into the Inbox with "Was in:".
        case deletedHere(String)
    }
    public struct ProjectLine: Equatable, Sendable, Identifiable {
        public var name: String
        public var destination: Destination
        /// Tasks to be made from it (skipped ones not counted).
        public var taskCount: Int
        /// The palette colour a new Group gets (Todoist's API); nil: the palette's next, as for the files.
        public var colorHex: String?
        /// Todoist's project id (the API), for the device's record of what came from where.
        public var todoistID: String?
        /// How deep it sat in Todoist (0: a project of its own).
        public var depth = 0
        public var id: String { todoistID ?? name }
        public init(name: String, destination: Destination, taskCount: Int, colorHex: String? = nil, todoistID: String? = nil,
                    depth: Int = 0) {
            self.name = name
            self.destination = destination
            self.taskCount = taskCount
            self.colorHex = colorHex
            self.todoistID = todoistID
            self.depth = depth
        }
    }

    /// A Todoist saved filter HITList will make (brief 187, rule 10).
    public struct PlannedFilter: Equatable, Sendable, Identifiable {
        public var name: String
        /// In HITList's language, parsed by `FilterQuery`.
        public var query: String
        /// As Todoist had it.
        public var todoistQuery: String
        public var colorHex: String
        public var todoistID: String
        public var id: String { todoistID }
    }

    /// A Todoist saved filter not brought, and why.
    public struct FilterLeft: Equatable, Sendable, Identifiable {
        public var name: String
        public var query: String
        public var reason: String
        public var id: String { name + "\u{1}" + query }
    }

    /// What a connection to Todoist's API found that the files cannot say (brief 187). Nil for the files.
    public struct AccountReport: Equatable, Sendable {
        /// Todoist tasks and sub-tasks an earlier connection already brought (by their ids).
        public var alreadyBrought = 0
        /// Archived projects' names: they stay in Todoist.
        public var archivedProjects: [String] = []
        /// Whether Todoist's list of archived projects answered.
        public var archivedCounted = true
        /// Completed tasks: they stay in Todoist. Nil when Todoist did not say how many.
        public var completedLeft: Int?
        /// Comments on projects: Groups hold no notes.
        public var projectComments = 0
        /// "2 reminders could not be read".
        public var unreadLines: [String] = []
        public var remindersAsOffset = 0
        public var remindersAsMoment = 0
        public var remindersAsPlace = 0
        public var remindersInNotes = 0
        /// Moments already past: dropped, and counted here.
        public var remindersPast = 0
        /// Tasks with a time and no time reminder in Todoist: HITList reminds at a task's time.
        public var timedWithoutReminder = 0
        /// Todoist's automatic reminder (minutes before), as its settings have it.
        public var autoReminderMinutes: Int?
        /// Tasks wearing a label "flipboard", when the account has one: they become Flipboard switches.
        public var flipboardTasks: Int?
        public var clampedTitles = 0
        public var clampedNotes = 0
        /// Repeats fixed to a zone other than this device's.
        public var repeatsInAnotherZone = 0
        /// Tasks in a project HITList did not find: they come into the Inbox.
        public var tasksWithoutProject = 0
        /// Open tasks with a deadline and no date.
        public var deadlineWithoutDate = 0
        /// Projects inside other projects.
        public var nestedProjects = 0
        // Round 2.
        /// This device has no record of an import and some tasks are already here by title: perhaps another device
        /// imported (data review B1).
        public var secondDevice = false
        /// Brought before and deleted here since: not brought again (data review B2).
        public var deletedHereSince = 0
        public var filtersDeletedHereSince = 0
        /// Tasks in archived sections: they stay in Todoist (API review 5).
        public var inArchivedSections = 0
        /// Tasks assigned to someone else in Todoist: they come in as his, with a note (API review 8).
        public var assignedToOthers = 0
        /// Repeats Todoist counted from completion ("every!") and ones with an end ("until") (data review C5).
        public var repeatsFromCompletion = 0
        public var repeatsWithEnd = 0
        /// Todoist listed more archived projects than were read.
        public var archivedTruncated = false
        /// The incremental read after the full one: nil when none was made, false when it did not answer.
        public var caughtUp: Bool?
        /// Descriptions of projects, sections, labels and filters, and favourites: they stay in Todoist (API review 12).
        public var descriptionsLeft = 0
        public var favouritesLeft = 0
        /// Sub-tasks that became checklist lines with a duration: kept in the parent's notes.
        public var subtaskDurations = 0
        /// Round 3 (API review N2): tasks whose parent was completed or deleted, or whose section was deleted, in Todoist:
        /// Todoist took them with it, and they stay there.
        public var goneWithParentOrSection = 0
        /// Round 3 (API review N5): tasks Todoist orders by hand in Today (`day_order`): that order does not come across.
        public var dayOrdered = 0
        /// Brief 188 (data review 2): Groups and labels an earlier connection made, deleted here since: not made again.
        /// The tasks of those projects come into the Inbox with "Was in:", and the tasks that wear those labels in Todoist
        /// carry their names in the notes.
        public var groupsDeletedHere: [String] = []
        public var labelsDeletedHere: [String] = []
        public var tasksInGroupsDeletedHere = 0
        public var tasksWithLabelsDeletedHere = 0
        /// Brief 188 (data review, second reading): open tasks already in Todoist at this device's first import that the
        /// record does not name (matched by title then, or of no readable `added_at`): not brought, titles for the copy.
        public var alreadyThereThen = 0
        public var alreadyThereThenTitles: [String] = []
        /// Their sub-tasks that would have been checklist lines (brief 218: for the orange line's count).
        public var alreadyThereThenLines = 0
        /// Brief 218: with every import undone, the tasks that stay as they are here though Todoist may have changed them:
        /// the ones Undo kept because the person had added to them, and `keptOwn` of his own that an import had matched by
        /// title and he has renamed or moved since.
        public var keptTitles: [String] = []
        public var keptOwn = 0
        public init() {}
    }

    /// Brief 218: sub-tasks open in Todoist, with nothing of their own, whose task is already here without them: they stay
    /// in Todoist, and the preview says so.
    public struct LinesLeft: Equatable, Sendable, Identifiable {
        /// The task here, and its title.
        public var id: String
        public var title: String
        public var lines: [String]
    }
    public var linesLeft: [LinesLeft] = []

    mutating func leaveLines(_ lines: [String], of mine: TodoistExisting.OpenTask) {
        guard !lines.isEmpty else { return }
        let id = mine.id ?? "\(mine.groupName ?? "")\u{1}\(mine.title)"
        if let index = linesLeft.firstIndex(where: { $0.id == id }) { linesLeft[index].lines += lines } else {
            linesLeft.append(LinesLeft(id: id, title: mine.title, lines: lines))
        }
    }

    public var projects: [ProjectLine] = []
    public var tasks: [TodoistPlannedTask] = []
    /// Already in HITList (same title, same Group, not completed): not made again.
    public var skipped: [TodoistPlannedTask] = []
    /// Brief 188 (data review 1): Todoist ids (a task and its checklist lines) matched by title and Group to a task of
    /// his here → that task's id, recorded by the run so a task he completes, renames, moves or deletes here since never
    /// comes back open. Kept in a plan that writes completed tasks only.
    public var titleMatches: [String: String] = [:]
    /// Labels that do not exist yet, in the order first met.
    public var labelsToMake: [String] = []
    public var checklistLineCount = 0
    /// Sub-tasks with a date, priority or label of their own, made tasks with "Under: <parent>" in their notes.
    public var subtasksAsTasks = 0
    public var headingCount = 0
    /// Every choice the mapping made, in plain words, for the preview.
    public var choices: [String] = []

    // Brief 187: Todoist's API.
    /// A label to make (lowercased name) → its palette colour; one not here keeps the default.
    public var labelColors: [String: String] = [:]
    /// A label's name here (lowercased) → the Todoist label's name, for the device's record.
    public var labelTodoistNames: [String: String] = [:]
    public var filters: [PlannedFilter] = []
    public var filtersLeft: [FilterLeft] = []
    /// Saved filters already here (the same name and query, or brought by an earlier connection).
    public var filtersAlreadyHere = 0
    public var account: AccountReport?

    // Brief 188: completed tasks, only when asked (the preview's switch).
    /// Completed tasks to make, oldest completion first.
    public var completed: [TodoistPlannedTask] = []
    /// What the completed listing held; nil when completed tasks were not asked for.
    public var completedReport: CompletedReport?

    /// Brief 188: what the completed listing held, for the preview's lines.
    public struct CompletedReport: Equatable, Sendable {
        /// Completions read (each once).
        public var read = 0
        /// Todoist's own count (`completed_info`, active projects only), when it said.
        public var todoistCount: Int?
        /// Of those that come: completions of a task that repeated.
        public var repeatCompletions = 0
        /// Of those that come: no Group here (the Inbox is not counted).
        public var withoutGroup = 0
        /// Already here: brought by an earlier connection (by the record), or a completed task of the same title and
        /// moment (rule 14), or brought open before (rule 13).
        public var alreadyBrought = 0
        public var sameTitleAndMoment = 0
        public var broughtOpen = 0
        /// Their titles: completed in Todoist since an earlier connection brought them open; here as he left them. The
        /// copy lists them, so he can tick them off here if they are done.
        public var broughtOpenTitles: [String] = []
        /// Brought before and deleted here since: not brought again.
        public var deletedHereSince = 0
        /// Did not repeat and is open in Todoist now (completed, then reopened): it is not a completed task.
        public var stillOpen = 0
        /// Did not repeat and was completed more than once in what was read: its last completion comes.
        public var completedAgain = 0
        /// The same completion served twice in the read: one.
        public var servedTwice = 0
        /// Entries that could not be read.
        public var unread = 0
        /// Names of labels completed tasks wear in Todoist that are no labels here, and how many tasks wear one.
        public var labelsNotHere: [String] = []
        public var tasksWithLabelsNotHere = 0
        public var clampedTitles = 0
        public var clampedNotes = 0
        /// The account has open repeating tasks (for the line saying no past occurrence was listed).
        public var accountRepeats = false
        /// Completions of repeating tasks the listing held, whether they come or are here already.
        public var repeatsListed = 0
        /// Listed with `is_deleted`: deleted in Todoist, as the open import leaves its deleted tasks, left there.
        public var deletedInTodoist = 0
        /// Completed by someone else (`completed_by_uid` not his): his record is his own, so they stay in Todoist
        /// (API review 1, the supervisor's ruling).
        public var byOthers = 0
        /// Todoist's own count of his repeating tasks' completions (`completed_count`), when it gave one (API review 2).
        public var todoistRepeatCount: Int?
        /// The account's plan says it cannot open the completed tasks archive (`user_plan_limits`, API review 8).
        public var planLimitsCompleted = false
        /// Windows the listing did not finish, and team workspaces it refused (API review 5, 6).
        public var windowsCut = 0
        public var workspacesSkipped = 0
        /// The oldest completion the listing held (API review 2, F), and the calendar its day is said in.
        public var oldest: Date?
        public var calendar = Calendar(identifier: .gregorian)
        /// Why the read stopped before the account's first day; nil when it did not.
        public var stop: TodoistCompletedListing.Stop?
        /// Data review 1: this device has a record of an import, so the run writes completed tasks only; what else is
        /// new in Todoist is counted for one line saying how to bring it (the switch off).
        public var completedOnly = false
        public var openTasksNew = 0
        /// The sub-tasks of those.
        public var openLinesNew = 0
        public var groupsNew = 0
        public var labelsNew = 0
        public var filtersNew = 0
        /// Open tasks that were already in Todoist at the first import and stay as they are (data review, second reading).
        public var openAlreadyThere = 0
        public init() {}

        public var alreadyHere: Int { alreadyBrought + sameTitleAndMoment + broughtOpen }
    }

    public init() {}

    public var taskCount: Int { tasks.count }
    public var repeatingCount: Int { tasks.filter { $0.recurrence != nil }.count }
    public var unreadDates: [TodoistPlannedTask] { tasks.filter { $0.unreadDate != nil } }
    /// Repeats whose words HITList could not read: they come in on their dates, not repeating.
    public var unreadRepeats: [TodoistPlannedTask] { tasks.filter { $0.unreadRepeat != nil } }
    /// The files held no tasks at all (an account, nothing to bring and nothing already here).
    public var isEmpty: Bool {
        tasks.isEmpty && skipped.isEmpty && filters.isEmpty && labelsToMake.isEmpty && filtersAlreadyHere == 0
            && (account?.alreadyBrought ?? 0) == 0 && completed.isEmpty && (completedReport?.alreadyHere ?? 0) == 0
    }
    /// Something will be written.
    public var hasWork: Bool {
        !tasks.isEmpty || !filters.isEmpty || !labelsToMake.isEmpty || !groupsToMake.isEmpty || !completed.isEmpty
    }
    /// New Groups, each once. From the files only those that get a task; from an account every project, as Todoist
    /// has them.
    public var groupsToMake: [String] {
        var seen = Set<String>()
        return projects.compactMap {
            guard case .newGroup(let name) = $0.destination, $0.taskCount > 0 || account != nil,
                  seen.insert(name.lowercased()).inserted else { return nil }
            return name
        }
    }
}

/// Brief 218: his open tasks by title and Group. Each stands in for one of Todoist's: two of one title there and one here
/// are one already here and one to come.
struct TodoistSameTitle {
    private struct Key: Hashable { var title: String; var group: String? }
    private var left: [Key: [TodoistExisting.OpenTask]] = [:]
    /// How a name is compared (the files' and the account's planners differ).
    private let key: (String) -> String

    /// `spokenFor`: ids of tasks here already tied to a task open in Todoist.
    init(_ tasks: [TodoistExisting.OpenTask], spokenFor: Set<String> = [], key: @escaping (String) -> String) {
        self.key = key
        // By id, so the plan is the same each time it is made.
        for task in tasks.sorted(by: { ($0.id ?? "") < ($1.id ?? "") }) where task.id.map(spokenFor.contains) != true {
            left[Key(title: key(task.title), group: task.groupName.map(key)), default: []].append(task)
        }
    }

    mutating func take(title: String, groupName: String?) -> TodoistExisting.OpenTask? {
        let named = Key(title: key(title), group: groupName.map(key))
        guard let first = left[named]?.first else { return nil }
        left[named]?.removeFirst()
        return first
    }

    /// Of a Todoist task's plain sub-tasks, the ones `mine` has no open line for.
    func missing(_ lines: [String], in mine: TodoistExisting.OpenTask) -> [String] {
        let held = Set(mine.lines.map(key))
        return lines.filter { !held.contains(key($0)) }
    }
}

/// Brief 137: Todoist's tree into HITList's shapes. Pure: the app writes what `plan` returns.
public enum TodoistMapping {
    public static let inboxName = "Inbox"
    public static let checklistSeparator = " › "

    public static func plan(_ projects: [TodoistProject], existing: TodoistExisting,
                            options: TodoistImportOptions = TodoistImportOptions(),
                            dates: TodoistDateReader = TodoistDateReader()) -> TodoistPlan {
        var plan = TodoistPlan()
        func key(_ s: String) -> String { s.lowercased() }
        var groupSpelling: [String: String] = [:]
        for name in existing.groupNames where groupSpelling[key(name)] == nil { groupSpelling[key(name)] = name }
        var labelSpelling: [String: String] = [:]
        for name in existing.labelNames where labelSpelling[key(name)] == nil { labelSpelling[key(name)] = name }
        // What is already in HITList only: two tasks of one title in one project of the file are two tasks (round 32), and
        // one of his stands in for one of them (brief 218).
        var his = TodoistSameTitle(existing.openTasks, key: key)
        var nextID = 0
        var sectionLabels: [String] = []
        var sectionsInNotes = 0

        for project in projects {
            let isInbox = key(project.name) == key(inboxName)
            let destination: TodoistPlan.Destination
            let groupName: String?
            if isInbox {
                destination = .inbox
                groupName = nil
            } else if let existingName = groupSpelling[key(project.name)] {
                destination = .existingGroup(existingName)
                groupName = existingName
            } else {
                destination = .newGroup(project.name)
                groupName = project.name
                groupSpelling[key(project.name)] = project.name
            }
            var made = 0

            for section in project.sections {
                var queue: [(task: TodoistTask, under: String?)] = section.tasks.map { ($0, nil) }
                while !queue.isEmpty {
                    let (source, under) = queue.removeFirst()
                    var task = TodoistPlannedTask(id: nextID, title: "", groupName: groupName, projectName: project.name)
                    nextID += 1
                    var title = source.content
                    var labels: [String] = []
                    let isHeading = title.hasPrefix("* ")
                    if isHeading { title = String(title.dropFirst(2)) }
                    (title, labels) = splitLabels(title)
                    if isHeading { labels = [] }
                    let sectionName = section.name.flatMap { $0.isEmpty ? nil : $0 }
                    if let sectionName, !isHeading, options.sectionsAsLabels { labels.append(sectionName) }
                    task.title = TaskLimits.clampedTitle(TaskLimits.singleLine(title))
                    if task.title.isEmpty { task.title = TaskLimits.clampedTitle(TaskLimits.singleLine(source.content)) }
                    if let p = source.priority { task.priority = Priority(clamping: p) }

                    var notes: [String] = []
                    var tail: [String] = []
                    if !source.date.isEmpty {
                        if let reading = dates.read(source.date, language: source.dateLang, timeZone: source.timeZone) {
                            task.due = reading.due
                            task.hasDueTime = reading.hasTime
                            task.recurrence = reading.recurrence // as quick add stores it (TaskActions.create)
                            tail += reading.notes
                        } else {
                            task.unreadDate = source.date
                            notes.append("Todoist date: \(source.date)")
                        }
                    }
                    if !source.description.isEmpty { notes.append(source.description) }
                    notes += source.notes

                    // Sub-tasks: nothing of their own → a checklist line ("A › B"); anything of their own → a task.
                    func walk(_ children: [TodoistTask], path: [String]) {
                        for child in children {
                            let childTitle = splitLabels(child.content).title
                            if hasOwn(child) {
                                queue.insert((child, task.title), at: 0)
                                continue
                            }
                            let line = (path + [childTitle]).joined(separator: checklistSeparator)
                            task.checklist.append(TaskLimits.clampedTitle(TaskLimits.singleLine(line)))
                            plan.checklistLineCount += 1
                            if !child.description.isEmpty { notes.append("\(line): \(child.description)") }
                            for comment in child.notes { notes.append("\(line): \(comment)") }
                            walk(child.children, path: path + [childTitle])
                        }
                    }
                    let checklistBefore = plan.checklistLineCount
                    let queueBefore = queue.count
                    walk(source.children, path: [])
                    // Children made tasks are queued in reverse; put them back in file order, right after this one.
                    let added = queue.count - queueBefore
                    if added > 1 { queue[0..<added].reverse() }

                    if !source.deadline.isEmpty {
                        if let reading = dates.read(source.deadline, language: source.deadlineLang), reading.recurrence == nil,
                           let day = reading.due {
                            task.deadline = dates.calendar.startOfDay(for: day)
                        } else {
                            notes.append("Todoist deadline: \(source.deadline)")
                        }
                    }
                    notes += tail
                    if let minutes = Int(source.duration), minutes > 0 {
                        let unit = source.durationUnit.lowercased().hasPrefix("day") ? "day" : "minute"
                        notes.append("Duration in Todoist: \(minutes) \(unit)\(minutes == 1 ? "" : "s")")
                    }
                    let assignee = source.responsible.replacingOccurrences(of: #"\s*\(\d+\)$"#, with: "", options: .regularExpression)
                    if !assignee.isEmpty { notes.append("Assigned in Todoist to \(assignee)") }
                    if let under { notes.append("Under: \(under)") }
                    if isHeading { notes.append("Heading in Todoist") }
                    if let sectionName, !options.sectionsAsLabels { notes.append("Section in Todoist: \(sectionName)") }
                    task.notes = TaskLimits.clampedNotes(notes.joined(separator: "\n"))

                    // Labels: an existing one's spelling, each once.
                    var seen = Set<String>()
                    task.labels = labels.compactMap { name in
                        guard seen.insert(key(name)).inserted else { return nil }
                        return labelSpelling[key(name)] ?? name
                    }

                    if let mine = his.take(title: task.title, groupName: groupName) {
                        plan.skipped.append(task)
                        plan.leaveLines(his.missing(task.checklist, in: mine), of: mine)
                        // Its checklist lines were counted for a task that will not be made; its sub-tasks that are
                        // tasks of their own are still queued, and are matched on their own.
                        plan.checklistLineCount = checklistBefore
                        continue
                    }
                    for name in task.labels where labelSpelling[key(name)] == nil {
                        labelSpelling[key(name)] = name
                        plan.labelsToMake.append(name)
                    }
                    // Counted for tasks that will be made only.
                    if under != nil { plan.subtasksAsTasks += 1 }
                    if isHeading { plan.headingCount += 1 }
                    if let sectionName {
                        if !options.sectionsAsLabels { sectionsInNotes += 1 }
                        else if !isHeading, !sectionLabels.contains(sectionName) { sectionLabels.append(sectionName) }
                    }
                    plan.tasks.append(task)
                    made += 1
                }
            }
            plan.projects.append(TodoistPlan.ProjectLine(name: project.name, destination: destination, taskCount: made))
        }

        plan.choices = choices(plan, sectionLabels: sectionLabels, sectionsInNotes: sectionsInNotes)
        return plan
    }

    /// "Pay rent @home @bills" → ("Pay rent", ["home", "bills"]): a word starting with @ is a label and leaves the title.
    static func splitLabels(_ content: String) -> (title: String, labels: [String]) {
        var labels: [String] = []
        var words: [Substring] = []
        for word in content.split(separator: " ", omittingEmptySubsequences: true) {
            if word.hasPrefix("@"), word.count > 1 {
                labels.append(String(word.dropFirst()))
            } else {
                words.append(word)
            }
        }
        return (words.joined(separator: " "), labels)
    }

    /// A sub-task with a date, a priority or a label of its own cannot be a checklist line.
    static func hasOwn(_ task: TodoistTask) -> Bool {
        !task.date.isEmpty || (task.priority.map { $0 < 4 } ?? false) || !splitLabels(task.content).labels.isEmpty
    }

    private static func choices(_ plan: TodoistPlan, sectionLabels: [String], sectionsInNotes: Int) -> [String] {
        var lines: [String] = []
        for project in plan.projects where project.taskCount > 0 {
            switch project.destination {
            case .inbox: lines.append("\(project.name) goes to your Inbox.")
            case .newGroup(let name): lines.append("\(project.name) becomes a new Group, \(name).")
            case .existingGroup(let name): lines.append("\(project.name) goes into your Group \(name).")
            case .joins(let name): lines.append("\(project.name) joins the Group \(name).")
            case .deletedHere: lines.append("\(project.name) goes to your Inbox: its Group was deleted here since.")
            }
        }
        if !sectionLabels.isEmpty { lines.append("Sections become labels: \(sectionLabels.joined(separator: ", ")).") }
        if sectionsInNotes > 0 { lines.append("Sections are kept in the notes of \(count(sectionsInNotes, "task")).") }
        let lines1 = plan.checklistLineCount, made = plan.subtasksAsTasks, headings = plan.headingCount
        if lines1 > 0 {
            lines.append(lines1 == 1 ? "1 sub-task with nothing of its own becomes a checklist line."
                                     : "\(lines1) sub-tasks with nothing of their own become checklist lines.")
        }
        if made > 0 {
            lines.append(made == 1 ? "1 sub-task with a date, priority or label of its own becomes a task, with \"Under:\" in its notes."
                                   : "\(made) sub-tasks with a date, priority or label of their own become tasks, with \"Under:\" in their notes.")
        }
        if headings > 0 {
            lines.append(headings == 1 ? "1 heading comes in as a task, the star removed."
                                       : "\(headings) headings come in as tasks, the star removed.")
        }
        let unread = plan.unreadDates.count
        if unread > 0 {
            lines.append(unread == 1 ? "1 date HITList could not read: its words are the first line of the task's notes."
                                     : "\(unread) dates HITList could not read: their words are the first line of each task's notes.")
        }
        let skipped = plan.skipped.count
        if skipped > 0 {
            lines.append(skipped == 1 ? "1 task already in HITList is skipped." : "\(skipped) tasks already in HITList are skipped.")
        }
        if let left = plan.linesLeftLine { lines.append(left) }
        return lines
    }

    public static func count(_ n: Int, _ noun: String) -> String { "\(n) \(noun)\(n == 1 ? "" : "s")" }
}
