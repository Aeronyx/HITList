import Foundation

// Brief 188: a Todoist account's completed tasks, read from the unified API v1's completed listing,
// `GET https://api.todoist.com/api/v1/tasks/completed/by_completion_date` (tasks.md, read on 2026-12-02):
//   - `since` (inclusive) and `until` (exclusive), required, a window of "up to 3 months";
//   - `limit` (default 50; pagination.md: at most 200) and `cursor` (the answer's `next_cursor`, sent with the same
//     parameters; omitted or null on the last page; "items to appear twice or be skipped" when data changes meanwhile);
//   - `workspace_id` narrows it to a team workspace;
//   - the answer is `{"items": [<a task object>], "next_cursor": "…"}` (`TasksCompletedDateResponse`; `next_cursor`
//     "Omitted when there is no next page"). The task object (`ItemSyncView`) is the one the sync read gives, with
//     `added_at`, `completed_at`, `completed_by_uid` and `completed_count` ("Increments on every completion, including
//     recurring occurrences"); its `id` is the task's own, not the completion's, and `note_count` is "Deprecated: only
//     returns 0" (comments are not in it). The documentation's own example has `checked: false` and a `parent_id` equal
//     to its `id`: neither is relied on.
// Whether a repeating task's past occurrences are listed, and with what `due`, the documentation does not say (U1 of
// the API review, round 39). Whatever comes is read: an entry whose due repeats, or whose task is open in the account
// and repeats, is one completion, unique by its task's id and its moment, so the open task's id never hides it.
//
// Reading is lenient, as the sync read is: an entry that will not decode is counted (`unread`) and the rest are read.

/// One completed task as Todoist lists it.
public struct TodoistCompletedEntry: Equatable, Sendable {
    /// The task as it was listed: content, description, priority, labels, due, deadline, duration, project, section,
    /// parent, assignee. Its `checked` is not relied on (the documentation's example writes `false`).
    public var item: TodoistAccount.Item
    /// `completed_at` as Todoist wrote it.
    public var completedAtText: String
    /// The moment it was completed, fractions of a second kept.
    public var completedAt: Date
    /// `added_at`: when it was added to Todoist.
    public var addedAt: Date?
    /// `completed_by_uid`: who completed it (API review 1: someone else's completion is not his record).
    public var completedByUID: String?
    /// `completed_count`: the task's completions in all, repeat occurrences included (API review 2).
    public var completedCount: Int?

    public init(item: TodoistAccount.Item, completedAtText: String, completedAt: Date, addedAt: Date? = nil,
                completedByUID: String? = nil, completedCount: Int? = nil) {
        self.item = item
        self.completedAtText = completedAtText
        self.completedAt = completedAt
        self.addedAt = addedAt
        self.completedByUID = completedByUID
        self.completedCount = completedCount
    }

    /// One completion of a task that repeats, as far as the entry itself says (its due repeats). The planner also asks
    /// the account: an entry listed with no repeating due whose task is open there and repeats is one too.
    public var isRepeatCompletion: Bool { item.due?.isRecurring == true }

    /// The same completion (rule 15) and what the record remembers every completion by (rule 12): the task's id and its
    /// moment, to the second.
    public var momentKey: String { "\(item.id)@\(TodoistCompleted.second(of: completedAt))" }

    /// What the record remembers a completion by (rule 12): its moment key always, and for a task that did not repeat
    /// its id alone as well, so that task is one task however often it is listed.
    public func keys(repeats: Bool) -> [String] { repeats ? [momentKey] : [momentKey, item.id] }
}

/// What one read of the completed listing brought: its entries (each completion once), what could not be read, and
/// why it stopped, when it did not reach the account's first day.
public struct TodoistCompletedListing: Equatable, Sendable {
    /// Why a read stopped before the account's first day. A stopped read may still be imported: the record of ids makes
    /// a later connection bring only the rest, where a later connection can (`laterBringsRest`).
    public enum Stop: Equatable, Sendable {
        /// The person stopped it.
        case cancelled
        /// Todoist asked HITList to wait longer than it waits (`TodoistCompleted.longestWait`), or too many times.
        case toldToWait
        /// A request failed for a while (no network, a server's trouble); the words are the client's few.
        case failed(String)
        /// Todoist refused a request and would refuse it again (API review 3); the words are the client's few.
        case refused(String)
        /// `TodoistCompleted.ceiling` entries were read.
        case ceiling
        /// More requests than a read of this account can need (API review 4): a listing that does not end.
        case requestCeiling

        /// Whether connecting again later can bring what this read did not reach.
        public var laterBringsRest: Bool {
            switch self {
            case .cancelled, .toldToWait, .failed: true
            case .refused, .ceiling, .requestCeiling: false
            }
        }
    }

    /// Each completion once, in the order read.
    public private(set) var entries: [TodoistCompletedEntry] = []
    /// Entries that would not decode.
    public var unread = 0
    /// The same completion served again (a page boundary served twice): read once.
    public var servedTwice = 0
    /// Nil: the read reached the account's first day.
    public var stop: Stop?
    /// Windows the listing did not finish (a cursor served again, or pages that brought nothing new): partial there
    /// (API review 5).
    public var windowsCut = 0
    /// Team workspaces whose listing Todoist refused: skipped, the rest read (API review 6).
    public var workspacesSkipped = 0
    private var seen = Set<String>()
    /// Entries that would not decode, by their id and moment where they have them: one served on two pages is one.
    private var unreadSeen = Set<String>()

    public init() {}

    public var count: Int { entries.count }
    public var reachedCeiling: Bool { entries.count + unread >= TodoistCompleted.ceiling }

    /// Adds one page of the listing and returns its next cursor (nil on the last page) and how many completions it
    /// brought that were not read before. Throws `notTodoist` when the page is not that shape. Entries past the ceiling
    /// are not taken.
    @discardableResult
    public mutating func add(page data: Data) throws -> (cursor: String?, new: Int, served: Int) {
        let page: CompletedPage
        do { page = try JSONDecoder().decode(CompletedPage.self, from: data) } catch { throw TodoistAccount.ReadError.notTodoist }
        // An entry here is a completion whatever its `checked` says: one that will not decode is never a removal (as the
        // sync read takes an id with `checked` or `is_deleted` alone), it is unread, once even when served twice.
        let before = entries.count
        for slot in page.items {
            if let entry = slot.entry {
                guard !reachedCeiling else { break }
                add(entry)
            } else if slot.unreadKey.map({ unreadSeen.insert($0).inserted }) ?? true {
                unread += 1
            }
        }
        let cursor = page.nextCursor.flatMap { $0.isEmpty ? nil : $0 }
        return (cursor, entries.count - before, page.items.count)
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

/// How far a read of the completed listing has got, for the card (API review 2, E): read so far, or waiting as Todoist
/// asked.
public enum TodoistCompletedProgress: Equatable, Sendable {
    case read(Int)
    case waiting(seconds: Int, read: Int)
}

public enum TodoistCompleted {
    /// The widest window the import asks for: 89 days, the fewest days three calendar months can hold (from 1 February in
    /// a common year). A choice: "up to 3 months" is not given in days (U6), and a window Todoist refuses is halved.
    public static let windowDays = 89
    /// The first window ends this far ahead of the device's clock: a completion may be dated up to 24 hours ahead
    /// (sync/tasks.md, `date_completed`), and a device's clock may be behind (API review 7).
    public static let ahead: TimeInterval = 86_400
    /// Entries in one page (pagination.md: at most 200).
    public static let pageSize = 200
    /// The endpoint's own default page, asked for when 200 is refused (API review 3).
    public static let defaultPageSize = 50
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
    /// moment, fractions kept. A written offset is honoured, a lowercase "z" too (RFC 3339). A time written with no zone
    /// is taken as UTC: a choice, the documentation writes every moment with one.
    public static func moment(_ text: String) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespaces).uppercased()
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

    /// The windows to ask for, newest first: `until` (exclusive) of the first is a day ahead of `now`, each reaches
    /// `windowDays` back, and the last reaches past `firstDay` (a day before the account began, or `earliest`).
    public static func windows(now: Date, joinedAt: Date?) -> [(since: Date, until: Date)] {
        let floor = joinedAt.map { $0.addingTimeInterval(-86_400) } ?? earliest
        var out: [(Date, Date)] = []
        var until = now.addingTimeInterval(ahead)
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
            // API review 3: "connecting again later brings the rest" only where it would.
            let tail = stop.laterBringsRest ? "what was read can be imported now, and connecting again later brings the rest."
                : "what was read can be imported now."
            lines.append("The read stopped after \(n(done.read, "completed task")) (\(TodoistPlan.why(stop))): " + tail)
        }
        if done.windowsCut > 0 {
            let w = done.windowsCut
            lines.append("Todoist’s listing repeated itself in \(w == 1 ? "one" : number(w)) of the three-month spans read, so completed tasks there may be missing.")
        }
        if done.workspacesSkipped > 0 {
            let w = done.workspacesSkipped
            lines.append("Todoist would not list the completed tasks of \(n(w, "team workspace")): \(w == 1 ? "they stay" : "theirs stay") in Todoist.")
        }
        if done.planLimitsCompleted {
            lines.append("Todoist says this account’s plan does not open its completed tasks archive, which may limit what it listed.")
        }
        let coming = completed.count
        lines.append(coming == 0 ? "No completed task will come." : "\(n(coming, "completed task")) will come.")
        // Data review 1: with a record here, only completed tasks come; what else is new waits for the switch off.
        if done.completedOnly {
            var parts: [String] = []
            if done.openTasksNew > 0 { parts.append(n(done.openTasksNew, "open task")) }
            if done.groupsNew > 0 { parts.append(n(done.groupsNew, "Group")) }
            if done.labelsNew > 0 { parts.append(n(done.labelsNew, "label")) }
            if done.filtersNew > 0 { parts.append(n(done.filtersNew, "filter")) }
            if !parts.isEmpty {
                let one = done.openTasksNew + done.groupsNew + done.labelsNew + done.filtersNew == 1
                let list = parts.count == 1 ? parts[0] : parts.dropLast().joined(separator: ", ") + " and " + parts[parts.count - 1]
                lines.append("\(list) \(one ? "is" : "are") new in Todoist since your first import: switch completed tasks off to bring \(one ? "it" : "them").")
            }
            // Data review, second reading: already there at the first import (matched by title to tasks of his then):
            // switching off does not bring them either.
            if done.openAlreadyThere > 0 {
                let m = done.openAlreadyThere
                lines.append("\(n(m, "open task")) \(m == 1 ? "was" : "were") already in Todoist when you last imported with an earlier version of HITList and \(m == 1 ? "stays as it is" : "stay as they are"): “Copy what can’t come across” lists \(m == 1 ? "it" : "them").")
            }
        }
        // API review 2: one line that shows whether a plan cut the history and whether the read reached the account's
        // first day (U10, U11).
        if let oldest = done.oldest { lines.append("The oldest completion Todoist listed is from \(TodoistPlan.longDay(oldest, calendar: done.calendar)).") }
        if done.repeatCompletions > 0 {
            let r = done.repeatCompletions
            lines.append("\(number(r)) of them \(r == 1 ? "is a completion" : "are completions") of a task that repeats: each comes on its own, with no date and no repeat.")
        }
        // What Todoist listed of repeats, beside what it counts (API review 2): one line, never two that disagree.
        if let counted = done.todoistRepeatCount, counted > done.repeatsListed {
            lines.append("Todoist counts \(n(counted, "completion")) of your repeating tasks and listed \(number(done.repeatsListed)): Todoist did not list the other \(number(counted - done.repeatsListed)).")
        } else if done.todoistRepeatCount == nil, done.accountRepeats, done.repeatsListed == 0 {
            lines.append("Todoist listed no past completions of your repeating tasks: those stay in Todoist.")
        }
        if done.byOthers > 0 {
            let o = done.byOthers
            lines.append("\(n(o, "task")) completed by someone else in Todoist \(o == 1 ? "stays" : "stay") there: HITList keeps your own record.")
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

    /// "12 Mar 2019": a day with its year, always.
    static func longDay(_ date: Date, calendar: Calendar) -> String {
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        let p = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(p.day ?? 1) \(months[max(0, min(11, (p.month ?? 1) - 1))]) \(p.year ?? 0)"
    }

    /// Why a read stopped, in a few words.
    static func why(_ stop: TodoistCompletedListing.Stop) -> String {
        switch stop {
        case .cancelled: "you stopped it"
        case .toldToWait: "Todoist asked HITList to wait"
        case .failed(let reason), .refused(let reason): reason
        case .ceiling: "HITList reads at most \(TodoistCompleted.number(TodoistCompleted.ceiling)) at a time"
        case .requestCeiling: "Todoist’s listing did not come to an end"
        }
    }

    /// The copy's lines about completed tasks.
    func completedLeftBehind(_ done: CompletedReport) -> [String] {
        var lines = ["Completed tasks read: \(done.read)", "Completed tasks to come: \(completed.count)"]
        if let oldest = done.oldest { lines.append("Oldest completion listed: \(TodoistPlan.longDay(oldest, calendar: done.calendar))") }
        if let counted = done.todoistCount { lines.append("Todoist's count of completed tasks (active projects): \(counted)") }
        if let stop = done.stop { lines.append("The read stopped part way: \(TodoistPlan.why(stop))") }
        if done.repeatCompletions > 0 { lines.append("Completions of repeating tasks, with no date and no repeat: \(done.repeatCompletions)") }
        if let counted = done.todoistRepeatCount {
            lines.append("Completions of repeating tasks: Todoist counts \(counted), listed \(done.repeatsListed)")
        } else if done.repeatsListed == 0, done.accountRepeats {
            lines.append("Past completions of repeating tasks: none listed by Todoist")
        }
        if done.byOthers > 0 { lines.append("Completed by someone else, left in Todoist: \(done.byOthers)") }
        if done.windowsCut > 0 { lines.append("Spans of the listing cut short (it repeated itself): \(done.windowsCut)") }
        if done.workspacesSkipped > 0 { lines.append("Team workspaces whose completed tasks Todoist would not list: \(done.workspacesSkipped)") }
        if done.planLimitsCompleted { lines.append("Todoist's plan: no completed tasks archive") }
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
    /// One place in the list: the entry, or what names one that would not decode (its id and moment, when it has them).
    struct Slot: Decodable {
        var entry: TodoistCompletedEntry?
        var unreadKey: String?
        init(from decoder: Decoder) throws {
            if let entry = try? TodoistCompletedEntry(from: decoder) {
                self.entry = entry
            } else if let c = try? decoder.container(keyedBy: AnyKey.self), let id = c.flexibleString("id") {
                unreadKey = id + "@" + (c.flexibleString("completed_at") ?? "")
            }
        }
    }

    var items: [Slot]
    var nextCursor: String?
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        // API review 11: the response schema requires nothing. An empty object is an empty page; anything else without
        // the list is not this listing's answer.
        if c.allKeys.isEmpty {
            items = []
            nextCursor = nil
            return
        }
        items = try c.decode([Slot].self, forKey: AnyKey("items"))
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
        self.init(item: item, completedAtText: text, completedAt: at, addedAt: c.flexibleString("added_at").flatMap(TodoistCompleted.moment),
                  completedByUID: c.flexibleString("completed_by_uid").flatMap { $0.isEmpty ? nil : $0 },
                  completedCount: c.flexibleInt("completed_count"))
    }
}
