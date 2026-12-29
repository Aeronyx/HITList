import Foundation

/// The minimal view of a task that filtering and autocomplete need.
/// The app's persistence model conforms to this so the core never depends on SwiftData.
public protocol FilterableTask {
    var filterTitle: String { get }
    var filterNotes: String { get }
    /// 1...4, where 1 is most urgent and 4 is "none".
    var filterPriority: Int { get }
    var filterDueDate: Date? { get }
    var filterHasDueTime: Bool { get }
    var filterIsCompleted: Bool { get }
    var filterProjectName: String? { get }
    var filterLabelNames: [String] { get }
    var filterIsRecurring: Bool { get }
    /// When the task was created, for `created:` terms. `nil` (the default) never matches them.
    var filterCreatedDate: Date? { get }
    /// The day it must be done by, apart from when it is due, for `deadline:` terms. `nil` (the default): it has none.
    var filterDeadline: Date? { get }
    /// A subtask lives inside its parent and is never a row of its own (`TaskOrdering.topLevel`). Default false.
    var filterIsSubtask: Bool { get }
    /// "Overdue becomes task" (brief 72): a Flipboard switch that is listed as today's task once it is due, by its
    /// own toggle or its Switchboard's (`FlipboardSwitch.listing`). Default false: a switch is never a task.
    var filterSwitchOptedIn: Bool { get }
    /// The clock of the Switchboard a switch resets with (`SwitchboardSchedule`): the board it is on, when its repeat is
    /// the board's own cadence (`SwitchboardSchedule.resets`). Nil for a loose switch, for a switch that sits on a
    /// board and keeps its own days, and for every task that isn't a switch (the default).
    var filterSwitchboard: SwitchboardSchedule? { get }
    /// Its place in a list sorted by hand (`ManualOrder`); 0 (the default): it was never given one.
    var filterManualOrder: Int { get }
}

extension FilterableTask {
    public var filterCreatedDate: Date? { nil }
    public var filterDeadline: Date? { nil }
    public var filterIsSubtask: Bool { false }
    public var filterSwitchOptedIn: Bool { false }
    public var filterSwitchboard: SwitchboardSchedule? { nil }
    public var filterManualOrder: Int { 0 }
}

/// A plain value implementation, handy for tests and for snapshots.
public struct PlainTask: FilterableTask, Equatable, Sendable {
    public var filterTitle: String
    public var filterNotes: String
    public var filterPriority: Int
    public var filterDueDate: Date?
    public var filterHasDueTime: Bool
    public var filterIsCompleted: Bool
    public var filterProjectName: String?
    public var filterLabelNames: [String]
    public var filterIsRecurring: Bool
    public var filterCreatedDate: Date?
    public var filterDeadline: Date?
    public var filterIsSubtask: Bool
    public var filterSwitchOptedIn: Bool
    public var filterSwitchboard: SwitchboardSchedule?
    public var filterManualOrder: Int

    public init(
        title: String,
        notes: String = "",
        priority: Int = 4,
        dueDate: Date? = nil,
        hasDueTime: Bool = false,
        isCompleted: Bool = false,
        projectName: String? = nil,
        labelNames: [String] = [],
        isRecurring: Bool = false,
        createdDate: Date? = nil,
        deadline: Date? = nil,
        isSubtask: Bool = false,
        switchOptedIn: Bool = false,
        switchboard: SwitchboardSchedule? = nil,
        manualOrder: Int = 0
    ) {
        filterTitle = title
        filterNotes = notes
        filterPriority = priority
        filterDueDate = dueDate
        filterHasDueTime = hasDueTime
        filterIsCompleted = isCompleted
        filterProjectName = projectName
        filterLabelNames = labelNames
        filterIsRecurring = isRecurring
        filterCreatedDate = createdDate
        filterDeadline = deadline
        filterIsSubtask = isSubtask
        filterSwitchOptedIn = switchOptedIn
        filterSwitchboard = switchboard
        filterManualOrder = manualOrder
    }
}
