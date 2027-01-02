import SwiftUI
import SwiftData
import TipKit
import HITListCore

/// The quick-add card, the same everywhere: on iPhone a detached oval floating just above the keyboard
/// over a dimmed screen (`PopoutHost`), on the Mac the 560 pt panel near the top of the window, or
/// expanded in place of a list's "Add task" row. How tall it is and what shares a line: `Metrics`.
///
/// "Task Name" in `HITType.taskName` (Inter bold, a step above `body`: 19 pt on iPhone), then one slim horizontally scrolling bar of
/// compact chips: "+" (Description, Labels, Location, Deadline, Repeat, Subtasks), Date, Priority, Reminder,
/// Group, then Labels, Deadline and Repeat once they are set or picked from "+". Type naturally
/// ("Haircut tom 11am p1 !15mb"); tokens light up and the chips follow. Picking a chip writes its token
/// into the text. Return adds the task and keeps the card open, empty, for the next one; Escape, ×, or
/// a tap on the dimmed backdrop closes it.
struct QuickAddPopout: View {
    /// `compact`: the Upcoming board's card inside a 270 pt day column (`CompactQuickAddCard`, brief 39):
    /// less padding and a × on the day chip; the chips scroll sideways as everywhere.
    enum Style { case floating, inline, compact }

    /// The iPhone oval's corner radius.
    static let cardRadius: CGFloat = 28
    /// Inside the Flipboard's cards (`SwitchCard`, `SwitchboardCard`), on every side. Quick add has measures of its own (`Metrics`).
    static let padding: CGFloat = 20

    /// The card's measures (round 44; George: "the task box should probably be a bit smaller/not as tall"). Until 1.0.2 the × and the
    /// pill had a line to themselves under the chips on every device: on the Mac a 66 pt band with nothing at its left, in a card
    /// 151 pt tall. There and on the iPad they stand at the end of the chips' line now, so a card is its title and one line: 87 pt in
    /// a list and 97 as the ⌘N panel. The iPhone and the board's 270 pt card keep two lines, closer together: one line would leave
    /// the chips two thirds of the row they have (the iPhone's takes one all the same while the description is written in, `QuickAddFoot`).
    struct Metrics: Equatable {
        /// From the card's border to its words and controls. Never under 12 (the floors of round 22).
        var sides: CGFloat, top: CGFloat, bottom: CGFloat
        /// Between the card's lines.
        var gap: CGFloat
        /// The chips, the × and the pill share the last line.
        var isOneLine: Bool

        static let inline = Metrics(sides: 16, top: 12, bottom: 12, gap: 8, isOneLine: true)
        static let panel = Metrics(sides: 16, top: 16, bottom: 16, gap: 10, isOneLine: true)
        static let phone = Metrics(sides: 16, top: 16, bottom: 14, gap: 8, isOneLine: false)
        static let compact = Metrics(sides: CompactQuickAddCard.padding, top: CompactQuickAddCard.padding,
                                     bottom: CompactQuickAddCard.padding, gap: 8, isOneLine: false)

        /// `closesAfterSave` is the iPhone's docked card, which goes after each task; the panel of the Mac and the iPad stays.
        static func of(_ style: Style, isDocked: Bool) -> Metrics {
            switch style {
            case .inline: inline
            case .compact: compact
            case .floating: isDocked ? phone : panel
            }
        }
    }

    let context: QuickAddContext
    var style: Style = .floating
    /// iPhone: the host is putting the card away; drop the keyboard so it goes down with the card.
    var isClosing = false
    /// iPhone: the host closes the card after a save, so the card leaves its contents as they are while it
    /// fades (clearing them re-laid the card out mid-fade). The Mac panel stays open and resets for the next task.
    var closesAfterSave = false
    /// iPhone: the host is asking "Discard?" above the card; the keyboard steps down and comes back when
    /// the question is dismissed.
    var isPaused = false
    var onClose: () -> Void
    var onSaved: () -> Void = {}
    /// Whether the draft has a title, whenever that changes (the host decides how closing behaves).
    var onDraftChange: (Bool) -> Void = { _ in }

    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    /// Says which card this is (`PopoutState.QuickAdd.id`), for the "don't lose it" store.
    @Environment(PopoutController.self) private var popouts: PopoutController?
    @Query(sort: \Project.sortOrder) private var projects: [Project]
    @Query(sort: \TaskLabel.name) private var labels: [TaskLabel]

    @State private var draft: QuickAddDraft
    @State private var openChip: Chip?
    #if DEBUG
    @State private var errorMessage = PopoutController.debugCardError
    #else
    @State private var errorMessage: String?
    #endif
    /// iPhone: the card has added its task and is on its way out; a second submit in that instant (Return
    /// delivered twice, a tap on the pill during the fade) must not add it again. The draft is left as it
    /// is while the card fades (`closesAfterSave`), so this flag is what makes the save idempotent.
    @State private var hasSavedForClose = false
    /// Between the card's answer and the word that the task is saved: what the card held stays stored until then.
    @State private var isSaving = false
    /// This card's id while it is on screen; its draft is stored under it (`QuickAddDraftStore`).
    @State private var cardID: UUID?
    /// Not `@FocusState`: the title is a native text view whose own bridge is the one thing that moves its
    /// keyboard (`TokenHighlightField.focus`).
    @State private var titleFocused = false
    /// Nor is the description's (`NotesField`).
    @State private var notesFocused = false
    @State private var notesFormatter = NotesFormatter()
    /// The description's buttons are in its box (`NotesBox.onTools`).
    @State private var toolsAreUp = false
    @FocusState private var locationFocused: Bool
    /// The sub-task line with the cursor (`SubtaskLineField` keeps its own focus; this asks for it).
    @State private var focusedLine: Int?
    /// The title's caret (UTF-16), as the text view tells it: the reminder list answers the "!" word there (brief 175).
    @State private var caret: Int?
    /// Where the caret goes after a pick from the list, once (`HighlightCaretRequest`).
    @State private var caretRequest: HighlightCaretRequest?
    /// The list's highlighted row (Mac: ↑ ↓ move it, Return picks it); the first when the list opens or narrows.
    @State private var listHighlight = 0
    /// The "!" word Esc closed the list on (its offset): it stays closed until the caret leaves that word.
    @State private var listClosedAt: Int?
    /// The microphone (brief 237): the pill's, while there is nothing to add.
    @State private var speech = SpeechListener()
    /// Lines pasted into the title that wait for "Add 7 tasks" or "Keep as one".
    @State private var pasted: PastedQuestion?
    /// Words on their way into the title at the caret ("Paste", "Keep as one"), once (`HighlightInsertion`).
    @State private var insertion: HighlightInsertion?
    /// The clipboard holds text: "Paste" is in the "+" menu.
    @State private var canPaste = false
    /// Paste was pressed and the system kept the clipboard to itself.
    @State private var pasteWasRefused = false

    enum Chip: Hashable { case date, priority, reminder, project, labels, hidden, deadline, repeating }

    init(context: QuickAddContext, style: Style = .floating, isClosing: Bool = false, closesAfterSave: Bool = false,
         isPaused: Bool = false, onClose: @escaping () -> Void, onSaved: @escaping () -> Void = {},
         onDraftChange: @escaping (Bool) -> Void = { _ in }) {
        self.isClosing = isClosing
        self.closesAfterSave = closesAfterSave
        self.isPaused = isPaused
        self.context = context
        self.style = style
        self.onClose = onClose
        self.onSaved = onSaved
        self.onDraftChange = onDraftChange
        // Empty: a fresh card never gets a stored draft. Only the card that was open when the app was
        // killed (same card id) reads its own back, on appear.
        _draft = State(initialValue: QuickAddDraft(context: context))
    }

    /// Your Groups, then Shared Tasks (brief 64), so `#"Shared Tasks"` reads as one Group; `#Shared` names it too
    /// (`SharedTasksGroup.resolve`), unless a Group of yours has that name.
    private var parser: QuickAddParser {
        QuickAddParser(knownProjects: projects.map(\.name) + [SharedTasksGroup.name], knownLabels: labels.map(\.name),
                       weekStart: Preferences.weekStartWeekday())
    }

    /// Where the typed or picked Group files the task: one of yours, Shared Tasks, or none (the Inbox).
    private func group(_ name: String?) -> GroupRef<String>? {
        SharedTasksGroup.resolve(name, groups: projects.map(\.name))
    }

    var body: some View {
        #if DEBUG || RESPONSE_PROBE
        let _ = ResponseTaps.draws(.open)
        let _ = draft.text.isEmpty || hasSavedForClose || isClosing ? ResponseTaps.draws(.card) : ()
        #endif
        // The text is read once per keystroke: the highlights, the chips and the add button all come from
        // this one parse (they used to make four, each repeated for every switched-off token).
        let parser = parser
        let parsed = draft.parsed(parser)
        let result = draft.result(parser, parsed: parsed)
        let chips = draft.chips(parser, parsed: parsed, result: result)
        let word = bangWord
        let metrics = Metrics.of(style, isDocked: closesAfterSave)
        VStack(alignment: .leading, spacing: metrics.gap) {
            TokenHighlightField(placeholder: speech.placeholder ?? "Task Name", text: $draft.text, tokens: parsed.tokens,
                                priority: parsed.priority, focus: $titleFocused, bordered: false,
                                onDisable: { token in
                                    // The keep-as-text tip has been used: it goes for good (brief 162).
                                    HITTip(.keepAsText).invalidate(reason: .actionPerformed)
                                    withAnimation(HITMotion.quick(reduceMotion: reduceMotion)) { draft.disable(token) }
                                },
                                onEnable: { token in
                                    withAnimation(HITMotion.quick(reduceMotion: reduceMotion)) { draft.switchBackOn(token) }
                                },
                                onCaretChange: { caret = $0 }, caretRequest: caretRequest,
                                onLines: ask, insertion: insertion,
                                onSubmit: submit)
                .accessibilityIdentifier("quickAddTitle")
                // The reminder list on "!" (brief 175), drawn outside the card by whoever presents it.
                .reminderList(reminderList(word, chips: chips, parser: parser))
                // First-run tips (brief 52): the syntax, then, once something lights up, how to undo a highlight.
                .quickAddTips(hasHighlight: parsed.tokens.contains { !$0.isSuperseded })
            if draft.shows(.description) {
                NotesBox(text: $draft.notes, focus: $notesFocused, formatter: notesFormatter, place: .box, maxLines: 5,
                         isGoing: isClosing, identifier: "quickAddDescription", onTools: { toolsAreUp = $0 },
                         onExit: pasted == nil ? onClose : forgetPasted, onSubmit: save)
                    .transition(.opacity)
            }
            if draft.shows(.subtasks) {
                subtaskLines
                    .transition(.opacity)
            }
            if draft.shows(.location) {
                HITField("Location", text: $draft.locationName, systemImage: "mappin.and.ellipse", clearable: true)
                    .focused($locationFocused)
                    // Only the pill adds on the iPhone (brief 36): Return goes back to the title.
                    #if os(macOS)
                    .onSubmit(save)
                    #else
                    .onSubmit { titleFocused = true }
                    #endif
                    .transition(.opacity)
                    .accessibilityIdentifier("quickAddLocation")
            }
            if let errorMessage {
                Text(errorMessage).font(HITType.caption).foregroundStyle(HITColor.danger)
            }
            if let notice { QuickAddNoticeLine(notice: notice) }
            if let pasted {
                PastedTasksQuestion(question: pasted, onAdd: addSeveral, onKeep: keepAsOne, onForget: forgetPasted)
            } else {
                foot(chips, parser: parser, metrics: metrics, canAdd: !result.title.isEmpty)
            }
        }
        .padding(EdgeInsets(top: metrics.top, leading: metrics.sides, bottom: metrics.bottom, trailing: metrics.sides))
        // The chips' picker cards (inside the window on the Mac).
        .pickerOverlay()
        .animation(HITMotion.standard(reduceMotion: reduceMotion), value: draft.extras)
        .onAppear {
            // The card's own draft, if it had one when the app was last alive (or this view was rebuilt).
            cardID = popouts?.state.quickAdd?.id
            if let cardID, let popouts, let stored = restoredDraft(cardID, from: popouts.draftDefaults) {
                draft = stored
            }
            titleFocused = true
            onDraftChange(hasContent)
            tellNextTask()
        }
        #if os(macOS)
        .task(claimTitleFocus)
        #endif
        .onChange(of: isClosing) { _, closing in
            if closing { titleFocused = false; notesFocused = false; locationFocused = false; endLineEditing() }
        }
        .onChange(of: isPaused) { _, paused in
            if paused {
                titleFocused = false; notesFocused = false; locationFocused = false; endLineEditing()
            } else if !isClosing {
                titleFocused = true
            }
        }
        .onChange(of: hasContent) { _, has in onDraftChange(has) }
        .onChange(of: draft) { _, _ in
            storeDraft()
            tellNextTask()
        }
        .stopsListening(speech, title: draft.text, hasTitleFocus: titleFocused, isElsewhere: isElsewhere, isGoing: isClosing)
        .watchesClipboard($canPaste)
        .onChange(of: pasted) { _, _ in tellNextTask() }
        // Typed on: the lines were pasted into another title than this one.
        .onChange(of: draft.text) { _, _ in
            pasted = nil
            pasteWasRefused = false
        }
        // A list that opens or narrows starts on its first row; a list Esc closed stays closed while the caret is in
        // that word.
        .onChange(of: word?.query) { _, _ in listHighlight = 0 }
        .onChange(of: word?.range.location) { _, location in if location != listClosedAt { listClosedAt = nil } }
        .onChange(of: titleFocused) { _, focused in if focused { focusedLine = nil } }
        .onChange(of: openChip) { _, chip in
            tellNextTask()
            // iPhone: the keyboard steps aside while a chip's popover needs the room, then comes back. For the date menu it goes as the menu
            // comes, which takes its place (`PickerSheet`).
            #if os(iOS)
            if let chip {
                if chip == .date || chip == .deadline, PickerKind.date.isSheet(in: sizeClass) { return }
                titleFocused = false; notesFocused = false; locationFocused = false; endLineEditing()
            } else {
                titleFocused = true
            }
            #endif
        }
        #if os(macOS)
        .onExitCommand(perform: pasted == nil ? onClose : forgetPasted)
        #endif
    }

    #if os(macOS)
    /// The Mac: the title has the keyboard the moment the card shows, with no click in it (George, 0.5.0),
    /// whether the toolbar "+", ⌘N or a board day's "Add task" opened it. The focus asked for in `onAppear`
    /// is dropped when the card appears in the same pass as the view that holds it (a window opening with a
    /// card up, a board column coming back into view) and can be lost to the click that opened it, so the
    /// card asks again over the next half second until the title has it, unless something else in the card
    /// was picked meanwhile.
    ///
    /// The task holds only the focus and state bindings, never the card itself: a card holding its own
    /// queries past its model container (a render that never disappears, in tests) trapped in a later save.
    private var claimTitleFocus: @Sendable () async -> Void {
        let title = $titleFocused, notes = $notesFocused, location = $locationFocused
        let chip = $openChip, line = $focusedLine
        return { @MainActor in
            for delay in [0, 30, 80, 150, 250] {
                guard (try? await Task.sleep(for: .milliseconds(delay))) != nil else { return }
                guard chip.wrappedValue == nil, !notes.wrappedValue, !location.wrappedValue, line.wrappedValue == nil else { return }
                if !title.wrappedValue { title.wrappedValue = true }
            }
        }
    }
    #endif

    // MARK: The reminder list on "!" (brief 175)

    /// The "!" word the caret is in, while the title has the keyboard.
    private var bangWord: ReminderSuggestions.BangWord? {
        guard titleFocused, let caret else { return nil }
        return ReminderSuggestions.bangWord(in: draft.text, cursor: caret)
    }

    /// The list for `word`: the rows for a task with a time or without (`chips`, as the card shows them: a time typed or
    /// picked), narrowed by what follows the "!". Nil while a chip's card is open, the card asks Discard or is going, or
    /// nothing matches.
    private func reminderList(_ word: ReminderSuggestions.BangWord?, chips: QuickAddChips,
                              parser: QuickAddParser) -> ReminderListRequest? {
        guard let word, openChip == nil, !isPaused, !isClosing, !hasSavedForClose, listClosedAt != word.range.location
        else { return nil }
        let all = ReminderSuggestions.rows(hasTime: chips.hasDueTime, dueDate: chips.dueDate, now: parser.dateParser.now,
                                           calendar: parser.dateParser.calendar)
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
                // Return picks: it never adds the task while the list is open, save where the one row is the reminder
                // the caret is in, whole as typed (brief 180: Return adds the task as typed). It acts on the list as the text and
                // caret are now, not the one a keystroke still queued before it was drawn from (the second review of
                // brief 175); none now, and Return is the title's.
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

    /// The "!" word and its rows for the text and caret as they are now (Return on the Mac, `reminderList`).
    private func currentReminderList() -> (word: ReminderSuggestions.BangWord, rows: [ReminderSuggestion])? {
        guard let word = bangWord else { return nil }
        let p = parser
        let chips = draft.chips(p)
        let all = ReminderSuggestions.rows(hasTime: chips.hasDueTime, dueDate: chips.dueDate, now: p.dateParser.now,
                                           calendar: p.dateParser.calendar)
        return (word, ReminderSuggestions.narrowed(all, for: word))
    }

    /// A row picked: its words take the typed "!…"'s place with a space after them, lit at once; the keyboard stays and
    /// the caret sits after the space.
    private func pickReminder(_ row: ReminderSuggestion, word: ReminderSuggestions.BangWord) {
        // Later as it is now: a list left open a while offered an older one (the second review of brief 175).
        let p = parser
        let row = ReminderSuggestions.current(row, dueDate: draft.chips(p).dueDate, now: p.dateParser.now,
                                              calendar: p.dateParser.calendar)
        let cursor = draft.pick(row, for: word)
        caretRequest = HighlightCaretRequest(offset: cursor, serial: (caretRequest?.serial ?? 0) + 1)
        caret = cursor
        listHighlight = 0
        AccessibilityNotification.Announcement("Reminder: \(row.label)").post()
    }

    // MARK: The option bar

    private func chipBinding(_ chip: Chip) -> Binding<Bool> {
        Binding(get: { openChip == chip }, set: { if !$0, openChip == chip { openChip = nil } })
    }

    /// Closes the open popover and puts the cursor back in the title.
    private func done() {
        openChip = nil
        titleFocused = true
    }

    /// The chips under the title in one row that scrolls sideways (George, 2026-11-18: "a horizontally scrolling bar,
    /// not one that wraps"), so the card is as tall with every chip as with none. The row sits inside the card's padding,
    /// its first chip in line with the title and its last, scrolled to the end, ending at the padding (brief 114: a row
    /// running to the card's border cut its last chip through its words). Where chips go on past an edge, that edge
    /// fades over `QuickAddChipRow.fade`, so a chip leaves softly instead of ending in a cut; a chip that changes or
    /// appears scrolls itself into view.
    private func optionBar(_ chips: QuickAddChips, parser: QuickAddParser) -> some View {
        QuickAddChipRow(signature: chipSignature(chips), rather: hidingChip(chips)) {
            optionChips(chips, parser: parser)
        }
        // 30 pt chips in one line: past the first accessibility size their words outgrow them (round 34, brief 173).
        .dynamicTypeSize(...HITType.controlSizeCap)
        // A container of its own: an identifier on the row passes down to its chips and replaces theirs.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("quickAddOptionBar")
    }

    /// What each chip shows, by chip, so the row can tell which one changed or appeared and bring it into view.
    private func chipSignature(_ chips: QuickAddChips) -> [Chip: String] {
        var signature: [Chip: String] = [
            .date: "\(chips.dueDate?.timeIntervalSinceReferenceDate ?? -1)|\(chips.recurrence?.rowText ?? "")",
            .priority: chips.priority.shortName,
            .reminder: "\(chips.hasDueTime)|\(chips.reminderOffsetMinutes ?? -1)|\(chips.reminderDate?.timeIntervalSinceReferenceDate ?? -1)",
            .project: chips.projectName ?? "",
        ]
        let labels = LabelChips(chips.labelNames)
        if !labels.first.isEmpty || draft.shows(.labels) { signature[.labels] = labels.first.joined(separator: " ") + (labels.firstHides ? "|hidden" : "") }
        if !labels.second.isEmpty { signature[.hidden] = labels.second.joined(separator: " ") }
        if chips.deadline != nil || draft.shows(.deadline) {
            signature[.deadline] = "\(chips.deadline?.timeIntervalSinceReferenceDate ?? -1)"
        }
        if chips.recurrence != nil || draft.shows(.repeating) { signature[.repeating] = chips.recurrence?.rowText ?? "" }
        return signature
    }

    /// The chip that says "Hidden from Claude": of several that come at once, dictated or pasted, the one to be seen whole.
    private func hidingChip(_ chips: QuickAddChips) -> Chip? {
        let labels = LabelChips(chips.labelNames)
        return labels.firstHides ? .labels : labels.second.isEmpty ? nil : .hidden
    }

    @ViewBuilder
    private func optionChips(_ chips: QuickAddChips, parser: QuickAddParser) -> some View {
        plusMenu
        dateChip(chips, parser: parser).id(Chip.date)
        priorityChip(chips, parser: parser).id(Chip.priority)
        reminderChip(chips, parser: parser).id(Chip.reminder)
        groupChip(chips, parser: parser).id(Chip.project)
        let hiding = LabelChips(chips.labelNames).second
        if !chips.labelNames.isEmpty || draft.shows(.labels) { labelsChip(chips, parser: parser).id(Chip.labels) }
        if !hiding.isEmpty { LabelsChip(names: hiding, hides: true) { openChip = .labels }.id(Chip.hidden) }
        if chips.deadline != nil || draft.shows(.deadline) { deadlineChip(chips).id(Chip.deadline) }
        if chips.recurrence != nil || draft.shows(.repeating) { repeatChip(chips, parser: parser).id(Chip.repeating) }
    }

    /// "+": the options that have no chip until you ask for them.
    private var plusMenu: some View {
        Menu {
            if canPaste { Button("Paste", systemImage: "doc.on.clipboard", action: paste) }
            Button("Description", systemImage: "text.alignleft") { reveal(.description) }
            Button("Labels", systemImage: "tag") { reveal(.labels) }
            Button("Location", systemImage: "mappin.and.ellipse") { reveal(.location) }
            Button("Deadline", systemImage: "scope") { reveal(.deadline) }
            Button("Repeat", systemImage: "repeat") { reveal(.repeating) }
            Button("Sub-tasks", systemImage: "checklist") { reveal(.subtasks) }
        } label: {
            HITChipLabel("", systemImage: "plus", tint: Theme.accent, size: .compact)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("More options")
        .accessibilityIdentifier("quickAddPlus")
        .help("Description, labels, location, deadline, repeat, subtasks")
    }

    /// Shows the picked option's control: a field gets the cursor, a chip opens its popover once the
    /// menu has gone (presenting while the menu is still dismissing would be dropped).
    private func reveal(_ extra: QuickAddDraft.Extra) {
        withAnimation(HITMotion.standard(reduceMotion: reduceMotion)) { draft.reveal(extra) }
        if extra == .description { notesFormatter.expect() }
        let chip: Chip? = switch extra {
        case .labels: .labels
        case .deadline: .deadline
        case .repeating: .repeating
        case .description, .location, .subtasks: nil
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            if let chip {
                openChip = chip
            } else if extra == .description {
                notesFocused = true
            } else if extra == .subtasks {
                // Let SwiftUI finish resigning the title's field first: asking for the line's cursor in
                // the same turn lost it to that resignation (seen in the iPhone 17 simulator, 0.4.1).
                titleFocused = false
                try? await Task.sleep(for: .milliseconds(80))
                focusedLine = draft.subtaskLines.indices.last
            } else {
                locationFocused = true
            }
        }
    }

    private func dateChip(_ chips: QuickAddChips, parser: QuickAddParser) -> some View {
        let now = parser.dateParser.now
        return HITChip(chips.dueDate.map { DueFormatter.text(for: $0, hasTime: false, now: now) } ?? "Date",
                       systemImage: chips.recurrence == nil ? "calendar" : "repeat",
                       tint: chips.dueDate == nil ? Theme.secondaryText : PopoutTint.date(chips.dueDate, now: now),
                       isSelected: chips.dueDate != nil, size: .compact,
                       speech: ChipSpeech.date(chips.dueDate.map { DueFormatter.text(for: $0, hasTime: false, now: now) }
                                               .map { chips.recurrence == nil ? $0 : "\($0), repeats" }),
                       // The board's card shows its day with a × (no date: the task goes undated).
                       onDismiss: style == .compact && chips.dueDate != nil ? { draft.setDate(nil, parser) } : nil,
                       action: { openChip = .date })
            // On the chip itself, inside its anchor: outside, the popover's anchor took the name too and stood
            // first as an element that cannot be tapped (brief 114).
            .accessibilityIdentifier("quickAddDateChip")
            .pickerAnchor(.date, isPresented: chipBinding(.date)) {
                DatePickerCard(selected: chips.dueDate, now: now, onPick: { day in
                    draft.setDate(day, parser)
                    done()
                }, time: chips.hasDueTime ? chips.dueDate.map { PickerTime($0) } : nil, onTime: { time in
                    if let time {
                        draft.setTime(hour: time.hour, minute: time.minute, parser)
                    } else {
                        draft.clearTime(parser)
                        draft.setReminderOffset(nil, parser)
                    }
                    done()
                }, recurrence: chips.recurrence, onRepeat: { rule in
                    draft.setRecurrence(rule, parser, keepingDay: chips.dueDate)
                    done()
                }, onRepeatKept: { done() })
            }
    }

    private func priorityChip(_ chips: QuickAddChips, parser: QuickAddParser) -> some View {
        HITChip(chips.priority == .p4 ? "Priority" : chips.priority.shortName, systemImage: chips.priority.symbol,
                tint: chips.priority == .p4 ? Theme.secondaryText : chips.priority.color,
                isSelected: chips.priority != .p4, size: .compact, speech: ChipSpeech.priority(chips.priority),
                action: { openChip = .priority })
            .accessibilityIdentifier("quickAddPriorityChip")
            .pickerAnchor(.priority, isPresented: chipBinding(.priority)) {
                PriorityChipPopover(selection: chips.priority) { p in
                    draft.setPriority(p, parser)
                    done()
                }
            }
    }

    /// The task's time and its reminders: "5:00 PM · 15 min before", "In 15 min · 3:47 PM" (brief 48: "!15m",
    /// a reminder of its own, dated or not).
    private func reminderChip(_ chips: QuickAddChips, parser: QuickAddParser) -> some View {
        let set = chips.hasDueTime || chips.reminderDate != nil
        let title = ReminderChipText.title(time: chips.hasDueTime ? chips.dueDate : nil, offsetMinutes: chips.reminderOffsetMinutes,
                                           reminderDate: chips.reminderDate, fromNow: chips.reminderFromNow,
                                           now: parser.dateParser.now)
        return HITChip(title, systemImage: ReminderChipText.symbol(offsetMinutes: chips.reminderOffsetMinutes,
                                                                   reminderDate: chips.reminderDate),
                       tint: set ? Theme.accent : Theme.secondaryText,
                       isSelected: set, size: .compact, action: { openChip = .reminder })
            .accessibilityLabel("Reminder: \(title == "Reminder" ? "none" : title)")
            .accessibilityIdentifier("quickAddReminderChip")
            .pickerAnchor(.reminder, isPresented: chipBinding(.reminder)) {
                ReminderPickerCard(day: chips.dueDate, time: chips.hasDueTime ? chips.dueDate.map { PickerTime($0) } : nil,
                                   offsetMinutes: chips.reminderOffsetMinutes,
                                   defaultOffsetMinutes: NotificationScheduler.Settings().defaultOffsetMinutes, now: parser.dateParser.now,
                                   onTime: { time in
                                       if let time {
                                           draft.setTime(hour: time.hour, minute: time.minute, parser)
                                           done()
                                       } else {
                                           draft.clearTime(parser)
                                           draft.setReminderOffset(nil, parser)
                                       }
                                   }, onClear: {
                                       draft.clearTime(parser)
                                       draft.setReminderOffset(nil, parser)
                                       draft.setReminderMoment(nil, parser)
                                       done()
                                   }, onOffset: { minutes in
                                       draft.setReminderOffset(minutes, parser)
                                   }, reminderDate: chips.reminderDate, fromNow: chips.reminderFromNow,
                                   onMoment: { pick in
                                       draft.setReminderMoment(pick, parser)
                                       if pick != nil { done() }
                                   })
            }
            // "Reminder: none" rather than "Reminder: Reminder" while the chip shows only its name (brief 94).
    }

    private func groupChip(_ chips: QuickAddChips, parser: QuickAddParser) -> some View {
        // Shared Tasks by its own name and dot when `#Shared` names it (brief 64).
        let isShared = group(chips.projectName) == .sharedTasks
        let name = isShared ? SharedTasksGroup.name : chips.projectName
        // A Group's dot, never "#" (brief 64).
        return HITChip(name ?? "Inbox", systemImage: name == nil ? "tray" : GroupDot.symbol,
                       tint: isShared ? Color(hex: SharedTasksGroup.colorHex) : projectTint(chips.projectName),
                       isSelected: name != nil, size: .compact, action: { openChip = .project })
            .accessibilityLabel("Group: \(name ?? "Inbox")")
            .accessibilityIdentifier("quickAddGroupChip")
            .pickerAnchor(.group, isPresented: chipBinding(.project)) {
                ProjectChipPopover(projects: projects, selectedName: name, onPickShared: {
                    draft.setProject(SharedTasksGroup.name, parser)
                    done()
                }) { project in
                    draft.setProject(project?.name, parser)
                    done()
                }
            }
    }

    private func labelsChip(_ chips: QuickAddChips, parser: QuickAddParser) -> some View {
        let shown = LabelChips(chips.labelNames)
        return LabelsChip(names: shown.first, hides: shown.firstHides) { openChip = .labels }
            .pickerAnchor(.labels, isPresented: chipBinding(.labels)) {
                LabelsChipPopover(labels: labels, selected: chips.labelNames) { name in
                    draft.toggleLabel(name, parser)
                }
            }
    }

    private func deadlineChip(_ chips: QuickAddChips) -> some View {
        let now = Date()
        return HITChip(chips.deadline.map { "Deadline · " + DueFormatter.text(for: $0, hasTime: false, now: now) } ?? "Deadline",
                       systemImage: "scope",
                       tint: chips.deadline == nil ? Theme.secondaryText : PopoutTint.date(chips.deadline, now: now),
                       isSelected: chips.deadline != nil, size: .compact,
                       speech: ChipSpeech.deadline(chips.deadline.map { DueFormatter.text(for: $0, hasTime: false, now: now) }),
                       onDismiss: chips.deadline == nil ? nil : { draft.setDeadline(nil) },
                       action: { openChip = .deadline })
            .accessibilityIdentifier("quickAddDeadlineChip")
            .pickerAnchor(.deadline, isPresented: chipBinding(.deadline)) {
                DatePickerCard(selected: chips.deadline, now: now, title: "Deadline", clearTitle: "No deadline") { day in
                    draft.setDeadline(day)
                    done()
                }
            }
    }

    /// The Repeat menu, worded for the card's day (today when it has none); picking keeps the day the card shows.
    private func repeatChip(_ chips: QuickAddChips, parser: QuickAddParser) -> some View {
        HITChip(chips.recurrence?.rowText ?? "Repeat", systemImage: "repeat",
                tint: chips.recurrence == nil ? Theme.secondaryText : PopoutTint.today,
                isSelected: chips.recurrence != nil, size: .compact, speech: ChipSpeech.repeats(chips.recurrence?.rowText),
                onDismiss: chips.recurrence == nil ? nil : { draft.setRecurrence(nil, parser) },
                action: { openChip = .repeating })
            .accessibilityIdentifier("quickAddRepeatChip")
            .pickerAnchor(.repeating, isPresented: chipBinding(.repeating)) {
                RepeatChipCard(rule: chips.recurrence, day: chips.dueDate ?? parser.dateParser.now, onPick: { rule in
                    draft.setRecurrence(rule, parser, keepingDay: chips.dueDate)
                    if rule == nil { draft.extras.remove(.repeating) }
                    done()
                }, onKeep: { done() })
            }
    }

    private func projectTint(_ name: String?) -> Color {
        guard let name else { return Theme.accent }
        return projects.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }.map { Color(itemHex: $0.colorHex) } ?? PopoutTint.project
    }

    // MARK: The foot: the chips, the × and the pill

    /// One line or two (`Metrics.isOneLine`). On the iPhone one while the description is written in: what its buttons take, the foot gives
    /// (`QuickAddFoot`).
    private func foot(_ chips: QuickAddChips, parser: QuickAddParser, metrics: Metrics, canAdd: Bool) -> some View {
        let makesRoom = closesAfterSave && toolsAreUp && draft.shows(.description)
        return QuickAddFoot(together: metrics.isOneLine || makesRoom ? 1 : 0, gap: metrics.gap) {
            optionBar(chips, parser: parser)
            HStack(spacing: HITSpacing.s) {
                closeButton
                addButton(canAdd: canAdd)
            }
        }
        // As the box's own (`NotesBox`): the two must be the same at every frame.
        .animation(makesRoom ? HITMotion.enter(reduceMotion: reduceMotion) : HITMotion.exit(reduceMotion: reduceMotion), value: makesRoom)
    }

    private var closeButton: some View {
        Button(action: onClose) { Image(systemName: "xmark") }
            .buttonStyle(HITButtonStyle(.ghost, size: .small, shape: .circle))
            // Its glyph grew past its circle and against the Add pill at the largest size (brief 173).
            .dynamicTypeSize(...HITType.controlSizeCap)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Close")
            .help("Close (Esc)")
    }

    /// `canAdd`: the text makes a title (the body's one parse says so). Filled with the accent from the first character (George, build
    /// 11); hollow until then, and the microphone (brief 237). A pill, so it never reads as a second "+": the same as the editor's Confirm
    /// (`ConfirmPill`, brief 36).
    private func addButton(canAdd: Bool) -> some View {
        QuickAddPill(canAdd: canAdd, hasAdded: hasSavedForClose, speech: speech, add: submit, speak: speak)
    }

    /// The pill, and Return on the Mac: the pasted lines if they wait for an answer, else the task, with the last words of one being spoken.
    private func submit() {
        if pasted == nil { speech.whenDone(save) } else { addSeveral() }
    }

    // MARK: Speaking and pasting (brief 237)

    private func speak() {
        errorMessage = nil
        pasteWasRefused = false
        // Before it listens: the keyboard's coming must not count as its going.
        titleFocused = true
        speech.start(in: $draft.text, parser: parser)
    }

    /// Pasted lines that wait for an answer are as much in the card as words in its title: closing it asks first.
    private var hasContent: Bool { draft.hasContent || pasted != nil }

    /// Something else in the card has the person: the microphone goes off.
    private var isElsewhere: Bool { openChip != nil || isPaused || pasted != nil }

    private var notice: QuickAddNotice? {
        if pasteWasRefused { return .pasteRefused }
        // Its place is the title's placeholder, unless a chip has written something there.
        if speech.state == .preparing, !draft.isEmpty { return QuickAddNotice(words: SpeechListener.gettingReady) }
        return speech.trouble?.notice
    }

    /// "Paste": the clipboard at the caret, by the road of ⌘V and the keyboard's Paste, so several lines ask the same question.
    private func paste() {
        speech.stop()
        Task {
            guard let text = await QuickAddClipboard.text() else {
                pasteWasRefused = true
                return
            }
            insert(text)
        }
    }

    private func insert(_ text: String, asksAboutLines: Bool = true) {
        insertion = HighlightInsertion(text: text, serial: (insertion?.serial ?? 0) + 1, asksAboutLines: asksAboutLines)
        titleFocused = true
    }

    /// Several lines on their way into the title. False: they are one task's (`PastedTasks`), and go in on one line.
    private func ask(_ lines: String, at range: NSRange) -> Bool {
        guard let question = PastedQuestion(lines, into: draft, at: range, parser: parser) else { return false }
        errorMessage = nil
        speech.cancel() // its last words would change the title, and the question would go with it
        speech.forgetTrouble()
        withAnimation(HITMotion.standard(reduceMotion: reduceMotion)) { pasted = question }
        AccessibilityNotification.Announcement("\(question.add), or keep as one?").post()
        return true
    }

    private func forgetPasted() {
        withAnimation(HITMotion.standard(reduceMotion: reduceMotion)) { pasted = nil }
        titleFocused = true
    }

    private func keepAsOne() {
        guard let pasted else { return }
        forgetPasted()
        insert(pasted.text, asksAboutLines: false)
    }

    /// A task for each line, as `save` adds one.
    private func addSeveral() {
        guard let question = pasted, !hasSavedForClose, !isSaving else { return }
        TapHaptic.play()
        add(question.drafts) { pasted = nil } said: { new, place in
            popouts?.showAdded(.several(new), to: place, after: closesAfterSave ? .seconds(PopoutHost.retractDuration + 0.1) : .zero)
            AccessibilityNotification.Announcement(PopoutController.addedMessage(.several(new), to: place)).post()
        } notAdded: {
            pasted = question
        }
    }

    // MARK: Subtask lines (brief 32)

    /// "+" → Subtasks: a line per sub-task under the description. Return adds the next line (on an empty
    /// line it finishes the list and goes back to the title); Backspace on an empty line removes it.
    private var subtaskLines: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(draft.subtaskLines.indices, id: \.self) { index in
                HStack(spacing: HITSpacing.s) {
                    Image(systemName: "circle")
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(Theme.secondaryText.opacity(0.7))
                        .frame(width: 18)
                    SubtaskLineField(placeholder: "Sub-task", text: lineBinding(index), isFocused: focusedLine == index,
                                     onFocus: { focusedLine = index },
                                     onBlur: { if focusedLine == index { focusedLine = nil } },
                                     onReturn: { lineReturn(index) },
                                     onDeleteEmpty: { lineDelete(index) })
                        .accessibilityLabel("Sub-task \(index + 1)")
                }
            }
        }
        .accessibilityIdentifier("quickAddSubtasks")
    }

    private func lineBinding(_ index: Int) -> Binding<String> {
        Binding(get: { draft.subtaskLines.indices.contains(index) ? draft.subtaskLines[index] : "" },
                set: { if draft.subtaskLines.indices.contains(index) { draft.subtaskLines[index] = $0 } })
    }

    private func lineReturn(_ index: Int) {
        guard draft.subtaskLines.indices.contains(index) else { return }
        if draft.subtaskLines[index].trimmingCharacters(in: .whitespaces).isEmpty {
            withAnimation(HITMotion.standard(reduceMotion: reduceMotion)) { _ = draft.removeSubtaskLine(at: index) }
            backToTitle()
        } else {
            focusedLine = draft.insertSubtaskLine(after: index)
        }
    }

    private func lineDelete(_ index: Int) {
        let next = withAnimation(HITMotion.standard(reduceMotion: reduceMotion)) { draft.removeSubtaskLine(at: index) }
        if let next { focusedLine = next } else { backToTitle() }
    }

    private func backToTitle() {
        focusedLine = nil
        titleFocused = true
    }

    /// Takes the cursor out of a sub-task line (they are UIKit / AppKit fields, outside `FocusState`).
    private func endLineEditing() {
        guard focusedLine != nil else { return }
        focusedLine = nil
        #if os(iOS)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #else
        NSApp.keyWindow?.makeFirstResponder(nil)
        #endif
    }

    // MARK: Saving

    /// Whether a task is begun in this card: the last one's toast goes once it is (`PopoutController.nextTask`). Told at every
    /// change of the draft, not of the answer: letters typed on the heels of Return leave the answer as it was before it.
    private func tellNextTask() {
        guard !hasSavedForClose else { return }
        popouts?.nextTask(isBegun: draft.hasContent || openChip != nil || pasted != nil)
    }

    /// Keeps what is in the card, under its id, so a kill in the background loses nothing. Not once the
    /// iPhone card has added its task and is fading (the controller clears it as the card goes).
    private func storeDraft() {
        guard let cardID, let popouts, !hasSavedForClose, !isSaving else { return }
        QuickAddDraftStore.save(draft, card: cardID, to: popouts.draftDefaults)
    }

    /// The card's stored draft, put back with its Group looked up again (`QuickAddDraftStore.restoredDraft`); a card
    /// that belonged to the Shared Tasks Group keeps it (brief 64).
    private func restoredDraft(_ cardID: UUID, from defaults: UserDefaults) -> QuickAddDraft? {
        if let stored = QuickAddDraftStore.draft(for: cardID, from: defaults), stored.context == .sharedTasks { return stored }
        return QuickAddDraftStore.restoredDraft(for: cardID, from: defaults, projects: projects)
    }

    private func save() {
        let result = draft.result(parser)
        guard !result.title.isEmpty, !hasSavedForClose, !isSaving else { return }
        let card = draft
        add([card]) { draft.reset() } said: { new, place in
            guard let added = new.shared.first.map(PopoutController.AddedToast.Added.shared) ?? new.tasks.first.map(PopoutController.AddedToast.Added.task) else { return }
            // A task added from the card: the syntax tip has done its work (brief 162).
            HITTip(.quickAddSyntax).invalidate(reason: .actionPerformed)
            // "Added to Inbox · Open" (brief 219), on the iPhone once the card and the keyboard have gone.
            popouts?.showAdded(added, to: place, after: closesAfterSave ? .seconds(PopoutHost.retractDuration + 0.1) : .zero)
            AccessibilityNotification.Announcement("Added \(result.title)").post()
        } notAdded: {
            draft = card
        }
    }

    /// Adds what the card holds, the card's answer first (round 46, `TapAnswer`): the iPhone's pill shows its check, every other card is
    /// `emptied` for the next task. Saved in the same breath; should that fail, the card has back what it held, and says why. What is stored
    /// of it in case the app ends stays until the task is saved.
    private func add(_ drafts: [QuickAddDraft], emptied: () -> Void, said: @escaping (SeveralTasks, String?) -> Void, notAdded: () -> Void) {
        TapAnswer.give(.added) {
            isSaving = true
            if closesAfterSave { hasSavedForClose = true } else { emptied() }
        } then: {
            defer { isSaving = false }
            do {
                // The new row slides into the list, and the rows it moves go with it (until 1.0.2 all of them jumped, in one frame). With its
                // description and sub-tasks in one save, or none of it: what is added is never half of what the card holds, nor added twice.
                let (new, place) = try withAnimation(HITMotion.enter(reduceMotion: reduceMotion)) {
                    try SeveralTasks.add(drafts, parser: parser, groups: projects.map(\.name), in: modelContext)
                }
                CompletionFeedback.shared.taskAdded() // round 44: once, however many lines or sub-tasks this saved
                errorMessage = nil
                if let cardID, let popouts { QuickAddDraftStore.clear(card: cardID, from: popouts.draftDefaults) }
                if !closesAfterSave {
                    draft.reset()
                    focusedLine = nil
                    titleFocused = true
                }
                // The row comes first; that the card goes, the toast and the reminders are a turn of their own.
                TapAnswer.afterward {
                    onSaved()
                    said(new, place)
                    tellNextTask() // the next one may be begun by now
                    Task { await NotificationScheduler.reschedule(context: modelContext) }
                }
            } catch {
                hasSavedForClose = false
                if !closesAfterSave { notAdded() }
                errorMessage = error.localizedDescription
            }
        }
    }
}

/// Quick add's chips in one line that scrolls sideways, with no indicator (George, 2026-11-18), inside the card's
/// padding: the first chip starts in line with the title and the last, scrolled to the end, ends where the title
/// does, so no chip is ever cut by the card's border (brief 114). While there is more to one side, that side fades
/// over `fade`, so a chip that goes on past it leaves softly. When a chip's words change or a chip appears
/// (`signature`), the row scrolls it into view.
struct QuickAddChipRow<Chips: View, ID: Hashable>: View {
    /// How far an edge with more beyond it fades.
    static var fade: CGFloat { 16 }
    /// A compact chip with its 1 pt border whole above and below.
    static var minimumHeight: CGFloat { HITChip.Size.compact.height + 2 }

    let signature: [ID: String]
    /// The one to show, if it is among several that changed at once.
    var rather: ID?
    @ViewBuilder var chips: () -> Chips

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Whether there is more to the leading side and to the trailing side.
    @State private var more = Edges(leading: false, trailing: false)

    struct Edges: Equatable {
        var leading: Bool
        var trailing: Bool
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) { chips() }
                    // A point above and below, so a chip's border is never shaved by the row's clip.
                    .padding(.vertical, 1)
            }
            // The row's height is its chips' own, whatever is in it: the card never grows a line.
            .fixedSize(horizontal: false, vertical: true)
            // And never less than a chip and its borders, given first in the card's column: brief 169's pictures and
            // the supervisor's (the default size with a two-line title, XXXL, AX1) caught the row about 24 pt tall,
            // its chips cut along their lower edge, which the scroll view's own ideal height did not stop. Not seen
            // in round 34's own walks, so held here rather than trusted (brief 173). The chips' words stop at
            // `HITType.controlSizeCap` (`optionBar`), where they still fit a chip.
            .frame(minHeight: Self.minimumHeight)
            .layoutPriority(1)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .onScrollGeometryChange(for: Edges.self) { geometry in
                let x = geometry.contentOffset.x + geometry.contentInsets.leading
                let hidden = geometry.contentSize.width - geometry.containerSize.width
                return Edges(leading: x > 0.5, trailing: x < hidden - 0.5)
            } action: { _, edges in
                withAnimation(.easeOut(duration: reduceMotion ? 0 : 0.15)) { more = edges }
            }
            .mask { mask }
            .onChange(of: signature) { old, new in
                // The chip that is new or whose words changed, as a typed token lights its own chip; of several, `rather`.
                let all = new.keys.filter { old[$0] != new[$0] }
                guard let changed = all.first(where: { $0 == rather }) ?? all.first else { return }
                withAnimation(HITMotion.standard(reduceMotion: reduceMotion)) {
                    // Centered, as near as the row allows: at either end the row stops at its own content, so the
                    // first and last chips land whole against the padding.
                    proxy.scrollTo(changed, anchor: .center)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var mask: some View {
        HStack(spacing: 0) {
            LinearGradient(colors: [.black.opacity(more.leading ? 0 : 1), .black], startPoint: .leading, endPoint: .trailing)
                .frame(width: Self.fade)
            Rectangle().fill(.black)
            LinearGradient(colors: [.black, .black.opacity(more.trailing ? 0 : 1)], startPoint: .leading, endPoint: .trailing)
                .frame(width: Self.fade)
        }
    }
}
