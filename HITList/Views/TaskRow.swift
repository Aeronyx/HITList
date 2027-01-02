import SwiftUI
import SwiftData
import HITListCore

/// A task's row, in every list. On the Mac it stands there as a picture until somebody needs it (`TaskRowPicture`), and its height is known
/// without it (`TaskRowHeight`): what changes here in looks changes there too, or `TaskRowPictureTests` fails.
struct TaskRow: View {
    @Bindable var task: TaskItem
    var now: Date
    var showProject: Bool = true
    /// Under a header that already names the day (Today's "Oct 31, Saturday"): the row shows only the
    /// time, or nothing for an all-day task (a recurring one keeps its repeat icon).
    var hidesDay: Bool = false
    /// Set while the list animates this row's completion (see `CompletionAnimator`).
    var completionPhase: CompletionPhase? = nil
    /// This row's date menu is open, where the list opens it from elsewhere too (Upcoming's swipe); nil: the row keeps its own.
    var pickingDate: Binding<Bool>? = nil
    /// How the list moves a task (Upcoming's animation); nil: `PopoutController.move`. Nil `Date`: no date.
    var onMove: ((Date?) -> Void)? = nil
    /// What the list does when the menu's Delete goes through, before the task goes (Upcoming clears its selection).
    var onDelete: (() -> Void)? = nil
    /// The list it is in, where that is sorted by hand: the row can be put in another place, by a drag or by VoiceOver.
    var byHand: HandSort? = nil
    /// Completes or un-completes the task; the list owns this so it can animate the row out.
    var onToggleCompletion: () -> Void
    @State private var picksDate = false
    /// Reschedule's ask, kept honest (brief 196).
    @State private var calendar = RowCalendarOpener()
    @Environment(\.modelContext) private var context
    /// Optional: a row rendered outside the app shell (tests, previews) deletes at once.
    @Environment(PopoutController.self) private var popouts: PopoutController?
    /// Settings → Appearance → Compact rows: less air above and below each row (`ListMetrics`).
    @AppStorage(Preferences.compactRows, store: AppGroup.defaults) private var compactRows = Preferences.compactRowsDefault
    /// The board's cards let the meta line wrap (brief 56); every list keeps it to one line.
    @Environment(\.taskMetaWraps) private var metaWraps
    /// Beside the upright island (the Duo's outer display) the title and meta line are a step larger.
    @Environment(\.listIslandPlacement) private var islandPlacement
    #if os(macOS)
    @Environment(\.showsTaskRowTools) private var showsTools
    #else
    private let showsTools = false
    #endif
    @HITEffectsSetting private var effects
    /// Settings → Accessibility → Display → Differentiate Without Color: the priority, otherwise only the check
    /// circle's color, is written on the second line too (brief 94).
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    /// A recurring task never becomes completed (its date advances), so the row also counts as checked
    /// while its completion animates.
    private var isChecked: Bool { task.isCompleted || completionPhase != nil }

    /// A red Flipboard switch (brief 59): Today's every day until it is flipped, so its row shows the
    /// switch glyph and no date. While its flip animates out it is already green; it keeps the glyph.
    private var isSwitch: Bool { Self.showsSwitch(task, now: now, completing: completionPhase != nil) }

    static func showsSwitch(_ task: TaskItem, now: Date, completing: Bool) -> Bool {
        guard Flipboard.isMember(task) else { return false }
        return completing || Flipboard.side(of: task, now: now) == .red
    }

    private var checkColor: Color {
        if completionPhase != nil { return Self.checked(task.priorityValue) }
        return task.isCompleted ? Theme.secondaryText : task.priorityValue.color
    }

    /// The check of a task that is just being completed, yours and a shared one's.
    static func checked(_ priority: Priority) -> Color { priority == .p4 ? Theme.accent : priority.color }

    var body: some View {
        TaskRowBox {
            row
                .separatorClearsTheBarColumn()
                .taskRowSpeech(label: task.title, value: TaskRowSpeech.value(speechParts),
                               actionName: TaskRowSpeech.actionName(isChecked: isChecked, isSwitch: isSwitch),
                               step: byHand.map { hand in { hand.step(task.id, by: $0) } }, toggle: onToggleCompletion)
                #if os(macOS)
                .modifier(TaskRowTools(choice: TaskRowToolChoice(task, byHand: byHand != nil), id: task.id, byHand: byHand, title: task.title,
                                       hasLock: task.isHiddenFromClaude, group: showProject ? task.project.map { ($0.name, $0.colorHex) } : nil,
                                       compact: compactRows, isHeld: pickDateShown.wrappedValue,
                                       edit: { popouts?.open(task) }, reschedule: { calendar.toggle(pickDateShown) }))
                #endif
                // Reschedule: the date menu; a day moves the task there, No date removes its date.
                .rowCalendar(isPresented: pickDateShown, opener: calendar, selected: task.dueDate, now: now,
                             onPick: { move(to: $0) }, onRemove: { move(to: nil) })
        }
        .taskRowChrome(compact: compactRows, completionPhase: completionPhase, calmMotion: effects.calmMotion, reaches: showsTools)
        .contextMenu {
            Menu("Priority") {
                ForEach(Priority.allCases, id: \.self) { p in
                    Button {
                        task.priorityValue = p; task.touch(); try? context.save()
                    } label: { Label(p.displayName, systemImage: p.symbol) }
                }
            }
            // The date menu on the row (brief 242). Never on a Flipboard switch's row: its date moves when it is flipped (brief 196).
            if movesDate { Button("Reschedule…") { calendar.open(pickDateShown) } }
            // One event on the calendar, by choice (brief 136); only for a dated task. A switch's too, as its editor offers:
            // it puts one event on the switch's due day and changes nothing in the task.
            AddToCalendarButton(task: task)
            #if os(iOS)
            LiveTaskButton(task: task) // Show on Lock Screen (brief 236)
            #endif
            Divider()
            Button(role: .destructive) {
                Self.deleteFromMenu(task, popouts: popouts, in: context, then: onDelete)
            } label: { Label("Delete", systemImage: "trash") }
        }
        // The list's swipes (`taskRowSwipes`) leave out Tomorrow and Reschedule on a switch's row (brief 196).
        .preference(key: TaskRowMovesDateKey.self, value: movesDate)
    }

    /// What the row draws: the check circle, the title, the description's first line and the meta line.
    private var row: some View {
        HStack(alignment: .top, spacing: TaskRowMetrics.checkGap) {
            TaskRowCheckbox(isChecked: isChecked, color: checkColor, answer: Self.checked(task.priorityValue), completing: completionPhase == .pending,
                            accessibilityLabel: isChecked ? "Mark incomplete" : isSwitch ? "Flip switch" : "Complete task",
                            action: onToggleCompletion)

            VStack(alignment: .leading, spacing: ListMetrics.rowLineGap) {
                TaskRowTitleLine(title: task.title, isChecked: isChecked, isHidden: task.isHiddenFromClaude)
                // The description's first line, Todoist style; the popout shows the rest.
                TaskRowNotes(notes: task.notes)
                metaLine
            }
            #if os(iOS)
            // To the row's trailing inset, where the headers, the hairline and the toolbar end (brief 115): a trailing
            // Spacer took the stack's 12 pt check gap before it, so every Group stopped 12 pt short of them.
            .frame(maxWidth: .infinity, alignment: .leading)
            #endif
            #if os(macOS)
            // Priority shows as the checkbox's color alone; no "P1" badge.
            Spacer(minLength: 0)
            #endif
        }
    }

    /// Whether this row offers a move of its date: not on a Flipboard switch's (`TaskRescheduling.movesDate`).
    private var movesDate: Bool { TaskRescheduling.movesDate(of: task) }

    /// The menu's Delete (the Mac's right-click, the iPhone's long press): it always asks, as the swipe does (brief 213),
    /// and on the answer runs the list's tidy-up (`then`, Upcoming's selection) and deletes. A row drawn outside the app
    /// shell (tests, previews) deletes at once.
    static func deleteFromMenu(_ task: TaskItem, popouts: PopoutController?, in context: ModelContext,
                               then: (() -> Void)? = nil) {
        let delete = {
            then?()
            TaskActions.delete(task, in: context)
        }
        if let popouts { popouts.requestDelete(task, perform: delete) } else { delete() }
    }

    /// The row's date menu is open: the list's flag where it opens it from elsewhere too, else the row's own.
    private var pickDateShown: Binding<Bool> { pickingDate ?? $picksDate }

    /// A move from the date menu: the list's way where it has one, else the popouts' (`PopoutController.move`,
    /// whose toast offers Undo, brief 213), else `TaskActions.reschedule` (a row outside the app shell). The save plans the
    /// reminders again (`NotificationScheduler.triggers`).
    private func move(to day: Date?) {
        if let onMove {
            onMove(day)
        } else if let popouts {
            popouts.move(task, to: day, in: context, now: now)
        } else {
            TaskActions.reschedule(task, to: day, in: context)
        }
    }

    /// What the row shows, for VoiceOver (`TaskRowSpeech`): the day or time as the meta line has it.
    var speechParts: TaskRowSpeech.Parts {
        var parts = TaskRowSpeech.Parts(completed: task.isCompleted, isSwitch: isSwitch, priority: task.priorityValue)
        if !isSwitch, let due = task.dueDate {
            if !hidesDay {
                parts.due = DueFormatter.text(for: due, hasTime: task.hasDueTime, now: now)
            } else if task.hasDueTime {
                parts.due = DueFormatter.timeText(for: due)
            }
            parts.overdue = DueFormatter.isOverdue(due, hasTime: task.hasDueTime, isCompleted: task.isCompleted, now: now)
            parts.repeats = task.recurrence != nil
        }
        parts.reminder = Self.reminderText(for: task, now: now)
        parts.checklist = task.subtaskProgress
        parts.labels = task.labelsInARow.map(\.name)
        parts.isHiddenFromClaude = task.isHiddenFromClaude
        if showProject { parts.group = task.project?.name }
        parts.notes = TaskNotes.firstLine(of: task.notes)
        return parts
    }

    // MARK: The meta line

    /// The second line. In a list it is one line, laid out even when empty, so rows with and without dates are
    /// the same height and line up; the Group sits at its trailing end, Todoist style. Where the line is too narrow
    /// for all of it (the Duo's outer display, any iPhone at a large text size) the Group is never cut to a letter
    /// (brief 106, `TaskMetaLine`): more than one label shortens to the first and a count, then the Group takes a line
    /// of its own under the rest. On the board (`taskMetaWraps`, brief 56) its items flow onto a second line instead,
    /// so a crowded 270 pt card keeps its time, bell and Group readable.
    @ViewBuilder
    private var metaLine: some View {
        if metaWraps {
            MetaFlowLayout(spacing: HITSpacing.s + 2, lineSpacing: ListMetrics.rowLineGap) {
                metaItems()
                if showProject, task.project != nil {
                    groupItem.layoutValue(key: MetaTrailingKey.self, value: true)
                } else if !Self.hasMeta(task, hidesDay: hidesDay, showProject: showProject, now: now) {
                    groupItem // the hidden space: an empty line keeps its height
                }
            }
            .lineLimit(1)
        } else if showProject, task.project != nil {
            TaskMetaLine(items: metaItems(), fewerLabels: task.labelsInARow.count > 1 ? metaItems(allLabels: false) : nil) {
                groupItem
            }
        } else {
            HStack(spacing: HITSpacing.s + 2) {
                // The date, labels and note icon keep their full width.
                HStack(spacing: HITSpacing.s + 2) { metaItems() }
                    .layoutPriority(1)
                Spacer(minLength: HITSpacing.s)
                groupItem
            }
            .lineLimit(1)
        }
    }

    /// The date (or time), the reminder bell, the checklist count and the labels, in that order. `allLabels` false:
    /// the first label and how many more ("@errands +2"), for a line too narrow for them all.
    @ViewBuilder
    private func metaItems(allLabels: Bool = true) -> some View {
        if Self.hasMeta(task, hidesDay: hidesDay, showProject: showProject, now: now) {
            if isSwitch {
                // Due today, every day: the glyph says so; the Flipboard keeps the days overdue.
                MetaItem(nil, systemImage: "switch.2", tint: isChecked ? Theme.secondaryText : HITColor.dueToday)
                    .accessibilityLabel("Flipboard switch")
            } else if let due = task.dueDate {
                let tint = task.isCompleted ? Theme.secondaryText : HITColor.due(due, hasTime: task.hasDueTime, now: now)
                // The date gives way last: the labels after it shorten first on a crowded line (brief 106).
                if !hidesDay {
                    MetaItem(DueFormatter.text(for: due, hasTime: task.hasDueTime, now: now),
                             systemImage: task.recurrence == nil ? "calendar" : "repeat", tint: tint)
                        .layoutPriority(1)
                } else if task.hasDueTime {
                    MetaItem(DueFormatter.timeText(for: due), systemImage: task.recurrence == nil ? "clock" : "repeat", tint: tint)
                        .layoutPriority(1)
                } else if task.recurrence != nil {
                    MetaItem(nil, systemImage: "repeat", tint: tint)
                        .accessibilityLabel("Repeats")
                }
            }
            // Its own reminder still to come (brief 48, "!15m"): a small bell and the time.
            if let reminder = Self.reminderText(for: task, now: now) {
                MetaItem(reminder, systemImage: "bell", tint: Theme.secondaryText)
                    .accessibilityLabel("Reminder \(reminder)")
            }
            // Its checklist (brief 32): "2/5" by a checklist glyph, nothing without one.
            if let checklist = Self.checklistText(for: task) {
                MetaItem(checklist, systemImage: "checklist", tint: Theme.secondaryText)
                    .accessibilityLabel("\(checklist.replacingOccurrences(of: "/", with: " of ")) sub-tasks done")
            }
            let labels = task.labelsInARow
            if allLabels {
                ForEach(labels) { label in labelItem(label) }
            } else if let first = labels.first {
                labelItem(first)
                MetaItem("+\(labels.count - 1)", systemImage: nil, tint: Theme.secondaryText)
                    .accessibilityLabel("\(labels.count - 1) more labels")
            }
        }
        if differentiateWithoutColor, let priority = PriorityWords.shown(task.priorityValue, isChecked: isChecked) {
            MetaItem(priority, systemImage: "flag.fill", tint: task.priorityValue.color)
        }
    }

    /// In the label's own color.
    private func labelItem(_ label: TaskLabel) -> some View {
        MetaItem("@" + label.name, systemImage: nil, tint: Color(itemHex: label.colorHex))
    }

    /// The Group with its dot at the line's trailing end; a hidden space keeps the line's height without one.
    @ViewBuilder
    private var groupItem: some View {
        if showProject, let project = task.project {
            TaskRowGroupItem(name: project.name, colorHex: project.colorHex)
        } else {
            Text(" ").font(HITType.taskMeta(for: islandPlacement)).hidden()
        }
    }

    /// Whether the second line has anything to show (an all-day task under Today's header may not).
    static func hasMeta(_ task: TaskItem, hidesDay: Bool, showProject: Bool, now: Date = Date()) -> Bool {
        if showsSwitch(task, now: now, completing: false) { return true }
        if let _ = task.dueDate, !hidesDay || task.hasDueTime || task.recurrence != nil { return true }
        if showProject, task.project != nil { return true }
        if reminderText(for: task, now: now) != nil { return true }
        return !task.labelsInARow.isEmpty || task.subtaskProgress != nil
    }

    /// The bell's text for an open task's own reminder still to come ("!15m", brief 48): "3:47 PM" today,
    /// "Tomorrow 9:00 AM" on another day; nil when there is none, it has gone off, or the task is done.
    static func reminderText(for task: TaskItem, now: Date, calendar: Calendar = .current) -> String? {
        guard !task.isCompleted, let at = task.reminderDate, at > now else { return nil }
        return ReminderChipText.when(at, now: now, calendar: calendar)
    }

    /// "2/5" for a task with sub-tasks; nil without.
    static func checklistText(for task: TaskItem) -> String? {
        task.subtaskProgress?.compactText
    }

}

// MARK: - The parts every row shares

/// A task row's measurements. The height of one title line: the checkbox centers on it, so a one-line title reads
/// as one aligned row and a two-line title keeps the checkbox on its first line. It is the checkbox's size, so the
/// title has no spare air above or below it (the row's insets are `ListMetrics`'). Round 15's titles still fit one
/// line: Inter 14's line is 16.9 pt (Mac, 20) and Inter 17's 20.6 (iPhone, 21), and George's target row has the Mac's
/// 18 pt circle.
enum TaskRowMetrics {
    #if os(macOS)
    static let lineHeight: CGFloat = 20
    static let checkSize: CGFloat = 18
    /// The circle and the date icon as George's reference draws them (brief 67's measurements): a light 2 px circle,
    /// 8 pt from the title, 1 pt lower than centering put it, and a 1 pt icon stroke.
    static let checkWeight: Font.Weight = .light
    static let checkGap: CGFloat = 8
    static let checkDrop: CGFloat = 1
    static let metaIconWeight: Font.Weight = .regular
    #else
    static let lineHeight: CGFloat = 21
    static let checkSize: CGFloat = 22
    static let checkWeight: Font.Weight = .regular
    static let checkGap: CGFloat = HITSpacing.m
    static let checkDrop: CGFloat = 0
    static let metaIconWeight: Font.Weight = .semibold
    #endif
    /// The lock at the end of the title's line (`TaskRowLock`) has the room of a small symbol of the second line, so it stands right
    /// above the Group's dot; the title keeps `lockGap` from it.
    static let lockSize: CGFloat = 10
    static let lockWidth: CGFloat = 12
    static let lockGap: CGFloat = HITSpacing.s
    static let lockRoom = lockGap + lockWidth
}

/// A row's second line with its Group at the trailing end (brief 106), yours and a shared task's alike: the first of
/// these that fits the row's width.
/// 1. Everything on one line, the Group in full.
/// 2. The labels shortened to the first and a count (`fewerLabels`, when the task has more than one), on one line.
/// 3. The Group on a line of its own under the rest, at the trailing end, as on every other row.
/// 4. The same with the labels shortened: the last word of a crowded first line may still be cut, the Group only where
///    it is wider than the whole row.
/// Before, the date and labels kept their width and the Group took what was left: "W" on the Duo's outer display,
/// "…" at the largest text size.
struct TaskMetaLine<Items: View, Fewer: View, GroupItem: View>: View {
    let items: Items
    let fewerLabels: Fewer?
    let group: GroupItem

    init(items: Items, fewerLabels: Fewer?, @ViewBuilder group: () -> GroupItem) {
        self.items = items
        self.fewerLabels = fewerLabels
        self.group = group()
    }

    static var spacing: CGFloat { HITSpacing.s + 2 }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            oneLine(items)
            if let fewerLabels { oneLine(fewerLabels) }
            twoLines(items)
            if let fewerLabels { twoLines(fewerLabels) }
        }
        .lineLimit(1)
    }

    private func oneLine(_ items: some View) -> some View {
        HStack(spacing: Self.spacing) {
            HStack(spacing: Self.spacing) { items }
                .layoutPriority(1)
            Spacer(minLength: HITSpacing.s)
            group
        }
    }

    private func twoLines(_ items: some View) -> some View {
        VStack(alignment: .trailing, spacing: ListMetrics.rowLineGap) {
            HStack(spacing: Self.spacing) { items }
                .frame(maxWidth: .infinity, alignment: .leading)
            group
        }
    }
}

extension TaskMetaLine where Fewer == EmptyView {
    /// A line with nothing to shorten (a shared task's: its date and its people).
    init(items: Items, @ViewBuilder group: () -> GroupItem) {
        self.init(items: items, fewerLabels: nil, group: group)
    }
}

/// A row's Group at the trailing end of its second line: the name, its dot after it. A shared task's is Shared Tasks
/// (brief 64).
struct TaskRowGroupItem: View {
    let name: String
    let colorHex: String

    var body: some View {
        MetaItem(name, systemImage: "circle.fill", tint: Color(itemHex: colorHex), iconSize: 8, iconTrailing: true)
    }
}

/// The check circle a task row starts with, yours and a shared task's alike (brief 62): the priority's color, the
/// celebrate pop and the delight on completing.
///
/// It answers its press by itself (round 46): filled in the next frame, alone in its row, and only then does the list hear of it, saves, and
/// draws the rest. So no list can make it wait.
struct TaskRowCheckbox: View {
    let isChecked: Bool
    let color: Color
    /// The color of the check that answers the press: the one the list will give it.
    let answer: Color
    /// The completion's first moment (`CompletionPhase.pending`).
    var completing = false
    let accessibilityLabel: String
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @HITEffectsSetting private var effects
    @State private var pops = 0
    @PressAnswer private var isAnswered

    var body: some View {
        let isFilled = isChecked || isAnswered
        #if DEBUG || RESPONSE_PROBE
        let _ = completing || isAnswered ? ResponseTaps.draws(.check) : ()
        #endif
        Button(action: press) {
            Image(systemName: isFilled ? "checkmark.circle.fill" : "circle")
                .font(.system(size: TaskRowMetrics.checkSize, weight: TaskRowMetrics.checkWeight))
                .foregroundStyle(isChecked || !isAnswered ? color : answer)
                // The symbol swap only on completing other than by this circle (VoiceOver's action); un-completing (and Reduce Motion)
                // just cross-fades. No .symbolEffect(.bounce): the celebrate pop already scales this glyph, and a bounce
                // on top of it overshoots twice.
                .contentTransition(isFilled && !reduceMotion ? .symbolEffect(.replace) : .opacity)
                .hitCelebratePop(trigger: pops)
                .animation(HITMotion.standard, value: isFilled)
                .frame(width: TaskRowMetrics.checkSize + 2, height: TaskRowMetrics.lineHeight)
                .offset(y: TaskRowMetrics.checkDrop)
                .completionDelight(completing: completing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        #if DEBUG || RESPONSE_PROBE
        .probePress("check", press)
        #endif
    }

    private func press() {
        guard !isChecked else { return action() }
        _isAnswered.give {
            action()
            // Once the work is done: begun before it, the pop would stand still for as long as that takes.
            if !effects.calmMotion { pops += 1 }
        }
    }
}

/// A task row's title: wraps in full (titles are capped at `TaskLimits.titleCharacters`), struck through when
/// checked.
struct TaskRowTitle: View {
    let title: String
    let isChecked: Bool
    /// Beside the upright island (the Duo's outer display) a step larger.
    @Environment(\.listIslandPlacement) private var islandPlacement
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text(title)
            .font(HITType.taskTitle(for: islandPlacement))
            .tracking(HITType.taskTitleTracking)
            .foregroundStyle(isChecked ? Theme.secondaryText : HITColor.text)
            .overlay { strikeLine }
            .animation(CompletionMotion.strike, value: isChecked)
            .frame(minHeight: TaskRowMetrics.lineHeight, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The title's strike-through, drawn on its own so it can sweep left to right when the task is
    /// completed (a mask over a copy of the title with clear glyphs). It fades out when un-completed,
    /// and only cross-fades with Reduce Motion on.
    private var strikeLine: some View {
        Text(title)
            #if os(macOS)
            // In the title's own type: set in the page's 13 pt it broke into other lines than the title, and missed the end of some.
            .font(HITType.taskTitle(for: islandPlacement))
            .tracking(HITType.taskTitleTracking)
            #endif
            .foregroundStyle(.clear)
            .strikethrough(color: Theme.secondaryText)
            .mask(alignment: .leading) {
                Rectangle().scaleEffect(x: isChecked || reduceMotion ? 1 : 0, y: 1, anchor: .leading)
            }
            // Sweep in; on un-complete, reset only after the fade below has hidden the line.
            .animation(reduceMotion ? nil : isChecked ? CompletionMotion.strike
                       : .linear(duration: 0).delay(CompletionMotion.strikeDuration), value: isChecked)
            .opacity(isChecked ? 1 : 0)
            .animation(isChecked && !reduceMotion ? nil : CompletionMotion.strike, value: isChecked)
            .accessibilityHidden(true)
    }
}

/// A row's first line: the title and, where the task is hidden from Claude, the lock at the line's end (round 46; George: "just put the
/// small grey … lock symbol on the outside of tasks that are @private so the user knows instantly when something is private without having
/// to actually see the full tag").
struct TaskRowTitleLine: View {
    let title: String
    let isChecked: Bool
    let isHidden: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            TaskRowTitle(title: title, isChecked: isChecked)
            if isHidden {
                Spacer(minLength: TaskRowMetrics.lockGap)
                TaskRowLock()
            }
        }
    }
}

/// The small gray lock: always in the same column, above the Group's dot, whatever the title, so that the eye finds it on its way down a list.
struct TaskRowLock: View {
    /// The type of the line it ends, in whose middle it stands; nil: a row's title.
    var font: Font?
    @Environment(\.listIslandPlacement) private var islandPlacement

    var body: some View {
        // At every text size: a line with nothing on it says where its middle is.
        Text(" ").font(font ?? HITType.taskTitle(for: islandPlacement)).hidden()
            .frame(width: TaskRowMetrics.lockWidth)
            .overlay {
                Image(systemName: HiddenFromClaude.symbol)
                    .font(.system(size: TaskRowMetrics.lockSize, weight: TaskRowMetrics.metaIconWeight))
                    .foregroundStyle(HiddenFromClaude.gray)
                    .accessibilityLabel(HiddenFromClaude.words)
            }
            .help(HiddenFromClaude.words)
    }
}

/// The description's first line under the title, Todoist style, as words: no list's marker and no Markdown (round 44); nothing without one.
struct TaskRowNotes: View {
    let notes: String

    var body: some View {
        if let line = TaskNotes.firstLine(of: notes) {
            Text(line)
                .font(HITType.subheadline)
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
                .truncationMode(.tail)
                .accessibilityLabel("Description: \(line)")
        }
    }
}

/// A list row's content in one container (round 43): what branches (the separator beside the bar column, VoiceOver's reading) and
/// what opens over the row (its calendar, outside the branches so that it stays open when one of them turns) go in here, what the
/// list itself reads (insets, background, menu, swipes) outside.
///
/// Not for looks: it changes no pixel. A list asks each kind of row how many views it is. With a menu, swipes and a branch or a
/// pop-up side by side on the outside SwiftUI can't tell without building the row, so it built every row of the list each time
/// the list was opened, not the dozen on screen. `-LogForEachSlowPath YES` names the lists it can't tell of.
struct TaskRowBox<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 0) { content }
    }
}

extension View {
    /// A task row's place in its list: its own insets (the same above and below, and the same on every list, so rows
    /// are equal heights and sit the same distance under every header), the hairline, and the slide toward the
    /// trailing edge while the list fades it out (`CompletionMotion`), a render offset only so the layout doesn't move.
    ///
    /// `reaches` (the Mac's lists): the mouse finds the row in its insets too (`TaskRowReach`).
    func taskRowChrome(compact: Bool, completionPhase: CompletionPhase?, calmMotion: Bool, reaches: Bool = false) -> some View {
        let slide = completionPhase == .animating && !calmMotion ? CompletionMotion.slideDistance : 0
        return self
            .listRowInsetsOnMargin(compact: compact) // the list's margin, the system's on iPhone (brief 99)
            .listRowSeparatorTint(Theme.separator)
            #if os(macOS)
            .contentShape(TaskRowReach(isOn: reaches, compact: compact))
            #else
            .contentShape(Rectangle())
            #endif
            .offset(x: slide)
            .animation(CompletionMotion.slideAway(calmMotion: calmMotion), value: slide)
    }
}

// MARK: - The swipes

extension View {
    /// A task row's swipes on every list (brief 183), yours and a shared task's where it may be written: on the leading
    /// side an orange Tomorrow (and, where `pickDate` is given, Upcoming's Reschedule beside it), on the trailing side a
    /// red Delete. Carried through, a swipe runs its side's first button with no press: Tomorrow moves the task, Delete
    /// asks. The swipe's Delete always asks, however it was reached (a tap on the button, a swipe carried through from
    /// the row or from the button, a trackpad): `PopoutController.requestSwipeDelete` (round 38's ruling).
    ///
    /// Plain buttons, never `role: .destructive`: a destructive one slid the row away (and on a full swipe deleted it,
    /// as far as the list could tell) before the question was answered, as Browse's Groups found (brief 73).
    ///
    /// A Flipboard switch's row has no leading side at all (brief 196): its date moves only when it is flipped. The row
    /// says so itself (`TaskRowMovesDateKey`, from `TaskRow`), so no list can forget it.
    func taskRowSwipes(canWrite: Bool = true, tomorrow: @escaping () -> Void, pickDate: (() -> Void)? = nil,
                       delete: @escaping () -> Void) -> some View {
        modifier(TaskRowSwipes(canWrite: canWrite, tomorrow: tomorrow, pickDate: pickDate, delete: delete))
    }
}

/// Whether a row offers a move of its task's date (brief 196): false from a Flipboard switch's `TaskRow`; true for every
/// other row, a shared task's included (it never says otherwise).
struct TaskRowMovesDateKey: PreferenceKey {
    static let defaultValue = true
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value && nextValue() }
}

/// A row's swipe buttons, by side, in order (brief 196's rules, pinned by `RowSwipeAndCalendarTests`).
enum TaskRowSwipeButton: Equatable {
    case tomorrow, pickDate, delete

    /// The leading side: Tomorrow, and Reschedule where the list opens the date menu from a swipe (Upcoming); nothing on
    /// a row that may not be written or whose date does not move (a switch's).
    static func leading(canWrite: Bool, movesDate: Bool, hasPickDate: Bool) -> [TaskRowSwipeButton] {
        guard canWrite, movesDate else { return [] }
        return hasPickDate ? [.tomorrow, .pickDate] : [.tomorrow]
    }

    /// The trailing side: Delete on any row that may be written, a switch's included.
    static func trailing(canWrite: Bool) -> [TaskRowSwipeButton] { canWrite ? [.delete] : [] }
}

private struct TaskRowSwipes: ViewModifier {
    let canWrite: Bool
    let tomorrow: () -> Void
    let pickDate: (() -> Void)?
    let delete: () -> Void
    /// The row's own word on whether its date moves (`TaskRowMovesDateKey`).
    @State private var movesDate = TaskRowMovesDateKey.defaultValue

    func body(content: Content) -> some View {
        content
            .onPreferenceChange(TaskRowMovesDateKey.self) { movesDate = $0 }
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                ForEach(TaskRowSwipeButton.trailing(canWrite: canWrite), id: \.self) { button($0) }
            }
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                ForEach(TaskRowSwipeButton.leading(canWrite: canWrite, movesDate: movesDate, hasPickDate: pickDate != nil),
                        id: \.self) { button($0) }
            }
    }

    @ViewBuilder
    private func button(_ which: TaskRowSwipeButton) -> some View {
        switch which {
        case .tomorrow:
            Button(action: tomorrow) { Label("Tomorrow", systemImage: "sunrise") }
                .tint(.orange)
        case .pickDate:
            Button(action: { pickDate?() }) { Label("Reschedule", systemImage: "calendar") }
                .tint(Theme.accent)
        case .delete:
            Button(action: delete) { Label("Delete", systemImage: "trash") }
                .tint(.red)
        }
    }
}

/// One item on a row's second line: a small icon and its text 4 pt apart, in the caption size. Replaces
/// `Label`, whose List style reserves a wide icon column and pushed "Today" away from its calendar.
struct MetaItem: View {
    let text: String?
    let systemImage: String?
    let tint: Color
    var iconSize: CGFloat = 11
    /// The icon after the text (the Group at the trailing end of the line).
    var iconTrailing = false
    /// A step larger beside the upright island (`HITType.taskMeta(for:)`).
    @Environment(\.listIslandPlacement) private var islandPlacement

    init(_ text: String?, systemImage: String?, tint: Color, iconSize: CGFloat = 11, iconTrailing: Bool = false) {
        self.text = text
        self.systemImage = systemImage
        self.tint = tint
        self.iconSize = iconSize
        self.iconTrailing = iconTrailing
    }

    var body: some View {
        HStack(spacing: 4) {
            if !iconTrailing { icon }
            if let text {
                Text(text).font(HITType.taskMeta(for: islandPlacement))
            }
            if iconTrailing { icon }
        }
        .foregroundStyle(tint)
    }

    @ViewBuilder
    private var icon: some View {
        if let systemImage {
            Image(systemName: systemImage)
                .font(.system(size: iconSize, weight: TaskRowMetrics.metaIconWeight))
                .frame(width: 12)
                // Its text says it ("Today", the Group's name); VoiceOver read the dot as "Circle". An item with no
                // text (the repeat and switch glyphs) is labeled where it is made, and keeps its image.
                .accessibilityHidden(true, isEnabled: text != nil)
        }
    }
}

extension EnvironmentValues {
    /// Where the island stands beside the lists, for their rows' type (brief 63): the iPhone shell hands its lists
    /// its own `\.islandPlacement`; everywhere else it stays `.bottom`, so the sidebar layout (iPad, Mac, the Duo's
    /// inner display, which has no island even where the system's bars stand in a column) keeps the usual sizes.
    @Entry var listIslandPlacement: IslandPlacement = .bottom

    /// The board's cards (brief 56): a row's meta line flows onto a second line instead of truncating.
    /// Off everywhere else: list rows keep one line and equal heights.
    @Entry var taskMetaWraps: Bool = false
}

/// The meta item that sits at the trailing end of its line (the Group).
struct MetaTrailingKey: LayoutValueKey {
    static let defaultValue = false
}

/// The board's meta line (brief 56): items left to right, breaking onto a new line between items, never
/// inside one; the Group (`MetaTrailingKey`) at the trailing end of whichever line it lands on. An item
/// wider than the whole line gets a line of its own and truncates there.
struct MetaFlowLayout: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    /// The items' indices per line, in order, for items of these widths.
    static func lines(widths: [CGFloat], spacing: CGFloat, maxWidth: CGFloat) -> [[Int]] {
        var lines: [[Int]] = []
        var current: [Int] = []
        var x: CGFloat = 0
        for (i, width) in widths.enumerated() {
            let end = current.isEmpty ? width : x + spacing + width
            if !current.isEmpty, end > maxWidth {
                lines.append(current)
                current = [i]
                x = width
            } else {
                current.append(i)
                x = end
            }
        }
        if !current.isEmpty { lines.append(current) }
        return lines
    }

    private struct Arrangement {
        var lines: [[Int]]
        var sizes: [CGSize]
        var lineHeights: [CGFloat]
        var height: CGFloat
    }

    private func arrange(_ subviews: Subviews, maxWidth: CGFloat) -> Arrangement {
        let sizes = subviews.map { view -> CGSize in
            let ideal = view.sizeThatFits(.unspecified)
            guard ideal.width > maxWidth else { return ideal }
            return view.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
        }
        let lines = Self.lines(widths: sizes.map(\.width), spacing: spacing, maxWidth: maxWidth)
        let heights: [CGFloat] = lines.map { line in line.reduce(0) { max($0, sizes[$1].height) } }
        let gaps: CGFloat = lineSpacing * CGFloat(max(0, lines.count - 1))
        let height: CGFloat = heights.reduce(0, +) + gaps
        return Arrangement(lines: lines, sizes: sizes, lineHeights: heights, height: height)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let arrangement = arrange(subviews, maxWidth: maxWidth)
        var widest: CGFloat = 0
        for line in arrangement.lines {
            let items: CGFloat = line.reduce(0) { $0 + arrangement.sizes[$1].width }
            let gaps: CGFloat = spacing * CGFloat(max(0, line.count - 1))
            widest = max(widest, items + gaps)
        }
        return CGSize(width: proposal.width ?? widest, height: arrangement.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let arrangement = arrange(subviews, maxWidth: bounds.width)
        var y = bounds.minY
        for (lineIndex, line) in arrangement.lines.enumerated() {
            let lineHeight = arrangement.lineHeights[lineIndex]
            var x = bounds.minX
            for index in line {
                let size = arrangement.sizes[index]
                let trailing = subviews[index][MetaTrailingKey.self]
                let origin = CGPoint(x: trailing ? max(x, bounds.maxX - size.width) : x,
                                     y: y + (lineHeight - size.height) / 2)
                subviews[index].place(at: origin, proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += lineHeight + lineSpacing
        }
    }
}
