import SwiftUI
import SwiftData
import HITListCore

/// Moving tasks between days: what a dragged row carries, and the quick dates the row menu offers.
enum TaskRescheduling {
    /// A dragged row carries its task's id as a plain string, so a drop elsewhere just pastes the id.
    static func dragPayload(for id: UUID) -> String { id.uuidString }

    /// The task ids in a drop, ignoring anything that isn't one.
    static func taskIDs(in payload: [String]) -> [UUID] {
        payload.compactMap { UUID(uuidString: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    /// Drops `payload` (dragged task ids) on `day`: each open task among `tasks` named there moves to
    /// that day, keeping its time of day and its repeat's time (`TaskActions.reschedule`). Days before
    /// today take nothing (they are the Overdue column's); a task already on `day` is left untouched, so
    /// dropping a card back where it came from saves and syncs nothing. Returns the moves, for the toast's Undo
    /// (brief 213).
    @MainActor @discardableResult
    static func drop(_ payload: [String], on day: Date, among tasks: [TaskItem], now: Date,
                     calendar: Calendar = .current, in context: ModelContext) -> [TaskActions.Move] {
        let target = calendar.startOfDay(for: day)
        guard target >= calendar.startOfDay(for: now) else { return [] }
        let ids = Set(taskIDs(in: payload))
        let moving = tasks.filter { task in
            // A Flipboard switch's date is the board's (brief 196): a card dropped on a day moves it no more than a swipe.
            guard ids.contains(task.id), !task.isCompleted, movesDate(of: task) else { return false }
            return task.dueDate.map { calendar.startOfDay(for: $0) } != target
        }
        return moving.compactMap { TaskActions.move($0, to: target, in: context) }
    }

    /// The Overdue column's Reschedule (and Upcoming's "Reschedule all to today"): every open task in
    /// `tasks` to `day`, each keeping its time of day and its repeat's time. A Flipboard switch stays (brief 196). Returns
    /// the moves, for the toast's Undo (brief 213).
    @MainActor @discardableResult
    static func reschedule(_ tasks: [TaskItem], to day: Date, calendar: Calendar = .current, in context: ModelContext) -> [TaskActions.Move] {
        let target = calendar.startOfDay(for: day)
        return tasks.filter { !$0.isCompleted && movesDate(of: $0) }.compactMap { TaskActions.move($0, to: target, in: context) }
    }

    /// The day `offset` days from the task's due day, or from today for an undated task (⌘← / ⌘→).
    static func day(_ offset: Int, from due: Date?, now: Date, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: due ?? now))!
    }

    enum QuickDate: CaseIterable {
        case today, tomorrow, nextWeek

        var title: String {
            switch self {
            case .today: "Today"
            case .tomorrow: "Tomorrow"
            case .nextWeek: "Next Week"
            }
        }

        var symbol: String {
            switch self {
            case .today: "star"
            case .tomorrow: "sunrise"
            case .nextWeek: "arrow.right.circle"
            }
        }

        /// Next week is the Monday after this week, as in quick add's "next week".
        func date(now: Date, calendar: Calendar = .current) -> Date {
            let parser = DateExpressionParser(calendar: calendar, now: now, weekStart: Preferences.weekStartWeekday())
            switch self {
            case .today: return parser.today
            case .tomorrow: return parser.day(1)
            case .nextWeek: return parser.day(7, from: parser.startOfWeek(containing: now))
            }
        }
    }

    /// Reschedule in a task row's menu (brief 183): the quick dates, then Pick Date…, the app's calendar on the row,
    /// whose own No date removes the date. One list for every task row, yours and a shared task's, on every list and
    /// both platforms; Remove Date is in none of them.
    enum MenuChoice: Hashable {
        case quick(QuickDate)
        case pickDate

        var title: String {
            switch self {
            case .quick(let quick): quick.title
            case .pickDate: "Pick Date…"
            }
        }

        var symbol: String {
            switch self {
            case .quick(let quick): quick.symbol
            case .pickDate: "calendar"
            }
        }
    }

    static let menuChoices: [MenuChoice] = QuickDate.allCases.map(MenuChoice.quick) + [.pickDate]

    /// Whether a task row offers anything that moves the task's date (brief 196): every task except a Flipboard switch,
    /// green or red. A switch's date is the board's: it moves when the switch is flipped (`Flipboard.flip`, which records
    /// and counts the flip); a move from a row made a red switch green with no flip at all. A switch's row keeps Priority,
    /// Add to Calendar and Delete.
    static func movesDate(of task: TaskItem) -> Bool { !Flipboard.isMember(task) }
}

/// Reschedule in a task row's menu (`TaskRescheduling.menuChoices`): a quick date moves the task at once
/// (`move`); Pick Date… opens the app's calendar on the row (`pickDate`: the row's `RowCalendarOpener`, which waits for
/// the menu to close).
struct RescheduleMenu: View {
    let now: Date
    let move: (Date) -> Void
    let pickDate: () -> Void

    var body: some View {
        Menu("Reschedule") {
            ForEach(TaskRescheduling.menuChoices, id: \.self) { choice in
                Button(choice.title, systemImage: choice.symbol) {
                    switch choice {
                    case .quick(let quick): move(quick.date(now: now))
                    case .pickDate: pickDate()
                    }
                }
            }
        }
    }
}

/// Pick Date… from a row's menu (brief 196): asks for the row's calendar once the menu has had time to close, and makes
/// sure it showed. A popover asked for while the menu is still on screen does not show, and its flag stayed set, so a
/// second Pick Date… changed nothing for that row (the review a day after 0.9.21, finding 7). SwiftUI says nothing when a
/// row's menu has finished closing, so the calendar says when it has appeared (`cardAppeared`): an ask it has not
/// answered within `answerWait` is taken back (the flag cleared, so the next ask is a change SwiftUI acts on) and made
/// again, up to `tries` times, then left cleared. However long a device takes to close its menu, within those tries the
/// calendar opens, and the flag never says the calendar is open when it is not. However the calendar goes (a day picked,
/// a tap outside, the row leaving its list), the flag goes with it (`cardDisappeared`, `rowDisappeared`).
///
/// A row carries the editor's anchor probe (a UIKit view that knows where the row is on the screen, for the side and the
/// room) only from its first Pick Date… on (`armed`): on every row of every list it was a UIKit view per row for a
/// calendar most rows never open, and one that `ImageRenderer` cannot draw. Any other road to the flag (Upcoming's swipe
/// sets it directly) is sent through `open` first (`rowCalendar`), so the probe is there before the calendar is.
@MainActor @Observable
final class RowCalendarOpener {
    /// The first wait, for the menu to close: 0.9.20's 150 ms, timed on an iPhone.
    static let firstWait: Duration = .milliseconds(150)
    /// The same from a button on the row, which has no menu to wait for: long enough for the anchor probe.
    static let buttonWait: Duration = .milliseconds(20)
    /// How long an ask has to show the calendar before it is taken back and made again.
    static let answerWait: Duration = .milliseconds(450)
    /// Between taking an ask back and making it again: a few frames, so SwiftUI sees the flag change both ways.
    static let retakeWait: Duration = .milliseconds(60)
    /// About two and a half seconds in all before Pick Date… gives up (the flag cleared, so it can be chosen again).
    static let tries = 5

    /// The row carries the anchor probe: from its first Pick Date… on, for good. The one property a row's body reads.
    private(set) var armed = false
    /// The calendar is on screen.
    @ObservationIgnored private(set) var isShowing = false
    /// The calendar has appeared since the last Pick Date….
    @ObservationIgnored private(set) var answered = false
    /// The row is in its list (a row scrolled away or gone is not asked for a calendar).
    @ObservationIgnored private(set) var rowIsShown = true
    /// The ask in progress.
    @ObservationIgnored private(set) var asking: Task<Void, Never>?
    /// How the opener waits; tests pass one that only yields.
    @ObservationIgnored var sleep: (Duration) async -> Void = { try? await Task.sleep(for: $0) }

    /// Pick Date…: the calendar on the row, once the menu has closed (and the probe is in place).
    func open(_ flag: Binding<Bool>, after firstWait: Duration = RowCalendarOpener.firstWait) {
        if !armed { armed = true }
        asking?.cancel()
        // A close's settle still waiting would take this new ask back if the card is slow to show (the review, A1).
        settling?.cancel()
        answered = false
        // A flag left set by an ask that never showed would make the next ask no change at all.
        if flag.wrappedValue, !isShowing { flag.wrappedValue = false }
        asking = Task { @MainActor [weak self] in
            await self?.sleep(firstWait)
            for _ in 0..<Self.tries {
                guard let self, !Task.isCancelled else { return }
                if self.rowIsShown { flag.wrappedValue = true }
                await self.sleep(Self.answerWait)
                guard !Task.isCancelled, !self.answered else { return }
                // Upcoming's rows share one flag (`pickingDateFor == id`): cleared meanwhile, it may be another row's
                // calendar that holds it now, and this row's next try would take it away (the review, A2).
                guard flag.wrappedValue else { return }
                flag.wrappedValue = false
                await self.sleep(Self.retakeWait)
            }
        }
    }

    /// The row's own button for it (the Mac, `TaskRowTools`): a second press puts the calendar away.
    func toggle(_ flag: Binding<Bool>) {
        if isShowing { flag.wrappedValue = false } else { open(flag, after: Self.buttonWait) }
    }

    /// The calendar's card is on screen.
    func cardAppeared() {
        answered = true
        isShowing = true
    }

    /// The calendar's card has gone, whichever way: its flag goes too, once the card has stayed gone for `settleWait`. A
    /// card drawn again while still presented (the Week layout's Overdue sheet rebuilt it a moment after it opened)
    /// leaves and comes back at once; clearing the flag at the first leaving closed the calendar the moment it showed.
    func cardDisappeared(_ flag: Binding<Bool>) {
        isShowing = false
        settling?.cancel()
        // Held for its 300 ms, so a row that leaves while its calendar shows (a sync completes it, midnight regroups) still
        // clears a list's flag (Upcoming's `pickingDateFor`) once its card has gone (the review, A4).
        settling = Task { @MainActor [self] in
            await self.sleep(Self.settleWait)
            guard !Task.isCancelled, !self.isShowing, flag.wrappedValue else { return }
            flag.wrappedValue = false
        }
    }

    /// How long a card that has gone must stay gone before its flag is cleared.
    static let settleWait: Duration = .milliseconds(300)
    /// The wait after a card went, in progress.
    @ObservationIgnored private(set) var settling: Task<Void, Never>?

    /// The row is in its list again.
    func rowAppeared() { rowIsShown = true }

    /// The row has left its list (scrolled away, the task moved or completed, the list closed): no calendar is asked for
    /// on it, and a flag still set with no calendar showing is cleared, so the calendar never comes back unasked with the
    /// row.
    func rowDisappeared(_ flag: Binding<Bool>) {
        rowIsShown = false
        // An ask still trying stops: a calendar never appears when the row comes back seconds later (the review, A3).
        asking?.cancel()
        if flag.wrappedValue, !isShowing { flag.wrappedValue = false }
    }
}

/// Pick Date (every task row's menu, Upcoming's swipe, Review Inbox): our date card (brief 97; the system's graphical
/// picker it used began its weeks on Sunday whatever Settings said): the presets (Today, Tomorrow, Next week, Weekend,
/// No date) and `HITCalendar` from the first day of the week in Settings. A day applies as soon as it is picked; No date
/// removes the date where `onRemove` is given, and is off where it is not. Its width and frame are its presenter's: a
/// row's (`rowCalendar`) or Review Inbox's (`PickDatePopover`).
struct PickDateCard: View {
    /// The task's day, ringed in the calendar; nil for an undated task.
    let selected: Date?
    var now = Date()
    var onPick: (Date) -> Void
    var onRemove: (() -> Void)?

    var body: some View {
        DatePickerCard(selected: selected, now: now, canClear: onRemove != nil, onPick: { day in
            if let day { onPick(day) } else { onRemove?() }
        })
        .font(HITType.body)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pickDateCard")
    }
}

/// Review Inbox's calendar (`InboxProcessView` places its own popover): `PickDateCard` at the date card's width, as
/// before brief 196.
struct PickDatePopover: View {
    /// The task's day, ringed in the calendar; nil for an undated task.
    let selected: Date?
    var now = Date()
    var onPick: (Date) -> Void
    var onRemove: (() -> Void)?

    init(selected: Date?, now: Date = Date(), onPick: @escaping (Date) -> Void, onRemove: (() -> Void)? = nil) {
        self.selected = selected
        self.now = now
        self.onPick = onPick
        self.onRemove = onRemove
    }

    var body: some View {
        PickDateCard(selected: selected, now: now, onPick: onPick, onRemove: onRemove)
            .frame(width: PickerKind.date.width)
            .background(Theme.surface)
            .preferredColorScheme(.dark)
            .tint(Theme.accent)
            .presentationBackground(Theme.surface)
            .presentationCompactAdaptation(.popover)
    }
}

extension View {
    /// Pick Date…'s calendar on a task row, yours and a shared task's (briefs 183 and 196): `PickDateCard` as a picker
    /// card (`pickerPopover`), so on iPhone and iPad it fits wherever the editor's date card does: on the side of the row
    /// with the more room, no wider than the screen, in its short layout and scrolling inside where that side is short (an
    /// iPhone on its side, the Duo's outer display), at most `HITType.controlSizeCap`. A day moves the task (`onPick`);
    /// No date removes the date (`onRemove`). `opener` keeps `isPresented` honest (`RowCalendarOpener`).
    func rowCalendar(isPresented: Binding<Bool>, opener: RowCalendarOpener, selected: Date?, now: Date,
                     onPick: @escaping (Date) -> Void, onRemove: @escaping () -> Void) -> some View {
        modifier(RowCalendar(isPresented: isPresented, opener: opener, selected: selected, now: now,
                             onPick: onPick, onRemove: onRemove))
    }
}

private struct RowCalendar: ViewModifier {
    @Binding var isPresented: Bool
    let opener: RowCalendarOpener
    let selected: Date?
    let now: Date
    let onPick: (Date) -> Void
    let onRemove: () -> Void

    /// What the popover sees: the flag, once the row carries its probe. Before that the flag goes through `open`.
    private var shown: Binding<Bool> {
        Binding(get: { isPresented && opener.armed }, set: { isPresented = $0 })
    }

    func body(content: Content) -> some View {
        content
            .pickerPopover(.date, isPresented: shown, probes: opener.armed) {
                PickDateCard(selected: selected, now: now, onPick: { day in
                    isPresented = false
                    onPick(day)
                }, onRemove: {
                    isPresented = false
                    onRemove()
                })
                .onAppear { opener.cardAppeared() }
                .onDisappear { opener.cardDisappeared($isPresented) }
            }
            // Upcoming's swipe sets the flag itself: the first time, the ask goes through the opener, which puts the probe
            // in place and asks once the swipe has closed.
            .onChange(of: isPresented) { _, open in
                if open, !opener.armed { opener.open($isPresented) }
            }
            .onAppear { opener.rowAppeared() }
            .onDisappear { opener.rowDisappeared($isPresented) }
    }
}
