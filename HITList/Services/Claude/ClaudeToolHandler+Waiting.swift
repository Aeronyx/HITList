import Foundation
import SwiftData
import HITListCore

/// A change that waited (ROUND-42: the relay keeps one for three days when no device answers) is done after whatever the person did
/// meanwhile, and their word is the later one (the review of round 42):
/// - What was changed since it was asked for is left as it is, and Claude is told. "Done" said of a daily task at ten, ticked by the
///   person at noon, ticked the next day's too when the phone woke at three.
/// - What is done to the rest is dated when it was asked for. The devices settle a field two of them changed by who changed it last
///   (`RecordMerge`), so dated when it was done it won over a later change on another device that this one had not heard of, and brought
///   back a task deleted there.
/// - A reminder that fell due on the way goes off when it comes, as one of the Stream ring's does.
/// - Of a description that is replaced there is no copy but the answer, and how a change that waited ended is told in a few words.
extension ClaudeToolHandler {
    /// The call is read and done as of `moment`, when Claude asked.
    mutating func wasAsked(at moment: Date, clock: Date = Date()) {
        (now, cameAt) = (moment, clock)
    }

    /// Of a call asked just now the relay despairs after a minute; one asked longer ago than this had to wait for a device.
    static let liveFor: TimeInterval = 120
    var hasWaited: Bool { cameAt.map { $0.timeIntervalSince(now) > Self.liveFor } ?? false }

    /// What a waiting change's answer has for the words it replaced: the relay tells 1,500 characters of it (`NEWS_LINE`), the task's
    /// own among them.
    static let roomAfterWaiting = 500

    /// Throws when one of these was changed after Claude asked. Their stamps are moved by every change there is, on any device.
    func checkIsAsItWas<Row: SharedIDModel>(_ rows: [Row]) throws {
        guard hasWaited, let changed = rows.map(\.updatedAt).max(), changed > now else { return }
        throw ToolError("This had to wait for HITList, and was asked for at \(ClaudeDates.moment(now, calendar: calendar)). It has been changed since, at "
            + "\(ClaudeDates.moment(changed, calendar: calendar)), so it was left as it is: look at it now, and ask again if this still holds.")
    }

    /// A task and those under it that Claude sees: what is done to it is done to them.
    func withSubtasks(_ task: TaskItem) -> [TaskItem] { [task] + (task.subtasks ?? []).filter(isVisible) }

    /// All that a change of a task may write to: itself, those under it, and the task it is under.
    func family(of task: TaskItem) -> [TaskItem] { [task] + (task.subtasks ?? []) + [task.parent].compactMap { $0 } }

    /// Does work on these. After a wait, what it wrote to is dated when it was asked for, and never before what it was dated already;
    /// and so is all it made, a Group or a label on the way too, or the next change that waited would take it for something done since.
    /// (`kept` saves it.)
    func asOfThen<Row: SharedIDModel, Result>(_ written: @autoclosure () throws -> [Row], _ work: () throws -> Result) throws -> Result {
        guard hasWaited else { return try work() }
        let rows = try written(), dates = rows.map(\.updatedAt), madeBefore = Set(context.insertedModelsArray.map(\.persistentModelID))
        let result = try work()
        for (row, date) in zip(rows, dates) where row.updatedAt > date { row.updatedAt = max(date, now) }
        for made in context.insertedModelsArray where !madeBefore.contains(made.persistentModelID) { (made as? any SharedIDModel)?.updatedAt = now }
        return result
    }

    /// A reminder this change gave the task, whose moment went by before it came ("in a minute", of a phone that took one to wake): it
    /// goes off now, and that is said.
    func remindIfMissed(_ task: TaskItem, gave: Bool) -> ClaudeAnswer.Fields {
        guard gave, let cameAt, !task.isCompleted else { return [:] }
        let before = task.reminderOffsetMinutes.flatMap { minutes in task.hasDueTime ? task.dueDate?.addingTimeInterval(-Double(minutes) * 60) : nil }
        guard [task.reminderDate, before].contains(where: { $0.map { $0 > now && $0 <= cameAt } ?? false }) else { return [:] }
        // As it is now: an arrival holds for a task nobody has changed after it.
        remindLate(NotificationPlan.Arrival(taskID: task.id, saidAt: now, arrivedAt: max(cameAt, task.updatedAt)))
        return ["reminder_late": "The moment of its reminder went by before this reached HITList: the user is notified now."]
    }
}
