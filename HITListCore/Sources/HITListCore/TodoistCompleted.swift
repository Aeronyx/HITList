import Foundation

// Brief 188: a Todoist account's completed tasks, read from the unified API v1's completed listing,
// `GET https://api.todoist.com/api/v1/tasks/completed/by_completion_date` (tasks.md, read on 2026-12-02):
//   - `since` (inclusive) and `until` (exclusive), required, a window of "up to 3 months";
//   - `limit` (default 50; pagination.md: at most 200) and `cursor` (the answer's `next_cursor`, sent with the same
//     parameters; omitted or null on the last page; "items to appear twice or be skipped" when data changes meanwhile);
//   - `workspace_id` narrows it to a team workspace;
//   - the answer is `{"items": [<a task object>], "next_cursor": "…"}`. The task object (`ItemSyncView`) is the one the
//     sync read gives, plus `added_at`, `completed_at`, `completed_by_uid`, `completed_count`; its `id` is the task's
//     own, not the completion's, and `note_count` is always 0 (comments are not in it).
// Whether a repeating task's past occurrences are listed the documentation does not say (Todoist's help says they are
// not in a project's completed list; the SDK's maintainers say the API does not return them). Whatever comes is read:
// an entry whose due repeats is one completion, unique by its task's id and its moment, so the open task's id never
// hides it.
//
// Reading is lenient, as the sync read is: an entry that will not decode is counted (`unread`) and the rest are read.

/// One completed task as Todoist lists it.
public struct TodoistCompletedEntry: Equatable, Sendable {
    /// The task as it was listed: content, description, priority, labels, due, deadline, duration, project, section,
    /// parent, assignee. `checked` is true.
    public var item: TodoistAccount.Item
    /// `completed_at` as Todoist wrote it.
    public var completedAtText: String
    /// The moment it was completed, fractions of a second kept.
    public var completedAt: Date
    /// `added_at`: when it was added to Todoist.
    public var addedAt: Date?

    public init(item: TodoistAccount.Item, completedAtText: String, completedAt: Date, addedAt: Date? = nil) {
        self.item = item
        self.completedAtText = completedAtText
        self.completedAt = completedAt
        self.addedAt = addedAt
    }

    /// One completion of a task that repeats (its due says so). Todoist does not say which occurrence it was.
    public var isRepeatCompletion: Bool { item.due?.isRecurring == true }

    /// What makes a completion unique (rule 12): a repeating task's completion is its task's id and its moment, to the
    /// second; a task that did not repeat is one task, its id alone.
    public var key: String {
        isRepeatCompletion ? "\(item.id)@\(TodoistCompleted.second(of: completedAt))" : item.id
    }

    /// The same completion served twice (rule 15): the task's id and its moment, to the second.
    var momentKey: String { "\(item.id)@\(TodoistCompleted.second(of: completedAt))" }
}

/// What one read of the completed listing brought: its entries (each completion once), what could not be read, and
/// why it stopped, when it did not reach the account's first day.
public struct TodoistCompletedListing: Equatable, Sendable {
    /// Why a read stopped before the account's first day. A stopped read may still be imported: the record of ids makes
    /// a later connection bring only the rest.
    public enum Stop: Equatable, Sendable {
        /// The person stopped it.
        case cancelled
        /// Todoist asked HITList to wait longer than it waits (`TodoistCompleted.longestWait`), or too many times.
        case toldToWait
        /// A request failed; the sentence is the client's plain one.
        case failed(String)
        /// `TodoistCompleted.ceiling` entries were read.
        case ceiling
    }

    /// Each completion once, in the order read.
    public private(set) var entries: [TodoistCompletedEntry] = []
    /// Entries that would not decode.
    public var unread = 0
    /// The same completion served again (a page boundary served twice): read once.
    public var servedTwice = 0
    /// Nil: the read reached the account's first day.
    public var stop: Stop?
    private var seen = Set<String>()

    public init() {}

    public var count: Int { entries.count }
    public var reachedCeiling: Bool { entries.count + unread >= TodoistCompleted.ceiling }

    /// Adds one page of the listing and returns its next cursor (nil on the last page). Throws `notTodoist` when the
    /// page is not that shape. Entries past the ceiling are not taken.
    public mutating func add(page data: Data) throws -> String? {
        let page: CompletedPage
        do { page = try JSONDecoder().decode(CompletedPage.self, from: data) } catch { throw TodoistAccount.ReadError.notTodoist }
        // Every entry here is `checked`: one that will not decode is never a removal (as the sync read takes an id with
        // `checked` alone), it is unread.
        unread += page.items.failed + page.items.removedIDs.count
        for entry in page.items.elements {
            guard !reachedCeiling else { break }
            add(entry)
        }
        let cursor = page.nextCursor.flatMap { $0.isEmpty ? nil : $0 }
        return cursor
    }

    /// Adds one entry, unless the same completion is already here (rule 15).
    public mutating func add(_ entry: TodoistCompletedEntry) {
        guard seen.insert(entry.momentKey).inserted else {
            servedTwice += 1
            return
        }
        entries.append(entry)
    }
}

public enum TodoistCompleted {
    /// The widest window the import asks for: 89 days, inside "up to 3 months" however months are counted (three
    /// calendar months from 1 February in a common year are 89 days).
    public static let windowDays = 89
    /// Entries in one page (pagination.md: at most 200).
    public static let pageSize = 200
    /// No read takes more than this many entries, so a wrong loop cannot run for ever.
    public static let ceiling = 50_000
    /// Told to wait (429): waited when it is this many seconds or fewer…
    public static let longestWait: TimeInterval = 60
    /// …and at most this many times in one read.
    public static let mostWaits = 5
    /// When the account does not say when it began: Todoist's own first year.
    public static let earliest = Date(timeIntervalSince1970: 1_167_609_600) // 2007-01-01 00:00 UTC

    /// A moment to the second, as both this import and a store that came through iCloud keep it: iCloud keeps
    /// milliseconds, so the moment is rounded to the millisecond first, then cut to the second.
    public static func second(of date: Date) -> Int64 {
        let milliseconds = (date.timeIntervalSince1970 * 1000).rounded()
        return Int64((milliseconds / 1000).rounded(.down))
    }

    /// `completed_at` / `added_at` (a moment in UTC, "2025-01-16T10:30:00Z", perhaps with fractions of a second): the
    /// moment, fractions kept. A written offset is honoured; a time with no zone is UTC, as the API writes its moments.
    public static func moment(_ text: String) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let parsed = TodoistDue.parse(trimmed) else { return nil }
        let whole: Date
        switch parsed {
        case .moment(let date):
            whole = date
        case .floating(let day, let hour, let minute, let second):
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone(identifier: "UTC")!
            guard let date = utc.date(from: DateComponents(year: day.year, month: day.month, day: day.day,
                                                           hour: hour, minute: minute, second: second)) else { return nil }
            whole = date
        case .day:
            return nil
        }
        guard let dot = trimmed.firstIndex(of: "."), trimmed[..<dot].contains(":") else { return whole }
        let digits = trimmed[trimmed.index(after: dot)...].prefix { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty, let fraction = Double("0." + digits) else { return whole }
        return whole.addingTimeInterval(fraction)
    }

    /// The windows to ask for, newest first: `until` (exclusive) of the first is `now`, each reaches `windowDays` back,
    /// and the last reaches past `firstDay` (a day before the account began, or `earliest`).
    public static func windows(now: Date, joinedAt: Date?) -> [(since: Date, until: Date)] {
        let floor = joinedAt.map { $0.addingTimeInterval(-86_400) } ?? earliest
        var out: [(Date, Date)] = []
        var until = now
        let width = TimeInterval(windowDays) * 86_400
        while until > floor, out.count < 1_000 {
            let since = max(until.addingTimeInterval(-width), floor)
            out.append((since, until))
            until = since
        }
        return out
    }

    /// The form the endpoints take a moment in: "2025-02-01T00:00:00Z".
    public static func queryText(_ date: Date) -> String {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let p = utc.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(format: "%04d-%02d-%02dT%02d:%02d:%02dZ", p.year ?? 0, p.month ?? 0, p.day ?? 0, p.hour ?? 0,
                      p.minute ?? 0, p.second ?? 0)
    }

    /// How long a 429 asks HITList to wait: the `Retry-After` header (seconds, or an HTTP date), else the body's
    /// `error_extra.retry_after` or `retry_after` (seconds). Nil when it does not say.
    public static func retryAfter(header: String?, body: Data, now: Date) -> TimeInterval? {
        if let header = header?.trimmingCharacters(in: .whitespaces), !header.isEmpty {
            if let seconds = Double(header), seconds.isFinite, seconds >= 0 { return seconds }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "GMT")
            formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
            if let date = formatter.date(from: header) { return max(0, date.timeIntervalSince(now)) }
        }
        guard let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else { return nil }
        func seconds(_ value: Any?) -> TimeInterval? {
            if let n = value as? NSNumber, n.doubleValue.isFinite, n.doubleValue >= 0 { return n.doubleValue }
            if let s = value as? String, let n = Double(s), n.isFinite, n >= 0 { return n }
            return nil
        }
        if let extra = object["error_extra"] as? [String: Any], let s = seconds(extra["retry_after"]) { return s }
        return seconds(object["retry_after"])
    }

    /// "4,396": numbers in the completed lines are grouped, as a person reads a count of thousands.
    public static func number(_ n: Int) -> String {
        let digits = String(abs(n))
        var out = ""
        for (i, c) in digits.enumerated() {
            if i > 0, (digits.count - i) % 3 == 0 { out.append(",") }
            out.append(c)
        }
        return (n < 0 ? "-" : "") + out
    }

    static func count(_ n: Int, _ noun: String) -> String { "\(number(n)) \(noun)\(n == 1 ? "" : "s")" }
}

// MARK: - The preview's words (rule 16)

extension TodoistPlan {
    /// The preview's lines about completed tasks, one plain line each; empty when they were not asked for.
    public var completedNotes: [String] {
        guard let done = completedReport else { return [] }
        let n = TodoistCompleted.count
        let number = TodoistCompleted.number
        var lines: [String] = []
        if let stop = done.stop {
            lines.append("The read stopped after \(n(done.read, "completed task")) (\(TodoistPlan.why(stop))): what was read can be imported now, and connecting again later brings the rest.")
        }
        let coming = completed.count
        lines.append(coming == 0 ? "No completed task will come." : "\(n(coming, "completed task")) will come.")
        if done.repeatCompletions > 0 {
            let r = done.repeatCompletions
            lines.append("\(number(r)) of them \(r == 1 ? "is a completion" : "are completions") of a task that repeats: each comes on its own, with no date and no repeat.")
        } else if done.accountRepeats, done.repeatsListed == 0 {
            lines.append("Todoist listed no past completions of your repeating tasks: those stay in Todoist.")
        }
        if done.withoutGroup > 0 {
            let w = done.withoutGroup
            lines.append("\(number(w)) \(w == 1 ? "comes" : "come") without a Group: \(w == 1 ? "its project is" : "their projects are") archived, deleted or not here, and “Was in:” in the notes names it where Todoist did.")
        }
        if done.alreadyHere > 0 {
            lines.append("\(number(done.alreadyHere)) \(done.alreadyHere == 1 ? "is" : "are") already here.")
        }
        if done.deletedHereSince > 0 {
            let d = done.deletedHereSince
            lines.append("\(number(d)) brought before and deleted here since \(d == 1 ? "is" : "are") not brought again.")
        }
        if done.stillOpen > 0 {
            let o = done.stillOpen
            lines.append("\(number(o)) reopened in Todoist since \(o == 1 ? "is an open task" : "are open tasks"), not \(o == 1 ? "a completed one" : "completed ones").")
        }
        if done.completedAgain > 0 {
            let a = done.completedAgain
            lines.append("\(n(a, "task")) completed more than once in Todoist \(a == 1 ? "comes" : "come") once, with \(a == 1 ? "its" : "their") last completion.")
        }
        if done.tasksWithLabelsNotHere > 0 {
            let l = done.tasksWithLabelsNotHere
            lines.append("\(n(l, "task")) \(l == 1 ? "wears" : "wear") labels that are not here (\(done.labelsNotHere.joined(separator: ", "))): the names go in \(l == 1 ? "its" : "their") notes, and no label is made.")
        }
        if done.clampedTitles > 0 || done.clampedNotes > 0 {
            var cut: [String] = []
            if done.clampedTitles > 0 { cut.append(n(done.clampedTitles, "title")) }
            if done.clampedNotes > 0 { cut.append("\(number(done.clampedNotes)) \(done.clampedNotes == 1 ? "description" : "descriptions")") }
            lines.append(cut.joined(separator: " and ") + " of completed tasks longer than HITList keeps " + (done.clampedTitles + done.clampedNotes == 1 ? "is" : "are") + " shortened.")
        }
        if done.read > 0 { lines.append("Comments on completed tasks stay in Todoist.") }
        if done.unread > 0 { lines.append("\(n(done.unread, "completed task")) could not be read.") }
        if let counted = done.todoistCount, counted != done.read {
            lines.append("Todoist counts \(n(counted, "completed task")) in its active projects and \(number(done.read)) \(done.read == 1 ? "was" : "were") read: its count covers active projects only, so the two can differ.")
        }
        return lines
    }

    /// Why a read stopped, in a few words.
    static func why(_ stop: TodoistCompletedListing.Stop) -> String {
        switch stop {
        case .cancelled: "you stopped it"
        case .toldToWait: "Todoist asked HITList to wait"
        case .failed(let reason): reason
        case .ceiling: "HITList reads at most \(TodoistCompleted.number(TodoistCompleted.ceiling)) at a time"
        }
    }

    /// The copy's lines about completed tasks.
    func completedLeftBehind(_ done: CompletedReport) -> [String] {
        var lines = ["Completed tasks read: \(done.read)", "Completed tasks to come: \(completed.count)"]
        if let counted = done.todoistCount { lines.append("Todoist's count of completed tasks (active projects): \(counted)") }
        if let stop = done.stop { lines.append("The read stopped part way: \(TodoistPlan.why(stop))") }
        if done.repeatCompletions > 0 { lines.append("Completions of repeating tasks, with no date and no repeat: \(done.repeatCompletions)") }
        if done.repeatsListed == 0, done.accountRepeats { lines.append("Past completions of repeating tasks: none listed by Todoist") }
        if done.withoutGroup > 0 { lines.append("Completed tasks without a Group: \(done.withoutGroup)") }
        if done.alreadyHere > 0 { lines.append("Completed tasks already here: \(done.alreadyHere)") }
        if done.deletedHereSince > 0 { lines.append("Completed tasks deleted here since, not brought again: \(done.deletedHereSince)") }
        if done.stillOpen > 0 { lines.append("Completed and reopened in Todoist, open there now: \(done.stillOpen)") }
        if done.completedAgain > 0 { lines.append("Completed more than once, brought once: \(done.completedAgain)") }
        if done.servedTwice > 0 { lines.append("Listed twice by Todoist, read once: \(done.servedTwice)") }
        if done.deletedInTodoist > 0 { lines.append("Completed tasks deleted in Todoist, left there: \(done.deletedInTodoist)") }
        if !done.labelsNotHere.isEmpty { lines.append("Labels completed tasks wear that are not here: \(done.labelsNotHere.joined(separator: ", "))") }
        if done.clampedTitles > 0 { lines.append("Completed tasks' titles shortened: \(done.clampedTitles)") }
        if done.clampedNotes > 0 { lines.append("Completed tasks' descriptions shortened: \(done.clampedNotes)") }
        if done.read > 0 { lines.append("Comments on completed tasks, left in Todoist") }
        if done.unread > 0 { lines.append("Completed tasks that could not be read: \(done.unread)") }
        if !done.broughtOpenTitles.isEmpty {
            lines.append("")
            lines.append("Completed in Todoist since they were brought open (here as you left them):")
            lines += done.broughtOpenTitles.map { "- \($0)" }
        }
        return lines
    }
}

// MARK: - Decoding

private struct CompletedPage: Decodable {
    var items: Lossy<TodoistCompletedEntry>
    var nextCursor: String?
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        items = try c.decode(Lossy<TodoistCompletedEntry>.self, forKey: AnyKey("items"))
        nextCursor = c.flexibleString("next_cursor")
    }
}

extension TodoistCompletedEntry: Decodable {
    /// An entry with no `completed_at` it can read is not a completion it can keep: it does not decode, and is counted.
    public init(from decoder: Decoder) throws {
        let item = try TodoistAccount.Item(from: decoder)
        let c = try decoder.container(keyedBy: AnyKey.self)
        let text = try c.required("completed_at")
        guard let at = TodoistCompleted.moment(text) else {
            throw DecodingError.dataCorruptedError(forKey: AnyKey("completed_at"), in: c, debugDescription: "not a moment")
        }
        self.init(item: item, completedAtText: text, completedAt: at, addedAt: c.flexibleString("added_at").flatMap(TodoistCompleted.moment))
    }
}
