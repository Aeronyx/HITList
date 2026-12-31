#if os(macOS)
import AppKit
import SwiftUI
import HITListCore

/// A line of a list of the Mac, from the page's top.
enum TaskTableLine: Identifiable {
    enum ID: Hashable {
        case header(String), gap(String), row(UUID), event(String), add, foot
    }

    /// A section's header. `kind`: headers of one kind are equally tall.
    case header(String, section: Int, kind: String)
    /// What stands above a section without one.
    case gap(String)
    case row(TaskListRow, section: Int)
    case event(DayEvent)
    /// "Add task", or its card: so tall while it is closed, the room under it included.
    case add(CGFloat)
    /// A last line of the page's own: Show completed's, the search's way to the rest.
    case foot

    var id: ID {
        switch self {
        case .header(let id, _, _): .header(id)
        case .gap(let id): .gap(id)
        case .row(let row, _): .row(row.id)
        case .event(let event): .event(event.id)
        case .add: .add
        case .foot: .foot
        }
    }

    var section: Int {
        switch self {
        case .header(_, let section, _), .row(_, let section): section
        case .gap, .event, .add, .foot: 0
        }
    }

    var task: TaskItem? { if case .row(let row, _) = self { row.ownTask } else { nil } }
    var isHeader: Bool { if case .header = self { true } else { false } }

    /// What it opens when it is chosen; nil: it can't be.
    var selection: ListSelection? {
        guard case .row(let row, _) = self else { return nil }
        return switch row.kind {
        case .own(let task): .task(task)
        case .shared(let shared): .shared(SharedTaskRef(shared))
        }
    }
}

extension [TaskTableLine] {
    /// The lines of a page's sections, spaced as the system's list does it: one that has no header stands a little below what is above it.
    init(_ sections: [(header: TaskTableLine?, rows: [TaskTableLine])]) {
        self = sections.enumerated().flatMap { index, section -> [TaskTableLine] in
            let above: [TaskTableLine] = if let header = section.header { [header] } else if index > 0 { [.gap(section.rows.first.map { "\($0.id)" } ?? "\(index)")] } else { [] }
            return above + section.rows
        }
    }
}

/// What a list knows of its rows and does with them. The system's list was told by modifiers on each row; here a row on its way through
/// carries none of them, and the list asks when it needs to know.
struct TaskTableRows {
    /// How the rows of a section are drawn.
    var style: (Int) -> TaskRowStyle
    /// A completion's flash behind the row.
    var isFlashing: (UUID) -> Bool = { _ in false }
    /// The row is leaving, or about to: it moves and fades as only a live one does.
    var isBusy: (UUID) -> Bool = { _ in false }
    /// The two-finger swipes (`TaskRowSwipeButton`); nil: the list has none.
    var tomorrow: ((TaskListRow) -> Void)?
    var delete: ((TaskListRow) -> Void)?
    /// The list is sorted by hand: a Flipboard switch has a place too, and can be dragged.
    var isByHand = false
    /// Round the last line (`TaskTableLine.foot`), where it is not a task's row in this too.
    var footInsets: EdgeInsets?
    /// "Add task" is a card now.
    var cardIsOpen: () -> Bool = { false }
    /// A line has come near the screen.
    var comes: (TaskTableLine) -> Void = { _ in }
}

/// The Mac's list of tasks (round 45, brief 241; George: "it stutters when moving upwards and downwards quickly, jumps around at times,
/// causes lag, and makes it easy to scroll too far past the bottom point").
///
/// The system's `List` is a table too, one that learns how tall a row is by building it, and it builds each row that comes by, whatever
/// the speed: 10.8 ms of the main thread for one of ours, where a fast flick brings two or three in every 8.3 ms. This is that table with
/// both turned round: it knows every height before it draws the first row (`TaskRowHeight`), and a row is ink (`TaskRowPicture`) until
/// somebody needs the live one, the same `TaskRow` as everywhere.
///
/// AppKit does the rest as it did for the system's list: selection, keys, drags, swipes, floating headers, VoiceOver's rows.
struct TaskTable<Content: View>: NSViewRepresentable {
    let lines: [TaskTableLine]
    let selection: Binding<ListSelection?>
    let rows: TaskTableRows
    /// Another value takes the list back to its top: Completed's words have changed.
    var topOf: AnyHashable?
    /// A line as the page draws it.
    @ViewBuilder let content: (TaskTableLine) -> Content

    func makeCoordinator() -> TaskTableController<Content> { TaskTableController(self) }

    func makeNSView(context: Context) -> TaskTableScrollView {
        context.coordinator.makeView(context.environment)
    }

    func updateNSView(_ view: TaskTableScrollView, context: Context) {
        context.coordinator.update(to: self, context.environment, context.transaction)
    }

    static func dismantleNSView(_ view: TaskTableScrollView, coordinator: TaskTableController<Content>) {
        coordinator.leave()
    }
}

/// What is hosted in a line: the page's own view of it on the row's insets, in the page's environment.
struct TaskTableHosted<Content: View>: View {
    let id: TaskTableLine.ID
    let insets: EdgeInsets
    let environment: EnvironmentValues
    /// Told how tall it is by itself.
    let measured: (CGFloat) -> Void
    let content: Content

    var body: some View {
        content
            .padding(insets)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measured($0) }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .environment(\.self, environment)
            .id(id)
    }
}
#endif
