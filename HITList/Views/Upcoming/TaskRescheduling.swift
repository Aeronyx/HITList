import SwiftUI
import SwiftData
import HITListCore

/// Moving tasks between days: what a dragged row carries, and the days a swipe or a key moves a task to at once.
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

    /// The days a task goes to with no menu: a swipe's Tomorrow, Review Inbox's Today.
    enum QuickDate {
        case today, tomorrow, nextWeek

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

    /// Whether a task row offers anything that moves the task's date (brief 196): every task except a Flipboard switch,
    /// green or red. A switch's date is the board's: it moves when the switch is flipped (`Flipboard.flip`, which records
    /// and counts the flip); a move from a row made a red switch green with no flip at all. A switch's row keeps Priority,
    /// Add to Calendar and Delete.
    static func movesDate(of task: TaskItem) -> Bool { !Flipboard.isMember(task) }
}

/// "Reschedule…" in a row's menu (brief 196): asks for the row's date menu once the menu it was chosen in has had time to close, and makes
/// sure it showed. A card asked for while the menu is still on screen does not show, and its flag stayed set, so a
/// second ask changed nothing for that row (the review a day after 0.9.21, finding 7). SwiftUI says nothing when a
/// row's menu has finished closing, so the card says when it has appeared (`cardAppeared`): an ask it has not
/// answered within `answerWait` is taken back (the flag cleared, so the next ask is a change SwiftUI acts on) and made
/// again, up to `tries` times, then left cleared. However long a device takes to close its menu, within those tries the
/// card opens, and the flag never says it is open when it is not. However it goes (a day picked,
/// a tap outside, the row leaving its list), the flag goes with it (`cardDisappeared`, `rowDisappeared`).
///
/// A row carries the anchor probe (a view of the system's own that knows where the row is, for the side and the
/// room) only from its first Reschedule on (`armed`): on every row of every list it was a view per row for a
/// card most rows never open, and one that `ImageRenderer` cannot draw. Any other road to the flag (Upcoming's swipe
/// sets it directly) is sent through `open` first (`rowCalendar`), so the probe is there before the card is.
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
    /// About two and a half seconds in all before it gives up (the flag cleared, so it can be chosen again).
    static let tries = 5

    /// The row carries the anchor probe: from its first Reschedule on, for good. The one property a row's body reads.
    private(set) var armed = false
    /// The calendar is on screen.
    @ObservationIgnored private(set) var isShowing = false
    /// The calendar has appeared since the last ask.
    @ObservationIgnored private(set) var answered = false
    /// The row is in its list (a row scrolled away or gone is not asked for a calendar).
    @ObservationIgnored private(set) var rowIsShown = true
    /// The ask in progress.
    @ObservationIgnored private(set) var asking: Task<Void, Never>?
    /// How the opener waits; tests pass one that only yields.
    @ObservationIgnored var sleep: (Duration) async -> Void = { try? await Task.sleep(for: $0) }

    /// Reschedule…: the date menu on the row, once the row's own menu has closed (and the probe is in place).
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

/// The date menu where only the day is picked (every task row's Reschedule, Upcoming's swipe, Review Inbox): `DatePickerCard` without a
/// time or a repeat. A day applies as soon as it is picked; No date is there where `onRemove` is given and there is a date to take away.
struct PickDateCard: View {
    /// The task's day; nil for an undated task.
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

extension View {
    /// The date menu of a task row, yours and a shared task's (briefs 183, 196 and 242): `PickDateCard` as a picker card
    /// (`pickerPopover`): from the bottom on an iPhone, from the row on an iPad, under the row on the Mac. A day moves the task (`onPick`);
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
