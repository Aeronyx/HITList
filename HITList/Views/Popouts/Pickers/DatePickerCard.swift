import SwiftUI
import HITListCore

/// The date menu (brief 242), wherever a date is picked: the editor's date and deadline, quick add's chips, a row's Reschedule, the
/// board's overdue tasks, a shared task, Review Inbox.
///
/// It opens on its choices and nothing else (George: "the calendar shouldn't even pop up initially; it should start with a quickset of
/// options including Today, Tomorrow, Next Week, Weekend, and No Date, and then an option to pop out the calendar"):
///
///     ☆  Today            Wed
///     ☀  Tomorrow         Thu ✓
///     ⌂  This weekend     Sat, Jan 2
///     ➔  Next week        Mon, Jan 4
///     ⊘  No date                          only with a date to take away
///     ─────────────────────────
///     ▦  Pick a date…               ›
///     ◷  Time             9:00 AM   ›      where the caller handles a time
///     ↻  Repeat           Never     ›      and a repeat
///
/// One press on a choice reports it, and the caller closes the menu. The last three open a step of their own in the same place, with a
/// way back: the calendar, the time (typed, or one of four) and the Repeat menu, from which Custom… opens. The menu is as tall as the
/// step it shows (`DateMenuSteps`), and the calendar comes in the very card the choices were in.
/// What carries it is the presenter's: a sheet from the bottom on an iPhone, a popover on an iPad, a card in the window on the Mac
/// (`PickerPresenter.swift`).
struct DatePickerCard: View {
    var selected: Date?
    var now = Date()
    /// Over the choices when set ("Deadline"), and the name of the calendar step then.
    var title: String?
    var clearTitle = "No date"
    /// False leaves No date out (Review Inbox schedules; it does not take a date away).
    var canClear = true
    var onPick: (Date?) -> Void
    /// The time of day; its row is there only when `onTime` is set.
    var time: PickerTime?
    /// Nil hides the time; called with nil for No time.
    var onTime: ((PickerTime?) -> Void)?
    var recurrence: RecurrenceRule?
    /// Nil hides Repeat. Called with the rule picked (nil: Don't repeat); not called when the rule in force is picked again.
    var onRepeat: ((RecurrenceRule?) -> Void)?
    /// The rule in force was picked again: nothing changes; the caller may close the menu.
    var onRepeatKept: (() -> Void)?

    enum Step: Hashable {
        case choices, calendar, time, repeats, custom

        /// Where the way back leads.
        var before: Step? {
            switch self {
            case .choices: nil
            case .calendar, .time, .repeats: .choices
            case .custom: .repeats
            }
        }
    }

    @Environment(\.pickerKeys) private var keys
    @Environment(\.pickerFocusRequest) private var focusRequest
    @HITEffectsSetting private var effects
    @State private var step: Step
    /// The day the arrow keys are on in the calendar (the Mac).
    @State private var keyboardDay: Date?
    /// Where VoiceOver goes as the steps change: to a step's first line, and back to the row that opened it.
    @AccessibilityFocusState private var spoken: DateMenuRow.ID?

    init(selected: Date?, now: Date = Date(), title: String? = nil, clearTitle: String = "No date", canClear: Bool = true,
         opensAt step: Step = .choices, onPick: @escaping (Date?) -> Void,
         time: PickerTime? = nil, onTime: ((PickerTime?) -> Void)? = nil,
         recurrence: RecurrenceRule? = nil, onRepeat: ((RecurrenceRule?) -> Void)? = nil,
         onRepeatKept: (() -> Void)? = nil) {
        self.selected = selected
        self.now = now
        self.title = title
        self.clearTitle = clearTitle
        self.canClear = canClear
        self.onPick = onPick
        self.time = time
        self.onTime = onTime
        self.recurrence = recurrence
        self.onRepeat = onRepeat
        self.onRepeatKept = onRepeatKept
        _step = State(initialValue: step)
    }

    var body: some View {
        DateMenuSteps(step: step) { step, height in
            switch step {
            case .choices: choices
            case .calendar: calendar(filling: height)
            case .time: DateMenuTimeStep(time: time, spoken: $spoken, onTime: { onTime?($0) }, back: back)
            case .repeats: repeats
            case .custom:
                // As in the Repeat chip's card: past this its four words side by side do not fit a phone.
                RepeatCustomCard(rule: recurrence, day: repeatDay, onCancel: back, onDone: pickCustom)
                    .dynamicTypeSize(...HITType.controlSizeCap)
            }
        }
        #if os(macOS)
        .frame(width: step == .custom ? DateMenuMetrics.formWidth : DateMenuMetrics.width)
        #endif
        // Escape goes back a step before it closes the menu (the Mac's picker layer asks first).
        .onChange(of: step, initial: true) { _, step in keys?.escape = step == .choices ? nil : back }
        .onDisappear { keys?.escape = nil }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dateMenu")
    }

    // MARK: The choices

    private var choices: some View {
        VStack(spacing: 0) {
            if let title { DateMenuHeader(title: title, spoken: $spoken) }
            DateMenuList(rows: DateMenuRow.choices(selected: selected, now: now, weekStart: Preferences.weekStartWeekday(),
                                                   clearTitle: clearTitle, canClear: canClear, hasTime: onTime != nil, time: time,
                                                   hasRepeat: onRepeat != nil, recurrence: recurrence),
                         spoken: $spoken, pick: pick)
        }
        .padding(.top, title == nil ? DateMenuMetrics.ends : 0)
        .padding(.bottom, DateMenuMetrics.ends)
    }

    private func pick(_ row: DateMenuRow) {
        switch row.id {
        case .preset(let kind):
            onPick(DatePreset.all(now: now, weekStart: Preferences.weekStartWeekday()).first { $0.kind == kind }?.date)
        case .calendar: show(.calendar)
        case .time: show(.time)
        case .repeats: show(.repeats)
        default: break
        }
    }

    // MARK: The calendar

    private func calendar(filling height: CGFloat) -> some View {
        VStack(spacing: 0) {
            DateMenuHeader(title: title ?? "Pick a date", spoken: $spoken, back: back)
            HITCalendar(selection: selected, today: now, weekStart: Preferences.weekStartWeekday(), focusTrigger: focusRequest,
                        daySize: DateMenuMetrics.daySize, circlesOnEdges: true, rowPitch: DateMenuMetrics.pitch(filling: height),
                        controlSize: DateMenuMetrics.monthControls, keyboardDay: $keyboardDay) { onPick($0) }
                // Past this a day's two figures outgrow its circle.
                .dynamicTypeSize(...HITType.controlSizeCap)
                .padding(.horizontal, DateMenuMetrics.side)
                // What the weeks leave of the card's height, half over the month and half under it.
                .padding(.vertical, DateMenuMetrics.spare(filling: height) / 2)
                .padding(.bottom, DateMenuMetrics.calendarFoot)
        }
        .onAppear { keys?.take(by: Step.calendar, moveDay) }
        .onDisappear {
            keys?.release(by: Step.calendar)
            keyboardDay = nil
        }
    }

    /// The arrows move the day, from the task's own or today; Return and the space bar pick it.
    private func moveDay(_ key: PickerKey) -> Bool {
        let calendar = Calendar.current
        let from = keyboardDay ?? calendar.startOfDay(for: selected ?? now)
        let move: HITCalendar.Move
        switch key {
        case .pick:
            onPick(from)
            return true
        case .left: move = .previousDay
        case .right: move = .nextDay
        case .up: move = .previousWeek
        case .down: move = .nextWeek
        case .letter: return false
        }
        keyboardDay = HITCalendar.moved(from, move, calendar: calendar)
        return true
    }

    // MARK: Repeat

    /// The day the Repeat menu is worded for: the task's day, or today.
    private var repeatDay: Date { selected ?? now }

    private var repeats: some View {
        VStack(spacing: 0) {
            DateMenuHeader(title: "Repeat", spoken: $spoken, back: back)
            DateMenuList(rows: DateMenuRow.repeats(recurrence, on: repeatDay, weekStart: Preferences.weekStartWeekday()),
                         rowHeight: DateMenuMetrics.repeatRowHeight, spoken: $spoken, pick: pickRepeat)
        }
        .padding(.bottom, DateMenuMetrics.ends)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("datePickerRepeatMenu")
    }

    /// Picking the rule in force changes nothing: a typed "every wed" is not rewritten.
    private func pickRepeat(_ row: DateMenuRow) {
        switch row.id {
        case .custom: show(.custom)
        case .noRepeat: onRepeat?(nil)
        case .rule(let kind) where !row.isTicked: onRepeat?(RepeatChoice.all(for: repeatDay).first { $0.kind == kind }?.rule)
        default: onRepeatKept?()
        }
    }

    private func pickCustom(_ rule: RecurrenceRule) {
        if let recurrence, rule == recurrence, rule.encoded == recurrence.encoded { onRepeatKept?() } else { onRepeat?(rule) }
    }

    // MARK: From step to step

    private func show(_ next: Step) {
        // Once the step is there, VoiceOver begins at its first line, and coming back at the row it left by.
        let place: DateMenuRow.ID = switch (step, next) {
        case (.calendar, .choices): .calendar
        case (.time, .choices): .time
        case (.repeats, .choices): .repeats
        case (.custom, .repeats): .custom
        default: .back
        }
        withAnimation(effects.animation(.enter)) { step = next }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            if step == next { spoken = place }
        }
    }

    private func back() {
        if let before = step.before { show(before) }
    }
}

/// The steps of the date menu in one another's place. The menu is as tall as the step on show, and goes from one height to the next in
/// the very motion the steps change in: what is left fades as what comes appears, over the same top edge. On the Mac a step taller than
/// the window has room for scrolls (`pickerRoom`); a sheet and a popover do that themselves.
private struct DateMenuSteps<Page: View>: View {
    let step: DatePickerCard.Step
    /// The step, and the height there is to fill: the choices'.
    @ViewBuilder let page: (DatePickerCard.Step, CGFloat) -> Page

    @Environment(\.pickerIsSheet) private var isSheet
    @Environment(\.pickerRoom) private var room
    @HITEffectsSetting private var effects
    @State private var heights: [DatePickerCard.Step: CGFloat] = [:]
    /// The height on show, or on its way.
    @State private var height: CGFloat?

    var body: some View {
        #if os(macOS)
        ScrollViewReader { place in
            ScrollView(.vertical) {
                steps
                    // The arrow keys may come to a row that is out of sight.
                    .environment(\.dateMenuPlace, place)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: height.map { min($0, room ?? $0) }, alignment: .top)
        }
        #else
        // On an iPhone the sheet itself has the height, and the system moves it.
        steps
            .frame(height: isSheet ? nil : height, alignment: .top)
            .preference(key: PickerCardHeightKey.self, value: height)
        #endif
    }

    private var steps: some View {
        ZStack(alignment: .top) {
            page(step, heights[.choices] ?? 0)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { [step] in measured($0, step) }
                .id(step)
                .transition(change)
        }
        .frame(maxWidth: .infinity, alignment: .top)
        // A step known from before: its height goes with it. One that is new says it as it is laid out.
        .onChange(of: step) { _, step in if let known = heights[step] { settle(known) } }
    }

    private var change: AnyTransition {
        .asymmetric(insertion: .opacity.animation(effects.animation(.enter)), removal: .opacity.animation(effects.animation(.quick)))
    }

    private func measured(_ measured: CGFloat, _ its: DatePickerCard.Step) {
        heights[its] = measured
        if its == step { settle(measured) }
    }

    private func settle(_ step: CGFloat) {
        let next = DateMenuMetrics.height(of: step, after: heights[.choices])
        guard height != next else { return }
        if height == nil { height = next } else { withAnimation(effects.animation(.enter)) { height = next } }
    }
}

extension EnvironmentValues {
    /// Scrolls the date menu to one of its rows (the Mac).
    @Entry var dateMenuPlace: ScrollViewProxy?
}

/// How tall the open card is, or is about to be, for a sheet to be as tall (the iPhone).
struct PickerCardHeightKey: PreferenceKey {
    static var defaultValue: CGFloat? { nil }
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) { value = value ?? nextValue() }
}
