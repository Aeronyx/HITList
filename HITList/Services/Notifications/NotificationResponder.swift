import Foundation
import UserNotifications
import SwiftData
import OSLog

extension Notification.Name {
    /// Posted on the main actor when the user taps a task notification's body.
    /// `userInfo[NotificationScheduler.taskIDKey]` is the task's `UUID`.
    static let openTask = Notification.Name("HITList.openTask")
    /// Posted on the main actor when the user taps the morning summary: show the Today screen.
    static let openToday = Notification.Name("HITList.openToday")
}

/// The `UNUserNotificationCenter` delegate: Complete and Snooze actions, taps, and foreground
/// presentation. The center holds its delegate weakly, so `NotificationScheduler` keeps the only
/// strong reference.
final class NotificationResponder: NSObject, UNUserNotificationCenterDelegate {
    static let categoryIdentifier = "TASK_DUE"
    static let completeAction = "COMPLETE"
    static let snoozeAction = "SNOOZE_1H"
    static let snoozeInterval: TimeInterval = 60 * 60
    /// The morning summary's category: no actions; tapping it opens the app on Today.
    static let summaryCategoryIdentifier = "summary"

    static var summaryCategory: UNNotificationCategory {
        UNNotificationCategory(identifier: summaryCategoryIdentifier, actions: [], intentIdentifiers: [], options: [])
    }

    private static let log = Logger(subsystem: "com.trammells.hitlist", category: "notifications")

    let container: ModelContainer

    init(container: ModelContainer) {
        self.container = container
    }

    /// Neither action opens the app: iOS launches it in the background to run them.
    static var category: UNNotificationCategory {
        UNNotificationCategory(
            identifier: categoryIdentifier,
            actions: [
                UNNotificationAction(identifier: completeAction, title: "Complete", options: []),
                UNNotificationAction(identifier: snoozeAction, title: "Snooze 1 hour", options: []),
            ],
            intentIdentifiers: [], options: [])
    }

    // Both delegate methods are the completion-handler forms, on purpose. The `async` forms let the compiler call the
    // system's handler from whatever thread the method ended on, and UIKit's handler for a response must run on the
    // main thread: off it, iOS 26 aborts the app (`-[UIApplication _performBlockAfterCATransactionCommitSynchronizes:]`),
    // which is what happened to every tapped reminder up to 0.9.11. So the handler is called here, by hand, on main.

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let options = Self.presentation(of: notification.request.identifier)
        Self.onMain { completionHandler(options) }
    }

    /// With HITList in front: a banner and its sound, or, for the icon's number at midnight, that alone.
    static func presentation(of identifier: String) -> UNNotificationPresentationOptions {
        NotificationPlan.isBadgeOnly(identifier) ? [.badge] : [.banner, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let content = response.notification.request.content
        respond(category: content.categoryIdentifier, action: response.actionIdentifier, userInfo: content.userInfo,
                completion: completionHandler)
    }

    /// Acts on a response and then calls `completion`, always on the main thread, whichever thread the system (or a
    /// test) called from. What the response says is read out here, so nothing of the system's crosses threads.
    func respond(category: String, action: String, userInfo: [AnyHashable: Any], completion: @escaping () -> Void) {
        let taskID = (userInfo[NotificationScheduler.taskIDKey] as? String).flatMap(UUID.init(uuidString:))
        let remindedDue = Self.remindedDue(in: userInfo), remindedAt = Self.remindedAt(in: userInfo)
        Task { @MainActor in
            if category == Self.summaryCategoryIdentifier {
                await self.openToday(action: action)
            } else {
                await self.handle(action: action, taskID: taskID, remindedDue: remindedDue, remindedAt: remindedAt)
            }
            completion()
        }
    }

    /// Runs `work` on the main thread: now if this is it, otherwise as soon as it is free.
    private static func onMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    /// The due time a reminder was scheduled for (`NotificationScheduler.dueKey`); nil for one delivered
    /// by build 1, which didn't store it.
    static func remindedDue(in userInfo: [AnyHashable: Any]) -> Date? {
        (userInfo[NotificationScheduler.dueKey] as? Double).map(Date.init(timeIntervalSince1970:))
    }

    /// The reminder moment a "from now" reminder was for (`NotificationScheduler.reminderKey`); nil for a
    /// due-time reminder.
    static func remindedAt(in userInfo: [AnyHashable: Any]) -> Date? {
        (userInfo[NotificationScheduler.reminderKey] as? Double).map(Date.init(timeIntervalSince1970:))
    }

    /// `remindedAt` is set for a "from now" reminder ("!15m", brief 48): Complete and Snooze then check that
    /// moment rather than the due time, and Snooze moves the reminder, not the task.
    @MainActor
    func handle(action: String, taskID: UUID?, remindedDue: Date? = nil, remindedAt: Date? = nil) async {
        guard let taskID else { return }  // the summary notification has no task
        switch action {
        case UNNotificationDefaultActionIdentifier:
            // Tapping a reminder opens its task: the shells take the request from `IntentRouter` (as a
            // Spotlight result does), even on a cold launch before any window exists.
            IntentRouter.shared.open(task: taskID)
            NotificationCenter.default.post(name: .openTask, object: nil, userInfo: [NotificationScheduler.taskIDKey: taskID])
        case Self.completeAction, Self.snoozeAction:
            let context = container.mainContext
            guard let task = Self.task(id: taskID, in: context) else {
                Self.log.info("\(action, privacy: .public): task no longer exists")
                return
            }
            let changed: Bool
            if let remindedAt {
                changed = action == Self.completeAction
                    ? Self.complete(task, remindedAt: remindedAt, in: context)
                    : Self.snooze(task, now: Date(), remindedAt: remindedAt, in: context)
            } else {
                changed = action == Self.completeAction
                    ? Self.complete(task, remindedDue: remindedDue, in: context)
                    : Self.snooze(task, now: Date(), remindedDue: remindedDue, in: context)
            }
            Self.log.info("\(action, privacy: .public) \(changed ? "handled" : "left alone: the task is done or has moved since this reminder", privacy: .public)")
            // Also clears a stale reminder from Notification Center (`NotificationPlan.staleDelivered`).
            await NotificationScheduler.reschedule(context: context, reason: "action")
        default:
            break
        }
    }

    /// The morning summary was tapped. The system brings the app to the front, and the shell on show
    /// switches to Today (`IntentRouter`, the same path as Siri's "Open Today").
    @MainActor
    func openToday(action: String) async {
        guard action == UNNotificationDefaultActionIdentifier else { return }
        Self.log.info("Morning summary opened")
        IntentRouter.shared.open(.today)
        NotificationCenter.default.post(name: .openToday, object: nil)
    }

    @MainActor
    static func task(id: UUID, in context: ModelContext) -> TaskItem? {
        var descriptor = FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    /// Whether a reminder scheduled for the due time `remindedDue` still stands for `task`: the task is
    /// open and still due then. A reminder outlives the task's moves: completed (a recurring task rolls
    /// on), moved, or snoozed on another device or in the app before the reminder was cleared. Nil (build
    /// 1's reminders stored no due time) can't tell, so it counts. The due time as the plan had it: a switch left undone
    /// since an earlier day reminds at its time each day, and its stored date stays that day's (round 45).
    static func reminderIsCurrent(for task: TaskItem, remindedDue: Date?) -> Bool {
        guard !task.isCompleted else { return false }
        guard let remindedDue else { return true }
        guard let due = NotificationPlan.Item(task, now: remindedDue).dueDate else { return false }
        return Int(due.timeIntervalSince1970) == Int(remindedDue.timeIntervalSince1970)
    }

    /// Completes the task (recurring tasks roll forward). A notification can outlive the task's
    /// completion on another device; toggling then would reopen it, so a completed task is left alone,
    /// and a recurring task that already rolled past the occurrence this reminder was for is too
    /// (completing it again would skip the next occurrence). Returns whether anything changed.
    @MainActor
    @discardableResult
    static func complete(_ task: TaskItem, remindedDue: Date? = nil, in context: ModelContext) -> Bool {
        guard !task.isCompleted else { return false }
        if task.recurrenceRule != nil, !reminderIsCurrent(for: task, remindedDue: remindedDue) { return false }
        Flipboard.completeRow(task, in: context) // a switch flips, as on every list
        return true
    }

    // MARK: "From now" reminders (brief 48)

    /// Whether a "from now" reminder for the moment `remindedAt` still stands for `task`: the task is open and
    /// still has that reminder moment. Nil (no moment recorded) can't tell, so it counts.
    static func reminderIsCurrent(for task: TaskItem, remindedAt: Date?) -> Bool {
        guard !task.isCompleted else { return false }
        guard let remindedAt else { return true }
        guard let at = task.reminderDate else { return false }
        return Int(at.timeIntervalSince1970) == Int(remindedAt.timeIntervalSince1970)
    }

    /// Complete on a "from now" reminder: completes the task (a repeating one rolls on, which takes the
    /// reminder away), unless the task is done or that reminder is no longer its own (a repeating task already
    /// completed since: completing again would skip an occurrence). Returns whether anything changed.
    @MainActor
    @discardableResult
    static func complete(_ task: TaskItem, remindedAt: Date?, in context: ModelContext) -> Bool {
        guard reminderIsCurrent(for: task, remindedAt: remindedAt) else { return false }
        Flipboard.completeRow(task, in: context)
        return true
    }

    /// Snooze on a "from now" reminder: the reminder goes off again an hour from `now`; the task's date and
    /// time stay as they are (an undated task stays undated). Only while that reminder is current.
    @MainActor
    @discardableResult
    static func snooze(_ task: TaskItem, now: Date, remindedAt: Date?, in context: ModelContext) -> Bool {
        guard reminderIsCurrent(for: task, remindedAt: remindedAt) else { return false }
        TaskActions.setReminderDate(now.addingTimeInterval(snoozeInterval), of: task, in: context)
        return true
    }

    /// Moves the task to exactly one hour from `now`, keeping it timed. `keepTime: false` because
    /// `keepTime: true` would put the old clock time on the new day instead of moving it an hour. Only
    /// while the reminder is current: a task completed, or moved since, stays as the user left it.
    @MainActor
    @discardableResult
    static func snooze(_ task: TaskItem, now: Date, remindedDue: Date? = nil, in context: ModelContext) -> Bool {
        guard reminderIsCurrent(for: task, remindedDue: remindedDue) else { return false }
        TaskActions.reschedule(task, to: now.addingTimeInterval(snoozeInterval), keepTime: false, in: context)
        return true
    }
}
