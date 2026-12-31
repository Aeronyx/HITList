import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import HITListCore

extension View {
    /// The list begins a drag of the row's task wherever the row is taken, and a click still selects it (the Mac). `.onDrag` on the
    /// row or on its handle does not go with a list that selects: the row passed over as the drag began could be selected, which
    /// opens its task.
    func dragsTask(_ task: TaskItem, byHand: Bool = false) -> some View {
        #if os(macOS)
        itemProvider { TaskDrag.canDrag(task, byHand: byHand) ? TaskDrag.begin(.init(task)) : nil }
        #else
        self
        #endif
    }

    func dragsTask(_ row: SharedRow) -> some View {
        #if os(macOS)
        itemProvider { TaskDrag.canDrag(row) ? TaskDrag.begin(.init(row)) : nil }
        #else
        self
        #endif
    }

    /// On a list of task rows (the Mac): they show their tools under the mouse, and one that is let go in a sorted list flies back,
    /// with a toast that says why and, where the list can be (`sortByHand`), offers to sort it by hand.
    func taskRowTools(sortedBy sort: ListSort, byHand: HandSort? = nil, sortByHand: (() -> Void)? = nil) -> some View {
        #if os(macOS)
        environment(\.showsTaskRowTools, true).modifier(TaskListDrop(sort: sort, byHand: byHand, sortByHand: sortByHand))
        #else
        self
        #endif
    }
}

#if os(macOS)
/// A task dragged by its row or by its card in Upcoming (round 44; George: "allowing the user to drag and drop the task"), onto
/// Inbox, Today or a Group in the sidebar, or a day in Upcoming. What travels is the task's id, in a type of the app's own that no
/// other app is offered and no text field takes (it used to be plain text: a card let go over Search left its id in the field).
@MainActor
enum TaskDrag {
    /// A dynamic type, as `SwitchDrag.type`: nothing to declare in the app's Info.plist.
    static let type = UTType(tag: "hitlist-task", tagClass: .filenameExtension, conformingTo: .data) ?? .data

    /// What a target needs to know of the task to say at once whether a drop would change anything: a drag's own data comes only
    /// later. As it was when the drag began; the drop itself asks the store again.
    struct Dragged: Equatable {
        let id: UUID
        var groupID: UUID?
        var due: Date?
        /// False on a Flipboard switch's card: its date moves only when it is flipped.
        var movesDate = true
        var isShared = false
        /// A shared task you may only look at.
        var isReadOnly = false

        init(_ task: TaskItem) {
            id = task.id
            groupID = task.project?.id
            due = task.dueDate
            movesDate = TaskRescheduling.movesDate(of: task) && !task.isCompleted
        }

        init(_ row: SharedRow) {
            id = row.id
            due = row.task.due.value?.date
            movesDate = !row.task.isCompleted
            isShared = true
            isReadOnly = !row.canWrite
        }

        /// Whether a move to `day` would change it.
        func changes(to day: Date, calendar: Calendar = .current) -> Bool {
            movesDate && due.map { calendar.startOfDay(for: $0) } != calendar.startOfDay(for: day)
        }
    }

    /// The task of the drag that began last. A target believes it only of a drag that carries `type`.
    private(set) static var current: Dragged?
    /// Where it first came over the list it is dragged from: where it was picked up.
    fileprivate static var pickedUp: CGPoint?

    /// Whether a list's row can be dragged: an open task that isn't a switch (which has a place in a list sorted by hand, and can go
    /// nowhere else), and no shared one that you may only look at.
    static func canDrag(_ task: TaskItem, byHand: Bool = false) -> Bool { !task.isCompleted && (byHand || TaskRescheduling.movesDate(of: task)) }
    static func canDrag(_ row: SharedRow) -> Bool { !row.task.isCompleted && row.canWrite }

    /// Posted while a drag is over a list that is sorted by hand and over no row of it that takes it: its table makes all of them live
    /// (`TaskTableController`), also for a drag that began in another window.
    static let isOverAList = Notification.Name("TaskDrag.isOverAList")

    /// The same for a table of AppKit's (`TaskTable`), which carries it on a pasteboard and offers it to no other app.
    static func lift(_ dragged: Dragged) -> NSPasteboardItem {
        _ = begin(dragged)
        let item = NSPasteboardItem()
        item.setData(Data(dragged.id.uuidString.utf8), forType: .init(type.identifier))
        return item
    }

    /// Asked as a drag begins, and only then.
    static func begin(_ dragged: Dragged) -> NSItemProvider {
        current = dragged
        pickedUp = nil
        let provider = NSItemProvider(), id = Data(dragged.id.uuidString.utf8)
        provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .ownProcess) { done in
            done(id, nil)
            return nil
        }
        return provider
    }
}

/// A place that takes a dragged task: it lights only where the drop would change something.
struct TaskDropDelegate: DropDelegate {
    let takes: (TaskDrag.Dragged) -> Bool
    let light: (Bool) -> Void
    /// Whether it took the task; else the task flies back.
    let drop: (TaskDrag.Dragged) -> Bool

    private func taken(_ info: DropInfo) -> TaskDrag.Dragged? {
        guard info.hasItemsConforming(to: [TaskDrag.type]), let dragged = TaskDrag.current, takes(dragged) else { return nil }
        return dragged
    }

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [TaskDrag.type]) }
    func dropEntered(info: DropInfo) { if let dragged = taken(info), !dragged.isReadOnly { light(true) } }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: taken(info) == nil ? .forbidden : .move) }
    func dropExited(info: DropInfo) { light(false) }

    func performDrop(info: DropInfo) -> Bool {
        light(false)
        // The mouse was the drag's: the row it was taken from hears that it has left only when it moves again.
        RowUnderTheMouse.clear()
        return taken(info).map(drop) ?? false
    }
}

// MARK: - The sidebar

/// A place in the sidebar that takes a dragged task. Nothing else there does: not Shared Tasks, where a task would lose its labels
/// and its repeat (the editor asks first), nor a label or a filter, which are no places.
enum TaskDropPlace: Equatable {
    /// Out of its Group.
    case inbox
    case today
    case group(UUID)

    func takes(_ dragged: TaskDrag.Dragged, now: Date = Date()) -> Bool {
        // A switch, dragged in a list sorted by hand, belongs on the Flipboard.
        guard dragged.movesDate else { return false }
        return switch self {
        case .inbox: !dragged.isShared && dragged.groupID != nil
        case .group(let id): !dragged.isShared && dragged.groupID != id
        case .today: !dragged.isReadOnly && dragged.changes(to: now)
        }
    }

    /// The drop: the move, and its toast with Undo.
    @MainActor
    func take(_ dragged: TaskDrag.Dragged, popouts: PopoutController, in context: ModelContext, now: Date = Date()) -> Bool {
        if self == .today, dragged.isShared {
            guard let row = popouts.sharedRows.row(dragged.id) else { return false }
            return (try? popouts.moveShared(row, to: now, now: now)) != nil
        }
        guard let task = TaskActions.task(withID: dragged.id, in: context), !task.isCompleted else { return false }
        switch self {
        case .today: return popouts.move(task, to: now, in: context, now: now) != nil
        case .inbox: return popouts.move(task, toGroup: nil, in: context)
        case .group(let id):
            guard let group = (try? context.fetch(FetchDescriptor<Project>(predicate: #Predicate { $0.id == id })))?.first else { return false }
            return popouts.move(task, toGroup: group, in: context)
        }
    }
}

extension View {
    /// This sidebar row takes dragged tasks (`TaskDropPlace`).
    func takesDraggedTasks(_ place: TaskDropPlace) -> some View { modifier(SidebarDrop(place: place)) }
}

/// The one drop target of a sidebar row: for a dragged task (`place`), for a Group or a Filter on its way to a new place (`rows`), or
/// both. Two targets on one row would be one: the inner hears of every drag over it and the outer of none.
struct SidebarDrop: ViewModifier {
    let place: TaskDropPlace?
    var rows: (any DropDelegate)?
    @State private var isLit = false
    @Environment(\.modelContext) private var context
    /// Optional: the offscreen renders of the sidebar have none.
    @Environment(PopoutController.self) private var popouts: PopoutController?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            // As a day of Upcoming's week strip lights, in the selected row's shape.
            .background { if place != nil { shape.fill(Theme.accent.opacity(0.22)).modifier(lit) } }
            .overlay { if place != nil { shape.strokeBorder(Theme.accent, lineWidth: 1.5).modifier(lit) } }
            .onDrop(of: types, delegate: Either(tasks: tasks, rows: rows))
    }

    private var types: [UTType] {
        var types: [UTType] = []
        if place != nil { types.append(TaskDrag.type) }
        if rows != nil { types.append(.text) }
        return types
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: MacSidebarMetrics.rowRadius, style: .circular) }
    private var lit: Lit { Lit(isLit: isLit, reduceMotion: reduceMotion) }

    private struct Lit: ViewModifier {
        let isLit: Bool
        let reduceMotion: Bool

        func body(content: Content) -> some View {
            content
                .padding(.horizontal, MacSidebarMetrics.rowInset)
                .opacity(isLit ? 1 : 0)
                .animation(HITMotion.quick(reduceMotion: reduceMotion), value: isLit)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private var tasks: TaskDropDelegate? {
        place.map { place in
            TaskDropDelegate(takes: { place.takes($0) }, light: { isLit = $0 },
                             drop: { dragged in popouts.map { place.take(dragged, popouts: $0, in: context) } ?? false })
        }
    }

    /// What is dragged says whose drop it is.
    private struct Either: DropDelegate {
        let tasks: TaskDropDelegate?
        let rows: (any DropDelegate)?

        private func whose(_ info: DropInfo) -> (any DropDelegate)? { info.hasItemsConforming(to: [TaskDrag.type]) ? tasks : rows }
        func validateDrop(info: DropInfo) -> Bool { whose(info)?.validateDrop(info: info) ?? false }
        func dropEntered(info: DropInfo) { whose(info)?.dropEntered(info: info) }
        func dropUpdated(info: DropInfo) -> DropProposal? { whose(info)?.dropUpdated(info: info) }
        func dropExited(info: DropInfo) { whose(info)?.dropExited(info: info) }
        func performDrop(info: DropInfo) -> Bool { whose(info)?.performDrop(info: info) ?? false }
    }
}

// MARK: - A list

private struct TaskListDrop: ViewModifier {
    let sort: ListSort
    let byHand: HandSort?
    let sortByHand: (() -> Void)?
    @Environment(PopoutController.self) private var popouts: PopoutController?

    func body(content: Content) -> some View {
        content.onDrop(of: [TaskDrag.type], delegate: TaskListDelegate(byHand: byHand) {
            popouts?.showSortRefusal(sort, sortByHand: sortByHand)
        })
    }
}

/// `onDrop` is asked for a proposal the system can carry out: with `.forbidden` the list would never hear of the drop.
private struct TaskListDelegate: DropDelegate {
    /// A row put back where it was picked up was moved nowhere: a click with a tremble in it asks for no toast.
    private static let tremble: CGFloat = 16
    let byHand: HandSort?
    let refuse: () -> Void

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [TaskDrag.type]) }
    func dropEntered(info: DropInfo) { if TaskDrag.pickedUp == nil { TaskDrag.pickedUp = info.location } }
    func dropExited(info: DropInfo) { HandDropEnd.shared.clear() }

    /// Over none of the rows of a list sorted by hand (`HandDropZone`): beside one, above the first, or anywhere below the last.
    func dropUpdated(info: DropInfo) -> DropProposal? {
        guard let byHand else { return DropProposal(operation: .move) }
        NotificationCenter.default.post(name: TaskDrag.isOverAList, object: nil)
        return DropProposal(operation: HandDropEnd.shared.landing(at: info.location.y, in: byHand) == nil ? .forbidden : .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        if let byHand, let dragged = TaskDrag.current {
            let offset = HandDropEnd.shared.landing(at: info.location.y, in: byHand)
            HandDropEnd.shared.clear()
            if let offset { byHand.move(dragged.id, to: offset) }
            return true
        }
        if let start = TaskDrag.pickedUp, abs(info.location.y - start.y) < Self.tremble { return false }
        refuse()
        return false
    }
}
#endif
