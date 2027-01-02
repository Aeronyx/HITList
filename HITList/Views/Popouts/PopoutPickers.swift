import SwiftUI
import HITListCore

// The cards behind the popouts' chips, shared by the quick-add card and the task popout. Each one
// reports a pick through a closure and leaves storing it to the caller. `pickerAnchor` (Pickers/)
// presents them: inside the window on the Mac, as popovers on iPhone and iPad; it sets the width.

/// How each chip and highlighted token is tinted.
enum PopoutTint {
    static let today = HITColor.dueToday
    static let tomorrow = HITColor.dueTomorrow
    static let later = HITColor.dueLater
    static let overdue = HITColor.dueOverdue
    static let label = Color(hex: "#E5A05C")
    static let project = Color(hex: "#B07CF5")

    /// Green today, orange tomorrow, purple later, red when overdue (`HITColor.due`).
    static func date(_ date: Date?, hasTime: Bool = false, now: Date = Date(), calendar: Calendar = .current) -> Color {
        HITColor.due(date, hasTime: hasTime, now: now, calendar: calendar)
    }

    static func token(_ kind: QuickAddToken.Kind, priority: Priority) -> Color {
        switch kind {
        case .date, .time, .recurrence, .reminder: return today
        case .priority: return priority.color
        case .project: return project
        case .label: return label
        }
    }

    /// A phrase's own: the label that hides the task from Claude has no color, where the others have one (`HiddenFromClaude`).
    @MainActor static func token(_ token: QuickAddToken, priority: Priority) -> Color {
        token.hidesFromClaude ? HiddenFromClaude.highlight : self.token(token.kind, priority: priority)
    }
}

// The Date and Deadline card is `DatePickerCard`, the Reminder card `ReminderPickerCard` (Pickers/).

// MARK: - Repeat

// The Repeat menu and its card are `RepeatMenuList` and `RepeatChipCard` (Pickers/RepeatMenuCard.swift), worded for
// the task's day by core's `RepeatChoice` (brief 97).

/// The rule as a row says it, its days from the first day of the week in Settings: "Every Mon and Sun".
extension RecurrenceRule {
    var rowText: String { displayText(weekStart: Preferences.weekStartWeekday()) }
}

// MARK: - Priority

struct PriorityChipPopover: View {
    @State var selection: Priority
    var onPick: (Priority) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: HITSpacing.s) {
            Text("Priority").font(HITType.sectionHeader).foregroundStyle(Theme.secondaryText)
            HITSegmented(selection: $selection, segments: Priority.allCases.map {
                HITSegment($0, "P\($0.rawValue)", systemImage: $0.symbol, tint: $0.color)
            })
        }
        .padding(HITSpacing.m)
        .onChange(of: selection) { _, picked in onPick(picked) }
    }
}

// MARK: - Reminder (the due time, and how long before it)

/// What the Reminder chip and pill read: "11:00 AM", "11:00 AM · 15 min before", "11:00 AM · At time" (a reminder at
/// the time typed or picked from the list, brief 175: "!At time of task", "!0mb"), "15 min before" (an offset still
/// waiting for a time), or "Reminder"; with a reminder moment of the task's own (brief 48) "In 15 min · 3:47 PM" (typed
/// "!15m"), "Remind 4:30 PM" (picked, typed "!4:30pm", or saved), after the time when there is one:
/// "5:00 PM · in 15 min".
enum ReminderChipText {
    /// The Reminder chip's bell: `bell.badge` for a reminder of the task's own, an offset (0, "At time", included) or a
    /// moment; the plain alarm otherwise (the second review of brief 175: an explicit 0 showed the plain one).
    static func symbol(offsetMinutes: Int?, reminderDate: Date?) -> String {
        offsetMinutes != nil || reminderDate != nil ? "bell.badge" : "alarm"
    }

    static func title(time: Date?, offsetMinutes: Int?, reminderDate: Date? = nil, fromNow: ReminderSpan? = nil,
                      now: Date = Date(), calendar: Calendar = .current) -> String {
        // Zero says "At time" beside the time; with no time it waits for one and says nothing yet.
        let offset = offsetMinutes.flatMap { $0 > 0 || time != nil ? ReminderOffset.label(minutes: $0) : nil }
        var parts: [String] = []
        if let time { parts.append(time.formatted(date: .omitted, time: .shortened)) }
        if let offset { parts.append(offset) }
        if let reminderDate {
            parts.append(moment(reminderDate, fromNow: fromNow, now: now, calendar: calendar, leading: parts.isEmpty))
        }
        return parts.isEmpty ? "Reminder" : parts.joined(separator: " · ")
    }

    /// "In 15 min · 3:47 PM" / "in 15 min" for a typed span, "Remind 4:30 PM" / "remind Tomorrow 9:00 AM" for
    /// a moment; capitalized when it leads the chip.
    static func moment(_ date: Date, fromNow: ReminderSpan?, now: Date = Date(), calendar: Calendar = .current,
                       leading: Bool = true) -> String {
        let when = when(date, now: now, calendar: calendar)
        if let fromNow { return leading ? "In \(fromNow.text) · \(when)" : "in \(fromNow.text)" }
        return (leading ? "Remind " : "remind ") + when
    }

    /// "3:47 PM" today, "Tomorrow 9:00 AM", "Fri 9:00 AM", "Nov 12 9:00 AM" (`DueFormatter`).
    static func when(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        calendar.isDate(date, inSameDayAs: now)
            ? date.formatted(date: .omitted, time: .shortened)
            : DueFormatter.text(for: date, hasTime: true, now: now, calendar: calendar)
    }
}

/// The Reminder card's "from now" choices (brief 48): that long from now ("In 15 minutes", "In 1 hour"), or a
/// moment picked as a time ("Later today…").
enum ReminderMomentPick: Equatable {
    case span(ReminderSpan)
    case at(Date)
}

// MARK: - Project

/// Inbox and the projects, filtered by a search field (Tab into the card focuses it; Return picks the
/// first match); picking closes it.
struct ProjectChipPopover: View {
    var projects: [Project]
    /// Nil is the Inbox; `SharedTasksGroup.name` is Shared Tasks.
    var selectedName: String?
    /// Picking Shared Tasks, the forced Group, last in the card (brief 64); nil leaves it out.
    var onPickShared: (() -> Void)? = nil
    var onPick: (Project?) -> Void

    @State private var search = ""
    @FocusState private var searchFocused: Bool
    @Environment(\.pickerFocusRequest) private var focusRequest
    @Environment(\.pickerRoom) private var pickerRoom

    /// Your Groups whose names match, then Shared Tasks when its name does (`GroupPicker`).
    private var matches: [GroupRef<UUID>] {
        GroupPicker.rows(projects.map { (id: $0.id, name: $0.name) }, search: search)
            .filter { $0 != .sharedTasks || onPickShared != nil }
    }

    private var showsInbox: Bool {
        search.isEmpty || "inbox".contains(search.trimmingCharacters(in: .whitespaces).lowercased())
    }

    private func isSelected(_ name: String) -> Bool { selectedName?.caseInsensitiveCompare(name) == .orderedSame }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HITField("Search groups", text: $search, systemImage: "magnifyingglass", clearable: true)
                .focused($searchFocused)
                .onSubmit(pickFirst)
                .padding(HITSpacing.m)
            ScrollView {
                VStack(spacing: 0) {
                    if showsInbox {
                        HITMenuRow("Inbox", systemImage: "tray", iconTint: Theme.accent,
                                   value: selectedName == nil ? "✓" : nil, accessory: .none) { onPick(nil) }
                    }
                    ForEach(matches, id: \.self) { ref in
                        switch ref {
                        case .group(let id):
                            if let project = projects.first(where: { $0.id == id }) {
                                HITMenuRow(project.name, systemImage: GroupDot.symbol, iconTint: Color(itemHex: project.colorHex),
                                           value: isSelected(project.name) ? "✓" : nil, accessory: .none) { onPick(project) }
                            }
                        case .sharedTasks:
                            sharedTasksRow
                        }
                    }
                }
            }
            .frame(maxHeight: PickerListHeight.max(room: pickerRoom))
        }
        // The list's last row clear of the card's foot (brief 114).
        .padding(.bottom, HITSpacing.s)
        .onChange(of: focusRequest) { _, _ in searchFocused = true }
    }

    /// Shared Tasks with its dot; while it is switched off, a row that says where to switch it on.
    @ViewBuilder
    private var sharedTasksRow: some View {
        let isOn = SharedTasksCenter.shared.isOn
        HITMenuRow(SharedTasksGroup.name, subtitle: isOn ? nil : "Off: switch it on in its Group", systemImage: GroupDot.symbol,
                   iconTint: Color(hex: SharedTasksGroup.colorHex),
                   value: isSelected(SharedTasksGroup.name) ? "✓" : nil, accessory: .none) { onPickShared?() }
            .disabled(!isOn)
            .accessibilityIdentifier("groupCardSharedTasks")
    }

    private func pickFirst() {
        if search.trimmingCharacters(in: .whitespaces).isEmpty || (showsInbox && matches.isEmpty) {
            if showsInbox { onPick(nil) }
            return
        }
        switch matches.first {
        case .group(let id)?: onPick(projects.first { $0.id == id })
        case .sharedTasks?: if SharedTasksCenter.shared.isOn { onPickShared?() }
        case nil: break
        }
    }
}

// MARK: - Labels

/// Every label with a check, filtered by a search field that can also create one. Stays open.
struct LabelsChipPopover: View {
    var labels: [TaskLabel]
    var selected: [String]
    var onToggle: (String) -> Void

    @State private var search = ""
    @FocusState private var searchFocused: Bool
    @Environment(\.pickerFocusRequest) private var focusRequest
    @Environment(\.pickerRoom) private var pickerRoom

    private func isSelected(_ name: String) -> Bool {
        selected.contains { $0.caseInsensitiveCompare(name) == .orderedSame }
    }

    private var query: String {
        search.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "@"))
    }

    private var matches: [TaskLabel] {
        query.isEmpty ? labels : labels.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    /// Selected names that aren't labels yet (typed in quick add; created on save).
    private var pending: [String] {
        selected.filter { name in !labels.contains { $0.name.caseInsensitiveCompare(name) == .orderedSame } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HITField("Search or create a label", text: $search, systemImage: "tag", clearable: true)
                .focused($searchFocused)
                .onSubmit(createTyped)
                .padding(HITSpacing.m)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(pending, id: \.self) { name in
                        row(name, color: PopoutTint.label)
                    }
                    ForEach(matches) { label in
                        row(label.name, color: Color(itemHex: label.colorHex))
                    }
                    if !query.isEmpty, !labels.contains(where: { $0.name.caseInsensitiveCompare(query) == .orderedSame }) {
                        row("Create “@\(query)”", hides: HiddenFromClaude.shared.hides(query), systemImage: "plus", iconTint: Theme.accent, action: createTyped)
                    }
                }
            }
            .frame(maxHeight: PickerListHeight.max(room: pickerRoom))
        }
        // The list's last row clear of the card's foot (brief 114).
        .padding(.bottom, HITSpacing.s)
        .onChange(of: focusRequest) { _, _ in searchFocused = true }
    }

    private func row(_ name: String, color: Color) -> some View {
        let hides = HiddenFromClaude.shared.hides(name)
        return row("@" + name, hides: hides, systemImage: isSelected(name) ? "checkmark.square.fill" : "square",
                   iconTint: !isSelected(name) ? Theme.secondaryText : hides ? HiddenFromClaude.gray : color) { onToggle(name) }
    }

    /// The label that hides a task from Claude says so beside its name, and under it where the card has no room for both (the iPhone).
    @ViewBuilder
    private func row(_ title: String, hides: Bool, systemImage: String, iconTint: Color, action: @escaping () -> Void) -> some View {
        if hides {
            ViewThatFits(in: .horizontal) {
                HITMenuRow(title: title, systemImage: systemImage, iconTint: iconTint, accessory: .none, action: action) { HiddenFromClaudeMark(says: true) }
                HITMenuRow(title: title, subtitle: HiddenFromClaude.words, systemImage: systemImage, iconTint: iconTint, accessory: .none, action: action) {
                    HiddenFromClaudeMark().accessibilityHidden(true)
                }
            }
        } else {
            HITMenuRow(title: title, systemImage: systemImage, iconTint: iconTint, accessory: .none, action: action) { EmptyView() }
        }
    }

    private func createTyped() {
        let name = query
        guard !name.isEmpty else { return }
        if !isSelected(name) { onToggle(labels.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.name ?? name) }
        search = ""
    }
}

/// The Group and labels cards' lists: 280 pt at most, less where the card has less room beside its chip (brief 107), the
/// search field above them always whole. Pure, so tests pin it.
enum PickerListHeight {
    /// The search field and the padding around it and under the list.
    static let chrome: CGFloat = 80
    /// The list never shrinks below three rows.
    static let minimum: CGFloat = 132

    static func max(room: CGFloat?) -> CGFloat {
        guard let room else { return 280 }
        return Swift.min(280, Swift.max(minimum, room - chrome))
    }
}

// MARK: - Location

/// Where the task happens, as plain text (no geofencing). Return or Done keeps it; closing the card
/// (Escape, a click outside) keeps what was typed too; Remove clears it.
struct LocationChipPopover: View {
    var name: String?
    /// Nil removes the location.
    var onSave: (String?) -> Void

    @State private var text: String
    @State private var committed = false

    init(name: String?, onSave: @escaping (String?) -> Void) {
        self.name = name
        self.onSave = onSave
        _text = State(initialValue: name ?? "")
    }

    private var trimmed: String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    var body: some View {
        VStack(alignment: .leading, spacing: HITSpacing.s) {
            Text("Location").font(HITType.sectionHeader).foregroundStyle(Theme.secondaryText)
            HITField("Where, e.g. Main St Barbers", text: $text, systemImage: "mappin.and.ellipse", clearable: true, autofocus: true)
                .onSubmit { commit(trimmed) }
                .accessibilityIdentifier("locationField")
            HStack {
                if name != nil {
                    Button("Remove", role: .destructive) { commit(nil) }
                        .buttonStyle(HITButtonStyle(.destructive, size: .small))
                }
                Spacer()
                Button("Done") { commit(trimmed) }
                    .buttonStyle(HITButtonStyle(.primary, size: .small))
            }
        }
        .padding(HITSpacing.m)
        .onDisappear {
            // Tapping outside keeps what was typed.
            if !committed, trimmed != name { onSave(trimmed) }
        }
    }

    private func commit(_ value: String?) {
        committed = true
        onSave(value)
    }
}
