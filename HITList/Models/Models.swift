import Foundation
import SwiftData
import HITListCore

// The current schema version (V6). V1 to V5 are frozen in SchemaV1Models.swift to SchemaV5Models.swift.
// CloudKit rules shaped these models: every attribute has a default or is optional,
// every relationship is optional, and there are no unique constraints. The full rule list is at the
// top of SchemaVersions.swift; read it before changing anything here.

typealias Project = HITListSchemaV6.Project
typealias TaskLabel = HITListSchemaV6.TaskLabel
typealias TaskItem = HITListSchemaV6.TaskItem
typealias SavedFilter = HITListSchemaV6.SavedFilter
typealias Profile = HITListSchemaV6.Profile
typealias Switchboard = HITListSchemaV6.Switchboard

extension HITListSchemaV6 {
    @Model
    final class Project {
        var id: UUID = UUID()
        var name: String = ""
        var colorHex: String = "#5E81F4"
        var sortOrder: Int = 0
        var createdAt: Date = Date()
        var updatedAt: Date = Date()
        @Relationship(deleteRule: .nullify, inverse: \TaskItem.project) var tasks: [TaskItem]? = []

        init(name: String, colorHex: String = "#5E81F4", sortOrder: Int = 0) {
            self.id = UUID()
            self.name = name
            self.colorHex = colorHex
            self.sortOrder = sortOrder
            self.createdAt = Date()
            self.updatedAt = Date()
        }

        func touch() { updatedAt = Date() }
    }
}

extension HITListSchemaV6 {
    @Model
    final class TaskLabel {
        var id: UUID = UUID()
        var name: String = ""
        var colorHex: String = "#9A9A9A"
        var createdAt: Date = Date()
        var updatedAt: Date = Date()
        @Relationship(deleteRule: .nullify, inverse: \TaskItem.labels) var tasks: [TaskItem]? = []

        init(name: String, colorHex: String = "#9A9A9A") {
            self.id = UUID()
            self.name = name
            self.colorHex = colorHex
            self.createdAt = Date()
            self.updatedAt = Date()
        }

        func touch() { updatedAt = Date() }
    }
}

extension HITListSchemaV6 {
    @Model
    final class TaskItem {
        var id: UUID = UUID()
        var title: String = ""
        var notes: String = ""
        /// 1 = most urgent ... 4 = none.
        var priority: Int = 4
        var dueDate: Date? = nil
        var hasDueTime: Bool = false
        var isCompleted: Bool = false
        var completedAt: Date? = nil
        /// `RecurrenceRule.encoded`, or nil.
        var recurrence: String? = nil
        var sortOrder: Int = 0
        var createdAt: Date = Date()
        var updatedAt: Date = Date()
        var project: Project? = nil
        var labels: [TaskLabel]? = []

        // V2 (build 5). Every field defaults to "as before", so V1 rows need no data migration.
        /// Minutes before the due time to remind ("!15mb" in quick add). Nil reminds at the due time.
        var reminderOffsetMinutes: Int? = nil
        /// A Todoist-style deadline, separate from the due date: the day it must be done by.
        var deadline: Date? = nil
        /// Where the task happens, as typed ("Costco"). No geofencing.
        var locationName: String? = nil
        /// Flipboard: flips needed within one interval before the switch counts as done. 1 is a plain switch.
        var flipTarget: Int = 1
        /// Flipboard: flips so far in the current interval.
        var flipCount: Int = 0
        /// Flipboard: when the current charging interval began; nil until the interval's first flip.
        var flipPeriodStart: Date? = nil

        // V3 (0.4.1): subtasks, one level deep, a checklist inside a task (brief 32). A subtask has a
        // title and a done state and its parent's Group; no date, priority, labels or reminder of its own.
        // Its place in the checklist is `sortOrder`. `TaskActions` keeps the one-level rule.
        /// The task this one is a subtask of; nil for a task in its own right.
        var parent: TaskItem? = nil
        /// This task's checklist, in no particular order (`orderedSubtasks`). Deleting the task deletes them.
        @Relationship(deleteRule: .cascade, inverse: \TaskItem.parent) var subtasks: [TaskItem]? = []

        // V5 (0.7.1): a reminder at a moment of its own (brief 48: "!15m" in quick add, 15 minutes from when
        // the task was added), separate from the due time and its `reminderOffsetMinutes`. It goes off once,
        // a repeating task's too (it doesn't roll on with the due date); nil for none.
        var reminderDate: Date? = nil

        // V6 (0.9.0 (21), brief 72): Switchboards, routines of switches. Both are about Flipboard switches only.
        /// The Switchboard this switch belongs to; nil for a loose switch on the main board (and every other task).
        var switchboard: Switchboard? = nil
        /// "Overdue becomes task": the switch is listed as today's task once it is due (or its Switchboard's toggle
        /// says so). Off: a switch is never a task, only a switch on the Flipboard.
        var overdueBecomesTask: Bool = false

        init(title: String, notes: String = "", priority: Int = 4, dueDate: Date? = nil, hasDueTime: Bool = false,
             project: Project? = nil, labels: [TaskLabel] = [], recurrence: RecurrenceRule? = nil) {
            self.id = UUID()
            self.title = title
            self.notes = notes
            self.priority = priority
            self.dueDate = dueDate
            self.hasDueTime = hasDueTime
            self.project = project
            self.labels = labels
            self.recurrence = recurrence?.encoded
            self.createdAt = Date()
            self.updatedAt = Date()
        }

        var priorityValue: Priority {
            get { Priority(clamping: priority) }
            set { priority = newValue.rawValue }
        }

        var recurrenceRule: RecurrenceRule? {
            get { recurrence.flatMap { RecurrenceRule(encoded: $0) } }
            set { recurrence = newValue?.encoded }
        }

        var labelList: [TaskLabel] { (labels ?? []).sorted { $0.name < $1.name } }

        var isSubtask: Bool { parent != nil }

        /// The checklist in order: `sortOrder`, then creation, then id, so every device shows the same order.
        var orderedSubtasks: [TaskItem] {
            (subtasks ?? []).sorted {
                if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
                if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
                return $0.id.uuidString < $1.id.uuidString
            }
        }

        func touch() { updatedAt = Date() }
    }
}

extension TaskItem: FilterableTask {
    var filterTitle: String { title }
    /// The description as it reads, without Markdown's marks (round 44): search and filters look for what is seen.
    var filterNotes: String { TaskNotes.searchable(notes) }
    var filterPriority: Int { priority }
    var filterDueDate: Date? { dueDate }
    var filterHasDueTime: Bool { hasDueTime }
    var filterIsCompleted: Bool { isCompleted }
    var filterProjectName: String? { project?.name }
    var filterLabelNames: [String] { (labels ?? []).map(\.name) }
    var filterIsRecurring: Bool { recurrence != nil }
    var filterCreatedDate: Date? { createdAt }
    var filterDeadline: Date? { deadline }
    var filterIsSubtask: Bool { parent != nil }
    /// `sortOrder`, which is a sub-task's place in its checklist, is any other task's in a list sorted by hand (round 44). A checklist's
    /// number is no such place either once the line stands by itself (`ManualOrder.least`).
    var filterManualOrder: Int { parent == nil && sortOrder >= ManualOrder.least ? sortOrder : 0 }
    /// Brief 72: "Overdue becomes task", by the switch's own toggle or its Switchboard's.
    var filterSwitchOptedIn: Bool { overdueBecomesTask || (switchboard?.overdueBecomesTask ?? false) }
    /// The clock of the Switchboard the switch resets with (brief 72; round 30: only a switch whose repeat is the
    /// board's own cadence keeps the board's clock, `resetBoard`).
    var filterSwitchboard: SwitchboardSchedule? { resetBoard?.schedule() }
}

extension TaskItem {
    /// The Switchboard whose clock this switch keeps: the board it is on, when its repeat is the board's own cadence
    /// (`SwitchboardSchedule.resets`). Nil for a loose switch and for one that sits on a board and keeps its own days
    /// (George, 2026-11-16: a board's reset is a default, not a lock). Every rule that asks "which clock" asks this,
    /// never `switchboard`, which only says where the switch is shown.
    var resetBoard: Switchboard? {
        guard let board = switchboard, board.resets(recurrenceRule) else { return nil }
        return board
    }
}

extension Switchboard {
    /// Daily or Weekly; a cadence a later build wrote reads as Daily.
    var cadenceValue: SwitchboardSchedule.Cadence {
        get { SwitchboardSchedule.cadence(stored: cadence) }
        set { cadence = newValue.rawValue }
    }

    /// Whether a switch with this repeat resets with the board (`SwitchboardSchedule.resets`).
    func resets(_ rule: RecurrenceRule?) -> Bool { SwitchboardSchedule.resets(rule, cadence: cadenceValue) }

    /// The weekday a weekly board resets on, as a Calendar weekday (0, "the week start", reads Settings).
    func resetWeekdayValue(weekStart: Int = Preferences.weekStartWeekday()) -> Int {
        SwitchboardSchedule.weekday(stored: resetWeekday, weekStart: weekStart)
    }

    /// The board's clock (core's `SwitchboardSchedule`): every board day and flip on it is worked out there.
    func schedule(weekStart: Int = Preferences.weekStartWeekday()) -> SwitchboardSchedule {
        SwitchboardSchedule(cadence: cadenceValue, resetMinutes: resetMinutes,
                            resetWeekday: resetWeekdayValue(weekStart: weekStart))
    }
}

/// A task of yours as a list row (brief 62, `ListRow`): its Group is its section under Sort by Group.
extension TaskItem: ListRowItem {
    var rowID: UUID { id }
    var rowGroupID: UUID? { project?.id }
}

/// How far through its checklist a task is: "2/5" on its row, "2 of 5" in the editor.
struct SubtaskProgress: Equatable {
    let done: Int
    let total: Int

    var compactText: String { "\(done)/\(total)" }
    var text: String { "\(done) of \(total)" }
    var isComplete: Bool { done == total }
}

extension TaskItem {
    /// Nil when the task has no subtasks.
    var subtaskProgress: SubtaskProgress? {
        let subtasks = subtasks ?? []
        guard !subtasks.isEmpty else { return nil }
        return SubtaskProgress(done: subtasks.filter(\.isCompleted).count, total: subtasks.count)
    }
}

extension HITListSchemaV6 {
    @Model
    final class SavedFilter {
        var id: UUID = UUID()
        var name: String = ""
        var query: String = ""
        var colorHex: String = "#B07CF5"
        var sortOrder: Int = 0
        var createdAt: Date = Date()
        var updatedAt: Date = Date()

        init(name: String, query: String, colorHex: String = "#B07CF5", sortOrder: Int = 0) {
            self.id = UUID()
            self.name = name
            self.query = query
            self.colorHex = colorHex
            self.sortOrder = sortOrder
            self.createdAt = Date()
            self.updatedAt = Date()
        }

        func touch() { updatedAt = Date() }
    }
}

extension HITListSchemaV6 {
    /// V4 (0.5.0, brief 34): the account's profile, a name and a picture, one per iCloud account. It lives in
    /// the same private store as the tasks and syncs the same way (record type CD_Profile). Two devices that
    /// each made one before they synced end up with two; `Deduplicator` merges them (`ProfileStore.mergeDuplicates`):
    /// the newest name, the newest picture, never none when either had one. Read and write it only through
    /// `ProfileStore`, which keeps the per-field times the merge needs and logs every write.
    @Model
    final class Profile {
        var id: UUID = UUID()
        /// The name as typed, trimmed; empty when none was set.
        var displayName: String = ""
        /// When `displayName` was last set on some device; nil until it first is. The merge keeps the newest.
        var nameUpdatedAt: Date? = nil
        /// A JPEG of at most 512 × 512 pixels and 200 KB (`ProfileAvatar.prepare`); synced as a CKAsset.
        @Attribute(.externalStorage) var avatarData: Data? = nil
        /// When the picture was last set or removed; nil until it first is.
        var avatarUpdatedAt: Date? = nil
        var createdAt: Date = Date()
        var updatedAt: Date = Date()

        init() {
            self.id = UUID()
            self.createdAt = Date()
            self.updatedAt = self.createdAt
        }
    }
}

extension HITListSchemaV6 {
    /// V6 (0.9.0 (21), brief 72): a named group of Flipboard switches, "Before Bed" or "Deep Clean", with a day of
    /// its own: Daily or Weekly, resetting at `resetMinutes` (04:00 for a new board), a weekly one on `resetWeekday`.
    /// Record type CD_Switchboard. A switch belongs to at most one (`TaskItem.switchboard`); deleting a board leaves
    /// its switches loose unless the person asks for them to go too (`Flipboard.deleteSwitchboard`). No default board
    /// is ever created, so two devices can't each make one. The clock's arithmetic is core's `SwitchboardSchedule`.
    @Model
    final class Switchboard {
        var id: UUID = UUID()
        var name: String = ""
        var sortOrder: Int = 0
        /// `SwitchboardSchedule.Cadence.rawValue`: "daily" or "weekly". A string, so a later cadence is not a retype.
        var cadence: String = "daily"
        /// Minutes after midnight the board resets at.
        var resetMinutes: Int = 240
        /// The weekday a weekly board resets on: 0 = the week start from Settings, else Calendar's 1...7.
        var resetWeekday: Int = 0
        /// "Overdue becomes task" for every switch on the board (a switch's own toggle opts it in too).
        var overdueBecomesTask: Bool = false
        var createdAt: Date = Date()
        var updatedAt: Date = Date()
        /// Leaving a board never deletes a switch; a switch deleted leaves the board.
        @Relationship(deleteRule: .nullify, inverse: \TaskItem.switchboard) var switches: [TaskItem]? = []

        init(name: String, sortOrder: Int = 0) {
            self.id = UUID()
            self.name = name
            self.sortOrder = sortOrder
            self.createdAt = Date()
            self.updatedAt = self.createdAt
        }

        func touch() { updatedAt = Date() }
    }
}

enum HITListSchema {
    /// The schema version the app runs on. Bump together with the typealiases at the top of this file.
    static let current: any VersionedSchema.Type = HITListSchemaV6.self
    static var models: [any PersistentModel.Type] { current.models }
    static var schema: Schema { Schema(versionedSchema: current) }
    static let cloudKitContainerID = "iCloud.com.trammells.hitlist"
}
