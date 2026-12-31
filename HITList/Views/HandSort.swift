import SwiftUI
import SwiftData
import HITListCore

/// A list sorted by hand, as it is shown (round 44): what becomes of a row that is dragged to another place in it, or that VoiceOver
/// moves a step.
@MainActor
struct HandSort {
    let rows: [TaskListRow]
    let popouts: PopoutController
    let context: ModelContext
    let reduceMotion: Bool

    /// `offset` counts the rows as they are shown, the moved one among them, as a list's `onMove` does.
    func move(_ id: UUID, to offset: Int) {
        // A task dragged here from another window's list may not be in this one.
        guard let row = rows.first(where: { $0.id == id }) else { return }
        guard row.ownTask != nil else { return popouts.showSharedRefusal() }
        let offset = min(max(offset, 0), rows.count)
        guard moves(id, to: offset) else { return }
        // A task has one number, its place in the Inbox and in its Group alike. So it goes, among all that have a place, right under the
        // row above it here, or right over the first; what was put in order in the other list stays in that order.
        let all = ManualOrder.ordered(placedElsewhere + rows), above = rows[..<offset].last { $0.id != id }
        guard let beside = above ?? rows[offset...].first(where: { $0.id != id }), let index = all.firstIndex(where: { $0.id == beside.id }) else { return }
        let places = ManualOrder.changes(moving: id, to: above == nil ? index : index + 1, in: all.map { .init(id: $0.id, number: Self.place(of: $0)) })
        withAnimation(HITMotion.standard(reduceMotion: reduceMotion)) {
            TaskActions.place(all.compactMap(\.ownTask), at: places, moved: id, in: context)
        }
    }

    /// The tasks that were given a place and are not in this list.
    private var placedElsewhere: [TaskListRow] {
        let here = Set(rows.map(\.id))
        let placed = (try? context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.sortOrder > 0 && $0.parent == nil }))) ?? []
        return placed.filter { $0.filterManualOrder > 0 && !here.contains($0.id) }.map { .own($0) }
    }

    /// Past the next row that can have a place: one that can't stays below those that have one, and beside it there is nowhere to stand.
    func step(_ id: UUID, by step: Int) {
        guard let index = index(of: id) else { return }
        let canBePlaced: (TaskListRow) -> Bool = { Self.place(of: $0) != nil }
        if step < 0 {
            if let next = rows[..<index].lastIndex(where: canBePlaced) { move(id, to: next) }
        } else if let next = rows[(index + 1)...].firstIndex(where: canBePlaced) {
            move(id, to: next + 1)
        }
    }

    func index(of id: UUID) -> Int? { rows.firstIndex { $0.id == id } }

    /// Whether a row let go at `offset` would be anywhere else than it is.
    func moves(_ id: UUID, to offset: Int) -> Bool {
        guard let index = index(of: id) else { return false }
        return offset != index && offset != index + 1
    }

    /// Nil: a row that is given none. A completed task keeps the one it had and gets no other.
    private static func place(of row: TaskListRow) -> Int? {
        guard let task = row.ownTask else { return nil }
        return task.isCompleted && task.filterManualOrder == 0 ? nil : task.filterManualOrder
    }
}

#if os(macOS)
/// Behind a row of a list sorted by hand: a dragged row let go on its upper half lands above it and on its lower half below, where a
/// line shows, as a Group's does in the sidebar. Not by the list's `onInsert`: that has no place below the last row while anything
/// follows it ("Add task" does), and says that it copies.
struct HandDropZone: View {
    let id: UUID
    let hand: HandSort
    @State private var line: VerticalEdge?

    var body: some View {
        HandDropTarget(id: id, hand: hand, line: $line)
            .overlay(alignment: .bottom) { if line == .bottom || isLastOfAll { mark } }
            .overlay(alignment: .top) { if line == .top { mark } }
            .accessibilityHidden(true)
    }

    /// The drag is below all rows, where it lands after this one.
    private var isLastOfAll: Bool { hand.rows.last?.id == id && HandDropEnd.shared.isOver(hand) }

    private var mark: some View {
        Capsule().fill(Theme.accent).frame(height: 2)
            .padding(.leading, ListMetrics.horizontalInset) // from the check circle to the end of the hairline
            .allowsHitTesting(false)
    }
}

/// The target itself, AppKit's: an `onDrop` in a row of a list is taken over by the list once the row changes, which then lets nothing
/// go below the last one.
private struct HandDropTarget: NSViewRepresentable {
    let id: UUID
    let hand: HandSort
    @Binding var line: VerticalEdge?

    func makeNSView(context: Context) -> TargetView { TargetView() }
    func updateNSView(_ view: TargetView, context: Context) { view.target = self }

    /// The edge that a drag at `y` of `height` is nearest to, and where the dragged row lands there; nil where it would not move.
    private func landing(at y: CGFloat, of height: CGFloat) -> (task: UUID, edge: VerticalEdge, offset: Int)? {
        guard let task = TaskDrag.current?.id, let index = hand.index(of: id) else { return nil }
        let edge = y > height / 2 ? VerticalEdge.bottom : .top, offset = edge == .bottom ? index + 1 : index
        return hand.moves(task, to: offset) ? (task, edge, offset) : nil
    }

    final class TargetView: NSView {
        var target: HandDropTarget?

        override init(frame: NSRect) {
            super.init(frame: frame)
            registerForDraggedTypes([.init(TaskDrag.type.identifier)])
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override var isFlipped: Bool { true }
        /// The mouse is the row's.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { HandDropEnd.shared.rows.add(self) }
        }

        /// `y` down from the top of what `hand`'s list shows, down from this row's; nil where that is another row's, or none's.
        func place(of y: CGFloat, in hand: HandSort) -> CGFloat? {
            guard target?.hand.popouts === hand.popouts, !isHiddenOrHasHiddenAncestor, let list = enclosingScrollView else { return nil }
            let place = convert(NSPoint(x: 0, y: y + list.contentInsets.top), from: list).y
            return bounds.minY <= place && place < bounds.maxY ? place : nil
        }

        func landing(at y: CGFloat) -> (task: UUID, edge: VerticalEdge, offset: Int)? { target?.landing(at: y, of: bounds.height) }

        private func landing(_ drag: any NSDraggingInfo) -> (task: UUID, edge: VerticalEdge, offset: Int)? {
            landing(at: convert(drag.draggingLocation, from: nil).y)
        }

        func show(_ edge: VerticalEdge?) { if target?.line != edge { target?.line = edge } }

        override func draggingEntered(_ drag: any NSDraggingInfo) -> NSDragOperation { draggingUpdated(drag) }

        override func draggingUpdated(_ drag: any NSDraggingInfo) -> NSDragOperation {
            let landing = landing(drag)
            show(landing?.edge)
            return landing == nil ? [] : .move
        }

        override func draggingExited(_ drag: (any NSDraggingInfo)?) { show(nil) }

        override func performDragOperation(_ drag: any NSDraggingInfo) -> Bool {
            show(nil)
            guard let target, let landing = landing(drag) else { return false }
            target.hand.move(landing.task, to: landing.offset)
            return true
        }
    }
}

/// A drag over a list sorted by hand but over none of its rows, which only the list hears of. Beside a row it is as over it: the list
/// draws its rows 16 pt short of its own edges, and the six dots stand at the very edge of a row, so that a drag begun there is soon
/// beside them. Else it is above the first or below the last.
@MainActor @Observable
final class HandDropEnd {
    static let shared = HandDropEnd()
    /// The window of the list whose last row shows the line under it. Only the last row asks.
    private var window: ObjectIdentifier?
    @ObservationIgnored fileprivate let rows = NSHashTable<HandDropTarget.TargetView>.weakObjects()
    @ObservationIgnored private weak var beside: HandDropTarget.TargetView?

    func isOver(_ hand: HandSort) -> Bool { window == ObjectIdentifier(hand.popouts) }

    /// Where the dragged row lands, let go `y` down from the top of what the list shows, and the line that says so; nil where it would
    /// not move.
    func landing(at y: CGFloat, in hand: HandSort) -> Int? {
        for row in rows.allObjects {
            guard let place = row.place(of: y, in: hand) else { continue }
            let landing = row.landing(at: place)
            show(landing?.edge, beside: row)
            return landing?.offset
        }
        let end = y < 30 ? 0 : hand.rows.count, lands = TaskDrag.current.map { hand.moves($0.id, to: end) } ?? false
        show(under: lands && end > 0 ? hand : nil)
        return lands ? end : nil
    }

    func clear() { show() }

    private func show(_ edge: VerticalEdge? = nil, beside row: HandDropTarget.TargetView? = nil, under hand: HandSort? = nil) {
        if beside !== row { beside?.show(nil) }
        beside = row
        row?.show(edge)
        let new = hand.map { ObjectIdentifier($0.popouts) }
        if window != new { window = new }
    }
}
#endif
