import SwiftUI
import SwiftData
import HITListCore

/// A task, popped out: a bottom sheet on iPhone, the top-centered panel on the Mac (and iPad). Laid out
/// like Todoist's task view in HITList's slate (brief 32, George: "please make a better task editing
/// system"), on the darker ground with `Theme.surface` cards:
///
/// - × (close) and "…" (duplicate, move, a day earlier / later, delete) at the top.
/// - The title card: the check circle and the title, the description under it once it has one (or the
///   Description pill is tapped), in a box with its formatting while it is written in (`NotesBox`), then the
///   Group row and the date row (with the time and the repeat), which open the Group and date cards. The title
///   reads quick-add phrases typed in it (brief 65): they light up as in the quick-add card, the rows and pills
///   below show what they set (`EditorFields`), and Confirm saves them (`TitlePhrases`). Picking a value replaces
///   a typed phrase of its kind.
/// - A sideways row of pills: Description, Priority, Reminder, Labels, Repeat, Deadline, Location,
///   outlined until set, filled with their value once set.
/// - The Flipboard row for a repeating task, then the "Sub-tasks" checklist (`SubtaskChecklist`).
/// - A footer with **Confirm** (`ConfirmPill`, the quick-add card's pill; when it was created is in "…"): one tap saves
///   everything typed (title, description, the sub-task field, a rename) and closes. × and Esc close
///   without saving typing, asking Discard first when there is any (brief 41); what was picked (date,
///   Group, chips, ticks) has already landed. On the Mac Return in the title and ⌘Return confirm; on the
///   iPhone only the pill does (brief 36), and a swipe down with typing asks Discard first too.
struct TaskPopout: View {
    @Bindable var task: TaskItem

    @Environment(\.modelContext) private var context
    @Environment(PopoutController.self) private var popouts
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    @Query(sort: \Project.sortOrder) private var projects: [Project]
    @Query(sort: \TaskLabel.name) private var labels: [TaskLabel]

    @State private var draft: TaskEditorDraft
    @State private var openChip: Chip?
    @State private var showsNotes: Bool
    @State private var confirmDelete = false
    /// Shared Tasks was picked for a task with what a shared task can't hold: "Move to Shared Tasks?" first (brief 157).
    @State private var confirmShared = false
    /// Why a move into Shared Tasks didn't happen (signed out of iCloud, its lists not fetched yet): brief 199.
    @State private var sharedMoveRefusal: String?
    /// Confirm could not save: said once, over the card that keeps what was typed (review 247).
    @State private var couldNotSave = false
    @Environment(\.scenePhase) private var scenePhase
    /// The check fills for a moment before the popout closes with the toast.
    @State private var completing = false
    /// The card closes once the filled circle has been seen.
    @State private var closing = PendingClose()
    @State private var pops = 0
    /// Confirm (or Return) ran: a second one in the same instant does nothing.
    @State private var isClosing = false
    /// × (or, on the iPhone, a swipe down) met typing Confirm would save; "Discard" shows above the footer
    /// (briefs 36 and 41).
    @State private var confirmingDiscard = false
    /// When "Discard" was offered: one Esc can reach both the ×'s shortcut and the exit command, and must
    /// not ask and discard in the same press.
    @State private var discardOfferedAt = Date.distantPast
    /// The scrolling middle's height, so the panel is as tall as its content (up to a cap).
    @State private var bodyHeight: CGFloat = 0
    /// The task's id, read once while it certainly exists: the popout may close because the task was
    /// deleted elsewhere, and then nothing may be written to it.
    @State private var taskID: UUID?
    /// Not `@FocusState`: the title is a native text view whose own bridge moves its keyboard
    /// (`TokenHighlightField.focus`).
    @State private var titleFocused = false
    /// Nor is the description's, for the same reason (`NotesField`).
    @State private var notesFocused = false
    @State private var notesFormatter = NotesFormatter()
    /// The title's caret, for the reminder list on "!" (brief 175, as in the quick-add card).
    @State private var caret: Int?
    @State private var caretRequest: HighlightCaretRequest?
    @State private var listHighlight = 0
    @State private var listClosedAt: Int?
    #if os(iOS)
    /// The editor's frame on the screen, for the room its reminder list has above the keyboard.
    @State private var screenFrame: CGRect = .zero
    #endif

    enum Chip: Hashable { case date, priority, project, labels, reminder, repeating, deadline, location }

    /// The iPhone Duo's fold (brief 50): the editor moves between the outer display's sheet and the inner
    /// display's column as a new view; this one writes its typing to `carryOver` as it changes, and starts from
    /// what an earlier one left there.
    private let carryOver: EditorCarryOver?

    init(task: TaskItem, carryOver: EditorCarryOver? = nil) {
        self.task = task
        self.carryOver = carryOver
        let start = EditorCarryOver.start(for: task, from: carryOver)
        _draft = State(initialValue: start.draft)
        _showsNotes = State(initialValue: start.showsNotes)
    }

    /// The panel (Mac, iPad) sizes to its content; the iPhone sheet fills its detent.
    private var isPanel: Bool {
        #if os(macOS)
        true
        #else
        sizeClass == .regular
        #endif
    }

    /// Reads the title's phrases the way the quick-add card does: the person's Groups and labels known.
    private func parser(now: Date = Date()) -> QuickAddParser {
        QuickAddParser(now: now, knownProjects: projects.map(\.name), knownLabels: labels.map(\.name),
                       weekStart: Preferences.weekStartWeekday())
    }

    var body: some View {
        // The title is read twice per keystroke: its highlights as it is typed (a "!" word at the very end waits for
        // a space, brief 48), and every row and pill below as Confirm will save it (brief 127), so "!30mb" just
        // typed reads "30 min before" on the Reminder pill at once.
        let parser = parser()
        let parsed = draft.parsed(parser, for: task)
        let phrases = draft.phrases(parser, for: task)
        let shown = EditorFields(task: task).applying(phrases)
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                topBar
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(alignment: .leading, spacing: HITSpacing.l) {
                            titleCard(parsed: parsed, typedGroup: phrases.projectName, shown: shown)
                            pillRow(shown)
                            if task.recurrence != nil, !task.isSubtask { flipboardRow }
                            if !task.isSubtask {
                                // Its rows and "Add Sub-task" are controls in a card: past the first accessibility size
                                // "Add Sub-task" wrapped and was cut (round 34, brief 173).
                                SubtaskChecklist(task: task, draft: $draft, showAddField: { showEnd(scroll) })
                                    .dynamicTypeSize(...HITType.controlSizeCap)
                            }
                        }
                        .padding(.horizontal, HITSpacing.l)
                        .padding(.top, HITSpacing.xs)
                        .padding(.bottom, HITSpacing.l)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bodyHeight = $0 }
                        .id(Self.contentID)
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
                .frame(idealHeight: bodyHeight)
                .frame(maxHeight: isPanel ? EditorMetrics.panelBodyMaxHeight : .infinity)
            }
            .overlay(alignment: .bottom) { if confirmingDiscard { discardLayer } }
            footer
        }
        .background(Theme.background)
        // What brief 114's inset test measures against.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("editorCard")
        #if os(iOS)
        // A swipe down (or a tap above the sheet) with typing asks Discard; with none it just closes.
        .sheetSwipeGuard(isActive: !isPanel && !isClosing && draft.asksBeforeSwipeClose(for: task)) {
            withAnimation(HITMotion.standard(reduceMotion: reduceMotion)) { confirmingDiscard = true }
        }
        #endif
        .onChange(of: draft) { _, _ in
            if confirmingDiscard, !draft.hasPendingChanges(for: task) { confirmingDiscard = false }
            keepTyping()
        }
        .onChange(of: showsNotes) { _, _ in keepTyping() }
        #if os(iOS)
        // iPhone and iPad: the keyboard goes when a card opens; with it up, the date card was squeezed between its row
        // and the keyboard, its presets and time cut off (brief 65). It stays away after the pick, which has landed: until
        // brief 220 it came back each time, and picking a date and a priority sent it down, up, down and up again (George,
        // 2026-12-26). The next tap in the text brings it. (The quick-add card's does come back: its title is being typed.)
        .onChange(of: openChip) { _, chip in if chip != nil { letKeyboardGo() } }
        #endif
        // The chips' picker cards (inside the window on the Mac), and the title's reminder list there.
        .pickerOverlay()
        #if os(iOS)
        // iPhone and iPad: the title's reminder list hangs under it, over the rows, above the keyboard (brief 175).
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { screenFrame = $0 }
        .floatingReminderList(.belowTitle, room: listRoom)
        #endif
        .onChange(of: bangWord?.query) { _, _ in listHighlight = 0 }
        .onChange(of: bangWord?.range.location) { _, location in if location != listClosedAt { listClosedAt = nil } }
        .onAppear {
            if taskID == nil { taskID = task.id }
            landStoredReminder()
        }
        // A time picked anywhere in the editor (the date card, the time card, the Reminder card) lets a reminder phrase
        // stored in the title count: it lands at once (brief 127).
        .onChange(of: task.hasDueTime) { _, hasTime in if hasTime { landStoredReminder() } }
        // Mac and iPad: a click on the dimmed backdrop with typing asks Discard too (`PopoutHost`).
        .panelDismissGuard(isActive: isPanel && !isClosing && draft.asksBeforeSwipeClose(for: task)) {
            withAnimation(HITMotion.standard(reduceMotion: reduceMotion)) { confirmingDiscard = true }
        }
        .confirmationDialog("Delete this task?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive, action: delete)
        } message: {
            Text(Self.deleteMessage(title: task.title, subtasks: task.subtasks?.count ?? 0))
        }
        .confirmationDialog("Move to Shared Tasks?", isPresented: $confirmShared, titleVisibility: .visible) {
            Button("Move", role: .destructive, action: moveToShared)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(TaskActions.sharedMoveMessage(TaskActions.sharedMoveLosses(of: task)))
        }
        .alert("Not Moved to Shared Tasks", isPresented: Binding(get: { sharedMoveRefusal != nil },
                                                               set: { if !$0 { sharedMoveRefusal = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(sharedMoveRefusal ?? "")
        }
        .alert("Couldn’t save", isPresented: $couldNotSave) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("What you typed is still in the card.")
        }
        // iOS may end the app while it is in the background: what was typed lands first, the editor staying open as it
        // was, asking nothing (the data review's B9), the space typed last still in its field
        // (`TaskEditorDraft.commitOnLeaving`).
        .onChange(of: scenePhase) { _, phase in
            if phase == .background, !isClosing { commitOnLeaving() }
            if phase == .background { closing.finish() }
        }
        // Taken away by none of its own ways out (⌘N, another list, a reminder that is tapped): what was typed lands too, and nothing
        // asks. Until 1.0.3 it was dropped without a word (review 247).
        .onDisappear {
            if !isClosing, !isMoving { commitOnLeaving() }
            closing.finish()
        }
        #if os(macOS)
        // ⌘Q with the editor open: what was typed lands, as it does when the iPhone's app goes to the background. Until
        // 1.0 it was dropped without a word (round 39's list).
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            if !isClosing { commitOnLeaving() }
        }
        .onExitCommand(perform: requestClose)
        // Tab from the list behind the panel comes into the title (brief 94).
        .background(PanelTabKey { titleFocused = true })
        #endif
    }

    private static let contentID = "editorContent"

    /// The foot of the editor's middle, where the sub-task field is (`SubtaskChecklist.showAddField`), just above the footer.
    private func showEnd(_ scroll: ScrollViewProxy) {
        Task { @MainActor in
            withAnimation(HITMotion.quick(reduceMotion: reduceMotion)) { scroll.scrollTo(Self.contentID, anchor: .bottom) }
        }
    }

    #if os(iOS)
    /// Takes the keyboard from whichever field of the editor has it (a sub-task's too).
    private func letKeyboardGo() {
        titleFocused = false
        notesFocused = false
        UIApplication.letKeyboardGo()
    }
    #endif

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: HITSpacing.s) {
            Button(action: requestClose) { Image(systemName: "xmark").frame(width: 32, height: 32).contentShape(Rectangle()) }
                .buttonStyle(HITIconButtonStyle(font: .system(size: 16, weight: .semibold)))
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Close")
                .help("Close (Esc); asks before dropping typing")
            Spacer()
            moreMenu
        }
        .padding(.horizontal, HITSpacing.s)
        .padding(.top, isPanel ? HITSpacing.s : HITSpacing.l)
        .padding(.bottom, HITSpacing.xs)
    }

    private var moreMenu: some View {
        Menu {
            Button("Duplicate", systemImage: "plus.square.on.square", action: duplicate)
            Menu("Move to…", systemImage: "arrow.right.square") {
                Button("Inbox", systemImage: "tray") { setProject(nil) }
                ForEach(projects) { project in
                    Button(project.name, systemImage: GroupDot.symbol) { setProject(project) }
                }
            }
            Divider()
            Button(Self.menuTitle("A day earlier", key: "⌘←"), systemImage: "arrow.left.circle") {
                popouts.shiftDay(task, by: -1, in: context)
            }
            // A switch moves only when it is flipped (brief 196): grayed, as for a completed task.
            .disabled(task.isCompleted || Flipboard.isMember(task))
            Button(Self.menuTitle("A day later", key: "⌘→"), systemImage: "arrow.right.circle") {
                popouts.shiftDay(task, by: 1, in: context)
            }
            .disabled(task.isCompleted || Flipboard.isMember(task))
            // One event on the calendar, by choice (brief 136); only for a dated task.
            AddToCalendarButton(task: task)
            #if os(iOS)
            LiveTaskButton(task: task) // Show on Lock Screen (brief 236)
            #endif
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete = true }
            // When it was made (and done): the footer's old line, here since brief 36.
            Section {
                ForEach(Self.dateLines(for: task), id: \.self) { line in
                    Button(line) {}.disabled(true)
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.secondaryText)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("More")
        .accessibilityIdentifier("popoutMore")
        .help("Duplicate, move, add to calendar or delete")
    }

    /// The "…" menu's last lines: when the task was created, and completed if it is.
    static func dateLines(for task: TaskItem) -> [String] {
        var lines = ["Created \(task.createdAt.formatted(date: .abbreviated, time: .shortened))"]
        if let done = task.completedAt {
            lines.append("Completed \(done.formatted(date: .abbreviated, time: .shortened))")
        }
        return lines
    }

    /// Menu titles carry their Mac shortcut, since `PopoutHost` handles the keys rather than the menu.
    private static func menuTitle(_ title: String, key: String) -> String {
        #if os(macOS)
        return title + "   " + key
        #else
        return title
        #endif
    }

    // MARK: Title card

    private var isChecked: Bool { task.isCompleted || completing }

    /// `parsed`: the title's phrases; `typedGroup`: a Group typed in it; `shown`: the fields as Confirm saves them.
    private func titleCard(parsed: QuickAddResult, typedGroup: String?, shown: EditorFields) -> some View {
        let now = Date()
        let priority = shown.priority
        let look = HighlightTextStyle.editorTitle(isChecked: isChecked, isCompleted: task.isCompleted && !completing)
        return EditorCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: EditorMetrics.gap) {
                    Button(action: toggleCompletion) {
                        Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: EditorMetrics.checkSize, weight: .light))
                            .frame(width: EditorMetrics.iconColumn, height: EditorMetrics.titleLine)
                            .foregroundStyle(isChecked ? (priority == .p4 ? Theme.accent : priority.color)
                                             : priority == .p4 ? Theme.secondaryText : priority.color)
                            .contentTransition(isChecked && !reduceMotion ? .symbolEffect(.replace) : .opacity)
                            .hitCelebratePop(trigger: pops)
                            .contentShape(Rectangle())
                            #if os(macOS)
                            // 24 × 24 (brief 99; the 22 pt icon column made it 22 × 24): a point of the empty space each side.
                            .hitOutset(horizontal: HITHitTarget.outset(for: EditorMetrics.iconColumn))
                            #endif
                    }
                    .buttonStyle(.plain)
                    #if os(macOS)
                    .hitOutsetLayout(horizontal: HITHitTarget.outset(for: EditorMetrics.iconColumn))
                    #endif
                    .accessibilityLabel(task.isCompleted ? "Mark incomplete" : "Complete task")
                    .accessibilityIdentifier("popoutCheckbox")

                    // The quick-add card's field (brief 65): phrases light up as typed; a click, a tap or Backspace
                    // right after one keeps it as text. Return never adds a line: the Mac confirms, the iPhone's
                    // plain "return" key does nothing (brief 36, `TitleReturn`).
                    TokenHighlightField(placeholder: "Task name", text: $draft.title, tokens: parsed.tokens,
                                        priority: parsed.priority, focus: $titleFocused, bordered: false,
                                        onDisable: { token in
                                            withAnimation(HITMotion.quick(reduceMotion: reduceMotion)) { draft.disable(token) }
                                        },
                                        onEnable: { token in
                                            withAnimation(HITMotion.quick(reduceMotion: reduceMotion)) { draft.switchBackOn(token) }
                                        },
                                        look: look, onCaretChange: { caret = $0 }, caretRequest: caretRequest,
                                        onSubmit: confirm)
                        // The first line centered on the check circle, as the old field's was.
                        .padding(.top, max(0, (EditorMetrics.titleLine - look.lineHeight) / 2))
                        .accessibilityIdentifier("editorTitle")
                        // The reminder list on "!", as in the quick-add card (brief 175).
                        .reminderList(reminderList(shown: shown))
                }
                .padding(.horizontal, EditorMetrics.inset)
                if showsNotes {
                    NotesBox(text: $draft.notes, focus: $notesFocused, formatter: notesFormatter, isGoing: isClosing,
                             identifier: "editorDescription", onExit: requestClose, onSubmit: confirm)
                        .padding(NotesBox.outsets)
                        .transition(.opacity)
                }
            }
            .padding(.top, EditorMetrics.inset)
            .padding(.bottom, showsNotes ? 0 : HITSpacing.m)

            // While a Group is typed ("#Work"), the row shows it as it will be saved; otherwise the task's own.
            if let typedGroup { typedGroupRow(typedGroup) } else { groupRow }
            EditorHairline()
            dateRow(now: now, shown: shown)
        }
    }

    // MARK: The title's reminder list on "!" (brief 175)

    /// The "!" word the caret is in, while the title has the keyboard.
    private var bangWord: ReminderSuggestions.BangWord? {
        guard titleFocused, let caret else { return nil }
        return ReminderSuggestions.bangWord(in: draft.title, cursor: caret)
    }

    #if os(iOS)
    /// The editor's room from its top down to the keyboard (or its own foot), less a margin.
    private var listRoom: CGFloat {
        let keyboardTop = UIScreen.main.bounds.height - KeyboardObserver.shared.height
        return min(screenFrame.height, keyboardTop - screenFrame.minY) - ReminderListMetrics.screenMargin
    }
    #endif

    /// The list for the task as Confirm would save it (`shown`): with a time, its own or typed, the "before" rows.
    private func reminderList(shown: EditorFields) -> ReminderListRequest? {
        guard let word = bangWord, openChip == nil, !isClosing, !confirmingDiscard, listClosedAt != word.range.location
        else { return nil }
        let all = ReminderSuggestions.rows(hasTime: shown.hasDueTime && shown.dueDate != nil, dueDate: shown.dueDate,
                                           now: Date())
        let rows = ReminderSuggestions.narrowed(all, for: word)
        guard !rows.isEmpty else { return nil }
        let highlighted = min(max(listHighlight, 0), rows.count - 1)
        return ReminderListRequest(
            rows: rows, highlighted: highlighted, word: word.range, wordIsWhole: word.typed != nil,
            // The word as it stands at the tap (a caret that moved after the text was drawn from; brief 180).
            onPick: { pickReminder($0, word: bangWord ?? word) },
            onHighlight: { listHighlight = $0 },
            onKey: { key in
                switch key {
                case .up: listHighlight = max(0, highlighted - 1)
                case .down: listHighlight = min(rows.count - 1, highlighted + 1)
                // Return picks: it does not confirm while the list is open, save where the row is the reminder the caret
                // is in, whole as typed (brief 180: Return confirms as typed). It acts on the list as the title and caret
                // are now, not the one a keystroke still queued before it was drawn from (the second review of brief
                // 175); none now, and Return is the title's.
                case .pick:
                    guard let now = currentReminderList(),
                          let row = ReminderSuggestions.rowForReturn(shown: rows, highlighted: highlighted, current: now.rows,
                                                                       for: now.word)
                    else { return false }
                    pickReminder(row, word: now.word)
                case .dismiss: listClosedAt = word.range.location
                }
                return true
            },
            onDismiss: { listClosedAt = word.range.location })
    }

    /// The "!" word and its rows for the title and caret as they are now (Return on the Mac, `reminderList(shown:)`).
    private func currentReminderList() -> (word: ReminderSuggestions.BangWord, rows: [ReminderSuggestion])? {
        guard let word = bangWord else { return nil }
        let p = parser()
        let shown = EditorFields(task: task).applying(draft.phrases(p, for: task))
        let all = ReminderSuggestions.rows(hasTime: shown.hasDueTime && shown.dueDate != nil, dueDate: shown.dueDate,
                                           now: p.dateParser.now, calendar: p.dateParser.calendar)
        return (word, ReminderSuggestions.narrowed(all, for: word))
    }

    private func pickReminder(_ row: ReminderSuggestion, word: ReminderSuggestions.BangWord) {
        // Later as it is now: a list left open a while offered an older one (the second review of brief 175).
        let p = parser()
        let due = EditorFields(task: task).applying(draft.phrases(p, for: task)).dueDate
        let row = ReminderSuggestions.current(row, dueDate: due, now: p.dateParser.now, calendar: p.dateParser.calendar)
        let cursor = draft.pick(row, for: word)
        caretRequest = HighlightCaretRequest(offset: cursor, serial: (caretRequest?.serial ?? 0) + 1)
        caret = cursor
        listHighlight = 0
        AccessibilityNotification.Announcement("Reminder: \(row.label)").post()
    }

    /// The Group row while a Group is typed in the title (brief 65): its name and color (a new Group's in the
    /// default color), opening the same Group card; a pick there replaces the typed Group.
    private func typedGroupRow(_ name: String) -> some View {
        let project = projects.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        let isInbox = InboxGroup.isNamed(name, groups: projects.map(\.name))
        let shown = isInbox ? InboxGroup.name : project?.name ?? name
        return EditorRow(shown, systemImage: isInbox ? "tray" : GroupDot.symbol,
                         tint: isInbox ? Theme.accent : project.map { Color(itemHex: $0.colorHex) } ?? PopoutTint.project,
                         action: { openChip = .project })
            .pickerAnchor(.group, isPresented: chipBinding(.project)) {
                ProjectChipPopover(projects: projects, selectedName: isInbox ? nil : shown) { project in
                    openChip = nil
                    setProject(project)
                }
            }
            .accessibilityLabel("Group: \(shown)")
            .accessibilityIdentifier("editorGroupRow")
    }

    private var groupRow: some View {
        // A Group's dot, never "#" (brief 64).
        EditorRow(task.project?.name ?? "Inbox", systemImage: task.project == nil ? "tray" : GroupDot.symbol,
                  tint: task.project.map { Color(itemHex: $0.colorHex) } ?? Theme.accent,
                  action: { openChip = .project })
            .pickerAnchor(.group, isPresented: chipBinding(.project)) {
                ProjectChipPopover(projects: projects, selectedName: task.project?.name, onPickShared: {
                    openChip = nil
                    // What a shared task can't hold is named first, and only when there is any (brief 157).
                    if TaskActions.sharedMoveLosses(of: task).isEmpty { moveToShared() } else { confirmShared = true }
                }) { project in
                    openChip = nil
                    setProject(project)
                }
            }
            .accessibilityLabel("Group: \(task.project?.name ?? "Inbox")")
            .accessibilityIdentifier("editorGroupRow")
    }

    /// Into Shared Tasks (brief 64): the task moves to the shared store and its editor opens there.
    private func moveToShared() {
        try? commitDraft()
        guard let taskID else { return }
        // The shared store says why it refuses (signed out; its lists not fetched yet): show it, the task stays yours.
        let row: SharedRow
        do {
            row = try TaskActions.sharedCopy(of: task)
        } catch {
            sharedMoveRefusal = error.localizedDescription
            return
        }
        isClosing = true
        popouts.openShared(SharedTaskRef(row))
        // Yours goes once this editor has stopped drawing it, as Delete does; by id, as Delete does.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            guard let moved = TaskActions.task(withID: taskID, in: context) else { return }
            TaskActions.delete(moved, in: context)
            rescheduleNotifications()
        }
    }

    private func dateRow(now: Date, shown: EditorFields) -> some View {
        let (due, colorsByTime) = SwitchToday.editorDue(shown, of: task, now: now) // its own date, or today for a switch that waits
        return EditorRow(due.map { DueFormatter.text(for: $0, hasTime: shown.hasDueTime, now: now) } ?? "No date",
                         systemImage: "calendar",
                         tint: due == nil ? Theme.secondaryText : PopoutTint.date(due, hasTime: colorsByTime, now: now),
                         isPlaceholder: due == nil, action: { openChip = .date }) {
            if let rule = shown.recurrence {
                HStack(spacing: 4) {
                    Image(systemName: "repeat").font(.system(size: 11, weight: .semibold))
                    Text(rule.rowText).font(HITType.caption).lineLimit(1)
                }
                .foregroundStyle(Theme.secondaryText)
            }
        }
        .pickerAnchor(.date, isPresented: chipBinding(.date)) {
            DatePickerCard(selected: due, now: now, onPick: { day in
                openChip = nil
                setDate(day)
            }, time: shown.timeParts.map { PickerTime(hour: $0.hour, minute: $0.minute) }, onTime: { time in
                openChip = nil
                if let time { setTime(hour: time.hour, minute: time.minute) } else { clearTime() }
            }, recurrence: shown.recurrence, onRepeat: { rule in
                openChip = nil
                setRecurrence(rule)
            }, onRepeatKept: { openChip = nil })
        }
        .accessibilityIdentifier("popoutDateRow")
    }

    // MARK: Pills

    private func chipBinding(_ chip: Chip) -> Binding<Bool> {
        Binding(get: { openChip == chip }, set: { if !$0, openChip == chip { openChip = nil } })
    }

    /// One sideways-scrolling row: outlined until set, filled with the value once set (typed in the title or stored:
    /// `shown`). It scrolls inside the editor's padding, on the title card's left edge, and fades where more is hidden
    /// (brief 114: it ran to the sheet's border and cut "@waiting" through its word there).
    private func pillRow(_ shown: EditorFields) -> some View {
        HITScrollingChipRow(spacing: HITSpacing.s) {
            descriptionPill
            priorityPill(shown.priority)
            reminderPill(shown)
            labelsPill(shown.labelNames)
            repeatPill(shown.recurrence, day: shown.dueDate)
            deadlinePill
            locationPill
        }
        .frame(height: HITChip.Size.compact.height + 2)
        // 30 pt pills: past the first accessibility size their words outgrew them and were cut top and bottom
        // (round 34, brief 173).
        .dynamicTypeSize(...HITType.controlSizeCap)
        .accessibilityIdentifier("editorPills")
    }

    private var descriptionPill: some View {
        let hasNotes = !TaskNotes.savedParts(draft.notes).kept.isEmpty
        return HITChip("Description", systemImage: "text.alignleft", tint: hasNotes ? Theme.accent : Theme.secondaryText,
                       isSelected: hasNotes,
                       size: .compact) {
            withAnimation(HITMotion.enter(reduceMotion: reduceMotion)) { showsNotes = true }
            notesFormatter.expect()
            Task { @MainActor in notesFocused = true }
        }
        .accessibilityIdentifier("editorDescriptionPill")
    }

    private func priorityPill(_ priority: Priority) -> some View {
        HITChip(priority == .p4 ? "Priority" : priority.shortName, systemImage: priority.symbol,
                tint: priority == .p4 ? Theme.secondaryText : priority.color,
                isSelected: priority != .p4, size: .compact, speech: ChipSpeech.priority(priority),
                action: { openChip = .priority })
            .pickerAnchor(.priority, isPresented: chipBinding(.priority)) {
                PriorityChipPopover(selection: priority) { p in
                    openChip = nil
                    removeTyped([.priority])
                    task.priorityValue = p
                    save()
                }
            }
            .accessibilityIdentifier("popoutPriorityChip")
    }

    /// The task's time and its reminders, its own reminder moment included while it is still to come
    /// ("Remind 3:47 PM", brief 48); the card sets, moves or removes it.
    private func reminderPill(_ shown: EditorFields) -> some View {
        let due = shown.dueDate
        let now = Date()
        let timeParts = shown.timeParts
        let moment = shown.reminderDate.flatMap { $0 > now ? $0 : nil }
        let set = timeParts != nil || moment != nil
        let title = ReminderChipText.title(time: timeParts == nil ? nil : due, offsetMinutes: shown.reminderOffsetMinutes,
                                           reminderDate: moment, now: now)
        return HITChip(title, systemImage: ReminderChipText.symbol(offsetMinutes: shown.reminderOffsetMinutes, reminderDate: moment),
                       tint: set ? Theme.accent : Theme.secondaryText,
                       isSelected: set, size: .compact, action: { openChip = .reminder })
            .pickerAnchor(.reminder, isPresented: chipBinding(.reminder)) {
                ReminderPickerCard(day: due, time: timeParts.map { PickerTime(hour: $0.hour, minute: $0.minute) },
                                   offsetMinutes: shown.reminderOffsetMinutes,
                                   defaultOffsetMinutes: NotificationScheduler.Settings().defaultOffsetMinutes,
                                   timeAloneReminds: NotificationScheduler.remindsEveryTimedTask() || Flipboard.isMember(task),
                                   now: now, onTime: { time in
                    if let time {
                        openChip = nil
                        setTime(hour: time.hour, minute: time.minute)
                    } else {
                        clearTime()
                    }
                }, onClear: {
                    openChip = nil
                    clearTime()
                    setReminderMoment(nil)
                }, onOffset: setReminderOffset, reminderDate: moment, onMoment: { pick in
                    if pick != nil { openChip = nil }
                    setReminderMoment(pick)
                })
            }
            // "Reminder: none" rather than "Reminder: Reminder" while the chip shows only its name (brief 94).
            .accessibilityLabel("Reminder: \(title == "Reminder" ? "none" : title)")
            .accessibilityIdentifier("popoutReminderChip")
    }

    /// The task's own reminder moment: that long from now, a picked time, or none.
    private func setReminderMoment(_ pick: ReminderMomentPick?) {
        removeTypedReminders(beforeDue: false)
        let date: Date? = switch pick {
        case .span(let span)?: span.date(from: Date())
        case .at(let at)?: at
        case nil: nil
        }
        TaskActions.setReminderDate(date, of: task, in: context)
        rescheduleNotifications()
    }

    @ViewBuilder
    private func labelsPill(_ names: [String]) -> some View {
        let shown = LabelChips(names)
        LabelsChip(names: shown.first, hides: shown.firstHides) { openChip = .labels }
            .pickerAnchor(.labels, isPresented: chipBinding(.labels)) {
                LabelsChipPopover(labels: labels, selected: names, onToggle: toggleLabel)
            }
            .accessibilityIdentifier("popoutLabelsChip")
        if !shown.second.isEmpty {
            LabelsChip(names: shown.second, hides: true) { openChip = .labels }.accessibilityIdentifier("popoutHiddenLabelChip")
        }
    }

    /// The Repeat menu, worded for the task's day (today when it has none: a repeat picked then starts at its next
    /// occurrence, as typing it would).
    private func repeatPill(_ rule: RecurrenceRule?, day: Date?) -> some View {
        HITChip(rule?.rowText ?? "Repeat", systemImage: "repeat",
                tint: rule == nil ? Theme.secondaryText : PopoutTint.today,
                isSelected: rule != nil, size: .compact, speech: ChipSpeech.repeats(rule?.rowText),
                action: { openChip = .repeating })
            .pickerAnchor(.repeating, isPresented: chipBinding(.repeating)) {
                RepeatChipCard(rule: rule, day: day ?? Date(), onPick: { rule in
                    openChip = nil
                    setRecurrence(rule)
                }, onKeep: { openChip = nil })
            }
            .accessibilityIdentifier("popoutRepeatChip")
    }

    private var deadlinePill: some View {
        let deadline = task.deadline
        let now = Date()
        return HITChip(deadline.map { "Deadline · " + DueFormatter.text(for: $0, hasTime: false, now: now) } ?? "Deadline",
                       systemImage: "scope",
                       tint: deadline == nil ? Theme.secondaryText : PopoutTint.date(deadline, now: now),
                       isSelected: deadline != nil, size: .compact,
                       speech: ChipSpeech.deadline(deadline.map { DueFormatter.text(for: $0, hasTime: false, now: now) }),
                       onDismiss: deadline == nil ? nil : { setDeadline(nil) },
                       action: { openChip = .deadline })
            .pickerAnchor(.deadline, isPresented: chipBinding(.deadline)) {
                DatePickerCard(selected: deadline, now: now, title: "Deadline", clearTitle: "No deadline") { day in
                    openChip = nil
                    setDeadline(day)
                }
            }
            .accessibilityIdentifier("popoutDeadlineChip")
    }

    private var locationPill: some View {
        let name = task.locationName
        return HITChip(name ?? "Location", systemImage: "mappin.and.ellipse",
                       tint: name == nil ? Theme.secondaryText : Theme.accent, isSelected: name != nil, size: .compact,
                       speech: ChipSpeech.location(name),
                       onDismiss: name == nil ? nil : { setLocation(nil) },
                       action: { openChip = .location })
            .pickerAnchor(.location, isPresented: chipBinding(.location)) {
                LocationChipPopover(name: name) { value in
                    openChip = nil
                    setLocation(value)
                }
            }
            .accessibilityIdentifier("popoutLocationChip")
    }

    // MARK: Flipboard

    private var flipboardRow: some View {
        let isMember = Flipboard.isMember(task)
        return HITGroup {
            HITMenuRow(isMember ? "Remove from Flipboard" : "Add to Flipboard",
                       subtitle: isMember ? "Shows as a switch that turns red when it’s due."
                                          : "A switch for this chore that turns red when it’s due.",
                       systemImage: "switch.2", iconTint: isMember ? Theme.secondaryText : PopoutTint.today, accessory: .none) {
                if isMember {
                    Flipboard.remove(task, in: context)
                } else {
                    try? Flipboard.add(task, in: context)
                }
                rescheduleNotifications()
            }
        }
    }

    // MARK: Footer

    /// Just Confirm, on the editor's ground: no divider and no "Created" line (brief 36; the dates are in
    /// the "…" menu).
    private var footer: some View {
        HStack(spacing: HITSpacing.m) {
            Spacer(minLength: HITSpacing.s)
            // The quick-add card's send pill (George: "ideally the same as the Confirm add task button").
            ConfirmPill(action: confirm)
            .keyboardShortcut(.return, modifiers: .command)
            .accessibilityLabel("Confirm")
            .accessibilityIdentifier("editorConfirm")
            .help("Save and close (⌘Return)")
        }
        .padding(.horizontal, HITSpacing.l)
        .padding(.vertical, HITSpacing.m)
    }

    // MARK: Discard (×, Esc, or on the iPhone a swipe down, with typing)

    /// Over the editor above the footer: a dimmed layer that means "keep editing" when tapped, and the
    /// quick-add card's Discard bubble pointing at the footer, whose Confirm still saves.
    private var discardLayer: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.35)
                .contentShape(Rectangle())
                .onTapGesture(perform: keepEditing)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel("Keep editing")
            DiscardBubble(action: discardTyping)
                .padding(.bottom, HITSpacing.m)
        }
        .transition(.opacity)
    }

    private func keepEditing() {
        withAnimation(HITMotion.standard(reduceMotion: reduceMotion)) { confirmingDiscard = false }
    }

    /// Drops the typing and closes, as × does.
    private func discardTyping() {
        confirmingDiscard = false
        close()
    }

    // MARK: Confirm and close

    /// Saves everything typed and closes, in one tap. What can't be saved (a full disk) stays in the card.
    private func confirm() {
        guard !isClosing else { return }
        isClosing = true
        do {
            try commitDraft(confirming: true)
        } catch {
            // As it is stored, or Confirm would find nothing to save the next time.
            context.takeBack()
            isClosing = false
            couldNotSave = true
            return
        }
        popouts.closeTask()
    }

    /// × and Esc: with typing, "Discard" first (brief 41); × again (or Discard) closes. Nothing typed: closes.
    private func requestClose() {
        switch draft.closeStep(for: task, asking: confirmingDiscard) {
        case .askDiscard:
            discardOfferedAt = .now
            withAnimation(HITMotion.standard(reduceMotion: reduceMotion)) { confirmingDiscard = true }
        case .close:
            if confirmingDiscard, Date.now.timeIntervalSince(discardOfferedAt) < 0.3 { return }
            discardTyping()
        }
    }

    /// The same task goes on in another editor (the iPhone Duo's fold, an iPad's window made narrow), and its typing with it.
    private var isMoving: Bool {
        #if os(macOS)
        false
        #else
        carryOver != nil && popouts.state.taskID == taskID
        #endif
    }

    /// Hands the typing to the next editor of this task, should a fold replace this one (brief 50). Not while
    /// closing: Confirm and Discard are done with it.
    private func keepTyping() {
        guard let carryOver, taskID != nil, !isClosing else { return }
        carryOver.keep(draft, showsNotes: showsNotes, for: task)
    }

    /// Closes without saving typing (picked values have landed already).
    private func close() {
        guard !isClosing else { return }
        isClosing = true
        draft.renaming = nil
        popouts.closeTask()
    }

    /// `confirming`: Confirm (or Return on the Mac), which alone sets a woken stored reminder (brief 127); completing,
    /// duplicating and moving the task save only the typing.
    private func commitDraft(confirming: Bool = false) throws {
        // Closed because the task was deleted elsewhere: leave it alone (a write would bring it back).
        guard let taskID, PopoutController.taskExists(taskID, in: context) else { return }
        if try draft.commit(to: task, in: context, parser: parser(), confirming: confirming) { rescheduleNotifications() }
    }

    private func commitOnLeaving() {
        // By id: the card may be going because its task is gone, or because one of two copies of it is (`Deduplicator`).
        guard let taskID, let task = TaskActions.task(withID: taskID, in: context) else { return }
        if (try? draft.commitOnLeaving(to: task, in: context, parser: parser())) == true { rescheduleNotifications() }
    }

    /// A reminder phrase stored in the title is set the moment the task has a time, as a pick lands (brief 127).
    private func landStoredReminder() {
        guard !isClosing, let taskID, PopoutController.taskExists(taskID, in: context) else { return }
        if (try? draft.landStoredReminder(on: task, parser: parser(), in: context)) == true { rescheduleNotifications() }
    }

    // MARK: Changes

    private func save(reschedule: Bool = true) {
        task.touch()
        try? context.save()
        if reschedule { rescheduleNotifications() }
    }

    private func rescheduleNotifications() {
        Task { await NotificationScheduler.reschedule(context: context) }
    }

    // MARK: Picks replace typed phrases (brief 65)

    /// A value picked in the editor wins over a phrase of its kind typed in the title: the phrase leaves it.
    private func removeTyped(_ kinds: Set<QuickAddToken.Kind>, where include: (QuickAddToken) -> Bool = { _ in true }) {
        draft.removeTyped(kinds, parser(), for: task, where: include)
    }

    /// The title's reminder phrases of one sort: before the due time ("!15mb", "!at") or from now ("!15m").
    /// `keepingStored`: the time is going, so a stored one woken by it (brief 127) goes back to sleep where it is.
    private func removeTypedReminders(beforeDue: Bool, keepingStored: Bool = false) {
        draft.removeTyped([.reminder], parser(), for: task, keepingStored: keepingStored) {
            ReminderPhrase(token: $0.text)?.isBeforeDue == beforeDue
        }
    }

    /// A new day keeps the time of day; nil removes the date (and with it the time).
    private func setDate(_ day: Date?) {
        if day == nil {
            removeTyped([.date, .time, .recurrence])
            removeTypedReminders(beforeDue: true, keepingStored: true)
        } else {
            removeTyped([.date])
        }
        TaskEditorDraft.pickDay(day, for: task, in: context)
        rescheduleNotifications()
    }

    private func setTime(hour: Int, minute: Int) {
        removeTyped([.time])
        let calendar = Calendar.current
        let day = task.dueDate ?? calendar.startOfDay(for: Date())
        task.dueDate = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)
        task.hasDueTime = true
        TaskActions.syncRepeatTime(of: task)
        save()
    }

    private func clearTime() {
        removeTyped([.time])
        removeTypedReminders(beforeDue: true, keepingStored: true)
        if let due = task.dueDate { task.dueDate = Calendar.current.startOfDay(for: due) }
        task.hasDueTime = false
        task.reminderOffsetMinutes = nil
        TaskActions.syncRepeatTime(of: task)
        save()
    }

    /// 0 ("At time") is the task's own reminder at its time, which Settings' default does not replace; nil takes the
    /// task's own away (`TaskActions.setReminderOffset`).
    private func setReminderOffset(_ minutes: Int?) {
        removeTypedReminders(beforeDue: true)
        guard TaskActions.setReminderOffset(minutes, of: task) else { return }
        save()
    }

    /// The deadline's day; nil removes it.
    private func setDeadline(_ day: Date?) {
        task.deadline = day.map { Calendar.current.startOfDay(for: $0) }
        save(reschedule: false)
    }

    /// Trimmed; nil or blank removes it.
    private func setLocation(_ name: String?) {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = (trimmed?.isEmpty ?? true) ? nil : trimmed
        guard task.locationName != value else { return }
        task.locationName = value
        save(reschedule: false)
    }

    private func setRecurrence(_ rule: RecurrenceRule?) {
        removeTyped([.recurrence])
        TaskActions.setRecurrence(rule, on: task, in: context)
        rescheduleNotifications()
    }

    /// The checklist moves with the task (`TaskActions.setProject`).
    private func setProject(_ project: Project?) {
        removeTyped([.project])
        TaskActions.setProject(project, of: task, in: context)
        rescheduleNotifications()
    }

    /// The labels card: a label typed in the title or on the task is taken off (both), any other is added.
    private func toggleLabel(_ name: String) {
        let lowered = name.lowercased()
        let parser = parser()
        let typed = draft.parsed(parser, for: task, .final).tokens
            .contains { $0.kind == .label && QuickAddDraft.name(of: $0, parser) == lowered }
        if typed { removeTyped([.label]) { QuickAddDraft.name(of: $0, parser) == lowered } }
        var current = task.labels ?? []
        if let i = current.firstIndex(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            current.remove(at: i)
        } else if typed {
            return
        } else if let label = try? TaskActions.findOrCreateLabel(named: name, in: context) {
            current.append(label)
        }
        task.labels = current
        save()
    }

    /// A copy with what was typed so far, its checklist open again, opened in place of this one.
    private func duplicate() {
        try? commitDraft()
        let copy = TaskItem(title: task.title, notes: task.notes, priority: task.priority, dueDate: task.dueDate,
                            hasDueTime: task.hasDueTime, project: task.project, labels: task.labels ?? [],
                            recurrence: task.recurrenceRule)
        copy.reminderOffsetMinutes = task.reminderOffsetMinutes
        copy.deadline = task.deadline
        copy.locationName = task.locationName
        context.insert(copy)
        for (i, subtask) in task.orderedSubtasks.enumerated() {
            let item = TaskItem(title: subtask.title, project: task.project)
            item.sortOrder = i
            context.insert(item)
            item.parent = copy
        }
        try? context.save()
        rescheduleNotifications()
        isClosing = true
        popouts.open(copy)
    }

    private func delete() {
        guard let taskID else { return }
        isClosing = true
        Self.deleteAnswered(taskID: taskID, popouts: popouts, in: context)
    }

    /// The card's Delete, answered: the card asked with its own dialog ("Delete this task?"), so nothing asks again
    /// (brief 213: 0.9.22 asked a second time when Confirm before deleting was on). The card closes, and the task goes once
    /// it has (`wait`), so nothing draws a deleted task while it animates out; by id, since by then it may be gone
    /// already (another device, another window; brief 157).
    static func deleteAnswered(taskID: UUID, popouts: PopoutController, in context: ModelContext,
                               wait: Duration = .milliseconds(450), then done: @escaping () -> Void = {}) {
        popouts.closeTask()
        Task { @MainActor in
            try? await Task.sleep(for: wait)
            guard let doomed = TaskActions.task(withID: taskID, in: context) else { return }
            TaskActions.delete(doomed, in: context)
            Task { await NotificationScheduler.reschedule(context: context) }
            done()
        }
    }

    /// Under "Delete this task?": what goes, sub-tasks included (the data review's C13).
    static func deleteMessage(title: String, subtasks: Int) -> String {
        switch subtasks {
        case 0: "“\(title)” will be deleted on all your devices."
        case 1: "“\(title)” and its sub-task will be deleted on all your devices."
        default: "“\(title)” and its \(subtasks) sub-tasks will be deleted on all your devices."
        }
    }

    /// Un-completing happens in place. Completing fills the check before anything else (`TapAnswer`), plays the usual feedback and saves;
    /// when the check has been seen the popout closes with the "Completed" toast (and its Undo).
    private func toggleCompletion() {
        // First of all: the task is completed from the first press on, and a second one before the card has closed (a double click, a press
        // that waited for a busy app) is no wish to open it again (the review of brief 248).
        guard !completing else { return }
        if task.isCompleted {
            TaskActions.toggleCompletion(task, in: context)
            rescheduleNotifications()
            return
        }
        TapAnswer.give(.completed) { completing = true } then: {
            CompletionFeedback.shared.taskCompleted()
            // Typing lands with it: completing is as deliberate as Confirm.
            try? commitDraft()
            isClosing = true
            if !reduceMotion { pops += 1 }
            guard let taskID else { return }
            popouts.complete(taskWithID: taskID, in: context) { closing.finish(after: .milliseconds(reduceMotion ? 150 : 380), $0) }
        }
    }
}
