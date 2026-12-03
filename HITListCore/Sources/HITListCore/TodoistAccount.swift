import Foundation

// Brief 187: a whole Todoist account, read once from Todoist's unified API v1 (`POST https://api.todoist.com/api/v1/sync`
// with `sync_token=*`). The shapes are the documented ones, read on 2026-12-01:
//   https://developer.todoist.com/api/v1/sync/overview.md   (the read, its parameters and the keys of the answer)
//   https://developer.todoist.com/api/v1/sync/tasks.md      (an item: priority 4 is p1, child_order, labels by name)
//   https://developer.todoist.com/api/v1/sync/projects.md   (parent_id, child_order, color, is_archived, inbox_project)
//   https://developer.todoist.com/api/v1/sync/sections.md, labels.md, filters.md, reminders.md, comments.md, user.md
//   https://developer.todoist.com/api/v1/due-dates.md       (a day, a floating time, a time with a zone in UTC)
//   https://developer.todoist.com/api/v1/deadlines.md, colors.md, and https://developer.todoist.com/openapi.json
// Reading is lenient: a field not known here is passed over, a missing optional one is not an error, and one entry
// that will not decode is counted by its kind (`unread`) and does not stop the rest. Only an answer that is not a
// JSON object with Todoist's `projects` and `items` lists is refused (`ReadError.notTodoist`).
//
// The user object Todoist sends carries the account's API token and e-mail address. Neither is decoded here: nothing
// the import keeps can hold them.

public struct TodoistAccount: Equatable, Sendable {
    /// A `due` object (due-dates.md): `date` is "YYYY-MM-DD" (a day), "YYYY-MM-DDTHH:MM:SS" (a floating time, the
    /// person's wall clock) or "…Z" (a moment in UTC, with `timezone` naming the zone it is fixed to).
    public struct Due: Equatable, Sendable {
        public var date: String
        public var timezone: String?
        public var string: String?
        public var lang: String?
        public var isRecurring: Bool
        public init(date: String, timezone: String? = nil, string: String? = nil, lang: String? = nil, isRecurring: Bool = false) {
            self.date = date; self.timezone = timezone; self.string = string; self.lang = lang; self.isRecurring = isRecurring
        }
    }

    public struct Project: Equatable, Sendable {
        public var id: String
        public var name: String
        public var color: String?
        public var parentID: String?
        public var childOrder: Int?
        public var orderKey: String?
        public var isArchived = false
        public var isDeleted = false
        public var isInbox = false
        /// A team workspace's project (`workspace_id`): ordered by folders, never by `order_key`.
        public var workspaceID: String?
        /// Round 2 (API review 12): stay in Todoist, counted.
        public var description = ""
        public var isFavorite = false
        public init(id: String, name: String, color: String? = nil, parentID: String? = nil, childOrder: Int? = nil,
                    orderKey: String? = nil, isArchived: Bool = false, isDeleted: Bool = false, isInbox: Bool = false,
                    workspaceID: String? = nil) {
            self.id = id; self.name = name; self.color = color; self.parentID = parentID; self.childOrder = childOrder
            self.orderKey = orderKey; self.isArchived = isArchived; self.isDeleted = isDeleted; self.isInbox = isInbox
            self.workspaceID = workspaceID
        }
    }

    public struct Section: Equatable, Sendable {
        public var id: String
        public var name: String
        public var projectID: String
        public var order: Int?
        public var orderKey: String?
        public var isArchived = false
        public var isDeleted = false
        public var description = ""
        public init(id: String, name: String, projectID: String, order: Int? = nil, orderKey: String? = nil,
                    isArchived: Bool = false, isDeleted: Bool = false) {
            self.id = id; self.name = name; self.projectID = projectID; self.order = order; self.orderKey = orderKey
            self.isArchived = isArchived; self.isDeleted = isDeleted
        }
    }

    public struct Item: Equatable, Sendable {
        public var id: String
        public var projectID: String?
        public var sectionID: String?
        public var parentID: String?
        public var content: String
        public var description = ""
        /// The API's: 4 is p1, the most urgent; 1 is p4 (tasks.md).
        public var priority = 1
        public var due: Due?
        /// "YYYY-MM-DD" (deadlines.md).
        public var deadline: String?
        public var durationAmount: Int?
        /// "minute" or "day".
        public var durationUnit: String?
        public var labels: [String] = []
        public var childOrder: Int?
        public var orderKey: String?
        public var checked = false
        public var isDeleted = false
        public var responsibleUID: String?
        /// Todoist's own order in Today (`day_order`; -1 when none): it does not come across (round 3, API review N5).
        public var dayOrder: Int?
        /// Brief 188: `completed_count`, "Increments on every completion, including recurring occurrences" (tasks.md).
        public var completedCount: Int?
        /// Brief 188 (data review, second reading): `added_at`, when the task was made in Todoist, as Todoist wrote it.
        /// An open task already there at this device's first import that the record does not name is not brought.
        public var addedAt: String?
        public init(id: String, projectID: String?, content: String) {
            self.id = id; self.projectID = projectID; self.content = content
        }
    }

    public struct Label: Equatable, Sendable {
        public var id: String
        public var name: String
        public var color: String?
        public var order: Int?
        public var orderKey: String?
        public var isDeleted = false
        public var description = ""
        public var isFavorite = false
        public init(id: String, name: String, color: String? = nil, order: Int? = nil, orderKey: String? = nil, isDeleted: Bool = false) {
            self.id = id; self.name = name; self.color = color; self.order = order; self.orderKey = orderKey; self.isDeleted = isDeleted
        }
    }

    public struct Filter: Equatable, Sendable {
        public var id: String
        public var name: String
        public var query: String
        public var color: String?
        public var order: Int?
        public var orderKey: String?
        public var isDeleted = false
        /// A team workspace's filter (`workspace_filters`, round 2): treated as his own are.
        public var isWorkspace = false
        public var description = ""
        public var isFavorite = false
        public init(id: String, name: String, query: String, color: String? = nil, order: Int? = nil, orderKey: String? = nil,
                    isDeleted: Bool = false, isWorkspace: Bool = false) {
            self.id = id; self.name = name; self.query = query; self.color = color; self.order = order; self.orderKey = orderKey
            self.isDeleted = isDeleted; self.isWorkspace = isWorkspace
        }
    }

    public struct Reminder: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            /// `minute_offset` minutes before the task's time.
            case relative
            /// At `due`, a moment of its own.
            case absolute
            /// On arriving at or leaving a place.
            case location
            /// A kind this build does not know.
            case other(String)
        }
        public var id: String
        public var itemID: String
        public var kind: Kind
        public var due: Due?
        public var minuteOffset: Int?
        /// A place's name (location reminders).
        public var name: String?
        /// "on_enter" or "on_leave".
        public var trigger: String?
        public var isUrgent = false
        public var isDeleted = false
        public init(id: String, itemID: String, kind: Kind, due: Due? = nil, minuteOffset: Int? = nil, name: String? = nil,
                    trigger: String? = nil, isUrgent: Bool = false, isDeleted: Bool = false) {
            self.id = id; self.itemID = itemID; self.kind = kind; self.due = due; self.minuteOffset = minuteOffset; self.name = name
            self.trigger = trigger; self.isUrgent = isUrgent; self.isDeleted = isDeleted
        }
    }

    /// A task's comment (a "note" in the sync answer).
    public struct Comment: Equatable, Sendable {
        public var id: String
        public var itemID: String
        public var content: String
        /// When it was written, as Todoist sends it ("2014-10-01T14:54:55.000000Z").
        public var postedAt: String?
        public var fileName: String?
        public var fileURL: String?
        public var isDeleted = false
        public init(id: String, itemID: String, content: String, postedAt: String? = nil, fileName: String? = nil,
                    fileURL: String? = nil, isDeleted: Bool = false) {
            self.id = id; self.itemID = itemID; self.content = content; self.postedAt = postedAt; self.fileName = fileName
            self.fileURL = fileURL; self.isDeleted = isDeleted
        }
    }

    /// What the import needs of the user object, and nothing else (not the token, not the e-mail address).
    public struct User: Equatable, Sendable {
        public var id: String?
        public var inboxProjectID: String?
        /// Minutes before a task's time Todoist adds a reminder to each new timed task (user.md, `auto_reminder`).
        public var autoReminder: Int?
        public var timeZone: String?
        public var lang: String?
        /// Brief 188: "The date when the user joined Todoist" (user.md, `joined_at`, UTC): how far back the completed
        /// listing is read.
        public var joinedAt: Date?
        public init(id: String? = nil, inboxProjectID: String? = nil, autoReminder: Int? = nil, timeZone: String? = nil, lang: String? = nil,
                    joinedAt: Date? = nil) {
            self.id = id; self.inboxProjectID = inboxProjectID; self.autoReminder = autoReminder; self.timeZone = timeZone; self.lang = lang
            self.joinedAt = joinedAt
        }
    }

    public struct Collaborator: Equatable, Sendable {
        public var id: String
        public var name: String
        public init(id: String, name: String) { self.id = id; self.name = name }
    }

    public var user: User?
    public var projects: [Project] = []
    public var sections: [Section] = []
    public var items: [Item] = []
    public var labels: [Label] = []
    public var filters: [Filter] = []
    public var reminders: [Reminder] = []
    public var comments: [Comment] = []
    public var collaborators: [Collaborator] = []
    /// Comments on projects (`project_notes`): HITList's Groups hold no notes.
    public var projectCommentCount = 0
    /// Completed tasks Todoist counts in active projects (`completed_info`), when it said.
    public var completedCount: Int?
    /// Archived projects (id → name): from the read's own `is_archived`, and from `GET /api/v1/projects/archived`.
    public var archivedProjects: [String: String] = [:]
    /// Whether the archived projects could be counted (the listing answered).
    public var archivedCounted = true
    /// The listing had more pages than HITList reads (`TodoistAPIClient.archivedPages`): only the first were counted.
    public var archivedTruncated = false
    /// The token the read returned (`sync_token`), for the incremental read that catches up (sync/overview.md).
    public var syncToken: String?
    /// Whether an incremental read after the full one answered (round 2): nil when none was made.
    public var caughtUp: Bool?
    /// `full_sync` (sync/overview.md: "Whether the response contains all data"): a second answer that says true replaces
    /// the first (round 3, API review N3).
    public var isFullSync: Bool?
    /// Entries answered as an id and `is_deleted` or `checked` alone (the documentation does not promise the whole
    /// object): not unread, but a removal, which the merge applies (round 3, API review N3).
    public var removedItemIDs: Set<String> = []
    public var removedSectionIDs: Set<String> = []
    public var removedProjectIDs: Set<String> = []
    /// Entries that would not decode, by kind ("reminders": 2). The rest were read.
    public var unread: [String: Int] = [:]
    /// Brief 188 (API review 6): the team workspaces the person is in (`workspaces`: not deleted, a role there), whose
    /// completed tasks are listed apart.
    public var workspaceIDs: [String] = []
    /// Brief 188 (API review 8): `user_plan_limits.current.completed_tasks`, "Whether the user can search in the
    /// completed tasks archive or access the completed tasks overview" (sync/user.md); nil when not said.
    public var planListsCompleted: Bool?

    public init() {}

    public enum ReadError: Error, Equatable, Sendable {
        /// Not a JSON object with Todoist's `projects` and `items` lists.
        case notTodoist
    }

    /// The kinds named in the preview, in the order it names them.
    public static let kinds = ["projects", "sections", "tasks", "labels", "filters", "reminders", "comments"]

    /// Reads a sync answer (`sync_token=*`). Throws only when the answer is not Todoist's. An incremental answer (round 2)
    /// may leave out a list nothing changed in.
    public static func read(sync data: Data, incremental: Bool = false) throws -> TodoistAccount {
        let answer: SyncAnswer
        do { answer = try JSONDecoder().decode(SyncAnswer.self, from: data) } catch { throw ReadError.notTodoist }
        if incremental, answer.syncToken == nil { throw ReadError.notTodoist }
        guard let projects = answer.projects ?? (incremental ? Lossy() : nil),
              let items = answer.items ?? (incremental ? Lossy() : nil) else { throw ReadError.notTodoist }
        var account = TodoistAccount()
        account.user = answer.user
        var unread: [String: Int] = [:]
        func take<T>(_ list: Lossy<T>?, _ kind: String) -> [T] {
            guard let list else { return [] }
            if list.failed > 0 { unread[kind, default: 0] += list.failed }
            return list.elements
        }
        account.projects = take(projects, "projects")
        account.items = take(items, "tasks")
        account.sections = take(answer.sections, "sections")
        account.labels = take(answer.labels, "labels")
        account.filters = take(answer.filters, "filters")
            + take(answer.workspaceFilters, "filters").map { var filter = $0; filter.isWorkspace = true; return filter }
        account.syncToken = answer.syncToken
        account.isFullSync = answer.fullSync
        account.removedItemIDs = Set(items.removedIDs)
        account.removedSectionIDs = Set(answer.sections?.removedIDs ?? [])
        account.removedProjectIDs = Set(projects.removedIDs)
        // Location reminders are a resource type of their own (`reminders_location`, sync/overview.md); whichever list
        // holds a reminder, it is read once.
        var seen = Set<String>()
        account.reminders = (take(answer.reminders, "reminders") + take(answer.remindersLocation, "reminders"))
            .filter { seen.insert($0.id).inserted }
        account.comments = take(answer.notes, "comments")
        account.collaborators = answer.collaborators?.people ?? []
        account.projectCommentCount = answer.projectNotes?.count ?? 0
        if let info = answer.completedInfo?.elements {
            let projectRows = info.filter { $0.projectID != nil && $0.sectionID == nil && $0.itemID == nil }
            account.completedCount = projectRows.isEmpty ? nil : projectRows.reduce(0) { $0 + $1.completedItems }
        }
        for project in account.projects where project.isArchived && !project.isDeleted {
            account.archivedProjects[project.id] = project.name
        }
        account.unread = unread
        var workspaceIDs: [String] = []
        for workspace in answer.workspaces?.all ?? [] where !workspace.isDeleted && workspace.isMember && !workspaceIDs.contains(workspace.id) {
            workspaceIDs.append(workspace.id)
        }
        account.workspaceIDs = workspaceIDs
        account.planListsCompleted = answer.userPlanLimits?.completedTasks
        return account
    }

    /// Brings in an incremental read made with this read's `sync_token` (round 2, API review 2; sync/overview.md: "For
    /// big accounts, the data in the initial sync may be returned with some delay"): an entry of the newer answer
    /// replaces the one of the same id (a deleted or completed one too, so it drops out where the plan leaves those out),
    /// a new one is added. Counts of what could not be read add up.
    public mutating func merge(newer: TodoistAccount) {
        // A second answer that is a full one replaces the first: what it leaves out is gone from Todoist.
        if newer.isFullSync == true {
            self = newer
            return
        }
        func merged<T>(_ old: [T], _ new: [T], _ id: (T) -> String) -> [T] {
            var out = old
            var index: [String: Int] = [:]
            for (i, element) in out.enumerated() { index[id(element)] = i }
            for element in new {
                if let i = index[id(element)] { out[i] = element } else { index[id(element)] = out.count; out.append(element) }
            }
            return out
        }
        if let user = newer.user { self.user = user }
        for id in newer.workspaceIDs where !workspaceIDs.contains(id) { workspaceIDs.append(id) }
        if let plan = newer.planListsCompleted { planListsCompleted = plan }
        projects = merged(projects, newer.projects) { $0.id }
        sections = merged(sections, newer.sections) { $0.id }
        items = merged(items, newer.items) { $0.id }
        labels = merged(labels, newer.labels) { $0.id }
        filters = merged(filters, newer.filters) { ($0.isWorkspace ? "w:" : "") + $0.id }
        reminders = merged(reminders, newer.reminders) { $0.id }
        comments = merged(comments, newer.comments) { $0.id }
        collaborators = merged(collaborators, newer.collaborators) { $0.id }
        for project in newer.projects {
            if project.isArchived, !project.isDeleted { archivedProjects[project.id] = project.name } else { archivedProjects[project.id] = nil }
        }
        for (kind, count) in newer.unread { unread[kind, default: 0] += count }
        if let token = newer.syncToken { syncToken = token }
        // Removals answered with the id alone.
        for i in items.indices where newer.removedItemIDs.contains(items[i].id) { items[i].isDeleted = true }
        for i in sections.indices where newer.removedSectionIDs.contains(sections[i].id) { sections[i].isDeleted = true }
        for i in projects.indices where newer.removedProjectIDs.contains(projects[i].id) {
            projects[i].isDeleted = true
            archivedProjects[projects[i].id] = nil
        }
    }

    /// Adds the projects of an archived listing's page (`GET /api/v1/projects/archived`: `results`, `next_cursor`), and
    /// returns its next cursor. Throws when the page is not that shape.
    public mutating func addArchived(page data: Data) throws -> String? {
        let page: ArchivedPage
        do { page = try JSONDecoder().decode(ArchivedPage.self, from: data) } catch { throw ReadError.notTodoist }
        for project in page.results.elements where !project.isDeleted { archivedProjects[project.id] = project.name }
        return page.nextCursor
    }

    /// Entries that could not be read, as the preview names them: "2 reminders could not be read". Empty when all were.
    public var unreadLines: [String] {
        Self.kinds.compactMap { kind in
            guard let n = unread[kind], n > 0 else { return nil }
            let noun = n == 1 ? String(kind.dropLast()) : kind
            return "\(n) \(noun) could not be read"
        }
    }
}

// MARK: - Decoding

/// A list read entry by entry: one that will not decode is counted and passed over.
struct Lossy<T: Decodable & Sendable>: Decodable, Sendable {
    var elements: [T] = []
    var failed = 0
    /// Entries that would not decode but carry an `id` and `is_deleted` or `checked` true: removals, not unread.
    var removedIDs: [String] = []
    var count: Int { elements.count + failed }

    private struct Skip: Decodable { init(from decoder: Decoder) throws {} }
    private struct Removal: Decodable {
        var id: String?
        var gone = false
        init(from decoder: Decoder) throws {
            guard let c = try? decoder.container(keyedBy: AnyKey.self) else { return }
            id = c.flexibleString("id")
            gone = (c.flexibleBool("is_deleted") ?? false) || (c.flexibleBool("checked") ?? false)
        }
    }

    init() {}

    init(from decoder: Decoder) throws {
        var list = try decoder.unkeyedContainer()
        while !list.isAtEnd {
            let before = list.currentIndex
            if let element = try? list.decode(T.self) {
                elements.append(element)
            } else if list.currentIndex == before, let removal = try? list.decode(Removal.self) {
                if removal.gone, let id = removal.id { removedIDs.append(id) } else { failed += 1 }
                if list.currentIndex == before { break }
            } else {
                failed += 1
                if list.currentIndex == before { _ = try? list.decode(Skip.self) }
                if list.currentIndex == before { break }
            }
        }
    }
}

private struct SyncAnswer: Decodable {
    var user: TodoistAccount.User?
    var projects: Lossy<TodoistAccount.Project>?
    var items: Lossy<TodoistAccount.Item>?
    var sections: Lossy<TodoistAccount.Section>?
    var labels: Lossy<TodoistAccount.Label>?
    var filters: Lossy<TodoistAccount.Filter>?
    var reminders: Lossy<TodoistAccount.Reminder>?
    var remindersLocation: Lossy<TodoistAccount.Reminder>?
    var notes: Lossy<TodoistAccount.Comment>?
    var projectNotes: Lossy<Ignored>?
    var collaborators: People?
    var completedInfo: Lossy<CompletedInfo>?
    var workspaceFilters: Lossy<TodoistAccount.Filter>?
    var syncToken: String?
    var fullSync: Bool?
    var workspaces: Workspaces?

    /// `workspaces`: sync/overview.md calls it "A JSON object containing workspace objects", sync/workspace.md shows a
    /// list (API review 2, D): read in any shape, as `collaborators` is, at any depth of lists and objects.
    struct Workspaces: Decodable, Sendable {
        var all: [Workspace] = []
        init(from decoder: Decoder) throws {
            if let list = try? Lossy<Workspace>(from: decoder), list.count > 0 {
                all = list.elements
                return
            }
            if let one = try? Workspace(from: decoder) {
                all = [one]
                return
            }
            if let object = try? decoder.container(keyedBy: AnyKey.self) {
                for key in object.allKeys {
                    if let inner = try? object.decode(Workspaces.self, forKey: key) { all += inner.all }
                }
            }
        }
    }
    var userPlanLimits: PlanLimits?

    /// A team workspace (sync/workspace.md): its `id`, whether deleted, and its `role` (null once he has left).
    struct Workspace: Decodable, Sendable {
        var id: String
        var isDeleted: Bool
        var isMember: Bool
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: AnyKey.self)
            id = try c.required("id")
            isDeleted = c.flexibleBool("is_deleted") ?? false
            isMember = (try? c.decodeNil(forKey: AnyKey("role"))) != true
        }
    }

    /// `user_plan_limits`: `{"current": {…, "completed_tasks": true}, "next": …}` (sync/user.md).
    struct PlanLimits: Decodable, Sendable {
        var completedTasks: Bool?
        private struct Plan: Decodable {
            var completedTasks: Bool?
            init(from decoder: Decoder) throws {
                completedTasks = (try? decoder.container(keyedBy: AnyKey.self))?.flexibleBool("completed_tasks")
            }
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: AnyKey.self)
            completedTasks = c.object(Plan.self, "current")?.completedTasks
        }
    }

    /// `collaborators`: a list (sync/sharing.md, the example answers) or, as sync/overview.md calls it, "a JSON object":
    /// people are read from either, at any depth of lists and objects, by their `id` and `full_name`.
    struct People: Decodable, Sendable {
        var people: [TodoistAccount.Collaborator] = []
        init(from decoder: Decoder) throws {
            if let list = try? Lossy<TodoistAccount.Collaborator>(from: decoder), list.count > 0 {
                people = list.elements
                return
            }
            if let one = try? TodoistAccount.Collaborator(from: decoder) {
                people = [one]
                return
            }
            if let object = try? decoder.container(keyedBy: AnyKey.self) {
                for key in object.allKeys {
                    if let inner = try? object.decode(People.self, forKey: key) { people += inner.people }
                }
            }
        }
    }

    struct Ignored: Decodable, Sendable { init(from decoder: Decoder) throws {} }
    struct CompletedInfo: Decodable, Sendable {
        var projectID: String?
        var sectionID: String?
        var itemID: String?
        var completedItems: Int
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: AnyKey.self)
            projectID = c.flexibleString("project_id")
            sectionID = c.flexibleString("section_id")
            itemID = c.flexibleString("item_id")
            completedItems = c.flexibleInt("completed_items") ?? 0
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        // A list that is there but not a list is read as none; `projects` and `items` must be lists (the caller checks).
        func list<T>(_ key: String) -> Lossy<T>? { try? c.decodeIfPresent(Lossy<T>.self, forKey: AnyKey(key)) }
        user = try? c.decodeIfPresent(TodoistAccount.User.self, forKey: AnyKey("user"))
        projects = list("projects")
        items = list("items")
        sections = list("sections")
        labels = list("labels")
        filters = list("filters")
        reminders = list("reminders")
        remindersLocation = list("reminders_location")
        notes = list("notes")
        projectNotes = list("project_notes")
        collaborators = try? c.decodeIfPresent(People.self, forKey: AnyKey("collaborators"))
        completedInfo = list("completed_info")
        workspaceFilters = list("workspace_filters")
        syncToken = c.flexibleString("sync_token")
        fullSync = c.flexibleBool("full_sync")
        workspaces = try? c.decodeIfPresent(Workspaces.self, forKey: AnyKey("workspaces"))
        userPlanLimits = try? c.decodeIfPresent(PlanLimits.self, forKey: AnyKey("user_plan_limits"))
    }
}

private struct ArchivedPage: Decodable {
    var results: Lossy<TodoistAccount.Project>
    var nextCursor: String?
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        results = try c.decode(Lossy<TodoistAccount.Project>.self, forKey: AnyKey("results"))
        nextCursor = c.flexibleString("next_cursor")
    }
}

struct AnyKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(_ string: String) { stringValue = string }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}

extension KeyedDecodingContainer where Key == AnyKey {
    /// A string, or a number written as one (ids were numbers before v1).
    func flexibleString(_ key: String) -> String? {
        let k = AnyKey(key)
        if let s = try? decodeIfPresent(String.self, forKey: k) { return s }
        if let i = try? decodeIfPresent(Int64.self, forKey: k) { return String(i) }
        return nil
    }

    func flexibleInt(_ key: String) -> Int? {
        let k = AnyKey(key)
        if let i = try? decodeIfPresent(Int.self, forKey: k) { return i }
        if let s = try? decodeIfPresent(String.self, forKey: k) { return Int(s.trimmingCharacters(in: .whitespaces)) }
        if let d = try? decodeIfPresent(Double.self, forKey: k), d.isFinite, abs(d) < 1e9 { return Int(d) }
        return nil
    }

    func flexibleBool(_ key: String) -> Bool? {
        let k = AnyKey(key)
        if let b = try? decodeIfPresent(Bool.self, forKey: k) { return b }
        if let i = try? decodeIfPresent(Int.self, forKey: k) { return i != 0 }
        return nil
    }

    func required(_ key: String) throws -> String {
        guard let value = flexibleString(key) else {
            throw DecodingError.keyNotFound(AnyKey(key), .init(codingPath: codingPath, debugDescription: "missing \(key)"))
        }
        return value
    }

    /// An object that may be null, absent, or (from an older client) something else: anything but the object is none.
    func object<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        (try? decodeIfPresent(T.self, forKey: AnyKey(key))) ?? nil
    }
}

extension TodoistAccount.Due: Decodable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        date = try c.required("date")
        timezone = c.flexibleString("timezone")
        string = c.flexibleString("string")
        lang = c.flexibleString("lang")
        if let flag = c.flexibleBool("is_recurring") {
            isRecurring = flag
        } else {
            // Not said: the words decide ("every …", "ev …", "after …").
            let words = (string ?? "").trimmingCharacters(in: .whitespaces).lowercased()
            isRecurring = words.hasPrefix("every") || words.hasPrefix("ev ") || words.hasPrefix("ev!") || words.hasPrefix("after ")
        }
    }
}

extension TodoistAccount.Project: Decodable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        self.init(id: try c.required("id"), name: try c.required("name"), color: c.flexibleString("color"),
                  parentID: c.flexibleString("parent_id"), childOrder: c.flexibleInt("child_order"),
                  orderKey: c.flexibleString("order_key"), isArchived: c.flexibleBool("is_archived") ?? false,
                  isDeleted: c.flexibleBool("is_deleted") ?? false, isInbox: c.flexibleBool("inbox_project") ?? false,
                  workspaceID: c.flexibleString("workspace_id"))
        description = c.flexibleString("description") ?? ""
        isFavorite = c.flexibleBool("is_favorite") ?? false
    }
}

extension TodoistAccount.Section: Decodable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        self.init(id: try c.required("id"), name: try c.required("name"), projectID: try c.required("project_id"),
                  order: c.flexibleInt("section_order"), orderKey: c.flexibleString("order_key"),
                  isArchived: c.flexibleBool("is_archived") ?? false, isDeleted: c.flexibleBool("is_deleted") ?? false)
        description = c.flexibleString("description") ?? ""
    }
}

extension TodoistAccount.Item: Decodable {
    private struct DateOnly: Decodable { var date: String? }
    private struct Duration: Decodable {
        var amount: Int?
        var unit: String?
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: AnyKey.self)
            amount = c.flexibleInt("amount")
            unit = c.flexibleString("unit")
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        self.init(id: try c.required("id"), projectID: c.flexibleString("project_id"), content: try c.required("content"))
        sectionID = c.flexibleString("section_id")
        parentID = c.flexibleString("parent_id")
        description = c.flexibleString("description") ?? ""
        dayOrder = c.flexibleInt("day_order")
        priority = c.flexibleInt("priority") ?? 1
        due = c.object(TodoistAccount.Due.self, "due")
        deadline = c.object(DateOnly.self, "deadline")?.date
        let duration = c.object(Duration.self, "duration")
        durationAmount = duration?.amount
        durationUnit = duration?.unit
        labels = (try? c.decodeIfPresent([String].self, forKey: AnyKey("labels"))) ?? []
        childOrder = c.flexibleInt("child_order")
        orderKey = c.flexibleString("order_key")
        checked = c.flexibleBool("checked") ?? false
        isDeleted = c.flexibleBool("is_deleted") ?? false
        responsibleUID = c.flexibleString("responsible_uid")
        completedCount = c.flexibleInt("completed_count")
        addedAt = c.flexibleString("added_at")
    }
}

extension TodoistAccount.Label: Decodable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        self.init(id: try c.required("id"), name: try c.required("name"), color: c.flexibleString("color"),
                  order: c.flexibleInt("item_order"), orderKey: c.flexibleString("order_key"),
                  isDeleted: c.flexibleBool("is_deleted") ?? false)
        description = c.flexibleString("description") ?? ""
        isFavorite = c.flexibleBool("is_favorite") ?? false
    }
}

extension TodoistAccount.Filter: Decodable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        self.init(id: try c.required("id"), name: try c.required("name"), query: try c.required("query"),
                  color: c.flexibleString("color"), order: c.flexibleInt("item_order"), orderKey: c.flexibleString("order_key"),
                  isDeleted: c.flexibleBool("is_deleted") ?? false)
        description = c.flexibleString("description") ?? ""
        isFavorite = c.flexibleBool("is_favorite") ?? false
    }
}

extension TodoistAccount.Reminder: Decodable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        let type = (c.flexibleString("type") ?? "").lowercased()
        let kind: Kind
        switch type {
        case "relative": kind = .relative
        case "absolute": kind = .absolute
        case "location": kind = .location
        default: kind = .other(type)
        }
        self.init(id: try c.required("id"), itemID: try c.required("item_id"), kind: kind,
                  due: c.object(TodoistAccount.Due.self, "due"), minuteOffset: c.flexibleInt("minute_offset"),
                  name: c.flexibleString("name"), trigger: c.flexibleString("loc_trigger"),
                  isUrgent: c.flexibleBool("is_urgent") ?? false, isDeleted: c.flexibleBool("is_deleted") ?? false)
    }
}

extension TodoistAccount.Comment: Decodable {
    private struct Attachment: Decodable {
        var name: String?
        var url: String?
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: AnyKey.self)
            name = c.flexibleString("file_name")
            url = c.flexibleString("file_url") ?? c.flexibleString("url")
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        let attachment = c.object(Attachment.self, "file_attachment")
        self.init(id: try c.required("id"), itemID: try c.required("item_id"), content: c.flexibleString("content") ?? "",
                  postedAt: c.flexibleString("posted_at"), fileName: attachment?.name, fileURL: attachment?.url,
                  isDeleted: c.flexibleBool("is_deleted") ?? false)
    }
}

extension TodoistAccount.User: Decodable {
    private struct Zone: Decodable { var timezone: String? }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        self.init(id: c.flexibleString("id"), inboxProjectID: c.flexibleString("inbox_project_id"),
                  autoReminder: c.flexibleInt("auto_reminder"), timeZone: c.object(Zone.self, "tz_info")?.timezone,
                  lang: c.flexibleString("lang"), joinedAt: c.flexibleString("joined_at").flatMap(TodoistCompleted.moment))
    }
}

extension TodoistAccount.Collaborator: Decodable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        self.init(id: try c.required("id"), name: c.flexibleString("full_name") ?? "")
    }
}
