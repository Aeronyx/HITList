import SwiftUI
import HITListCore

// Pieces Shared Tasks shares (briefs 51, 64): the Preview badge, the avatar stack of the people a task is shared with,
// and a shared task's row, drawn like `TaskRow` (which binds a `TaskItem` from the task store, so it can't show a
// shared task itself).

/// "Preview", a small capsule beside the Shared Tasks name.
struct SharedPreviewBadge: View {
    /// Smaller, for the Mac and iPad sidebar row.
    var compact = false

    var body: some View {
        Text("Preview")
            .font(HITType.caption2Semibold)
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, compact ? 4 : 6)
            .padding(.vertical, compact ? 1 : 2)
            .background(Capsule().fill(Theme.accent.opacity(0.15)))
            .accessibilityLabel("Preview")
    }
}

/// Up to three faces, overlapping, and "+2" for the rest: who is in a shared list.
struct SharedAvatarStack: View {
    let people: [SharedPerson]
    var size: CGFloat = 22
    var limit = 3
    /// The ring that separates overlapping faces: the colour of what they sit on.
    var ring: Color = Theme.background

    /// How far each face overlaps the one before it.
    static let overlap: CGFloat = 0.3

    /// The stack's width for `count` people at `size`.
    static func width(count: Int, size: CGFloat, limit: Int = 3) -> CGFloat {
        let faces = min(count, limit) + (count > limit ? 1 : 0)
        guard faces > 0 else { return 0 }
        return size + CGFloat(faces - 1) * size * (1 - overlap)
    }

    var body: some View {
        let shown = Array(people.prefix(limit))
        let lineWidth = max(1, min(1.5, size / 12))
        HStack(spacing: -size * Self.overlap) {
            ForEach(shown) { person in
                ProfileAvatarView(imageData: person.avatar, name: person.avatarName, size: size)
                    .overlay(Circle().strokeBorder(ring, lineWidth: lineWidth))
                    .opacity(person.isPending ? 0.5 : 1)
            }
            if people.count > limit {
                Text("+\(people.count - limit)")
                    .font(HITFont.inter(size * 0.45, .semibold))
                    .minimumScaleFactor(0.5)
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: size, height: size)
                    .background(Circle().fill(Theme.elevated))
                    .overlay(Circle().strokeBorder(ring, lineWidth: lineWidth))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.accessibilityLabel(people))
    }

    static func accessibilityLabel(_ people: [SharedPerson]) -> String {
        let names = people.filter { !$0.isPending }.map { $0.isMe ? "you" : $0.name }
        return names.isEmpty ? "Only you" : "Shared with " + ListFormatter.localizedString(byJoining: names)
    }
}

/// Who a shared task is shared with, where a task of yours has its labels (brief 64): their faces overlapped, in the
/// meta line's own height, so a shared row is exactly as tall as one of yours. The height is the line's, read from a
/// space set in the meta font, so the faces follow the type wherever it changes (the Duo's side island, Dynamic Type).
struct SharedRowPeople: View {
    let people: [SharedPerson]
    /// The ring between faces: the row's ground (a list's background, a board card's surface).
    var ring: Color = Theme.background
    @Environment(\.listIslandPlacement) private var islandPlacement
    @State private var line: CGFloat = 12

    var body: some View {
        if !people.isEmpty {
            Text(" ")
                .font(HITType.taskMeta(for: islandPlacement))
                .hidden()
                .frame(width: SharedAvatarStack.width(count: people.count, size: line))
                // The stack is its own accessibility element ("Shared with Sam and Alex"); the space under it is hidden.
                .overlay(alignment: .leading) { SharedAvatarStack(people: people, size: line, ring: ring) }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { line = max(1, $0) }
        }
    }
}

/// A shared task as a row of your lists (briefs 62, 64): a task of yours to look at, drawn from `TaskRow`'s own parts
/// (the check circle in its priority's colour, the title, the description's first line, the date), with the people it
/// is shared with where your labels go and "Shared Tasks" with its dot where your Group sits. No people glyph and no
/// list name. Completing, Undo and opening it are the list's (`onToggleCompletion`, the list's selection); its menu
/// changes it in the shared store.
struct SharedTaskListRow: View {
    let row: SharedRow
    var now: Date
    /// "Shared Tasks" at the end of the second line; off in the Group's own screen and under its section header.
    var showGroup = true
    /// Under a header that names the day: the row shows only the time (or nothing for an all-day task).
    var hidesDay = false
    var completionPhase: CompletionPhase? = nil
    /// Pick Date…'s calendar on this row, where the list opens it from elsewhere too (Upcoming's swipe); nil: the row
    /// keeps its own.
    var pickingDate: Binding<Bool>? = nil
    /// How the list moves the task (Upcoming's, with its word when the list refuses); nil: the shared store's
    /// `reschedule`. Nil `Date`: no date.
    var onMove: ((Date?) -> Void)? = nil
    /// The list it is in, where that is sorted by hand: a task of yours can be put above or below it.
    var byHand: HandSort? = nil
    var onToggleCompletion: () -> Void
    @State private var picksDate = false
    /// Pick Date…'s ask, kept honest (brief 196).
    @State private var calendar = RowCalendarOpener()
    /// Optional: a row drawn outside the app shell (tests) deletes at once.
    @Environment(PopoutController.self) private var popouts: PopoutController?
    @AppStorage(Preferences.compactRows, store: AppGroup.defaults) private var compactRows = Preferences.compactRowsDefault
    /// The board's cards let the meta line wrap (brief 56).
    @Environment(\.taskMetaWraps) private var metaWraps
    @Environment(\.listIslandPlacement) private var islandPlacement
    #if os(macOS)
    @Environment(\.showsTaskRowTools) private var showsTools
    #else
    private let showsTools = false
    #endif
    @HITEffectsSetting private var effects
    /// The priority written out under Differentiate Without Colour, as `TaskRow` (brief 94).
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    private var task: SharedTask { row.task }
    private var priority: Priority { Priority(clamping: task.priority.value) }
    /// Checked while its completion animates too, as `TaskRow`.
    private var isChecked: Bool { task.isCompleted || completionPhase != nil }

    private var checkColor: Color {
        if completionPhase != nil { return priority == .p4 ? Theme.accent : priority.color }
        return task.isCompleted ? Theme.secondaryText : priority.color
    }

    var body: some View {
        TaskRowBox {
            content
                .separatorClearsTheBarColumn()
                .taskRowSpeech(label: task.title.value, value: speechValue,
                               actionName: TaskRowSpeech.actionName(isChecked: isChecked, isSwitch: false),
                               canToggle: row.canWrite, toggle: onToggleCompletion)
                #if os(macOS)
                .modifier(TaskRowTools(choice: TaskRowToolChoice(row), id: row.id, byHand: byHand, title: task.title.value,
                                       group: showGroup ? (SharedTasksGroup.name, SharedTasksGroup.colorHex) : nil,
                                       compact: compactRows, isHeld: pickDateShown.wrappedValue,
                                       edit: { popouts?.openShared(SharedTaskRef(row)) }, reschedule: { calendar.toggle(pickDateShown) }))
                #endif
                // Pick Date…: the app's calendar on the row, as on a row of yours (brief 183), fitted as the editor's (brief 196).
                .rowCalendar(isPresented: pickDateShown, opener: calendar, selected: task.due.value?.date, now: now,
                             onPick: { move(to: $0) }, onRemove: { move(to: nil) })
        }
        .taskRowChrome(compact: compactRows, completionPhase: completionPhase, calmMotion: effects.calmMotion, reaches: showsTools)
        .contextMenu { menu }
    }

    /// What the row draws, as `TaskRow`'s.
    private var content: some View {
        HStack(alignment: .top, spacing: TaskRowMetrics.checkGap) {
            TaskRowCheckbox(isChecked: isChecked, color: checkColor, completing: completionPhase == .pending,
                            accessibilityLabel: isChecked ? "Mark incomplete" : "Complete task", action: onToggleCompletion)
                .disabled(!row.canWrite)
            VStack(alignment: .leading, spacing: ListMetrics.rowLineGap) {
                TaskRowTitle(title: task.title.value, isChecked: isChecked)
                TaskRowNotes(notes: task.notes.value)
                metaLine
            }
            #if os(iOS)
            // To the row's trailing inset, as `TaskRow`'s (brief 115).
            .frame(maxWidth: .infinity, alignment: .leading)
            #endif
            #if os(macOS)
            Spacer(minLength: 0)
            #endif
        }
    }

    private var pickDateShown: Binding<Bool> { pickingDate ?? $picksDate }

    /// "Not in iCloud" first when iCloud refused its change (brief 199), then the row as `TaskRowSpeech` reads it.
    private var speechValue: String {
        let rest = TaskRowSpeech.value(speechParts)
        guard row.sendProblem != nil else { return rest }
        return rest.isEmpty ? SharedSendProblem.rowWords : "\(SharedSendProblem.rowWords), \(rest)"
    }

    /// What the row shows, for VoiceOver (`TaskRowSpeech`).
    private var speechParts: TaskRowSpeech.Parts {
        var parts = TaskRowSpeech.Parts(completed: task.isCompleted, priority: priority)
        if let due = task.due.value {
            if !hidesDay {
                parts.due = DueFormatter.text(for: due.date, hasTime: due.hasTime, now: now)
            } else if due.hasTime {
                parts.due = DueFormatter.timeText(for: due.date)
            }
            parts.overdue = DueFormatter.isOverdue(due.date, hasTime: due.hasTime, isCompleted: task.isCompleted, now: now)
        }
        if !row.people.isEmpty { parts.people = SharedAvatarStack.accessibilityLabel(row.people) }
        if showGroup { parts.group = SharedTasksGroup.name }
        let notes = task.notes.value
        parts.notes = notes.isEmpty ? nil : TaskLimits.firstLine(of: notes)
        return parts
    }

    // MARK: The meta line

    /// As `TaskRow`'s: one line in a list, laid out even when empty so every row is the same height; on the board's
    /// cards it flows onto a second line, the Group at the trailing end of whichever line it lands on.
    @ViewBuilder
    private var metaLine: some View {
        if metaWraps {
            MetaFlowLayout(spacing: HITSpacing.s + 2, lineSpacing: ListMetrics.rowLineGap) {
                dueItem
                SharedRowPeople(people: row.people, ring: Theme.surface)
                if showGroup {
                    groupItem.layoutValue(key: MetaTrailingKey.self, value: true)
                } else if !showsDue && row.people.isEmpty {
                    emptyLine
                }
            }
            .lineLimit(1)
        } else {
            if showGroup {
                // The date and the people on the first line; the Group under them where the line is too narrow for
                // all three, never cut to a letter (brief 106), as on your rows.
                TaskMetaLine(items: HStack(spacing: HITSpacing.s + 2) {
                    dueItem
                    SharedRowPeople(people: row.people)
                }) {
                    groupItem
                }
            } else {
                HStack(spacing: HITSpacing.s + 2) {
                    HStack(spacing: HITSpacing.s + 2) {
                        dueItem
                        SharedRowPeople(people: row.people)
                    }
                    .layoutPriority(1)
                    Spacer(minLength: HITSpacing.s)
                    emptyLine
                }
                .lineLimit(1)
            }
        }
    }

    private var showsDue: Bool {
        if row.sendProblem != nil { return true }
        guard let due = task.due.value else { return false }
        return !hidesDay || due.hasTime
    }

    @ViewBuilder
    private var dueItem: some View {
        // Brief 199: a change iCloud refused, said first where the person looks.
        if row.sendProblem != nil {
            MetaItem(SharedSendProblem.rowWords, systemImage: "exclamationmark.icloud", tint: HITColor.dueTomorrow)
        }
        if let due = task.due.value {
            let tint = task.isCompleted ? Theme.secondaryText : HITColor.due(due.date, hasTime: due.hasTime, now: now)
            if !hidesDay {
                MetaItem(DueFormatter.text(for: due.date, hasTime: due.hasTime, now: now), systemImage: "calendar", tint: tint)
            } else if due.hasTime {
                MetaItem(DueFormatter.timeText(for: due.date), systemImage: "clock", tint: tint)
            }
        }
        if differentiateWithoutColor, let words = PriorityWords.shown(priority, isChecked: isChecked) {
            MetaItem(words, systemImage: "flag.fill", tint: priority.color)
        }
    }

    /// "Shared Tasks" and its dot, where a Group of yours sits.
    private var groupItem: some View {
        TaskRowGroupItem(name: SharedTasksGroup.name, colorHex: SharedTasksGroup.colorHex)
    }

    /// The hidden space that keeps an empty line's height.
    private var emptyLine: some View {
        Text(" ").font(HITType.taskMeta(for: islandPlacement)).hidden()
    }

    // MARK: The menu

    /// Priority, Reschedule (ending in Pick Date…, brief 183) and Delete, as on a row of yours, through the shared store;
    /// nothing for a member who can only look.
    @ViewBuilder
    private var menu: some View {
        if row.canWrite {
            Menu("Priority") {
                ForEach(Priority.allCases, id: \.self) { p in
                    Button { try? SharedRows.shared.setPriority(p.rawValue, row) } label: { Label(p.displayName, systemImage: p.symbol) }
                }
            }
            RescheduleMenu(now: now, move: { move(to: $0) }, pickDate: { calendar.open(pickDateShown) })
            Divider()
            Button(role: .destructive) {
                let delete = { try? SharedRows.shared.delete(row) }
                if let popouts { popouts.requestDelete(title: task.title.value) { _ = delete() } } else { _ = delete() }
            } label: { Label("Delete", systemImage: "trash") }
        }
    }

    /// The list's way where it has one, else the popouts' with its toast and Undo (brief 213).
    private func move(to day: Date?) {
        if let onMove {
            onMove(day)
        } else if let popouts {
            _ = try? popouts.moveShared(row, to: day, now: now)
        } else {
            _ = try? SharedRows.shared.reschedule(row, to: day)
        }
    }
}

/// A set of people's section in the Shared Tasks Group (brief 64): "Sam & Alex · 3" after their faces, where a Group's
/// header has its dot; "Only you · 2" for a set nobody joined yet.
struct SharedSetHeading: Equatable {
    let people: [SharedPerson]
    let count: Int

    var names: String { SharedSets.names(people) }

    /// The names and the count after a middle dot as one run of text, the count in grey, as `GroupSectionHeading`.
    var label: AttributedString {
        var label = AttributedString(names)
        guard count > 0 else { return label }
        var suffix = AttributedString(" · \(count)")
        suffix.swiftUI.foregroundColor = Theme.secondaryText
        label.append(suffix)
        return label
    }

    /// VoiceOver: "Shared with Sam and Alex, 3 tasks".
    var accessibilityLabel: String {
        let who = people.isEmpty ? "Only you" : SharedAvatarStack.accessibilityLabel(people)
        return "\(who), \(count) \(count == 1 ? "task" : "tasks")"
    }
}

/// Draws a `SharedSetHeading` in the one section-header style (`taskSectionHeader`), the faces at the dot's place.
struct SharedSetHeader: View {
    let heading: SharedSetHeading

    var body: some View {
        HStack(spacing: HITSpacing.s) {
            if !heading.people.isEmpty {
                SharedAvatarStack(people: heading.people, size: 16)
            }
            Text(heading.label)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(heading.accessibilityLabel)
        .accessibilityAddTraits(.isHeader)
        .taskSectionHeader(color: HITColor.text)
    }
}
