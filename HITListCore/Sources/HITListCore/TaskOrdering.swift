import Foundation

/// The list rules George asked for in round 3, kept pure so they are tested once and every screen uses
/// the same ones:
/// - Inbox and Today sort by priority (P1 first), then the day (undated last), then, inside one day, the tasks with a
///   time by time before the day's tasks without one (brief 194, `DuePlace`), then creation (older first), then title.
///   (`FilterQuery.defaultSort`, due-then-priority, stays the order of saved filters: `dueThenPriority`.)
/// - The Inbox holds every dated task, in any Group, plus undated tasks with no Group. An undated task
///   inside a Group is a note: it shows only when browsing that Group.
/// - Today is two sections, overdue and today, and never shows undated or future tasks.
/// - Browse search looks through titles and notes of every task, completed ones too.
/// - Subtasks (brief 32) are never rows of their own anywhere: they live inside their parent.
/// - Flipboard switches (briefs 59 and 72, `FlipboardSwitch.listing`): a switch is in no list, green or red, unless
///   it opted in ("Overdue becomes task"); then, from the moment it is due, it is listed and sorted as due today,
///   never as overdue. Hence the `now` on the rules below.
public enum TaskOrdering {

    // MARK: - Subtasks

    /// `tasks` without the subtasks: every list starts from these.
    public static func topLevel<T: FilterableTask>(_ tasks: [T]) -> [T] {
        tasks.filter { !$0.filterIsSubtask }
    }

    // MARK: - Order

    /// Where a task falls among the days, the one rule every list orders dates by (brief 194; George, 2026-12-02:
    /// "Timed tasks should have slight list priority over untimed tasks"): the day first, in `calendar` (undated
    /// last); inside one day, the tasks with a time first, by time, then the day's tasks without one.
    ///
    /// A day is a day in the device's calendar: a day stored at 10:00 UTC (`DayAnchor`) and an older build's local
    /// midnight are both "that day, no time" (brief 82), so they tie. The comparison is by the day, then timed before
    /// untimed, then the time, never by a made-up moment: a task at 23:59 is still before its day's untimed tasks, and
    /// an untimed task is never pushed into the next day's rows, on a 23- or 25-hour day too.
    public struct DuePlace: Comparable, Hashable, Sendable {
        /// The start of its day in the calendar; nil when it has no date.
        public let day: Date?
        /// Its moment, when it has a time; nil for a day without one.
        public let time: Date?

        public init<T: FilterableTask>(_ task: T, calendar: Calendar) {
            let due = task.filterDueDate
            self.init(due: due, hasTime: due != nil && task.filterHasDueTime, calendar: calendar)
        }

        public init(due: Date?, hasTime: Bool, calendar: Calendar) {
            day = due.map { calendar.startOfDay(for: $0) }
            time = hasTime ? due : nil
        }

        public static func < (a: DuePlace, b: DuePlace) -> Bool {
            if a.day != b.day { return dayPrecedes(a.day, b.day) }
            return withinDayPrecedes(a, b)
        }

        /// The days alone: the earlier day first, undated last.
        static func dayPrecedes(_ a: Date?, _ b: Date?) -> Bool {
            switch (a, b) {
            case let (x?, y?): return x < y
            case (.some, nil): return true
            case (nil, _): return false
            }
        }

        /// Inside one day: a time before no time, the earlier time first.
        static func withinDayPrecedes(_ a: DuePlace, _ b: DuePlace) -> Bool {
            switch (a.time, b.time) {
            case let (x?, y?): return x < y
            case (.some, nil): return true
            case (nil, _): return false
            }
        }
    }

    /// Priority (P1 first), then the task's place among the days (`DuePlace`: the day, then the day's timed tasks by
    /// time, then its untimed ones; undated last), then creation order.
    public static func priorityThenDue<T: FilterableTask>(_ a: T, _ b: T, calendar: Calendar) -> Bool {
        if a.filterPriority != b.filterPriority { return a.filterPriority < b.filterPriority }
        let pa = DuePlace(a, calendar: calendar), pb = DuePlace(b, calendar: calendar)
        if pa != pb { return pa < pb }
        return createdThenTitle(a, b)
    }

    /// `priorityThenDue(_:_:calendar:)` in the device's calendar.
    public static func priorityThenDue<T: FilterableTask>(_ a: T, _ b: T) -> Bool {
        priorityThenDue(a, b, calendar: .current)
    }

    /// The filters' order (`FilterQuery.defaultSort`: a Group's, a label's, a saved filter's lists, Claude's
    /// `list_tasks`): the day first (undated last), then a day's tasks in Today's order: by priority, then the tasks
    /// with a time by time before those without (brief 194, the supervisor's ruling on round 1: a p4 task at 7 AM
    /// stays below the day's p2 tasks), then creation order. Only whether the day or the priority leads differs from
    /// `priorityThenDue`.
    public static func dueThenPriority<T: FilterableTask>(_ a: T, _ b: T, calendar: Calendar) -> Bool {
        let pa = DuePlace(a, calendar: calendar), pb = DuePlace(b, calendar: calendar)
        if pa.day != pb.day { return DuePlace.dayPrecedes(pa.day, pb.day) }
        if a.filterPriority != b.filterPriority { return a.filterPriority < b.filterPriority }
        if pa != pb { return DuePlace.withinDayPrecedes(pa, pb) }
        return createdThenTitle(a, b)
    }

    /// When a task falls due for the filter language's `due:`, `due before:` and `due after:` (brief 82, brief 92): a
    /// timed task at its moment; a date with no time from the start of its day here. A day is stored at 10:00 UTC
    /// (`DayAnchor`), which is 04:00 in Chicago and 19:00 in Tokyo, and an older build's day at a local midnight; both
    /// count from the day's first moment, as every day did before 0.9.3. Not the lists' order: that is `DuePlace`.
    public static func dueOrderKey<T: FilterableTask>(_ task: T, calendar: Calendar) -> Date? {
        guard let due = task.filterDueDate else { return nil }
        return task.filterHasDueTime ? due : calendar.startOfDay(for: due)
    }

    /// The last tiebreak of every list: the order tasks were added in, older first (George, 2026-11-03:
    /// with the title deciding, a task just added jumped among its equals), then the title. A task with
    /// no creation date counts as the oldest.
    public static func createdThenTitle<T: FilterableTask>(_ a: T, _ b: T) -> Bool {
        let ca = a.filterCreatedDate ?? .distantPast, cb = b.filterCreatedDate ?? .distantPast
        if ca != cb { return ca < cb }
        return a.filterTitle.localizedCaseInsensitiveCompare(b.filterTitle) == .orderedAscending
    }

    /// `tasks` in `priorityThenDue` order, each by the date it is listed under (a switch listed as today's: today).
    ///
    /// **Each task's place is read once** (`OrderKey`), and the keys are what is sorted. Sorted by the tasks
    /// themselves, every comparison read the priority, the date, the day's start, the age and sometimes the name of
    /// both again, some nine thousand comparisons for five hundred rows, and on a stored task each read is a call
    /// into the store: most of what the Inbox spent putting its rows in order (round 34: 0.4 s to show the Inbox of
    /// a store of 1,500 tasks on George's phone). The order is `priorityThenDue`'s exactly (a test holds the two
    /// equal on random lists).
    public static func sorted<T: FilterableTask>(_ tasks: [T], now: Date = Date(), calendar: Calendar = .current) -> [T] {
        let zone = calendar.timeZone
        return tasks.map { task -> (key: OrderKey, task: T) in
            (OrderKey(FlipboardSwitch.listed(task, now: now, calendar: calendar), zone: zone), task)
        }
        .sorted { $0.key.precedes($1.key) }
        .map(\.task)
    }

    /// What `priorityThenDue`, `dueThenPriority` and `createdThenTitle` ask of a task, read once, as plain numbers
    /// (brief 194's review: reading each timed task's start of day made `sorted` a quarter slower than 0.9.21's). The
    /// day is the local date as a whole number (`UpcomingDays.DayNumber`, from the zone's offset at the moment: no
    /// start of day is read at all), which orders and ties exactly as `DuePlace.day` does in every zone; undated is
    /// after every day, and no time after every time. A test holds both sorts equal to the pairwise rules in twelve
    /// zones.
    struct OrderKey {
        let priority: Int
        let day: Int
        let time: Double
        let created: Date
        let title: String

        init<T: FilterableTask>(_ task: T, zone: TimeZone) {
            priority = task.filterPriority
            if let due = task.filterDueDate {
                day = UpcomingDays.DayNumber(due, zone: zone).value
                time = task.filterHasDueTime ? due.timeIntervalSinceReferenceDate : .infinity
            } else {
                day = .max
                time = .infinity
            }
            created = task.filterCreatedDate ?? .distantPast
            title = task.filterTitle
        }

        /// `priorityThenDue(_:_:calendar:)`, line for line.
        func precedes(_ other: OrderKey) -> Bool {
            if priority != other.priority { return priority < other.priority }
            if day != other.day { return day < other.day }
            if time != other.time { return time < other.time }
            return addedBefore(other)
        }

        /// `dueThenPriority(_:_:calendar:)`, line for line.
        func precedesByDue(_ other: OrderKey) -> Bool {
            if day != other.day { return day < other.day }
            if priority != other.priority { return priority < other.priority }
            if time != other.time { return time < other.time }
            return addedBefore(other)
        }

        /// `createdThenTitle`.
        private func addedBefore(_ other: OrderKey) -> Bool {
            if created != other.created { return created < other.created }
            return title.localizedCaseInsensitiveCompare(other.title) == .orderedAscending
        }
    }

    // MARK: - Inbox

    /// Whether a task belongs in the Inbox, whatever its completion: it has a date (in any Group), or
    /// it has no Group. A switch never does, unless it opted in and is due: then it is dated today.
    public static func isInInbox<T: FilterableTask>(_ task: T, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard !task.filterIsSubtask else { return false }
        switch FlipboardSwitch.listing(for: task, now: now, calendar: calendar) {
        case .hidden: return false
        case .today: return true
        case .unchanged: return task.filterDueDate != nil || task.filterProjectName == nil
        }
    }

    /// The Inbox's tasks in list order: open ones, plus completed ones when `includeCompleted`.
    public static func inbox<T: FilterableTask>(_ tasks: [T], includeCompleted: Bool = false, now: Date = Date(),
                                                calendar: Calendar = .current) -> [T] {
        sorted(tasks.filter { isInInbox($0, now: now, calendar: calendar) && (includeCompleted || !$0.filterIsCompleted) },
               now: now, calendar: calendar)
    }

    // MARK: - Today

    /// Which of Today's two sections a due date falls in; nil for undated and future dates.
    public enum TodaySection: String, Sendable, CaseIterable {
        case overdue
        case today
    }

    /// Overdue is any day before today (a time earlier today is still today's).
    public static func todaySection(for due: Date?, now: Date, calendar: Calendar = .current) -> TodaySection? {
        guard let due else { return nil }
        let today = calendar.startOfDay(for: now)
        let day = calendar.startOfDay(for: due)
        if day < today { return .overdue }
        return day == today ? .today : nil
    }

    /// The Today section a task is listed in: an opted-in switch that is due is today's, any other switch in
    /// neither, anything else by its due date (`todaySection(for:now:)`).
    public static func todaySection<T: FilterableTask>(of task: T, now: Date, calendar: Calendar = .current) -> TodaySection? {
        switch FlipboardSwitch.listing(for: task, now: now, calendar: calendar) {
        case .hidden: return nil
        case .today: return .today
        case .unchanged: return todaySection(for: task.filterDueDate, now: now, calendar: calendar)
        }
    }

    /// Today's screen: open tasks due before today in `overdue`, open tasks due today in `today`, both
    /// in `priorityThenDue` order. With `includeCompleted`, completed tasks due today join `today`
    /// (completed overdue ones would be every old task, so they stay out).
    public struct TodayList<T: FilterableTask> {
        public let overdue: [T]
        public let today: [T]
        public var isEmpty: Bool { overdue.isEmpty && today.isEmpty }
    }

    public static func today<T: FilterableTask>(_ tasks: [T], now: Date, calendar: Calendar = .current,
                                                includeCompleted: Bool = false) -> TodayList<T> {
        var overdue: [T] = [], today: [T] = []
        for task in topLevel(tasks) {
            switch todaySection(of: task, now: now, calendar: calendar) {
            case .overdue? where !task.filterIsCompleted: overdue.append(task)
            case .today? where includeCompleted || !task.filterIsCompleted: today.append(task)
            default: break
            }
        }
        return TodayList(overdue: sorted(overdue, now: now, calendar: calendar), today: sorted(today, now: now, calendar: calendar))
    }

    /// Whether a task is on the Today screen (the membership half of `today(_:now:)`).
    public static func isInToday<T: FilterableTask>(_ task: T, now: Date, calendar: Calendar = .current,
                                                    includeCompleted: Bool = false) -> Bool {
        guard !task.filterIsSubtask else { return false }
        switch todaySection(of: task, now: now, calendar: calendar) {
        case .overdue?: return !task.filterIsCompleted
        case .today?: return includeCompleted || !task.filterIsCompleted
        case nil: return false
        }
    }

    // MARK: - Search

    /// How many completed tasks search shows under its open matches (brief 212, George: "a max of 2-3 completed tasks
    /// will appear directly below the search bar"). The rest are one row away, in Completed, with the same words in its
    /// own field.
    public static let searchCompletedShown = 3

    /// At most this many different words are looked for (review of brief 212, C2): a pasted paragraph of a thousand words
    /// made a query too deep for the store, which then counted nothing. The first `searchWordLimit` different words, in
    /// memory and in the store alike.
    public static let searchWordLimit = 32

    /// The options every search match is asked with: whatever the case, the accents or the width ("１２３" is "123"; the
    /// store's own rule ignores width too, review of brief 212, C1).
    static let searchOptions: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]

    /// What search looks for: the words of `text`, split at spaces, each once (a word that differs from an earlier one
    /// only as the match ignores is the same word), at most `searchWordLimit` of them. Blank text has none, and matches
    /// nothing.
    public static func searchWords(_ text: String) -> [String] {
        var seen = Set<String>()
        var words: [String] = []
        for word in text.split(whereSeparator: \.isWhitespace).map(String.init) {
            guard seen.insert(word.folding(options: searchOptions, locale: nil)).inserted else { continue }
            words.append(word)
            if words.count == searchWordLimit { break }
        }
        return words
    }

    /// Whether `text` holds `word`, whatever the case, the accents or the width.
    public static func searchFinds(_ word: String, in text: String) -> Bool {
        text.range(of: word, options: searchOptions) != nil
    }

    /// Every word in the title or the notes (each word in either).
    public static func matchesSearch<T: FilterableTask>(_ task: T, words: [String]) -> Bool {
        // The notes are read (`TaskNotes.searchable`) only for a word the title has not, and once.
        var notes: String?
        return !words.isEmpty && words.allSatisfy { word in
            if searchFinds(word, in: task.filterTitle) { return true }
            let text = notes ?? task.filterNotes
            notes = text
            return searchFinds(word, in: text)
        }
    }

    /// Every word in the title: a title match, which search lists before a match that needs the notes.
    public static func matchesSearchInTitle<T: FilterableTask>(_ task: T, words: [String]) -> Bool {
        !words.isEmpty && words.allSatisfy { searchFinds($0, in: task.filterTitle) }
    }

    /// What a plain-text search found: the open matches in a list's order, and of the completed ones the few it shows
    /// (`searchCompletedShown`, in `searchCompletedOrder`) and how many there are.
    public struct SearchMatches<T> {
        public let open: [T]
        public let completed: [T]
        public let completedCount: Int

        public init(open: [T], completed: [T], completedCount: Int) {
            self.open = open
            self.completed = completed
            self.completedCount = completedCount
        }
    }

    /// The completed matches in the order search shows them: a title match before a match only in the notes, and inside
    /// each the most recently completed first (no moment is the oldest); equal ones keep the order given.
    public static func searchCompletedOrder<T: FilterableTask>(_ completed: [T], words: [String],
                                                               completedAt: (T) -> Date?) -> [T] {
        completed.enumerated()
            .map { (offset: $0.offset, task: $0.element, inTitle: matchesSearchInTitle($0.element, words: words),
                    at: completedAt($0.element) ?? .distantPast) }
            .sorted { a, b in
                if a.inTitle != b.inTitle { return a.inTitle }
                if a.at != b.at { return a.at > b.at }
                return a.offset < b.offset
            }
            .map(\.task)
    }

    /// Plain-text search over tasks in memory: every top-level task whose title or notes hold each word of `text` (case
    /// and accent insensitive). The open ones in `sorted` order; of the completed ones, the first
    /// `searchCompletedShown` by `searchCompletedOrder`, and their count. Blank text matches nothing. Switches are on
    /// the Flipboard only (an opted-in one that is due is found as today's). The app finds completed matches with the
    /// store's own fetches (`CompletedSearch`), by the same words and order, never by walking them.
    public static func searchMatches<T: FilterableTask>(_ tasks: [T], text: String, now: Date = Date(),
                                                        calendar: Calendar = .current,
                                                        completedAt: (T) -> Date? = { _ in nil }) -> SearchMatches<T> {
        let words = searchWords(text)
        guard !words.isEmpty else { return SearchMatches(open: [], completed: [], completedCount: 0) }
        let matches = topLevel(tasks).filter { task in
            FlipboardSwitch.listing(for: task, now: now, calendar: calendar) != .hidden && matchesSearch(task, words: words)
        }
        let completed = matches.filter(\.filterIsCompleted)
        return SearchMatches(open: sorted(matches.filter { !$0.filterIsCompleted }, now: now, calendar: calendar),
                             completed: Array(searchCompletedOrder(completed, words: words, completedAt: completedAt)
                                .prefix(searchCompletedShown)),
                             completedCount: completed.count)
    }

    /// Browse search as one list: the open matches, then the completed ones search shows (`searchMatches`).
    public static func search<T: FilterableTask>(_ tasks: [T], text: String, now: Date = Date(),
                                                 calendar: Calendar = .current,
                                                 completedAt: (T) -> Date? = { _ in nil }) -> [T] {
        let found = searchMatches(tasks, text: text, now: now, calendar: calendar, completedAt: completedAt)
        return found.open + found.completed
    }
}
