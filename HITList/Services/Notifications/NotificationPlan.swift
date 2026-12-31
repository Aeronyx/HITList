import Foundation
import HITListCore

/// The pending notification set the system should hold at a given moment. Pure, so it is testable
/// without `UNUserNotificationCenter`; `NotificationScheduler` turns `requests` into system requests
/// and applies `diff(pending:)` so the pending set never drops to zero mid-update.
struct NotificationPlan: Equatable {
    /// The fields of a `TaskItem` the plan reads.
    struct Item: Equatable {
        var id: UUID
        var title: String
        var projectName: String?
        var priority: Priority
        var dueDate: Date?
        var hasDueTime: Bool
        var isCompleted: Bool
        /// Distinguishes "set up before it was due" (a missed reminder) from "entered already late".
        var updatedAt: Date
        /// Minutes before the due time to remind ("!15mb"); nil or 0 reminds at the due time.
        var reminderOffsetMinutes: Int? = nil
        /// A reminder at a moment of its own ("!15m", brief 48), independent of the due time; nil for none.
        var reminderDate: Date? = nil
        /// A Flipboard switch (brief 72): none of today's tasks unless it opted in ("Overdue becomes task"); then one
        /// of today's once it is due, whatever its date, never overdue (the badge and the morning summary as Today
        /// shows them, brief 64).
        var isSwitch = false
        /// "Overdue becomes task", the switch's own or its Switchboard's.
        var switchOptedIn = false
        /// The clock of the Switchboard a switch is on; nil for a loose switch.
        var switchboard: SwitchboardSchedule? = nil
        /// The day a switch was due and left undone, when `dueDate` here is its time today (`init(_:now:calendar:)`): since then it is
        /// one of today's tasks, whatever the hour.
        var leftUndone: Date? = nil

        /// The offset in seconds, never negative.
        var offset: TimeInterval { TimeInterval(max(0, reminderOffsetMinutes ?? 0) * 60) }

        /// When the reminder is meant to go off: the due time minus the offset.
        var remindAt: Date? { dueDate.map { $0.addingTimeInterval(-offset) } }

        /// Whether the task's time (or the default reminder's minutes before it) reminds (brief 214): with an offset of
        /// its own, 0 ("at the time of the task") included, always; with none, only while Settings → Reminders →
        /// "Tasks with a time" is on (`everyTimedTask`). A Flipboard switch's time is its reminder (the supervisor's
        /// ruling on brief 214: a switch's card sets no reminder of its own), so a timed switch reminds either way, at
        /// its time, or the default reminder before it while "Tasks with a time" is on, as before 0.9.23. A reminder
        /// moment of its own (`reminderDate`) is apart: it reminds either way.
        func remindsAtItsTime(everyTimedTask: Bool) -> Bool {
            everyTimedTask || reminderOffsetMinutes != nil || isSwitch
        }

        /// Settings' default reminder applied: a task with no offset of its own (nil) takes `minutes`;
        /// a task's own offset wins, including an explicit 0 ("at the due time").
        func withDefaultOffset(_ minutes: Int) -> Item {
            guard reminderOffsetMinutes == nil, minutes > 0 else { return self }
            var copy = self
            copy.reminderOffsetMinutes = minutes
            return copy
        }
    }

    struct Request: Equatable {
        enum Kind: Equatable {
            /// Fires at the reminder time: the due time, or the offset before it.
            case due
            /// The offset time had already passed when it was planned but the due time hasn't (it was
            /// added or synced in inside the offset window); fires immediately, once.
            case early
            /// Became due within `lateGrace` without this device having scheduled it (it synced in
            /// late, or reminders were off); fires immediately.
            case overdue
            /// Stands in for the tasks the limit cut off.
            case summary
            /// Settings' daily summary of today's and overdue tasks (`summaryRequest(tasks:at:now:)`).
            case morningSummary
            /// The task's own reminder moment (`Item.reminderDate`, "!15m"), beside any due-time one. Fires at
            /// that moment, or now (once) if it synced in less than `lateGrace` after it.
            case reminder
            /// The icon's number at a moment it changes by itself (`BadgePlan`): nothing to read, no sound.
            case badge
        }

        let identifier: String
        let kind: Kind
        let taskID: UUID?
        let title: String
        let body: String
        /// When to deliver; for `.early` and `.overdue` it is `now`, meaning immediately.
        let triggerDate: Date
        let dueDate: Date?
        /// Stored in the request's userInfo; a different value means the request must be replaced.
        let fingerprint: String
        /// The moment the reminder stands for (`Item.remindAt`); the due time when there is no offset.
        var reminderDate: Date? = nil
        /// A capture's late reminder (`Arrival`) is remembered under its arrival, not its moment.
        var ledgerOverride: String? = nil
        /// The ledger keys of the task's own reminder moments this due-time request stands in for (one banner for one
        /// moment), recorded with its own (round 37, brief 181). Not in the fingerprint.
        var standsFor: [String] = []
        /// `.badge`: the number the icon shows from then on.
        var badge: Int? = nil
        /// `.badge`: `triggerDate` is an hour on the wall (midnight), not a moment: it comes at that hour wherever the iPhone is.
        var isWallClock = false

        /// Remembers that this task's reminder for this moment was scheduled, so it is never repeated.
        /// Without an offset that is the due time, as in build 1.
        var ledgerKey: String? {
            if let ledgerOverride { return ledgerOverride }
            guard let taskID, let at = reminderDate ?? dueDate else { return nil }
            if kind == .reminder { return NotificationPlan.reminderLedgerKey(taskID: taskID, at: at) }
            return NotificationPlan.ledgerKey(taskID: taskID, dueDate: at)
        }
    }

    struct Diff: Equatable {
        var add: [Request]
        var remove: [String]
    }

    /// iOS keeps at most 64 pending requests per app; 60 leaves room for the summary and headroom.
    static let defaultLimit = 60
    static let horizonDays = 14
    static let lateGrace: TimeInterval = 60 * 60
    static let summaryIdentifier = "HITList.summary"
    /// A "from now" reminder's identifier is its task's id with this after it, so it never replaces the task's
    /// due-time request (the bare id).
    static let reminderSuffix = ".reminder"

    /// In delivery order; at most `limit` task requests, then the summary if any were cut.
    let requests: [Request]
    /// Tasks left out by the limit.
    let droppedCount: Int

    /// One reminder that goes out, and when.
    private struct Candidate {
        let item: Item
        /// The task's due time; nil only for a `.reminder` on an undated task.
        let due: Date?
        let remindAt: Date
        let kind: Request.Kind
        /// `remindAt` for `.due` and an on-time `.reminder`; `now` for the ones that go out immediately.
        let fireDate: Date
        /// A `.reminder` going out late (it synced in after its moment).
        var isLate = false
        /// A capture's late reminder (`Arrival`): its ledger key.
        var ledgerOverride: String? = nil
    }

    /// `alreadyScheduled` holds the `ledgerKey`s this device has scheduled before; a task whose
    /// reminder was among them already fired (or was due to) and is not announced again.
    ///
    /// A reminder goes out at `due − offset`, never in the past: if that moment has passed but the due
    /// time hasn't, it goes out now (once); if both have passed, the late-grace rule applies.
    ///
    /// `defaultOffsetMinutes` (Settings → Reminders → Default reminder) applies to tasks whose
    /// `reminderOffsetMinutes` is nil (`Item.withDefaultOffset`).
    ///
    /// A task's own reminder moment (`Item.reminderDate`, "!15m") is a request of its own beside the due-time
    /// one (brief 48), dated or not, within the same horizon and limit; it goes out at that moment, never
    /// repeats, and follows the late rule (set before its moment, missed by less than `lateGrace`: now, once).
    ///
    /// `everyTimedTask` is Settings → Reminders → "Tasks with a time" (brief 214): off, a task's time reminds only when
    /// the task has an offset of its own ("!30mb", "!At time of task") or is a Flipboard switch (`remindsAtItsTime`), and a task with a time and
    /// nothing more gets no request; its reminder moment, if it has one, goes out as a request of its own. The scheduler
    /// always passes the setting; the default here is the plan as it was before the setting, which the plan's own tests
    /// read.
    static func make(tasks: [Item], now: Date, limit: Int = defaultLimit, alreadyScheduled: Set<String> = [],
                     defaultOffsetMinutes: Int = 0, calendar: Calendar = .current,
                     arrivals: [UUID: Arrival] = [:], everyTimedTask: Bool = true) -> NotificationPlan {
        let horizon = calendar.date(byAdding: .day, value: horizonDays, to: now)!
        let earliest = now.addingTimeInterval(-lateGrace)
        // A capture's task, made by the Stream ring's inbox from words said before it arrived (round 3, finding 1): a
        // moment that fell between the words and the arrival goes off now, once (its own ledger key), however long it
        // waited in the relay; only while the task is as it arrived. Every other task is planned as before.
        func arrival(of item: Item) -> Arrival? {
            guard let arrival = arrivals[item.id], item.updatedAt <= arrival.arrivedAt,
                  now.timeIntervalSince(arrival.arrivedAt) < lateGrace else { return nil }
            return arrival
        }
        /// `announced`: this moment already went out the ordinary way.
        func onArrival(_ item: Item, moment: Date, due: Date?, remindAt: Date, kind: Request.Kind, announced: Bool) -> Candidate? {
            guard let arrival = arrival(of: item), arrival.saidAt < moment else { return nil }
            let key = arrivalLedgerKey(taskID: item.id, moment: moment, arrivedAt: arrival.arrivedAt)
            guard !alreadyScheduled.contains(key), !announced else { return nil }
            return Candidate(item: item, due: due, remindAt: remindAt, kind: kind, fireDate: now, isLate: kind == .reminder,
                             ledgerOverride: key)
        }
        // The due-time moments this device scheduled (`<id>@<seconds>`), by task, to know a moment one of them stood in for.
        var dueKeyMoments: [String: [Int]] = [:]
        for key in alreadyScheduled {
            let parts = key.split(separator: "@")
            guard parts.count == 2, UUID(uuidString: String(parts[0])) != nil, let at = Int(parts[1]) else { continue }
            dueKeyMoments[String(parts[0]), default: []].append(at)
        }
        let reminders = tasks.compactMap { item -> Candidate? in
            guard !item.isCompleted, let at = item.reminderDate, at < horizon else { return nil }
            if at > now { return Candidate(item: item, due: item.dueDate, remindAt: at, kind: .reminder, fireDate: at) }
            // Gone out already: its own request, or a due-time request at the same moment (`isSameMoment`) that stood in for
            // it, whatever the task's time or Settings' default is now (round 37, brief 181). A moment the due request
            // stands in for records its own key besides (`Request.standsFor`); this reads a 0.9.19 ledger too.
            let announced = alreadyScheduled.contains(reminderLedgerKey(taskID: item.id, at: at))
                || (dueKeyMoments[item.id.uuidString] ?? []).contains { isSameMoment(Date(timeIntervalSince1970: TimeInterval($0)), at) }
            guard at >= earliest, item.updatedAt < at, !announced else {
                return onArrival(item, moment: at, due: item.dueDate, remindAt: at, kind: .reminder, announced: announced)
            }
            return Candidate(item: item, due: item.dueDate, remindAt: at, kind: .reminder, fireDate: now, isLate: true)
        }
        let dueCandidates = tasks
            .filter { $0.remindsAtItsTime(everyTimedTask: everyTimedTask) }
            .map { $0.withDefaultOffset(defaultOffsetMinutes) }
            .compactMap { item -> Candidate? in
                guard !item.isCompleted, item.hasDueTime, let due = item.dueDate, due < horizon else { return nil }
                let remindAt = due.addingTimeInterval(-item.offset)
                let key = ledgerKey(taskID: item.id, dueDate: remindAt)
                if remindAt > now {
                    return Candidate(item: item, due: due, remindAt: remindAt, kind: .due, fireDate: remindAt)
                }
                // The task's own reminder moment, at this moment, already went out as a request of its own (brief 214,
                // review A3: "Call mom 5pm !5pm" rang at 5 while Tasks with a time was off, which then came on): one
                // moment, one banner.
                let ownMomentRang = item.reminderDate.map { at in
                    (isSameMoment(at, remindAt) || isSameMoment(at, due))
                        && alreadyScheduled.contains(reminderLedgerKey(taskID: item.id, at: at))
                } ?? false
                if due > now {
                    // Inside the offset window: remind now, unless this reminder already went out.
                    guard !alreadyScheduled.contains(key), !ownMomentRang else { return nil }
                    return Candidate(item: item, due: due, remindAt: remindAt, kind: .early, fireDate: now)
                }
                // Late: only if it was set up before it was due (an edit made after the due time means the
                // user knows) and no reminder for this due time was ever scheduled here.
                guard due >= earliest, item.updatedAt < due, !alreadyScheduled.contains(key),
                      !alreadyScheduled.contains(ledgerKey(taskID: item.id, dueDate: due)), !ownMomentRang else {
                    // A capture said before it was due, arriving after: as a task typed when it was said would have
                    // reminded by now (at the due time, or inside the offset), it goes off on arrival.
                    return onArrival(item, moment: due, due: due, remindAt: remindAt, kind: .overdue,
                                     announced: alreadyScheduled.contains(key)
                                        || alreadyScheduled.contains(ledgerKey(taskID: item.id, dueDate: due)) || ownMomentRang)
                }
                return Candidate(item: item, due: due, remindAt: remindAt, kind: .overdue, fireDate: now)
            }
        // A reminder moment that is the due-time reminder's own moment (`isSameMoment`: "Call mom 5pm !5pm", "Standup every
        // weekday at 9am !9am", Later on the hour, "!60mb" beside a moment at its minute, a snooze's seconds) goes out as
        // that one request: one banner (the second review of brief 175). Asked of the task, not of this pass's due
        // candidates (round 37, brief 181): once the due request is spent and gone, the moment is still its, so a later
        // pass never rings it again. The due request records the moment's own key too, so a later change of Settings'
        // default, which moves the due-time moment away, does not make it a late moment of its own.
        func dueMoment(of item: Item) -> Date? {
            // A task whose time does not remind has no due-time request to stand for its moment (brief 214).
            guard item.remindsAtItsTime(everyTimedTask: everyTimedTask) else { return nil }
            let item = item.withDefaultOffset(defaultOffsetMinutes)
            guard !item.isCompleted, item.hasDueTime, let due = item.dueDate, due < horizon else { return nil }
            return due.addingTimeInterval(-item.offset)
        }
        var ownMoments: [Candidate] = []
        var standsFor: [UUID: [String]] = [:]
        for c in reminders {
            if let moment = dueMoment(of: c.item), isSameMoment(moment, c.remindAt) {
                standsFor[c.item.id, default: []].append(c.ledgerOverride ?? reminderLedgerKey(taskID: c.item.id, at: c.remindAt))
            } else {
                ownMoments.append(c)
            }
        }
        let candidates = (dueCandidates + ownMoments)
            .sorted { a, b in
                if a.fireDate != b.fireDate { return a.fireDate < b.fireDate }
                let aDue = a.due ?? a.remindAt, bDue = b.due ?? b.remindAt
                if aDue != bDue { return aDue < bDue }
                if a.item.priority != b.item.priority { return a.item.priority.rawValue < b.item.priority.rawValue }
                if a.item.title != b.item.title { return a.item.title < b.item.title }
                if a.item.id != b.item.id { return a.item.id.uuidString < b.item.id.uuidString }
                return a.kind == .reminder && b.kind != .reminder
            }

        let kept = candidates.prefix(max(0, limit))
        let dropped = candidates.dropFirst(max(0, limit))
        let zone = calendar.timeZone.identifier
        var requests = kept.map { c -> Request in
            if c.kind == .reminder { return reminderRequest(c, zone: zone) }
            let due = c.due ?? c.remindAt
            let overdue = c.kind == .overdue
            // A switch is due, however late its reminder is: never overdue (round 45).
            let body = self.body(projectName: c.item.projectName, priority: c.item.priority, overdue: overdue && !c.item.isSwitch)
            let title = self.title(c.item.title, due: due, remindAt: c.remindAt, now: now, overdue: overdue)
            var parts = [title, body, String(Int(due.timeIntervalSince1970)), zone, overdue ? "overdue" : "due"]
            // Without an offset the fingerprint is build 4's, so upgrading replaces nothing.
            if c.remindAt != due { parts.append(String(Int(c.remindAt.timeIntervalSince1970))) }
            return Request(identifier: c.item.id.uuidString, kind: c.kind, taskID: c.item.id,
                           title: title, body: body, triggerDate: c.fireDate, dueDate: due,
                           fingerprint: fingerprint(parts), reminderDate: c.remindAt, ledgerOverride: c.ledgerOverride,
                           standsFor: standsFor[c.item.id] ?? [])
        }
        if let first = dropped.first?.fireDate {
            let sameDay = dropped.filter { calendar.isDate($0.fireDate, inSameDayAs: first) }.count
            var body = "\(sameDay) more \(sameDay == 1 ? "task" : "tasks") due later today"
            if dropped.count > sameDay { body += " · \(dropped.count - sameDay) more after that" }
            requests.append(Request(
                identifier: summaryIdentifier, kind: .summary, taskID: nil, title: "More tasks due", body: body,
                triggerDate: max(first, now), dueDate: nil,
                fingerprint: fingerprint([body, String(Int(first.timeIntervalSince1970)), zone])))
        }
        return NotificationPlan(requests: requests, droppedCount: dropped.count)
    }

    /// A task's own reminder moment: its title, as a due-time reminder at the due time reads; the body as
    /// usual. It carries the due time (if any) so Complete knows which occurrence it was for.
    private static func reminderRequest(_ c: Candidate, zone: String) -> Request {
        let body = self.body(projectName: c.item.projectName, priority: c.item.priority, overdue: false)
        var parts = [c.item.title, body, String(Int(c.remindAt.timeIntervalSince1970)), zone, "reminder"]
        if let due = c.due { parts.append(String(Int(due.timeIntervalSince1970))) }
        if c.isLate { parts.append("late") }
        return Request(identifier: c.item.id.uuidString + reminderSuffix, kind: .reminder, taskID: c.item.id,
                       title: c.item.title, body: body, triggerDate: c.fireDate, dueDate: c.due,
                       fingerprint: fingerprint(parts), reminderDate: c.remindAt, ledgerOverride: c.ledgerOverride)
    }

    /// The task's title; "in 15 min · Haircut" when the reminder goes out ahead of the due time (the
    /// time left, rounded up to the minute, if it goes out late inside the offset window).
    static func title(_ title: String, due: Date, remindAt: Date, now: Date, overdue: Bool) -> String {
        guard !overdue, due > remindAt, due > now else { return title }
        let from = max(remindAt, now)
        let minutes = Int((due.timeIntervalSince(from) / 60).rounded(.up))
        guard minutes > 0 else { return title }
        return "in \(ReminderOffset.duration(minutes: minutes)) · \(title)"
    }

    /// "Work · P1" as in build 1; "Overdue · Work · P1" for a reminder that is already late.
    static func body(projectName: String?, priority: Priority, overdue: Bool) -> String {
        [overdue ? "Overdue" : nil, projectName, priority == .p4 ? nil : priority.shortName]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// `pending` maps each pending identifier to its stored fingerprint. Removes only identifiers the
    /// plan no longer wants and adds only new or changed requests (same identifier replaces in place).
    func diff(pending: [String: String]) -> Diff {
        let desired = Set(requests.map(\.identifier))
        let remove = pending.keys.filter { !desired.contains($0) }.sorted()
        let add = requests.filter { pending[$0.identifier] != $0.fingerprint }
        return Diff(add: add, remove: remove)
    }

    // MARK: - Ledger of scheduled (task, due time) pairs

    static func ledgerKey(taskID: UUID, dueDate: Date) -> String {
        "\(taskID.uuidString)@\(Int(dueDate.timeIntervalSince1970))"
    }

    /// A "from now" reminder's ledger key: apart from the due-time ones, so the two never stand in for each
    /// other even when they fall on the same moment. Pruned like them.
    static func reminderLedgerKey(taskID: UUID, at date: Date) -> String {
        "\(taskID.uuidString)\(reminderSuffix)@\(Int(date.timeIntervalSince1970))"
    }

    /// Two moments a banner shows as one: under a minute apart, either way (the supervisor's ruling, round 37). A clock
    /// reminder a whole minute before ("!4:59pm" on a 5:00 PM task) is a moment of its own.
    static func isSameMoment(_ a: Date, _ b: Date) -> Bool { abs(a.timeIntervalSince(b)) < 60 }

    /// Keeps only keys that can still matter: those due within `lateGrace` of `now` or later.
    static func prunedLedger(_ ledger: Set<String>, now: Date) -> Set<String> {
        let earliest = Int(now.addingTimeInterval(-lateGrace).timeIntervalSince1970)
        return ledger.filter { key in
            guard let at = key.split(separator: "@").last.flatMap({ Int($0) }) else { return false }
            return at >= earliest
        }
    }

    // MARK: - Delivered notifications

    /// A notification in Notification Center: its identifier and the moments its userInfo recorded.
    struct Delivered: Equatable {
        var identifier: String
        /// `NotificationScheduler.dueKey`.
        var dueDate: Date?
        /// `NotificationScheduler.reminderKey`: set on a "from now" reminder.
        var reminderDate: Date?
    }

    /// Delivered task notifications to clear from Notification Center: the task was completed, deleted,
    /// lost its time, or moved to another due time. `tasks` must include every incomplete timed task,
    /// not just the planned ones, so an overdue reminder still on screen for an open task stays.
    static func staleDelivered(_ delivered: [(identifier: String, dueDate: Date?)], tasks: [Item]) -> [String] {
        staleDelivered(delivered.map { Delivered(identifier: $0.identifier, dueDate: $0.dueDate) }, tasks: tasks)
    }

    /// `staleDelivered(_:tasks:)`, "from now" reminders included (brief 48): one stays while its task is open
    /// and still has that reminder moment; `tasks` must include every incomplete task with one.
    static func staleDelivered(_ delivered: [Delivered], tasks: [Item]) -> [String] {
        var live: [String: Date] = [:]
        var liveReminders: [String: Date] = [:]
        for item in tasks where !item.isCompleted {
            if item.hasDueTime, let due = item.dueDate { live[item.id.uuidString] = due }
            if let at = item.reminderDate { liveReminders[item.id.uuidString + reminderSuffix] = at }
        }
        return delivered.compactMap { note in
            if note.identifier.hasSuffix(reminderSuffix), UUID(uuidString: String(note.identifier.dropLast(reminderSuffix.count))) != nil {
                guard let at = liveReminders[note.identifier], let noteAt = note.reminderDate else { return note.identifier }
                return Int(at.timeIntervalSince1970) == Int(noteAt.timeIntervalSince1970) ? nil : note.identifier
            }
            guard UUID(uuidString: note.identifier) != nil else { return nil }  // the summary
            guard let due = live[note.identifier] else { return note.identifier }
            guard let noteDue = note.dueDate else { return nil }  // delivered by build 1, which stored no due time
            return Int(due.timeIntervalSince1970) == Int(noteDue.timeIntervalSince1970) ? nil : note.identifier
        }
    }

    /// FNV-1a, because `Hasher` is seeded per process and fingerprints must match across launches.
    static func fingerprint(_ parts: [String]) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in parts.joined(separator: "\u{1F}").utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }
}

extension NotificationPlan {
    /// A task the Stream ring's inbox made at `arrivedAt` from words said at `saidAt` (round 3, finding 1). Kept an hour
    /// (`lateGrace`) after it arrived.
    struct Arrival: Codable, Equatable {
        let taskID: UUID
        let saidAt: Date
        let arrivedAt: Date
    }

    static let arrivalsKey = "notifications.arrivals"

    /// Written by the inbox right after a capture's save, before the reschedule that save starts (2 s on) reads it.
    static func recordArrival(_ arrival: Arrival, defaults: UserDefaults = AppGroup.defaults) {
        var kept = arrivals(now: arrival.arrivedAt, defaults: defaults)
        kept[arrival.taskID] = arrival
        defaults.set(try? JSONEncoder().encode(kept.values.sorted { $0.arrivedAt < $1.arrivedAt }), forKey: arrivalsKey)
    }

    /// The arrivals of the last hour, by task.
    static func arrivals(now: Date, defaults: UserDefaults = AppGroup.defaults) -> [UUID: Arrival] {
        guard let data = defaults.data(forKey: arrivalsKey),
              let list = try? JSONDecoder().decode([Arrival].self, from: data) else { return [:] }
        return Dictionary(list.filter { now.timeIntervalSince($0.arrivedAt) < lateGrace }.map { ($0.taskID, $0) },
                          uniquingKeysWith: { _, last in last })
    }

    /// A capture's late reminder is remembered under its arrival, so the ledger keeps it as long as the arrival is kept
    /// (`prunedLedger` reads the time after the "@").
    static func arrivalLedgerKey(taskID: UUID, moment: Date, arrivedAt: Date) -> String {
        "\(taskID.uuidString).arrival\(Int(moment.timeIntervalSince1970))@\(Int(arrivedAt.timeIntervalSince1970))"
    }
}

extension NotificationPlan.Item {
    /// A timed switch reminds at its time as any timed task does (brief 72), whatever Settings → Reminders → "Tasks with
    /// a time" says (brief 214: a switch's time is its reminder). One on a Switchboard that was missed in
    /// an earlier board day is due again at this board day's time, so the plan reads that moment, not the old one; and so is a loose
    /// one that becomes a task and was left undone on an earlier day (round 45: it is today's every day, so at its time today).
    init(_ task: TaskItem, now: Date = Date(), calendar: Calendar = .current) {
        let isSwitch = Flipboard.isMember(task)
        let board = isSwitch ? task.filterSwitchboard : nil
        var due = task.dueDate
        if let board, task.hasDueTime {
            due = board.dueMoment(due: task.dueDate, hasTime: true, now: now, calendar: calendar)
        } else if isSwitch, task.hasDueTime, task.filterSwitchOptedIn, FlipboardSwitch.isOverdue(due: due, now: now, calendar: calendar) {
            due = FlipboardSwitch.today(at: due, now: now, calendar: calendar)
        }
        self.init(id: task.id, title: task.title, projectName: task.project?.name, priority: task.priorityValue,
                  dueDate: due, hasDueTime: task.hasDueTime, isCompleted: task.isCompleted,
                  updatedAt: task.updatedAt, reminderOffsetMinutes: task.reminderOffsetMinutes,
                  reminderDate: task.reminderDate, isSwitch: isSwitch, switchOptedIn: isSwitch && task.filterSwitchOptedIn,
                  switchboard: board, leftUndone: due == task.dueDate ? nil : task.dueDate)
    }
}
