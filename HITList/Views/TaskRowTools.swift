import SwiftUI
import HITListCore

extension EnvironmentValues {
    /// The rows of this list show their tools under the mouse (`TaskRowTools`): the Mac's lists. Off everywhere else: a card of
    /// Upcoming's board lights as a whole.
    @Entry var showsTaskRowTools = false
}

/// What a row offers under the mouse, by what its task allows.
struct TaskRowToolChoice: Equatable {
    /// The six dots: the row can be dragged.
    let handle: Bool
    /// The pencil; without it an eye: a shared task you may only look at opens all the same.
    let edits: Bool
    let reschedules: Bool

    #if DEBUG
    /// How many rows were drawn, for the tests: each asks once.
    @MainActor private(set) static var asked = 0
    #endif

    /// `byHand`: in a list sorted by hand a switch has a place too, though its date does not move.
    @MainActor init(_ task: TaskItem, byHand: Bool = false) {
        #if DEBUG
        Self.asked += 1
        #endif
        let movesDate = TaskRescheduling.movesDate(of: task)
        handle = !task.isCompleted && (movesDate || byHand)
        edits = true
        reschedules = movesDate
    }

    @MainActor init(_ row: SharedRow) {
        #if DEBUG
        Self.asked += 1
        #endif
        handle = row.canWrite && !row.task.isCompleted
        edits = row.canWrite
        reschedules = row.canWrite
    }
}

#if os(macOS)
/// Under the mouse a row of a list shows six dots at its left, outside the checkbox, and an Edit and a Reschedule at its right (round
/// 44; George: "a nice visual to show which task is hovered"). They fade in over the row: it is laid out as it was, and so are the
/// rows beside it. Goes inside `TaskRowBox`: only what is in here changes with the mouse, never the row's own body or its list's.
struct TaskRowTools: ViewModifier {
    let choice: TaskRowToolChoice
    let id: UUID
    /// Where the list is sorted by hand, a dragged row is let go between two of its rows.
    let byHand: HandSort?
    /// The row's title, which the buttons never cover, nor the lock after it, and its Group as its second line ends with it.
    let title: String
    var hasLock = false
    let group: (name: String, colorHex: String)?
    /// Settings → Appearance → Compact rows.
    let compact: Bool
    /// The row's calendar is open: the row it belongs to stays marked.
    let isHeld: Bool
    let edit: () -> Void
    let reschedule: () -> Void

    @Environment(\.showsTaskRowTools) private var isOn
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func body(content: Content) -> some View {
        if isOn {
            content
                .background { if let byHand { HandDropZone(id: id, hand: byHand).modifier(WholeRow(compact: compact)) } }
                .overlay {
                    ZStack {
                        if isHovered || isHeld { tools.transition(.opacity) }
                        if isHovered {
                            ScrollWatch { isHovered = false }.modifier(WholeRow(compact: compact)).allowsHitTesting(false)
                        }
                    }
                    .animation(HITMotion.quick(reduceMotion: reduceMotion), value: isHovered || isHeld)
                }
                .contentShape(TaskRowReach(compact: compact))
                .hitHover { inside in
                    if inside { RowUnderTheMouse.entered { isHovered = false } }
                    isHovered = inside
                }
        } else {
            content
        }
    }

    private var tools: some View {
        ZStack(alignment: .topLeading) {
            if choice.handle { TaskRowHandle() }
            // Beside the title where it leaves the room; else on the second line, before the Group: the title is never covered.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 0) {
                    Text(title).font(HITType.taskTitle).tracking(HITType.taskTitleTracking).lineLimit(1).fixedSize().hidden()
                    Spacer(minLength: HITSpacing.m)
                    buttons
                        .padding(.trailing, hasLock ? TaskRowMetrics.lockRoom : 0)
                }
                .frame(height: TaskRowMetrics.lineHeight)
                .padding(.leading, TaskRowMetrics.checkSize + 2 + TaskRowMetrics.checkGap)
                .frame(maxHeight: .infinity, alignment: .top)
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    lineEnd.hidden().overlay(alignment: .leading) {
                        buttons
                            .padding(.leading, HITSpacing.l)
                            // Over the last label of a crowded line.
                            .background {
                                LinearGradient(stops: [.init(color: Theme.background.opacity(0), location: 0), .init(color: Theme.background, location: 0.25)],
                                               startPoint: .leading, endPoint: .trailing)
                                    .padding(.vertical, 5) // the line's height, clear of the hairline under a compact row
                            }
                            .fixedSize()
                            .alignmentGuide(.leading) { $0.width + (group == nil ? 0 : HITSpacing.s) }
                    }
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
            // Where the row's own lines end.
            .padding(.trailing, TaskRowMetrics.checkGap)
        }
        // The row's menu and VoiceOver's actions say all of it.
        .accessibilityHidden(true)
    }

    /// The end of the second line as the row draws it.
    @ViewBuilder
    private var lineEnd: some View {
        if let group {
            TaskRowGroupItem(name: group.name, colorHex: group.colorHex).lineLimit(1)
        } else {
            Text(" ").font(HITType.taskMeta).frame(width: 0)
        }
    }

    private var buttons: some View {
        HStack(spacing: 2) {
            Button(action: edit) { Image(systemName: choice.edits ? "pencil" : "eye") }
                .help(choice.edits ? "Edit" : "Open")
            if choice.reschedules {
                Button(action: reschedule) { Image(systemName: "calendar") }
                    .help("Reschedule")
            }
        }
        .buttonStyle(HITIconButtonStyle(font: .system(size: 13)))
        // The last glyph ends where the Group's dot does, not its 24 pt target.
        .offset(x: 4)
    }
}

/// The six dots that say a row can be dragged. The whole row can: the list starts the drag wherever the row is taken.
struct TaskRowHandle: View {
    /// Two by three, each on the pixels of a 2x screen.
    struct Dots: Shape {
        static let dot: CGFloat = 2.5
        static let pitch: CGFloat = 4.5
        static let size = CGSize(width: pitch + dot, height: 2 * pitch + dot)

        func path(in rect: CGRect) -> Path {
            var path = Path()
            for column in 0..<2 {
                for row in 0..<3 {
                    path.addEllipse(in: CGRect(x: rect.minX + CGFloat(column) * Self.pitch, y: rect.minY + CGFloat(row) * Self.pitch,
                                               width: Self.dot, height: Self.dot))
                }
            }
            return path
        }
    }

    var body: some View {
        Dots().fill(Theme.secondaryText)
            .frame(width: Dots.size.width, height: Dots.size.height)
            // Half way between the edge of the list's highlight and the check circle, 6 pt from each, and level with the circle.
            .frame(width: ListMetrics.horizontalInset, height: TaskRowMetrics.lineHeight, alignment: .leading)
            .offset(y: 0.75)
            .contentShape(Rectangle())
            .pointerStyle(.grabIdle)
            .offset(x: -ListMetrics.horizontalInset)
    }
}

/// All of a row that the mouse counts as the row: its content (its frame) and its insets, so that no strip between two rows belongs
/// to neither, and the handle in the margin can be taken.
struct TaskRowReach: Shape {
    var isOn = true
    let compact: Bool

    static func up(compact: Bool) -> CGFloat { compact ? ListMetrics.compactRowTopInset : ListMetrics.rowTopInset }

    func path(in rect: CGRect) -> Path {
        Path(isOn ? rect.insetBy(dx: -ListMetrics.horizontalInset, dy: -Self.up(compact: compact)) : rect)
    }
}

/// The same as room for a view.
private struct WholeRow: ViewModifier {
    let compact: Bool

    func body(content: Content) -> some View {
        content.padding(.horizontal, -ListMetrics.horizontalInset).padding(.vertical, -TaskRowReach.up(compact: compact))
    }
}

/// In the row under the mouse alone: hears its list scroll. Under a mouse that rests the row goes away with the list, and nobody tells
/// it that the mouse is on another by now; the other says so for itself when the mouse moves.
private struct ScrollWatch: NSViewRepresentable {
    let left: () -> Void

    func makeNSView(context: Context) -> WatchView { WatchView() }
    func updateNSView(_ view: WatchView, context: Context) { view.left = left }

    final class WatchView: NSView {
        var left: () -> Void = {}

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard window != nil, let clip = enclosingScrollView?.contentView else { return }
            clip.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: clip)
        }

        @objc private func scrolled() {
            guard let window, !bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)) else { return }
            left()
        }
    }
}

/// There is one mouse, and one row under it. A row can miss that the mouse has left (a drag, a list that scrolls, a card that opens),
/// so the next one says so for it.
@MainActor
enum RowUnderTheMouse {
    private static var leave: (() -> Void)?

    static func entered(_ leave: @escaping () -> Void) {
        clear()
        self.leave = leave
    }

    static func clear() {
        leave?()
        leave = nil
    }
}
#endif
