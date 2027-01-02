import SwiftUI
import SwiftData
import HITListCore

/// The editor's "Sub-tasks" section: a header with the progress ("2 of 5"), a chevron that folds the
/// list and a "+", then one card holding the checklist and its "Add Sub-task" row.
///
/// Ticking lands at once. Tapping a title renames it in place (Return or leaving the field lands it).
/// The "Add Sub-task" row turns into a field: Return adds and keeps it open for the next, an empty Return
/// closes it, and the editor's Confirm adds what is left in it. Long-press (right-click) for Move Up,
/// Move Down and Delete; drag a sub-task onto another to reorder.
struct SubtaskChecklist: View {
    let task: TaskItem
    @Binding var draft: TaskEditorDraft
    /// iPhone and iPad: the new sub-task's field, which has the keyboard, was pushed down by the sub-task just added above it, or
    /// lost its room to the keyboard: the editor brings it back in sight. The keyboard stays across Return, so nothing scrolls
    /// to the field by itself (the review of brief 220).
    var showAddField: () -> Void = {}

    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isExpanded = true
    @State private var dropTarget: UUID?
    /// Mac: the row under the pointer shows its ×.
    @State private var hoveredRow: UUID?
    @FocusState private var focus: Field?
    /// A title whose rename has just given way to another's: still a field, holding the keyboard, until the other has taken
    /// it. Gone at once, it took the keyboard along, which came back a moment later (brief 220).
    @State private var leaving: TaskEditorDraft.Rename?
    #if os(iOS)
    /// The new sub-task's field has the keyboard, or is to have it. Not `focus`: SwiftUI's field lets the keyboard go at
    /// Return, and what was typed before it came back was lost ("Charger" left "er"; brief 220). `SubtaskLineField` keeps it.
    @State private var isAdding = false
    /// The keyboard may be on its way up for that field: the room it takes is the field's to make up for. At any other time the
    /// room changes for a finger that pulls the sheet or the keyboard, and the editor stays where it was put.
    @State private var awaitsKeyboard = false
    #endif

    enum Field: Hashable {
        case new
        case rename(UUID)
    }

    #if os(iOS)
    /// The list's height, and how much of the editor shows.
    private struct Room: Equatable {
        var list: CGFloat
        var seen: CGFloat
    }
    #endif

    var body: some View {
        let subtasks = task.orderedSubtasks
        VStack(alignment: .leading, spacing: HITSpacing.s) {
            header(progress: task.subtaskProgress)
            if isExpanded {
                EditorCard {
                    ForEach(Array(subtasks.enumerated()), id: \.element.id) { index, subtask in
                        row(subtask, index: index, count: subtasks.count)
                        EditorHairline()
                    }
                    addRow
                }
                .transition(.opacity)
            }
        }
        .animation(HITMotion.standard(reduceMotion: reduceMotion), value: isExpanded)
        #if os(iOS)
        // From the layout itself, once the list has its new height: asked at Return, or as the list is drawn, the scroll at
        // times went by where the field had been.
        .onGeometryChange(for: Room.self) { Room(list: $0.size.height, seen: $0.bounds(of: .scrollView)?.height ?? 0) }
            action: { old, new in
                if isAdding, new.list > old.list || (awaitsKeyboard && new.seen < old.seen) { showAddField() }
            }
        .onChange(of: isAdding) { _, adding in
            awaitsKeyboard = adding
            guard adding else { return }
            // With the keyboard up already nothing takes room: the field may still be below the edge.
            showAddField()
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                awaitsKeyboard = false
            }
        }
        #endif
        .onChange(of: focus) { old, new in
            // Leaving a title being renamed lands it (a close with × has already dropped the rename). That one only: a tap on
            // another title has begun its rename by now, and ending it here dropped the keyboard and left neither open.
            if case .rename(let id) = old, new != old, draft.renaming?.id == id { draft.finishRenaming(in: context) }
            // Back at once to the title just left, whose field still stands: that one is being renamed again.
            if case .rename(let id) = new, let back = leaving, back.id == id {
                leaving = nil
                draft.renaming = back
            }
        }
    }

    // MARK: Header

    private func header(progress: SubtaskProgress?) -> some View {
        HStack(spacing: HITSpacing.s) {
            Text("Sub-tasks")
                .font(HITType.headline)
                .foregroundStyle(HITColor.text)
            if let progress { SubtaskProgressBadge(progress: progress) }
            Spacer(minLength: HITSpacing.s)
            Button { isExpanded.toggle() } label: {
                Image(systemName: "chevron.down")
                    .rotationEffect(.degrees(isExpanded ? 0 : -90))
                    .frame(width: 32, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(HITIconButtonStyle(font: .system(size: 14, weight: .semibold)))
            .accessibilityLabel(isExpanded ? "Hide sub-tasks" : "Show sub-tasks")
            Button(action: startAdding) {
                Image(systemName: "plus")
                    .frame(width: 32, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(HITIconButtonStyle(font: .system(size: 16, weight: .semibold)))
            .accessibilityLabel("Add sub-task")
            .accessibilityIdentifier("subtasksPlus")
        }
        .padding(.leading, HITSpacing.xs)
    }

    // MARK: Rows

    private func row(_ subtask: TaskItem, index: Int, count: Int) -> some View {
        let rename = draft.renaming?.id == subtask.id ? renameText : leaving?.id == subtask.id ? leavingText : nil
        return HStack(alignment: .top, spacing: EditorMetrics.gap) {
            SubtaskCheck(title: subtask.title, isCompleted: subtask.isCompleted) { toggle(subtask) }

            if let rename {
                TextField("Sub-task", text: rename, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(HITType.body)
                    .foregroundStyle(HITColor.text)
                    .lineLimit(1...4)
                    .frame(minHeight: EditorMetrics.subtaskLine, alignment: .leading)
                    .focused($focus, equals: .rename(subtask.id))
                    .onSubmit { focus = nil }
                    .accessibilityIdentifier("subtaskRename")
            } else {
                Text(subtask.title)
                    .font(HITType.body)
                    .foregroundStyle(subtask.isCompleted ? Theme.secondaryText : HITColor.text)
                    .strikethrough(subtask.isCompleted, color: Theme.secondaryText)
                    .frame(maxWidth: .infinity, minHeight: EditorMetrics.subtaskLine, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentShape(Rectangle())
                    .onTapGesture { beginRenaming(subtask) }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Rename")
            }
            #if os(macOS)
            SubtaskDeleteButton { delete(subtask) }
                .opacity(hoveredRow == subtask.id ? 1 : 0)
            #endif
        }
        .padding(.horizontal, EditorMetrics.inset)
        .padding(.vertical, (EditorMetrics.rowHeight - EditorMetrics.subtaskLine) / 2)
        .background(dropTarget == subtask.id ? Theme.elevated : .clear)
        .contentShape(Rectangle())
        .hitHover { inside in
            if inside { hoveredRow = subtask.id } else if hoveredRow == subtask.id { hoveredRow = nil }
        }
        .contextMenu {
            Button("Rename", systemImage: "pencil") { beginRenaming(subtask) }
            Button("Move Up", systemImage: "arrow.up") { move(subtask, to: index - 1) }
                .disabled(index == 0)
            Button("Move Down", systemImage: "arrow.down") { move(subtask, to: index + 1) }
                .disabled(index == count - 1)
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive) { delete(subtask) }
        }
        .draggable(subtask.id.uuidString) {
            Text(subtask.title)
                .font(HITType.body)
                .padding(.horizontal, HITSpacing.m)
                .padding(.vertical, HITSpacing.s)
                .background(RoundedRectangle(cornerRadius: HITRadius.field).fill(Theme.elevated))
        }
        .dropDestination(for: String.self) { items, _ in
            guard let id = items.first.flatMap(UUID.init(uuidString:)),
                  let dragged = task.orderedSubtasks.first(where: { $0.id == id }) else { return false }
            move(dragged, to: index)
            return true
        } isTargeted: { targeted in
            if targeted { dropTarget = subtask.id } else if dropTarget == subtask.id { dropTarget = nil }
        }
        .accessibilityIdentifier("subtaskRow")
    }

    /// The "Add Sub-task" row, or the field it turns into.
    @ViewBuilder
    private var addRow: some View {
        if draft.isAddingSubtask {
            HStack(spacing: EditorMetrics.gap) {
                Image(systemName: "circle")
                    .font(.system(size: EditorMetrics.subtaskCheckSize))
                    .foregroundStyle(Theme.secondaryText.opacity(0.5))
                    .frame(width: EditorMetrics.iconColumn)
                #if os(iOS)
                SubtaskLineField(placeholder: "Sub-task name", text: $draft.newSubtask, isFocused: isAdding,
                                 onFocus: { isAdding = true }, onBlur: { isAdding = false },
                                 onReturn: submitNew, onDeleteEmpty: {}, size: 17, scales: true, height: nil)
                    .accessibilityLabel("Sub-task name")
                    .accessibilityIdentifier("subtaskField")
                #else
                TextField("Sub-task name", text: $draft.newSubtask)
                    .textFieldStyle(.plain)
                    .font(HITType.body)
                    .foregroundStyle(HITColor.text)
                    .focused($focus, equals: .new)
                    .onSubmit(submitNew)
                    .submitLabel(.next)
                    .accessibilityIdentifier("subtaskField")
                #endif
            }
            .padding(.horizontal, EditorMetrics.inset)
            .frame(minHeight: EditorMetrics.rowHeight)
        } else {
            Button(action: startAdding) {
                HStack(spacing: EditorMetrics.gap) {
                    Image(systemName: "plus")
                        .font(.system(size: EditorMetrics.iconSize, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .frame(width: EditorMetrics.iconColumn)
                    Text("Add Sub-task")
                        .font(HITType.body)
                        .foregroundStyle(Theme.secondaryText)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, EditorMetrics.inset)
                .frame(minHeight: EditorMetrics.rowHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(EditorRowStyle())
            .accessibilityIdentifier("addSubtask")
        }
    }

    // MARK: Changes

    private var renameText: Binding<String> {
        Binding(get: { draft.renaming?.text ?? "" }, set: { text in
            guard draft.renaming != nil else { return }
            if text.contains(where: \.isNewline) {
                // Return finishes the rename instead of adding a line.
                draft.renaming?.text = TaskLimits.singleLine(text)
                focus = nil
            } else {
                draft.renaming?.text = text
            }
        })
    }

    private func startAdding() {
        if !isExpanded { isExpanded = true }
        draft.startAddingSubtask()
        #if os(iOS)
        // Open already, and perhaps scrolled away: the "+" is for the field.
        if isAdding { showAddField() }
        isAdding = true
        #else
        Task { @MainActor in focus = .new }
        #endif
    }

    private func submitNew() {
        let added = (try? draft.submitNewSubtask(to: task, in: context)) ?? false
        #if os(iOS)
        // The field stays open for the next one, the keyboard with it; an empty Return closes it.
        if !added { isAdding = false }
        #else
        if added { Task { @MainActor in focus = .new } }
        #endif
    }

    private func beginRenaming(_ subtask: TaskItem) {
        land()
        if let last = draft.renaming, last.id != subtask.id {
            draft.finishRenaming(in: context)
            leaving = .init(id: last.id, text: last.text, opened: last.text)
        }
        draft.beginRenaming(subtask)
        let left = leaving?.id
        Task { @MainActor in
            focus = .rename(subtask.id)
            try? await Task.sleep(for: .milliseconds(250))
            if leaving?.id == left { land() }
        }
    }

    /// The title left behind, once the other has the keyboard: what its field told since (the last key, a correction the
    /// keyboard makes as it goes) lands too.
    private func land() {
        guard let rename = leaving else { return }
        leaving = nil
        TaskEditorDraft.land(rename, in: context)
    }

    private var leavingText: Binding<String> {
        Binding(get: { leaving?.text ?? "" }, set: { if leaving != nil { leaving?.text = TaskLimits.singleLine($0) } })
    }

    private func toggle(_ subtask: TaskItem) {
        if !subtask.isCompleted { CompletionFeedback.shared.taskCompleted() }
        withAnimation(HITMotion.standard(reduceMotion: reduceMotion)) {
            TaskActions.toggleCompletion(subtask, in: context)
        }
    }

    private func move(_ subtask: TaskItem, to index: Int) {
        withAnimation(HITMotion.standard(reduceMotion: reduceMotion)) {
            TaskActions.moveSubtask(subtask, to: index, in: context)
        }
    }

    private func delete(_ subtask: TaskItem) {
        if draft.renaming?.id == subtask.id { draft.renaming = nil }
        withAnimation(HITMotion.standard(reduceMotion: reduceMotion)) {
            TaskActions.delete(subtask, in: context)
        }
    }
}

#if os(macOS)
/// The Mac's quiet × at the end of the sub-task under the pointer.
private struct SubtaskDeleteButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .frame(width: 20, height: EditorMetrics.subtaskLine)
                .contentShape(Rectangle())
        }
        .buttonStyle(HITIconButtonStyle(font: .system(size: 10, weight: .bold)))
        .accessibilityLabel("Delete sub-task")
        .help("Delete")
    }
}
#endif

/// A sub-task's circle, filled in the next frame as a task's is (`TaskRowCheckbox`).
private struct SubtaskCheck: View {
    let title: String
    let isCompleted: Bool
    let toggle: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pops = 0
    @PressAnswer private var isAnswered

    var body: some View {
        let isFilled = isCompleted || isAnswered
        Button(action: press) {
            Image(systemName: isFilled ? "checkmark.circle.fill" : "circle")
                .font(.system(size: EditorMetrics.subtaskCheckSize))
                .foregroundStyle(isFilled ? Theme.accent : Theme.secondaryText)
                .contentTransition(isFilled && !reduceMotion ? .symbolEffect(.replace) : .opacity)
                .hitCelebratePop(trigger: pops)
                .frame(width: EditorMetrics.iconColumn, height: EditorMetrics.subtaskLine)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isCompleted ? "Mark \(title) not done" : "Mark \(title) done")
    }

    private func press() {
        guard !isCompleted else { return toggle() }
        _isAnswered.give {
            toggle()
            if !reduceMotion { pops += 1 }
        }
    }
}
